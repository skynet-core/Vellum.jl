using Statistics, Vellum, VellumUI
using VellumUI: Page, TextField, Slider, Label, Choice, CheckBox, ColorPicker, Button, mount

# Measure the CPU presentation cost the native ui_demo desktop pays per input
# event at 900x640. Mirrors tutorials/ui_demo.jl with_studio_windows. Set
# VELLUM_TUTORIAL_HOST=native is NOT required; this only times rasterization.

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

code_panel = mount(TextField(:name;text="Mira"),Slider(:age,0:120;value=42),
    Label(:greeting,(:name,:age),(name,age)->"Hello, $name. Age $age."))
studio = mount(editor_page("Mira"),gallery,colors;title="Component studio",size=(486,392))

windows = (
    VellumUI.floating_window(:code_example,"Code Example",(112,108,338,208);body=code_panel),
    VellumUI.floating_window(:studio_gallery,"Widget Gallery",(380,178,486,420);body=studio),
)
desktop = VellumUI.mount_desktop(windows...;size=(900,640))

# Time full snapshot+rasterize of the 900x640 desktop, the unit a drag pays.
VellumUI.pointer!(desktop,:down,100,100)
snap_samples, rast_samples = Float64[], Float64[]
frames = Vector{Vellum.Frame}(undef,10)
for i in 1:10
    t = @elapsed frames[i] = Vellum.snapshot(desktop)
    push!(snap_samples,t)
end
for i in 1:10
    push!(rast_samples,@elapsed rasterize(frames[i]))
end
sort!(snap_samples); sort!(rast_samples)
println("snapshot(desktop): median=$(round(median(snap_samples)*1e3,digits=2))ms max=$(round(snap_samples[end]*1e3,digits=2))ms")
println("rasterize 900x640 desktop: median=$(round(median(rast_samples)*1e3,digits=2))ms max=$(round(rast_samples[end]*1e3,digits=2))ms")

close(desktop)
close(studio)
close(code_panel)