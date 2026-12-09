using Test, Vellum

include("desktop_images.jl")
include("surfaces.jl")

"""Desktop provider under test, including its GSK object ownership code."""
const GSK = Vellum.VulkanBackend

"""
    gsk_test_surface(backend, size)

Create a GSK surface backed by the software renderer with no display or driver.
The caller owns the surface and must close it.
"""
function gsk_test_surface(backend,size)
    renderer = ccall((:gsk_cairo_renderer_new,GSK.GTK),Ptr{Cvoid},())
    renderer != C_NULL || error("GSK could not create its Cairo renderer")
    if iszero(ccall((:gsk_renderer_realize,GSK.GTK),Cint,
                   (Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid}),renderer,C_NULL,C_NULL))
        GSK.unref_object(renderer)
        error("GSK could not realize its headless Cairo renderer")
    end
    return GSK.DesktopSurface(backend,size,renderer,C_NULL,Dict(),nothing,0,0,
                              GSK.SourceTextures(Dict(),0,0),false,0)
end

"""
    draw_gsk_frame!(surface, frame; policy=RenderPolicy())

Run a prepared frame and release its retention after success or failure.
"""
function draw_gsk_frame!(surface,frame;policy=RenderPolicy())
    plan = prepare(surface.backend,frame;policy)
    try
        return execute!(surface.backend,surface,plan)
    finally
        close(plan)
    end
end

"""
    check_gsk_surface()

Exercise display rejection, rendering, precision rollback, readback ownership and close.
"""
function check_gsk_surface()
    backend = GSK.DesktopBackend()
    @test_throws ArgumentError GSK.DesktopBackend(device=:amd)
    @test_throws ModelError(:invalid_input,"dimensions must be positive") make_surface(backend,(0,8))
    @test_throws "requires an accessible desktop display" make_surface(backend,(16,8))
    (;placed,gradient,clipped,glyph) = device_precision_frames()
    extent = (32,16)
    surface = gsk_test_surface(backend,extent)
    try
        @test_throws "no completed frame" readback(surface)
        @test GSK.statistics(surface).renderer == "GskCairoRenderer"
        frame = drawing(size=placed.size) do edit
            rectangle!(edit,0,0,16,8;fill=Solid(0,0,1))
            with_state(edit) do clipped_edit
                clip(clipped_edit,rectangle_path(2,2,12,4))
                with_group(clipped_edit;opacity=0.5) do group
                    fill = LinearGradient((2,2),(14,2),
                        (GradientStop(0,Color(1,0,0)),GradientStop(1,Color(0,1,0))))
                    rectangle!(group,2,2,12,4;fill)
                end
            end
        end
        foreign = prepare(CPUBackend.Renderer(),frame)
        try
            @test_throws "foreign Vulkan plan" execute!(backend,surface,foreign)
        finally
            close(foreign)
            close(foreign.backend)
        end
        @test draw_gsk_frame!(surface,frame) === surface
        check_resident_pixels(surface,rasterize(frame;size=extent))
        preserved = readback(surface)
        original_bytes = copy(preserved.data)
        completed = GSK.statistics(surface)
        for (invalid,requirement) in ((placed,:device_image_precision),(gradient,:device_gradient_precision),
                                      (clipped,:device_clip_precision),(glyph,:device_glyph_precision))
            @test_throws CapabilityError(only(invalid.nodes).id,requirement) draw_gsk_frame!(surface,invalid)
            @test GSK.statistics(surface) == completed
            @test readback(surface).data == preserved.data
        end

        low = RenderPolicy(:allow_rasterization;raster_size=extent,byte_budget=1)
        @test_throws ModelError(:resource_limit,"device raster fallback exceeds bitmap and scratch byte budget") begin
            draw_gsk_frame!(surface,placed;policy=low)
        end
        @test readback(surface).data == preserved.data
        policy = RenderPolicy(:allow_rasterization;raster_size=extent,byte_budget=65536)
        draw_gsk_frame!(surface,placed;policy)
        check_resident_pixels(surface,rasterize(placed;size=extent))
        @test preserved.data == original_bytes
    finally
        close(surface)
    end
    @test isempty(surface.nodes) && isempty(surface.sources.images) && isnothing(surface.frame)
    @test surface.renderer == surface.texture == C_NULL
    @test_throws "surface is closed" readback(surface)
    @test isnothing(close(surface))
end

"""
    GdkReleaseFixture

Track release attempts and optionally reject the next attempt before changing state.
"""
mutable struct GdkReleaseFixture
    reject::Bool
    releases::Int
end

"""
    close(lease::GdkReleaseFixture)

Close a fixture lease, allowing exactly one scripted release to fail.
"""
function Base.close(lease::GdkReleaseFixture)
    if lease.reject
        lease.reject = false
        error("scripted plan release failure")
    end
    lease.releases += 1
    return nothing
end

"""
    check_gdk_presenter()

Use the software GSK renderer and scripted GDK window operations to test signal
attachment, submission, deferred failure, rollback and close without a display.
"""
function check_gdk_presenter()
    window = Ptr{Cvoid}(UInt(0x7123))
    drawn = Frame[]
    queued = Ptr{Cvoid}[]
    signals = Tuple{Ptr{Cvoid},Culong}[]
    opened = GSK.DesktopSurface[]
    destroyed,mapped,reject_signal,reject_draw = Ref(false),Ref(false),Ref(false),Ref(false)
    extent = Ref((0,16))
    function open_surface(_,_,backend)
        surface = gsk_test_surface(backend,(32,16))
        push!(opened,surface)
        return surface
    end
    function draw(surface,plan,size)
        reject_draw[] && error("scripted GDK draw failure")
        GSK.with_gdk_context(() -> GSK.draw_retained!(surface,plan,size))
        push!(drawn,plan.frame)
    end
    driver = (;destroyed=(_ -> destroyed[]),mapped=(_ -> mapped[]),queue=(w -> push!(queued,w)),
              extent=(_ -> extent[]),connect=(_ -> reject_signal[] ? Culong(0) : Culong(12)),
              disconnect=((w,s) -> push!(signals,(w,s))),open=open_surface,draw)

    @test Vellum.gdk_render_frame(C_NULL,C_NULL,C_NULL) == 0
    @test_throws ArgumentError GdkPresenter(C_NULL;target=:vulkan)
    @test_throws ArgumentError GdkPresenter(window;target=:cpu)
    destroyed[] = true
    @test_throws "GDK window is destroyed" Vellum.open_gdk_presenter(window,:opengl,nothing,driver)
    @test isempty(opened)
    destroyed[] = false
    reject_signal[] = true
    @test_throws "could not install the GDK render handler" Vellum.open_gdk_presenter(window,:opengl,nothing,driver)
    @test only(opened).renderer == C_NULL && !haskey(Vellum.gdk_windows,window) && isempty(signals)

    reject_signal[] = false
    p = Vellum.open_gdk_presenter(window,:vulkan,nothing,driver)
    a = drawing(e -> rectangle!(e,0,0,32,16;fill=Solid(1,0,0));size=(32,16))
    b = drawing(e -> rectangle!(e,0,0,32,16;fill=Solid(0,1,0));size=(32,16))
    unsupported = drawing(e -> clear_region!(e,(1,1,2,2));size=(32,16))
    offer(frame) = Vellum.queue_gdk_frame!(p,frame,driver)
    expose() = Vellum.gdk_expose!(window,driver)
    try
        @test Vellum.gdk_windows[window] === p && p.signal == 12
        @test_throws "window already has a Vellum presenter" Vellum.open_gdk_presenter(window,:vulkan,nothing,driver)
        @test expose() == 0
        @test isnothing(presentation_statistics(p).revision)
        @test offer(a) === :suspended && isempty(queued)
        @test expose() == 0 && isempty(drawn)
        mapped[] = true
        extent[] = (32,16)
        @test offer(a) === :unchanged
        @test expose() == 1 && drawn == [a]
        @test readback(p.surface).data == rasterize(a).data
        @test presentation_statistics(p).revision == a.revision
        @test presentation_statistics(p).size == (32,16)
        @test_throws CapabilityError offer(unsupported)
        @test p.plan.frame === a && isempty(queued)

        @test offer(b) === :queued && queued == [window]
        reject_draw[] = true
        @test expose() == 1 && expose() == 0
        saved_failure = p.failure
        @test saved_failure isa CapturedException && saved_failure.ex isa ErrorException &&
            saved_failure.ex.msg == "scripted GDK draw failure"
        @test_throws CapturedException presentation_statistics(p)
        @test_throws CapturedException offer(b)
        @test_throws CapabilityError offer(unsupported)
        @test p.failure === saved_failure && p.surface.frame === a
        @test readback(p.surface).data == rasterize(a).data
        reject_draw[] = false
        @test offer(a) === :queued && isnothing(p.failure)
        extent[] = (48,24)
        @test expose() == 1 && p.surface.size == extent[]
        @test readback(p.surface).data == rasterize(a;size=extent[]).data

        p.surface.drawing = true
        @test_throws "GDK draw is recording" offer(b)
        @test_throws "GDK draw is recording" Vellum.close_gdk_presenter!(p,driver)
        p.surface.drawing = false
        destroyed[] = true
        @test_throws "GDK window is destroyed" offer(b)
        destroyed[] = false

        original,replacement = GdkReleaseFixture(true,0),GdkReleaseFixture(false,0)
        p.plan = Vellum.PreparedFrame(p.backend,a,(),(),original)
        new_plan = Vellum.PreparedFrame(p.backend,b,(),(),replacement)
        @test_throws "scripted plan release failure" Vellum.replace_gdk_plan!(p,new_plan)
        @test original.releases == 0 && replacement.releases == 1 && p.plan.retention === original
        both_failed = GdkReleaseFixture(true,0)
        original.reject = true
        @test_throws CompositeException Vellum.replace_gdk_plan!(p,Vellum.PreparedFrame(p.backend,b,(),(),both_failed))
        @test p.plan.retention === original && p.pending_release.retention === both_failed && both_failed.releases == 0
        both_failed.reject = true
        @test_throws "scripted plan release failure" offer(a)
        @test p.pending_release.retention === both_failed
        original.reject = true
        @test_throws "scripted plan release failure" Vellum.close_gdk_presenter!(p,driver)
        @test both_failed.releases == 1 && isnothing(p.pending_release)
        @test p.surface.renderer == C_NULL && p.signal == 0 && p.plan.retention === original
        @test !haskey(Vellum.gdk_windows,window) && signals == [(window,Culong(12))]

        next = Vellum.open_gdk_presenter(window,:opengl,nothing,driver)
        try
            @test isnothing(close(p)) && original.releases == 1 && isnothing(p.plan)
            @test isnothing(close(p)) && Vellum.gdk_windows[window] === next
            @test_throws ArgumentError offer(a)
        finally
            Vellum.close_gdk_presenter!(next,driver)
        end
    finally
        p.surface.drawing = false
        Vellum.close_gdk_presenter!(p,driver)
    end
    @test Vellum.gdk_render_frame(window,C_NULL,C_NULL) == 0
    @test !haskey(Vellum.gdk_windows,window) && all(s -> s.renderer == C_NULL,opened)
end

@testset "Headless GSK surface" begin
    check_gsk_surface()
    @testset "Borrowed GDK presenter lifecycle" check_gdk_presenter()
    test_desktop_images(;check_gsk=(registry,cpu,fixtures)->check_gsk_sources(registry,cpu,fixtures;
        surface_factory=gsk_test_surface,texture_types=("GdkMemoryTexture",)),crop=(56,0,16,8))
end
