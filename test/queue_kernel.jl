"""Exercise the Julia shader implementation without loading Vulkan or opening a device."""
module QueueKernelTests
using Vellum, Test
using Vellum.VulkanBackend.QueueKernel: draw_pixel, PointI
import Vellum.OpenGLBackend as Packed


"""
    render_kernel(frame,size)

Construct a compact packet with physical dense-source offsets and run the authored Julia draw kernel.
"""
function render_kernel(frame,size)
    packet = Packed.pack_frame(frame,size;limits=Packed.FrameCurves.QUEUE_LIMITS,blur_radius=Packed.BoxBlurPlan.MAX_RADIUS)
    texels = UInt32[]
    base = UInt32[]
    for source in packet.assets.dense
        push!(base,length(texels))
        isnothing(source) || append!(texels,reinterpret(UInt32,codeunits(source.pixels.bytes)))
    end
    passes,bytes = Vellum.VulkanBackend.queue_dispatches(packet.words,size)
    Vellum.VulkanBackend.append_queue_edge_rows!(packet.words,passes,Packed.FrameCurves.QUEUE_LIMITS.bytes)
    data = (;packet.words,texels,base,pixels=zeros(UInt32,bytes÷4))
    for pass in passes, y in 0:Int(pass.height)-1, x in 0:Int(pass.width)-1
        if pass.mode == 0
            data.pixels[y*size[1]+x+1] = draw_pixel(data,PointI(x,y))
        else
            Vellum.VulkanBackend.QueueKernel.execute_pass!(data,pass,PointI(x,y))
        end
    end
    return reshape(data.pixels[1:prod(size)],size)
end

"""
    compare(frame)

Check the CPU-executable shader against Vellum's independent renderer at two physical scales.
"""
function compare(frame)
    for size in (Int.(frame.size),2 .* Int.(frame.size))
        actual = render_kernel(frame,size)
        expected = rasterize(frame;size)
        difference = abs.(Int.(reinterpret(UInt8,vec(actual))) .- Int.(expected.data))
        @test maximum(difference)<=1
    end
end

"""Bound allocations for a warmed submission containing 256 clear rectangles."""
function test_rectangle_packing_allocations()
    frame = drawing(size=(256,256)) do edit
        for i in 0:255
            clear_region!(edit,(16*mod(i,16),16*div(i,16),15,15))
        end
    end
    workspace = Packed.FrameCurves.Workspace()
    limits = Packed.FrameCurves.QUEUE_LIMITS
    previous = Packed.pack_frame(frame,(256,256);workspace,limits)
    # The workspace owns the packet's words: keep a copy before repacking so
    # the determinism comparison below stays meaningful.
    previous_words = copy(previous.words)
    pack() = Packed.pack_frame(frame,(256,256);workspace,limits,shapes=previous.shapes)
    @test pack().words == previous_words
    # Julia 1.10 allocates more in the surrounding packet construction than 1.13.
    budget = VERSION < v"1.13" ? 1152 * 1024 : 512 * 1024
    @test (@allocated pack()) <= budget
end

"""
    test_edge_rows()

Check the row indexes for a long self-intersecting contour and a group of
contours under both fill rules, including negative filter-halo rows.
"""
function test_edge_rows()
    vk = Vellum.VulkanBackend
    kernel = vk.QueueKernel
    points = [(-1+18cos(3t/128*2π),13+17sin(2t/128*2π)) for t in 0:127]
    path = PathData(((:move,first(points)...),((:line,p...) for p in points[2:end])...,(:close,)))
    contours = PathData(Tuple(Iterators.flatten(
        ((:move,-2,y),(:line,24,y),(:line,24,y+1.5),(:line,-2,y+1.5),(:close,)) for y in -3:25)))
    for (outline,direction) in ((path,1),(contours,-1)), winding in (:nonzero,:evenodd)
        size = (32,24)
        frame = drawing(;size) do edit
            with_group(edit;effect=BoxBlur(3,4)) do layer
                configure!(layer;fill=Solid(0.2,0.6,0.9))
                draw(layer,outline;winding)
            end
        end
        packet = Packed.pack_frame(frame,size;limits=Packed.FrameCurves.QUEUE_LIMITS)
        passes,_ = vk.queue_dispatches(packet.words,size)
        baseline = (;packet.words)
        indexed = (words=copy(baseline.words),)
        tables = kernel.packet_tables(baseline)
        vk.append_queue_edge_rows!(indexed.words,passes,sizeof(indexed.words))
        @test indexed.words == baseline.words
        vk.append_queue_edge_rows!(indexed.words,passes,Packed.FrameCurves.QUEUE_LIMITS.bytes)
        @test sign(indexed.words[tables.shape+8]) == direction
        @test length(indexed.words) > length(baseline.words)
        sample = (x,y) -> kernel.PointD(x/4+0.125,y/4+0.125)
        @test all(kernel.inside_shape(indexed,tables,0,sample(x,y)) ==
                  kernel.inside_shape(baseline,tables,0,sample(x,y))
                  for y in -16:111 for x in -12:139)
        compare(frame)
    end
end

end

"""Exercise nested and sibling box filters, off-target source geometry and translucent group composition."""
function queue_filtered_frame()
    drawing(size=(28,20)) do e
        rectangle!(e,0,0,28,20;fill=Solid(0.6,0.8,0.3,0.75))
        with_group(e;opacity=0.75,blend=:multiply) do outer
            rectangle!(outer,3,4,12,10;fill=Solid(0.9,0.4,0.1))
            with_group(outer;effect=BoxBlur(1.5,2.5),opacity=0.8) do inner
                rectangle!(inner,-3,4,7,8;fill=Solid(0.8,0.3,0.5))
                with_group(inner;effect=BoxBlur(0,2)) do filtered
                    rectangle!(filtered,8,2,10,5;fill=Solid(0.2,0.3,1))
                end
            end
            rectangle!(outer,12,9,8,3;fill=Solid(0.1,1,0.4,0.5))
        end
        with_group(e;effect=BoxBlur(2,0)) do sibling
            rectangle!(sibling,21,10,4,6;fill=Solid(1,0.2,0.1))
        end
        rectangle!(e,23,11,2,3;fill=Solid(0.1,0.2,0.3))
    end
end

"""Check eight isolated levels and a command stream larger than the legacy bridge ABI."""
function queue_deep_frame(levels)
    function layer(e,remaining)
        if remaining == 0
            for i in 1:80
                rectangle!(e,mod(i,8),i÷8,1,1;fill=Solid(0.2,0.6,0.8))
            end
        else
            with_group(e;opacity=0.95) do child
                layer(child,remaining-1)
            end
        end
    end
    return drawing(e -> layer(e,levels);size=(12,12))
end

"""
    queue_paints_frame()

Exercise even-odd fill, gradient stops, stroke joins, clipped clear and multiply in one scene.
"""
function queue_paints_frame()
    gradient = LinearGradient((0,0),(32,0),(GradientStop(0,Color(0.8,0.2,0.1)),
        GradientStop(0.5,Color(0.4,0.8,0.2,0.75)),GradientStop(1,Color(0.2,0.3,0.9))))
    ring = PathData(((:move,2,2),(:line,30,2),(:line,30,22),(:line,2,22),(:close,),
        (:move,9,6),(:line,24,6),(:line,24,16),(:line,9,16),(:close,)))
    return drawing(size=(32,24)) do e
        rectangle!(e,0,0,32,24;fill=Solid(0.9,0.7,0.5))
        with_group(e;opacity=0.75,blend=:multiply) do child
            configure!(child;fill=gradient)
            draw(child,ring;winding=:evenodd)
            configure!(child;stroke=Solid(1,0.4,0.8),stroke_style=StrokeStyle(width=1.75,join=:round))
            draw(child,PathData(((:move,3,21),(:line,15,3),(:quad,19,8,29,20)));mode=:stroke)
        end
        with_state(e;transform=Transform2D(-1,0.5,0.25,1,19,1)) do transformed
            clear_region!(transformed,(1,2,4,3))
            clear_region!(transformed,(6,1,0,8))
        end
        clip(e,rectangle_path(12,9,3.5,4))
        clear_region!(e,(10,8,8,8))
    end
end

"""
    test_queue_window_geometry()

Check the packed-to-window aspect fit, native handles and legal Wayland scale
values before any Vulkan loader or display is opened.
"""
function test_queue_window_geometry()
    vk = Vellum.VulkanBackend
    @test vk.fitted_rect((320,200),(640,480)) == (x=0,y=40,width=640,height=400)
    @test vk.fitted_rect((200,320),(480,640)) == (x=40,y=0,width=400,height=640)
    @test vk.fitted_rect((1,1000),(3,2)) == (x=1,y=0,width=1,height=2)
    @test vk.fitted_rect((1000,1),(2,3)) == (x=0,y=1,width=2,height=1)
    @test vk.window_buffer_scale(nothing,(21,13)) === nothing
    if Sys.islinux()
        @test vk.window_buffer_scale(Int32(2),(20,12)) === 2
    else
        @test_throws "explicit Wayland buffer scaling requires Linux" vk.window_buffer_scale(Int32(2),(20,12))
    end
    for scale in (0,2.5,-1,true,UInt64(typemax(Cint))+1)
        @test_throws ArgumentError vk.window_buffer_scale(scale,(20,12))
    end
    @test_throws ArgumentError vk.window_buffer_scale(2,(21,12))
    @test_throws ArgumentError vk.X11Window(C_NULL,2)
    @test_throws ArgumentError vk.X11Window(Ptr{Cvoid}(1),true)
    @test vk.X11Window(Ptr{Cvoid}(1),0xff).xid == 255
end

"""Verify slot placement, the byte ceiling and reuse of dense capacity independently of a Vulkan driver."""
function test_queue_atlas()
    vk = Vellum.VulkanBackend
    layout = vk.QueueAtlas(2,[20,5,0])
    @test vk.atlas_offset(layout,3,0) == 0
    @test vk.atlas_offset(layout,4,1) == 3*64^2
    @test vk.atlas_offset(layout,0,1) == 4*64^2+20
    @test vk.atlas_offset(layout,1,0) == 4*64^2+40
    @test vk.atlas_for_sources(layout,[nothing,(width=1,height=4),nothing]) === layout
    full = vk.QueueAtlas(0,[4096^2,0])
    compact = vk.atlas_for_sources(full,[nothing,(width=4096,height=4096)])
    @test compact.capacities == [0,4096^2]
    @test_throws ArgumentError vk.atlas_for_sources(full,fill((width=4096,height=4096),2))

    pages = Vellum.OpenGLBackend.RasterPages
    streamed = vk.QueueAtlas(pages.STREAM_SLOTS,[20,5,0];streamed=true)
    @test streamed.words == 2(20+5)
    @test vk.atlas_location(vk.atlas_offset(streamed,0,1)) == (1,80)
    @test vk.atlas_location(vk.atlas_offset(streamed,3,0)) == (2,0)
    @test vk.atlas_location(vk.atlas_offset(streamed,3+pages.STREAM_ACTIVE,0)) == (3,0)
    @test vk.atlas_location(vk.atlas_offset(streamed,3+pages.STREAM_SLOTS-1,0)) ==
        (3,4(vk.STREAM_BUFFER_WORDS-pages.SIDE^2))
end
