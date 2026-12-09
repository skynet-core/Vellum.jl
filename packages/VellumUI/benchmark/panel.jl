# From an environment containing VellumUI and Vellum:
# julia --threads=1 --project=... packages/VellumUI/benchmark/panel.jl [--glass] [--incremental] [--profile] [samples.csv]
using VellumUI
import Vellum
using Profile

const TimingSample = @NamedTuple{ms::Float64,bytes::Int,gc_ms::Float64}

"""A persistent presentation surface with its last successfully rendered frame."""
mutable struct PersistentSampleRenderer
    backend::Vellum.CPUBackend.Renderer
    surface::Any
    previous::Any
end
function render_sample(renderer::Vellum.CPUBackend.Renderer,frame)
    Vellum.rasterize(frame;backend=renderer)
end
function render_sample(renderer::PersistentSampleRenderer,frame)
    size = ceil.(Int,frame.size)
    if isnothing(renderer.surface) || (renderer.surface.image.width,renderer.surface.image.height) != size
        isnothing(renderer.surface) || close(renderer.surface)
        renderer.surface = Vellum.make_surface(renderer.backend,size)
        renderer.previous = nothing
    end
    try
        Vellum.CPUBackend.update_surface!(renderer.backend,renderer.surface,frame,renderer.previous)
        renderer.previous = frame
        Vellum.readback(renderer.surface)
    catch
        renderer.previous = nothing
        rethrow()
    end
end

"""Time each state change separately from drawing its committed frame."""
function sample_interactions(action,panel,renderer,count)
    edits = TimingSample[]
    renders = TimingSample[]
    for i in 1:count
        edit = @timed action(i)
        edit.value || error("expected a retained update")
        draw = @timed render_sample(renderer,Vellum.snapshot(panel.canvas))
        push!(edits,(ms=1000 * edit.time,bytes=edit.bytes,gc_ms=1000 * edit.gctime))
        push!(renders,(ms=1000 * draw.time,bytes=draw.bytes,gc_ms=1000 * draw.gctime))
    end
    return edits,renders
end

"""Alternate one appended character and its grapheme backspace at fixed text length."""
function sample_edits(panel,renderer,pairs)
    sample_interactions(panel,renderer,2pairs) do i
        isodd(i) ? input_text!(panel,"Ω") : key!(panel,:backspace)
    end
end

"""Report nearest-rank latency percentiles and the median allocated bytes per operation."""
function report(label,samples)
    times = sort!(getproperty.(samples,:ms))
    bytes = sort!(getproperty.(samples,:bytes))
    n = length(times)
    println(label, "  n=",n,"  median_ms=",round(times[cld(n,2)];digits=3),
        "  p95_ms=",round(times[ceil(Int,0.95*n)];digits=3),"  median_allocated_bytes=",bytes[cld(n,2)],
        "  total_gc_ms=",round(sum(s -> s.gc_ms,samples);digits=3))
end

"""Measure switching retained pages and selecting a new option on a visible page."""
function benchmark_workspace(renderer,design;profile=false)
    views = Page(:views,"Views",Choice(:view,("Plan","Front","Side")),
                 Label(:summary,(:view,),v -> string("View ",v)))
    material = Page(:material,"Material",Slider(:red,0:255;value=42),
                    Slider(:green,0:255;value=120),Slider(:blue,0:255;value=200),
                    ColorSwatch(:color,(:red,:green,:blue)))
    panel = mount(views,material;title="Scene inspector",size=(640,360),design)
    switch_page(i) = selectpage!(panel,isodd(i) ? :material : :views)
    choose(i) = key!(panel,isodd(i) ? :end : :home)
    function measure(label,action)
        sample_interactions(action,panel,renderer,4)
        GC.gc()
        edits,renders = sample_interactions(action,panel,renderer,40)
        report(label,edits)
        report(label*(renderer isa PersistentSampleRenderer ? " CPU surface update + readback" : " CPU raster"),renders)
        if profile
            Profile.clear()
            @profile for i in 1:400
                action(i)
            end
            println(label," update profile (400 edits)")
            Profile.print(;format=:flat,sortedby=:count,mincount=3,groupby=:none)
        end
    end
    try
        println("Retained workspace  viewport=640x360  target=cpu")
        measure("switch page",switch_page)
        focus!(panel,:view)
        measure("select option + dependent label",choose)
        if profile
            Profile.clear()
            @profile sample_interactions(choose,panel,renderer,40)
            println("Workspace CPU frame profile (40 selection changes)")
            Profile.print(;format=:flat,sortedby=:count,mincount=5,groupby=:none)
        end
    finally
        close(panel)
    end
end

"""Separate synchronous UI edits from CPU pixel production after two warm-up edit pairs."""
function main()
    filenames = filter(arg -> arg ∉ ("--profile","--incremental","--glass"),ARGS)
    length(filenames) <= 1 && all(s -> endswith(s,".csv"), filenames) ||
        error("expected [--glass] [--profile] [--incremental] [samples.csv]")
    design = "--glass" in ARGS ? LiquidGlassDesign() : ClassicDesign()
    panel = mount(TextField(:name;text="Živa"),Slider(:level,0:100;value=25),
        Label(:summary,(:name,:level),(name,level)->string(name," · ",level,"%"));size=(320,180),design)
    backend = Vellum.CPUBackend.Renderer()
    renderer = "--incremental" in ARGS ? PersistentSampleRenderer(backend,nothing,nothing) : backend
    try
        focus!(panel,:name)
        sample_edits(panel,renderer,2)
        GC.gc()
        println("Julia ",VERSION,"  ",Sys.ARCH,"  ",Sys.CPU_NAME,"  threads=",Threads.nthreads(),
            "  viewport=320x180  target=cpu  design=",nameof(typeof(design)))
        edits,renders = sample_edits(panel,renderer,20)
        report("text edit + dependent label",edits)
        report(renderer isa PersistentSampleRenderer ? "persistent CPU surface update + readback" : "rasterize with persistent CPU renderer",renders)
        if !isempty(filenames)
            open(only(filenames),"w") do io
                println(io,"sample,action,edit_ms,edit_allocated_bytes,raster_ms,raster_allocated_bytes,edit_gc_ms,raster_gc_ms")
                for (i,(edit,draw)) in enumerate(zip(edits,renders))
                    println(io,join((i,isodd(i) ? "insert" : "backspace",edit.ms,edit.bytes,draw.ms,draw.bytes,edit.gc_ms,draw.gc_ms),','))
                end
            end
        end
        if "--profile" in ARGS
            Profile.clear()
            @profile sample_edits(panel,renderer,20)
            Profile.print(;format=:flat,sortedby=:count,mincount=5,groupby=:none)
        end
        benchmark_workspace(renderer,design;profile="--profile" in ARGS)
    finally
        renderer isa PersistentSampleRenderer && !isnothing(renderer.surface) && close(renderer.surface)
        close(backend)
        close(panel)
    end
end

main()
