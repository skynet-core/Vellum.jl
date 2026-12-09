using VellumUI

include(joinpath(@__DIR__,"..","packages","VellumUI","examples","label_profiles.jl"))
include(joinpath(@__DIR__,"..","packages","VellumUI","examples","modal_demo.jl"))

length(ARGS) == 2 || error("usage: ui_window.jl wayland|x11 cpu|opengl|vulkan_queue")
platform, target = Symbol.(ARGS)
platform in (:wayland,:x11) || error("expected wayland or x11")
target in (:cpu,:opengl,:vulkan_queue) || error("expected cpu, opengl or vulkan_queue")
panel = label_profiles(extra_pages=(modal_demo_page(),))
try
    run_gtk_window(panel;title="Vellum UI — Label profiles",platform,target)
catch err
    if platform === :wayland && occursin("GTK initialization failed",sprint(showerror,err))
        option = target === :vulkan_queue ? "--vulkan" : "--window"
        println(stderr,"Wayland initialization failed. In an X11 session, try: julia --project=. tools/ci.jl --ui $option --x11")
    end
    rethrow()
finally
    close(panel)
end
