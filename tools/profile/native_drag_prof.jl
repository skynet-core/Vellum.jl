using Statistics, Vellum, VellumUI, Profile, Profile.Allocs
using VellumUI: Page, TextField, Slider, Label, Choice, CheckBox, ColorPicker, Button, mount
include("native_desktop_drag.jl")

# Per-frame CPU / GPU / GC / allocation profile of the ui_demo desktop drag.
#
# The offscreen passes isolate the renderer from X/compositor pacing and drag
# each window separately, so the two windows' costs are directly comparable:
# wall time, allocated bytes, GC pause time/count, the damage rectangle area,
# the Vulkan device-time envelope and whether the move mirror fired. One pass
# carries the sampling CPU profiler, another the allocation profiler (combining
# them deadlocks libunwind, so they run in separate passes). The final pass
# repeats the gallery drag through the real GLFW presenter.
#
# Usage: julia --startup-file=no --threads=1 --project=@vellum-examples \
#        tools/profile/native_drag_prof.jl [platform] [target]
# Platforms: x11 wayland (default x11). Targets: cpu opengl vulkan_queue
# (default vulkan_queue).

const SIZE = (900,640)

function build_desktop()
    code_panel = mount(TextField(:name;text="Mira"),Slider(:age,0:120;value=42),
        Label(:greeting,(:name,:age),(name,age)->"Hello, $name. Age $age."))
    studio = mount(editor_page("Mira"),gallery,colors;title="Component studio",size=(486,392))
    desktop = VellumUI.mount_desktop(
        VellumUI.floating_window(:code_example,"Code Example",(112,108,338,208);body=code_panel),
        VellumUI.floating_window(:studio_gallery,"Widget Gallery",(380,178,486,420);body=studio);size=SIZE)
    return desktop, code_panel, studio
end

function summarize(name,vals)
    sort!(vals)
    println(rpad(name,16)," median=$(round(median(vals),digits=2))ms",
        " p95=$(round(percentile(vals,95),digits=2))ms"," max=$(round(vals[end],digits=2))ms")
end

# Julia block-buffers redirected stdout; flush every line so a stall is visible.
say(line::AbstractString) = (println(line); flush(stdout))

function summarize_alloc(vals)
    s = sort(vals)
    println("alloc: median=$(round(median(s),digits=1))KB p95=$(round(percentile(s,95),digits=1))KB total=$(round(sum(s)/1e3,digits=1))MB peak_frame=$(round(s[end],digits=1))KB")
end

"""Offscreen drag of one window; `cpu`/`allocs` attach a profiler to the move loop."""
function offscreen_drag(target,grab::NTuple{2,Float64},winid,steps;label,cpu=false,allocs=false,warmup=10)
    backend = target === :vulkan_queue ? Vellum.VulkanBackend.QueueBackend() :
              target === :opengl ? Vellum.OpenGLBackend.DesktopBackend() :
              Vellum.CPUBackend.Renderer()
    desktop, code_panel, studio = build_desktop()
    surface = Vellum.make_surface(backend,SIZE)
    walls, alloc_kb, gc_ms, pauses, areas, gpu_ms, mirrors =
        (Float64[],Float64[],Float64[],Int[],Int[],Float64[],Int[])
    cpu_mirrored = Ref(false)
    cnt(did_cpu_mirror) = target === :vulkan_queue ? surface.native.move_draws :
                           target === :opengl ? surface.native.move_blits :
                           (cpu_mirrored[] ? 1 : 0)
    try
        function moves!()
            VellumUI.pointer!(desktop,:down,grab[1],grab[2])
            prevf, prevpres = nothing, nothing
            if warmup > 0
                for i in 1:warmup
                    VellumUI.pointer!(desktop,:move,grab[1]-3i,grab[2])
                    pres = VellumUI.native_presentation(desktop,Vellum.snapshot(desktop),target)
                    (f,move) = Vellum.unwrap_move(pres)
                    if target === :vulkan_queue
                        plan = prepare(backend,f)
                        token = try Vellum.submit!(backend,surface,plan;move) finally close(plan) end
                        Base.wait(token;timeout=120)
                    elseif target === :opengl
                        plan = prepare(backend,f)
                        try Vellum.execute!(backend,surface,plan;move) finally close(plan) end
                    else
                        Vellum.CPUBackend.update_surface!(backend,surface,pres,prevpres)
                    end
                    prevpres = pres
                    prevf = f
                end
            end
            println("# $label drag ($target): step wall_ms alloc_KB gc_ms pauses damage gpu_ms mirror")
            flush(stdout)
            for i in (warmup+1):(warmup+steps)
                VellumUI.pointer!(desktop,:move,grab[1]-3i,grab[2])
                pres = VellumUI.native_presentation(desktop,Vellum.snapshot(desktop),target)
                (f,move) = Vellum.unwrap_move(pres)
                damage = Vellum.CPUBackend.frame_damage(prevf,f,SIZE,8)
                cpu_mirrored[] = target === :cpu && damage isa NTuple{4,Int} &&
                    !isnothing(prevpres) && !isnothing(prevpres.move) && !isnothing(pres.move) &&
                    !isnothing(VellumUI.opaque_window_move(prevpres.move,pres.move,SIZE,f.size))
                before = target === :cpu ? 0 : cnt(false)
                g0 = Base.gc_num()
                t0 = time_ns()
                if target === :vulkan_queue
                    plan = prepare(backend,f)
                    token = try Vellum.submit!(backend,surface,plan;move) finally close(plan) end
                    Base.wait(token;timeout=120)
                elseif target === :opengl
                    plan = prepare(backend,f)
                    try Vellum.execute!(backend,surface,plan;move) finally close(plan) end
                else
                    Vellum.CPUBackend.update_surface!(backend,surface,pres,prevpres)
                    prevpres = pres
                end
                wall = (time_ns()-t0)/1e6
                d = Base.GC_Diff(Base.gc_num(),g0)
                gpu = target === :vulkan_queue ? Vellum.VulkanBackend.statistics(surface).gpu_ns/1e6 : 0
                area = damage isa NTuple{4,Int} ? damage[3]*damage[4] : 0
                ak, gm = d.allocd/1e3, d.total_time/1e6
                m = cnt(cpu_mirrored[]) - before
                push!(walls,wall); push!(alloc_kb,ak); push!(gc_ms,gm)
                push!(pauses,d.pause); push!(areas,area); push!(gpu_ms,gpu); push!(mirrors,m)
                prevf = f
                say(rpad(" ",5) * string(round(wall,digits=2)," ",round(ak,digits=1)," ",
                    round(gm,digits=3)," ",d.pause," ",area," ",round(gpu,digits=3)," ",m))
            end
            VellumUI.pointer!(desktop,:up,grab[1]-3*(warmup+steps),grab[2])
        end
        if cpu
            @profile moves!()
            println("-- CPU samples ($label, mincount=5) --")
            Profile.print(format=:flat,mincount=5)
            flush(stdout)
        elseif allocs
            # Backtrace sampling inflates wall time several-fold; the table's
            # wall column here measures the profiler, not the renderer.
            Profile.Allocs.@profile (sample_rate=0.05) moves!()
            println("-- allocation sites ($label, mincount=20; wall above includes profiler overhead) --")
            Profile.Allocs.print(format=:flat,mincount=20)
            flush(stdout)
        else
            moves!()
        end
        println("-- $label summary --")
        summarize("wall",walls)
        summarize_alloc(alloc_kb)
        println("gc: total=$(round(sum(gc_ms),digits=2))ms pauses=$(sum(pauses)) peak_frame=$(round(maximum(gc_ms),digits=2))ms")
        target === :vulkan_queue && println("gpu: median=$(round(median(gpu_ms),digits=2))ms peak=$(round(maximum(gpu_ms),digits=2))ms")
        println("mirror fired: $(count(>(0),mirrors))/$(steps) frames")
    finally
        close(surface)
        target === :cpu && close(backend)
        close(desktop); close(studio); close(code_panel)
    end
end

"""The same gallery drag through the real GLFW presenter (window + swap included)."""
function window_drag(platform,target;steps=30)
    desktop, code_panel, studio = build_desktop()
    walls, alloc_kb, gc_ms = Float64[],Float64[],Float64[]
    try
        Vellum.GLHost.with_frame_window(nothing,SIZE[1],SIZE[2],"prof $platform $target";platform,target) do window,present
            present(VellumUI.native_presentation(desktop,Vellum.snapshot(desktop),target))
            x,y = 620.0,192.0
            VellumUI.pointer!(desktop,:down,x,y)
            println("# window drag ($platform/$target): step wall_ms alloc_KB gc_ms pauses")
            flush(stdout)
            for i in 1:steps
                VellumUI.pointer!(desktop,:move,x-3i,y)
                pres = VellumUI.native_presentation(desktop,Vellum.snapshot(desktop),target)
                g0 = Base.gc_num()
                wall = @elapsed present(pres)
                d = Base.GC_Diff(Base.gc_num(),g0)
                ak = d.allocd/1e3
                push!(walls,wall*1e3); push!(alloc_kb,ak)
                push!(gc_ms,d.total_time/1e6)
                say(rpad(" ",5) * string(round(wall*1e3,digits=2)," ",round(ak,digits=1)," ",
                    round(gc_ms[end],digits=3)," ",d.pause))
            end
            VellumUI.pointer!(desktop,:up,x-3steps,y)
        end
        println("-- window drag summary --")
        summarize("wall",walls)
        summarize_alloc(alloc_kb)
        println("gc: total=$(round(sum(gc_ms),digits=2))ms")
    finally
        close(desktop); close(studio); close(code_panel)
    end
end

platform = Symbol(get(ARGS,1,"x11"))
target = Symbol(get(ARGS,2,"vulkan_queue"))
say("== platform=$platform target=$target ==")
offscreen_drag(target,(620.0,192.0),:studio_gallery,40;label="Widget Gallery (clean)")
offscreen_drag(target,(620.0,192.0),:studio_gallery,40;label="Widget Gallery",cpu=true)
offscreen_drag(target,(281.0,118.0),:code_example,20;label="Code Example")
offscreen_drag(target,(620.0,192.0),:studio_gallery,40;label="Widget Gallery",allocs=true)
window_drag(platform,target)