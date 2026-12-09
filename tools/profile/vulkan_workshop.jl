using Statistics, Vellum
include("../report_html.jl")

"""
    workshop_filter_frames()

Prepare two workshop-sized frames that exercise nested filters and atlas growth.
"""
function workshop_filter_frames()
    extent = (640,374)
    tile = Image(192,120)
    large = Image(1024,513)
    fill!(tile,rgbx(20,130,190,230))
    fill!(large,rgbx(225,60,77,245))
    layer = extra -> drawing(;size=extent) do edit
        rectangle!(edit,0,0,extent...;fill=Solid(0.16,0.24,0.32))
        with_group(edit;effect=BoxBlur(6,4),opacity=0.85) do outer
            draw_image!(outer,resource!(outer,tile),(72,52,390,238))
            with_group(outer;effect=BoxBlur(4,7),opacity=0.7) do inner
                rectangle!(inner,180,110,355,200;fill=Solid(0.7,0.9,0.3))
                extra && draw_image!(inner,resource!(inner,large),(240,135,320,177))
            end
        end
    end
    return [(name="nested blur and combined upload",frame=layer(false)),
            (name="nested blur, split upload and atlas growth",frame=layer(true))]
end

"""
    workshop_lesson_frames()

Load the sound-panel model without its presentation call. Use GLFW's input
mapping to drag, toggle and reset.
"""
function workshop_lesson_frames()
    lesson = Module(gensym(:WorkshopProfile))
    Core.eval(lesson,:(include = path -> Base.include($lesson,path)))
    Base.include(lesson,joinpath(pkgdir(Vellum),"tutorials","liquid_glass.jl")) do expr
        return Meta.isexpr(expr,:call) && first(expr.args) === :open_studio ? nothing : expr
    end
    app = Base.invokelatest(getproperty,lesson,:mixer)
    input = Vellum.GLHost.InputState()
    keys = Set{Int}()
    state = 1
    sample = function (x,y,pressed)
        for action in Vellum.GLHost.input_actions!(input,app,state,x,y,pressed,keys)
            state = app.transitions[state,action]
        end
        steps = 0
        while first(app.timers[state]) > 0
            state = app.transitions[state,last(app.timers[state])]
            steps += 1
            steps <= length(app.frames) || error("the lesson feedback did not settle")
        end
        return state
    end
    slider_x,slider_y,slider_width,_ = app.controls[2].rect
    centres = map(app.controls) do control
        x,y,w,h = control.rect
        return (x+w/2,y+h/2)
    end
    initial = (name="Liquid Glass initial",frame=app.frames[state])
    sample(centres[2]...,false)
    sample(slider_x+2,slider_y+8,true)
    app.values[state,2] == 1 || error("volume did not reach its minimum")
    sample(slider_x+slider_width-2,slider_y+8,true)
    sample(slider_x+slider_width-2,slider_y+8,false)
    app.values[state,2] == app.controls[2].steps || error("volume drag did not reach its maximum")
    dragged = (name="Liquid Glass volume drag",frame=app.frames[state])
    sample(centres[1]...,true)
    sample(centres[1]...,false)
    app.values[state,1] != app.values[1,1] || error("spatial audio did not toggle")
    toggled = (name="Liquid Glass switch",frame=app.frames[state])
    sample(centres[3]...,true)
    sample(centres[3]...,false)
    app.values[state,:] == app.values[1,:] || error("reset did not restore the initial control values")
    sample(-1,-1,false)
    return [initial,dragged,toggled,(name="Liquid Glass reset",frame=app.frames[state])]
end

"""
    time_workshop_sequence(backend, cases, references, sample)

Check and time one sequence on a production surface, retaining its atlas across frames.
"""
function time_workshop_sequence(backend,cases,references,sample)
    vk = Vellum.VulkanBackend
    surface = make_surface(backend,first(cases).frame.size)
    rows = NamedTuple[]
    try
        for (case,reference) in zip(cases,references)
            old = vk.transfer_statistics(surface)
            start = time_ns()
            token = submit!(backend,surface,case.frame)
            submitted = time_ns()
            timedwait(() -> completed(token),20;pollint=0.001) === :ok || error("workshop queue timed out")
            read_start = time_ns()
            image = readback(surface)
            read_ns = time_ns()-read_start
            error_value = maximum(abs(Int(a)-Int(b)) for (a,b) in zip(image.data,reference.data))
            size(image) == size(reference) && error_value <= 2 || error("$(case.name) differs from CPU pixels by $error_value")
            stats = vk.statistics(surface)
            transfers = vk.transfer_statistics(surface)
            timings = vk.pass_timings(surface)
            isnothing(timings) && error("the selected device has no queue pass timestamps")
            if startswith(case.name,"nested blur")
                stages = getproperty.(timings,:stage)
                count(==(:horizontal_blur),stages) == count(==(:vertical_blur_composite),stages) == 2 ||
                    error("nested blur dispatches are missing")
                expected = occursin("atlas growth",case.name) ? (:atlas_relocation,:split_upload) : (:combined_upload,)
                all(in(stages),expected) || error("the expected atlas transfer route did not execute")
            end
            for (index,timing) in pairs(timings)
                isfinite(timing.gpu_ns) && 0 <= timing.gpu_ns <= 20e9 || error("invalid timestamp for $(timing.stage)")
                push!(rows,(;sample,workload=case.name,extent=join(reverse(size(image)),'×'),index,timing.stage,timing.gpu_ns,
                    enqueue_ns=submitted-start,read_ns,total_draw_ns=stats.gpu_ns,max_channel_error=error_value,
                    source_bytes=transfers.source_copy_bytes-old.source_copy_bytes,
                    relocation_bytes=transfers.atlas_copy_bytes-old.atlas_copy_bytes,
                    stats.renderer,pci=join(string.(stats.pci;base=16),':'),stats.driver_version))
            end
        end
    finally
        close(surface)
    end
    return rows
end

"""
    profile_workshop(dir; samples=5, warmups=1)

Save raw pass measurements and grouped device medians in a standalone report.
"""
function profile_workshop(dir;samples=5,warmups=1)
    backend = Vellum.VulkanBackend.QueueBackend(profile_passes=true)
    sequences = (workshop_filter_frames(),workshop_lesson_frames())
    references = map(cases -> [rasterize(case.frame) for case in cases],sequences)
    initial,dragged,toggled,reset = last(references)
    initial.data != dragged.data && dragged.data != toggled.data && reset.data == initial.data ||
        error("Liquid Glass input did not visibly change and restore the rendered controls")
    rows = NamedTuple[]
    for (cases,expected) in zip(sequences,references)
        for sample in 1-warmups:samples
            run = time_workshop_sequence(backend,cases,expected,sample)
            sample > 0 && append!(rows,run)
        end
    end
    mkpath(dir)
    revision = profile_revision()
    open(joinpath(dir,"passes.tsv"),"w") do io
        println(io,join((keys(first(rows))...,:julia,:revision,:warmups),'\t'))
        for row in rows
            println(io,join((values(row)...,VERSION,revision,warmups),'\t'))
        end
    end
    open(joinpath(dir,"index.html"),"w") do io
        report_header(io,"Vulkan workshop device timings")
        device = first(rows)
        println(io,"<p>",html_escape(device.renderer)," · PCI ",device.pci," · driver ",device.driver_version,
                " · Julia ",VERSION," · ",html_escape(revision),"</p>",
                "<p>",samples," measured runs per sequence after ",warmups," warm-up. The atlas begins empty in each run. ",
                "The raw measurements include host enqueue and readback times and the CPU pixel comparison.</p>",
                "<p><a href='passes.tsv'>Raw measurements</a></p>",
                "<table><tr><th>Workload</th><th>Pass</th><th>Stage</th><th>Median device ns</th><th>p95 device ns</th></tr>")
        for (workload,index,stage) in unique([(r.workload,r.index,r.stage) for r in rows])
            elapsed = [r.gpu_ns for r in rows if (r.workload,r.index,r.stage) == (workload,index,stage)]
            println(io,"<tr><td>",html_escape(workload),"</td><td>",index,"</td><td>",stage,
                    "</td><td>",round(median(elapsed);digits=1),"</td><td>",round(quantile(elapsed,0.95);digits=1),"</td></tr>")
        end
        println(io,"</table></html>")
    end
    println("Wrote ",length(rows)," Vulkan pass measurements for ",first(rows).renderer," to ",dir)
end

if abspath(PROGRAM_FILE) == @__FILE__
    profile_workshop(isempty(ARGS) ? joinpath(pkgdir(Vellum),"profiles","vulkan-workshop") : abspath(only(ARGS)))
end
