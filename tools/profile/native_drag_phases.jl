using Statistics, Vellum, VellumUI
include("native_desktop_drag.jl")

# Phase-level drag timing for the native ui_demo desktop. Splits each drag
# frame into input + model lowering (pointer!), presentation, and — on CPU —
# the direct update_surface!/readback work with the damage region returned.
#
# Usage: PLATFORM=x11|wayland TARGET=cpu|opengl|vulkan_queue STEPS=40 \
#        julia --threads=1 --project=@vellum-examples tools/profile/native_drag_phases.jl
#
# pointer! publishes immediately outside a host batch, so the input call
# carries the model lowering cost. present() is split at the before_swap
# boundary, which fires after the texture upload: the first bucket covers
# render + readback + upload + blit, the second the swap.

function summarize(name,vals)
    sort!(vals)
    println(rpad(name,34)," median=$(round(median(vals)*1e3,digits=2))ms",
        " p95=$(round(vals[cld(length(vals)*95,100)]*1e3,digits=2))ms")
end

function phase_bench(platform,target;steps=40)
    code_panel = mount(TextField(:name;text="Mira"),Slider(:age,0:120;value=42),
        Label(:greeting,(:name,:age),(name,age)->"Hello, $name. Age $age."))
    studio = mount(editor_page("Mira"),gallery,colors;title="Component studio",size=(486,392))
    windows = (
        VellumUI.floating_window(:code_example,"Code Example",(112,108,338,208);body=code_panel),
        VellumUI.floating_window(:studio_gallery,"Widget Gallery",(380,178,486,420);body=studio),
    )
    desktop = VellumUI.mount_desktop(windows...;size=(900,640))
    println("== $platform/$target ==")
    regions_summary = String[]
    try
        Vellum.GLHost.with_frame_window(nothing,900,640,"phases $platform $target";platform,target) do window,present
            extent = (Int(Vellum.GLHost.framebuffer_size(window)[1]),Int(Vellum.GLHost.framebuffer_size(window)[2]))
            for _ in 1:3
                present(VellumUI.native_presentation(desktop,Vellum.snapshot(desktop),target))
            end
            input_t,present_t,render_t,swap_t = Float64[],Float64[],Float64[],Float64[]
            prev = nothing
            moves = 0
            x,y = 620.0,192.0
            VellumUI.pointer!(desktop,:down,x,y)
            for i in 1:steps
                push!(input_t,@elapsed VellumUI.pointer!(desktop,:move,x-3i,y))
                frame = Vellum.snapshot(desktop)
                pres = VellumUI.native_presentation(desktop,frame,target)
                if target === :cpu && !isnothing(prev)
                    isnothing(VellumUI.opaque_window_move(prev,pres,extent)) || (moves += 1)
                end
                started = time_ns()
                boundary = Ref(started)
                finished = @elapsed present(pres;before_swap=_ -> (boundary[] = time_ns()))
                push!(present_t,finished)
                if target === :cpu
                    push!(render_t,(boundary[]-started)/1e9)
                    push!(swap_t,finished-(boundary[]-started)/1e9)
                end
                prev = pres
            end
            VellumUI.pointer!(desktop,:up,x-3steps,y)
            summarize("pointer! (input + lowering)",input_t)
            summarize("present (full path)",present_t)
            if target === :cpu
                summarize("  render+upload+blit",render_t)
                summarize("  swap",swap_t)
            end
            println("opaque-move applied: $moves/$(steps-1) frames")

            # Direct CPU surface work with the drag still captured: the
            # VellumUI update_surface! method computes the move itself and
            # returns the damage region it resolved.
            if target === :cpu
                VellumUI.pointer!(desktop,:down,x-3steps,y)
                renderer = Vellum.CPUBackend.Renderer()
                surface = Vellum.make_surface(renderer,extent)
                upd_t,read_t = Float64[],Float64[]
                last = nothing
                for i in 1:12
                    VellumUI.pointer!(desktop,:move,x-3steps-3i,y)
                    pres = VellumUI.native_presentation(desktop,Vellum.snapshot(desktop),:cpu)
                    started = time_ns()
                    region = Vellum.CPUBackend.update_surface!(renderer,surface,pres,last)
                    push!(upd_t,(time_ns()-started)/1e9)
                    push!(regions_summary,string(region))
                    started = time_ns()
                    Vellum.readback(surface)
                    push!(read_t,(time_ns()-started)/1e9)
                    last = pres
                end
                VellumUI.pointer!(desktop,:up,x-3steps-36,y)
                summarize("update_surface! (direct)",upd_t)
                summarize("readback (direct)",read_t)
                println("damage regions: ",join(regions_summary[1:min(4,end)],", "))
                close(surface)
                close(renderer)
            end
        end
    finally
        close(desktop)
        close(studio)
        close(code_panel)
    end
end

platform = Symbol(get(ENV,"PLATFORM","x11"))
target = Symbol(get(ENV,"TARGET","cpu"))
phase_bench(platform,target;steps=parse(Int,get(ENV,"STEPS","40")))