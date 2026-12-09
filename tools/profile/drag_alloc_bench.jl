using Statistics, Vellum, VellumUI
using VellumUI: Page, TextField, Slider, Label, Choice, CheckBox, ColorPicker, Button, mount
include("native_desktop_drag.jl")

# Steady-state allocation benchmark for the ui_demo desktop drag: drags the
# Widget Gallery window offscreen and reports bytes allocated per steady frame.
# The comparison metric for the zero-allocation work (P1-P9): run it before and
# after each change; the number must only go down.
#
# Usage: julia --startup-file=no --threads=1 --project=@vellum-examples \
#        tools/profile/drag_alloc_bench.jl [vulkan_queue|opengl|cpu] [frames]

const SIZE = (900,640)
target = Symbol(get(ARGS,1,"vulkan_queue"))
steps = parse(Int,get(ARGS,2,"40"))

code_panel = mount(TextField(:name;text="Mira"),Slider(:age,0:120;value=42),
    Label(:greeting,(:name,:age),(name,age)->"Hello, $name. Age $age."))
studio = mount(editor_page("Mira"),gallery,colors;title="Component studio",size=(486,392))
desktop = VellumUI.mount_desktop(
    VellumUI.floating_window(:code_example,"Code Example",(112,108,338,208);body=code_panel),
    VellumUI.floating_window(:studio_gallery,"Widget Gallery",(380,178,486,420);body=studio);size=SIZE)

backend = target === :vulkan_queue ? Vellum.VulkanBackend.QueueBackend() :
          target === :opengl ? Vellum.OpenGLBackend.DesktopBackend() :
          Vellum.CPUBackend.Renderer()
surface = Vellum.make_surface(backend,SIZE)
last_pres = Ref{Any}(nothing)

function present_frame(pres)
    (f,move) = Vellum.unwrap_move(pres)
    plan = Vellum.prepare(backend,f)
    try
        if target === :vulkan_queue
            token = Vellum.submit!(backend,surface,plan;move)
            Base.wait(token;timeout=120)
        elseif target === :opengl
            Vellum.execute!(backend,surface,plan;move)
        else
            Vellum.CPUBackend.update_surface!(backend,surface,pres,last_pres[])
            last_pres[] = pres
        end
    finally
        close(plan)
    end
end

try
    x,y = 620.0,192.0
    VellumUI.pointer!(desktop,:down,x,y)
    # Warmup: atlases, pipelines, plans and the first move hint.
    present_frame(VellumUI.native_presentation(desktop,Vellum.snapshot(desktop),target))
    # P10: one deliberate collection keeps warmup garbage out of the measured
    # window; steady-state frames should then allocate without GC interference.
    GC.gc()
    walls = Float64[]
    g0 = Base.gc_num()
    t0all = time_ns()
    for i in 1:steps
        VellumUI.pointer!(desktop,:move,x-3i,y)
        pres = VellumUI.native_presentation(desktop,Vellum.snapshot(desktop),target)
        t0 = time_ns()
        present_frame(pres)
        push!(walls,(time_ns()-t0)/1e6)
    end
    total = (time_ns()-t0all)/1e6
    d = Base.GC_Diff(Base.gc_num(),g0)
    sort!(walls)
    println("target=$target frames=$steps")
    println("alloc: $(round(d.allocd/steps/1e6,digits=3)) MB/frame  total=$(round(d.allocd/1e6,digits=1))MB")
    println("wall: median=$(round(median(walls),digits=2))ms p95=$(round(walls[cld(steps*95,100)],digits=2))ms")
    println("gc: total=$(round(d.total_time/1e6,digits=2))ms pauses=$(d.pause)")
finally
    close(surface)
    target === :cpu && close(backend)
    close(desktop); close(studio); close(code_panel)
end