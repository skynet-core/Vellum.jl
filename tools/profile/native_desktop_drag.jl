using Statistics, Vellum, VellumUI
using VellumUI: Page, TextField, Slider, Label, Choice, CheckBox, ColorPicker, Button, mount

# Measure the per-frame cost a Widget Gallery title-bar drag pays when the
# tutorials/ui_demo.jl native desktop presents through a real GLFW window.
# Mirrors native_drag_cost.jl's desktop; times snapshot + native_presentation
# + present per move, the unit run_window's event loop pays each poll.
#
# Usage: julia --project=@vellum-examples tools/profile/native_desktop_drag.jl [platforms] [targets]
# Platforms default to x11 wayland; targets default to cpu opengl vulkan_queue.

percentile(values,p) = sort(values)[cld(length(values)*p,100)]

function editor_page(name)
    Page(:editor,"Text editor",
        TextField(:name;text=name),
        Slider(:level,0:100;value=100),
        Label(:summary,(:name,:level),(name,level)->"$name at $level%");
        description="Edit the name used in the widget gallery.",
        captions=(name="Display name",level="Level (%)"))
end
gallery = Page(:gallery,"Widget gallery",
    Choice(:shape,("Round","Bevel","Square")),
    Slider(:weight,1:12;value=4),
    Label(:style,(:name,:shape,:weight),(name,shape,weight)->"$name · $shape · $weight px"),
    CheckBox(:snap,"Snap to grid";checked=true),
    ColorPicker(:ink;value=(32,128,160,192),alpha=:blend),
    Button(:apply,"Apply style"),
    Label(:history,(:apply,:shape,:weight,:snap),
        (count,shape,weight,snap)->"$count · $shape · $weight px · Snap $snap";on=:apply);
    description="Choose a style, set its weight and apply it.",
    captions=(weight="Stroke weight",style="Live style",ink="Ink color",history="Last applied"))
colors = Page(:colors,"Color mixer",
    VellumUI.RGBPicker(:color;value=(32,128,160));
    description="Mix the RGB channels or open the swatch picker.")

function drag_bench(platform,target;steps=30)
    code_panel = mount(TextField(:name;text="Mira"),Slider(:age,0:120;value=42),
        Label(:greeting,(:name,:age),(name,age)->"Hello, $name. Age $age."))
    studio = mount(editor_page("Mira"),gallery,colors;title="Component studio",size=(486,392))
    windows = (
        VellumUI.floating_window(:code_example,"Code Example",(112,108,338,208);body=code_panel),
        VellumUI.floating_window(:studio_gallery,"Widget Gallery",(380,178,486,420);body=studio),
    )
    desktop = VellumUI.mount_desktop(windows...;size=(900,640))
    times = Float64[]
    try
        Vellum.GLHost.with_frame_window(nothing,900,640,"Vellum drag $platform $target";platform,target) do window,present
            # Warm-up: first frame builds atlases, plans and Vulkan pipelines.
            present(VellumUI.native_presentation(desktop,Vellum.snapshot(desktop),target))
            # Widget Gallery spans (380,178)-(866,598); grab its title bar and
            # drag left 3 px per step, whole pixels like a real pointer track.
            x,y = 620.0,192.0
            VellumUI.pointer!(desktop,:down,x,y)
            for i in 1:steps
                VellumUI.pointer!(desktop,:move,x-3i,y)
                push!(times,@elapsed present(VellumUI.native_presentation(desktop,Vellum.snapshot(desktop),target)))
            end
            VellumUI.pointer!(desktop,:up,x-3steps,y)
        end
    finally
        close(desktop)
        close(studio)
        close(code_panel)
    end
    sort!(times)
    println(rpad("$platform/$target",26),
        " median=$(round(median(times)*1e3,digits=2))ms",
        " p95=$(round(percentile(times,95)*1e3,digits=2))ms",
        " max=$(round(times[end]*1e3,digits=2))ms",
        " ≈$(round(1/median(times),digits=1))fps (n=$(length(times)))")
end

if abspath(PROGRAM_FILE) == @__FILE__
    known_platforms = ("x11","wayland")
    known_targets = ("cpu","opengl","vulkan_queue")
    args = isempty(ARGS) ? collect(known_platforms) : ARGS
    platforms = Symbol.(filter(a -> a in known_platforms,args))
    targets = Symbol.(filter(a -> a in known_targets,ARGS))
    targets = isempty(targets) ? Symbol.(known_targets) : targets
    for platform in platforms, target in targets
        try
            drag_bench(platform,target)
        catch e
            println(rpad("$platform/$target",26)," SKIPPED ($(typeof(e)): $(sprint(showerror,e)))")
        end
    end
end