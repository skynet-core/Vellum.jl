# VellumUI

Build retained Julia applications from widgets, reusable views, pages and floating windows. A widget describes its initial state. A mounted panel owns the current values, keyboard focus and bindings.

## Run an app

From the checkout root on Linux or FreeBSD with GTK 4 installed, open the label editor on your Wayland desktop with either renderer. Close the window to return to the terminal.

```sh
julia --project=. tools/ci.jl --ui --window   # CPU
julia --project=. tools/ci.jl --ui --vulkan   # Vulkan
```

Append `--x11` to either command to use X11. To run the automated UI and Vulkan checks, use `julia --project=. tools/ci.jl --ui --vulkan --test`.

Both renderers discover the desktop’s X11 Compose data for dead keys and accented characters. If you see `XKB-679`, check that your X11 locale data is installed. For a nonstandard location, set `XLOCALEDIR` to the directory containing `compose.dir` and `en_US.UTF-8/Compose`. The same setting applies on Wayland. [libxkbcommon Compose lookup](https://xkbcommon.org/doc/current/group__compose.html)

From the Vellum.jl checkout, install the local packages into a Julia environment and export the label editor.

```sh
julia --project=@vellum-ui -e 'using Pkg; Pkg.develop([Pkg.PackageSpec(path=p) for p in (".", "packages/VellumCanvasViews", "packages/VellumUI")])'
julia --project=@vellum-ui packages/VellumUI/examples/label_profiles.jl label-profiles.html webgl2
```

Open `label-profiles.html`. Change the text, copies and ink on one profile, switch to the other, then open the summary. Both profiles use the same view definition. The summary reads their individual values by key. The last command also accepts `canvas` or `webgpu`. [Label editor source](examples/label_profiles.jl)

To open the same app in a native window, install the GLFW provider once and run the example without an output path.

```sh
julia --project=@vellum-ui -e 'using Pkg; Pkg.add("GLFW_jll")'
julia --project=@vellum-ui packages/VellumUI/examples/label_profiles.jl
```

## Native GTK dialogs

On Linux or FreeBSD, a panel displayed with `run_gtk_window` can open a modal from a
button command. The builder returns a GTK widget, and its actions finish the
dialog with a result:

```julia
using VellumUI

function ask_user()
    gtk_modal_dialog(; title="Continue?") do dialog
        button = ccall((:gtk_button_new_with_label, "libgtk-4.so.1"),
                       Ptr{Cvoid}, (Cstring,), "Continue")
        gtk_modal_on_click!(dialog, button, d -> gtk_modal_finish!(d, :continue))
        button
    end
end
panel = mount(Button(:ask, "Ask"; command=_ -> ask_user()))
try
    run_gtk_window(panel)
finally
    close(panel)
end
```

The dialog is transient for the panel's window and restores focus to the
launching control after it closes. Pass `dismissible=false` for an operation
that should finish only when its work completes. To open a nested dialog from
an existing `GtkModal`, pass `dialog.window` as the parent. GTK controls and
dialog calls must remain on the GTK owner thread. The complete nested example
is in [modal_demo.jl](examples/modal_demo.jl).

## Choose components

| What your app needs | Public API |
| --- | --- |
| Text, integers, dates and range input | `TextField`, `NumberField`, `DateField`, `Slider` |
| Actions and choices | `Button`, `Increment`, `CheckBox`, `Choice`, `Link` |
| Numeric field with an increment button | `NumberStepper` |
| Color selection | `ColorPicker` for a popup, `RGBPicker` for three sliders and a clickable swatch, or `ColorSwatch` for a read-only preview |
| Text that follows inputs or updates on a button press | `Label`, `Reveal` |
| Syntax-colored Julia snippets | `CodeLine`, `CodeTheme` |
| Scrollable tabular data and row selection | `Table`, `IndexedRows`, `TableSource` |
| Repeated forms, navigation and window layout | `View`, `viewkey`, `Page`, `BoxLayout`, `floating_window`, `mount_desktop` |

## Choose a widget design

Pass a design when you mount the app, or call `design!` on a running panel. The same button keeps its value and action when you change its appearance. Classic is the default. Liquid Glass combines translucent surfaces, rounded corners and a gradient highlight. Live backdrop blur and refraction remain open work.

```julia
using VellumUI

panel = mount(Button(:apply, "Apply"); design=LiquidGlassDesign())
try
    activate!(panel, :apply)
    design!(panel, ClassicDesign())
    @assert value(panel, :apply) == 1
finally
    close(panel)
end
```

To make an application-specific design, implement `surface_recipe` for your own type. This example gives controls square, inset faces and keeps the classic defaults for other surfaces.

```julia
struct InsetDesign <: AbstractDesign end

function VellumUI.surface_recipe(::InsetDesign, role::Symbol)
    base = surface_recipe(ClassicDesign(), role)
    return role === :control ? merge(base, (radius=0.0, inset=3.0)) : base
end
```

Use `design=InsetDesign()` when mounting a panel or desktop. VellumUI asks for a recipe for each of `:window`, `:panel`, and `:control`. Radius and inset are measured in logical pixels. Highlight strength and fill opacity run from zero to one. The colored surfaces remain independent of the selected light or dark palette.

Run `julia tools/cli.jl serve ui` from the checkout root and open the printed address. In **Settings → Style → Design**, click **Classic** to switch to **Liquid Glass**. Drag the Gallery over the About window to see how the surfaces composite. To export the demo with Glass already selected, use `save_desktop("demo.html"; design=LiquidGlassDesign())`. To style a floating desktop in your own app, pass the design to `mount_desktop`. [Compare the two designs](assets/widget-design-comparison.png)

For a standalone checkbox panel with a custom design, export with the default `semantics=:auto`. The explicit checkbox-only `:canvas` and `:dom` hosts use Classic surfaces.

To compare rendering costs on your own machine, run the retained-panel benchmark twice, adding `--glass` on the second run.

```sh
julia --threads=1 --project=@vellum-ui packages/VellumUI/benchmark/panel.jl --incremental
julia --threads=1 --project=@vellum-ui packages/VellumUI/benchmark/panel.jl --incremental --glass
```

## Pick a color

Click the swatch to open the editor. Drag in the square to change saturation and brightness, or along the rainbow strip to change hue. Click **U8** to switch from sRGB bytes (0–255) to linear channel values (0–1). Drag a channel label or click it to type a value. The clipboard button copies the displayed channels. Drag the bottom strip to change opacity and compare the checkerboard preview with the opaque color beside it.

```julia
using VellumUI

panel = mount(ColorPicker(:ink; value=(255, 100, 0, 255), alpha=:additive))
try
    run_window(panel; target=:cpu)
    color = value(panel, :ink)
    @show picker_to_srgba(color)
finally
    close(panel)
end
```

Use `alpha=:opaque` for RGB, `:blend` for adjustable opacity, and `:additive` to let the user choose Normal or Additive. `picker_to_srgba` returns unmultiplied RGB bytes and the opacity magnitude. `picker_to_linear` returns linear channels with signed alpha, so an application can distinguish additive blending. An existing `RGBPicker` still exposes its `:red`, `:green`, `:blue`, and `:swatch` keys.

## Define a reusable view

A view is a Julia function's result. Give each instance a name and use the supplied `key` function for both child widgets and their dependencies. The following app mounts the same form twice and reads a nested control through the public API.

```julia
using Vellum, VellumUI

function order_line(name, copies)
    View(name) do key
        (TextField(key(:product); text="Postcard"),
         NumberStepper(key, :copies, 1:100; value=copies, caption="Add one"))
    end
end

proof = order_line(:proof, 1)
batch = order_line(:batch, 25)
panel = mount(Page(:draft, "Proof", proof), Page(:print, "Print run", batch))
try
    activate!(panel, viewkey(proof, :copies, :increment))
    @assert value(panel, viewkey(proof, :copies, :field)) == 2
    @assert value(panel, viewkey(batch, :copies, :field)) == 25
    Vellum.savehtml("orders.html", panel; target=:webgl2)
finally
    close(panel)
end
```

Use `viewkey` anywhere a widget key is accepted, including `Label` dependencies, `focus!`, `bounds` and `BoxLayout` entries. A view's children take ordinary layout slots in declaration order. Use a `Page` to give a group navigation and row captions, or pass a mounted panel as the `body` of a floating window.

To show your mounted panel in a native window, call `run_window(panel; target=:cpu)` before closing it. For browser exports, use literal text, interpolation or `string` over input values in bound labels, `Increment` for portable numeric commands, and `IndexedRows` for tables. Julia callbacks for opening files or supplying table rows run on a Julia host. [Component studio tutorial](../../tutorials/ui_demo.jl) · [Jupyter notebook](../../tutorials/ui_demo.ipynb)
