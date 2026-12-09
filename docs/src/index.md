# Vellum.jl

Vellum draws paths, text and images into an immutable frame. Start with the
[route tutorial](route.md) to produce a headless CPU image, walk through
[Vellum Foundations](vellum_foundations.md) to go from pixels to PNG/SVG/PDF/Wasm,
or follow the [Complete Vellum.jl Curriculum](guide_00_start_here.md) covering all
immediate, retained, typography, storage, UI, 3D, mesh, and sync features.

## Draw a shape and keep its ID

Use a `Canvas` when you want to edit the result later. Coordinates start at the top left. This blue rectangle occupies 36 × 24 logical units. The transaction returns its node ID. [Canvas and transaction!](reference/portable_model/authoring.md) · [rectangle!](reference/drawing.md)

```@example first_app
using Vellum
canvas = Canvas(size=(160, 64))
tile = transaction!(canvas) do edit
    rectangle!(edit, 8, 8, 36, 24; fill=Solid(0.2, 0.5, 0.8))
end
original = snapshot(canvas)
nothing # hide
```

Try replacing the rectangle call with `circle!(edit, 26, 20, 12; fill=Solid(0.2, 0.5, 0.8))`. Run the rest of the recipe again to recolor the circle by its ID. For a rounded tile use `rounded_rect!(edit, 8, 8, 36, 24, 6; fill=Solid(0.2, 0.5, 0.8))`. [Retained shape methods](reference/drawing.md)

## Add a caption

Add `HarfBuzz_jll` to your Julia project for text shaping. Register a TrueType font once on the canvas. This example uses the Liberation Sans font bundled with the checkout. Capturing the glyphs at the given baseline lets the browser replay the same letter shapes as the CPU. [FontData](reference/portable_model/descriptors.md) · [capture_text!](reference/text/capture.md)

```@example first_app
fontfile = joinpath(pkgdir(Vellum), "test", "fixtures", "LiberationSans-Regular.ttf")
transaction!(canvas) do edit
    font = resource!(edit, :font, FontData("Liberation Sans", read(fontfile)))
    with_state(edit; font, font_size=17, fill=Solid(0.1, 0.1, 0.1)) do text
        Vellum.capture_text!(text, "Boarding", (8, 54))
    end
end
nothing # hide
```

## Update the shape

Give the rectangle a green fill using the ID from the first transaction. The first snapshot still draws a blue rectangle. [update_node!](reference/retained/editing.md) · [snapshot](reference/portable_model/authoring.md)

```@example first_app
transaction!(canvas) do edit
    Vellum.update_node!(edit, tile; fill=Solid(0.2, 0.7, 0.3))
end
current = snapshot(canvas)
@assert rasterize(original)[16, 16] != rasterize(current)[16, 16]
nothing # hide
```

## Save a PNG and open the same frame in a browser

```@example first_app
savepng("boarding.png", current)
savehtml("boarding.html", current; target=:webgl2)
nothing # hide
```

Open the [PNG](boarding.png) or the [standalone WebGL2 drawing](boarding.html). To replay on WebGPU, change the target to `:webgpu`. [savepng and rasterize](reference/drawing.md) · [savehtml](reference/wasm_pack.md)

## Open an editable panel

Install the local UI package as described at the start of the [component studio](ui_demo.md). For a native window, also add `GLFW_jll` to that Julia project. The slider and label share one value. Dragging the slider updates the label, and a settled X11 or Wayland window waits for input.

```julia
import Vellum
using VellumUI
panel = mount(Slider(:level, 0:100; value=40),
              Label(:reading, (:level,), level -> "Brightness $level%"))
try
    run_window(panel; target=:cpu)
finally
    close(panel)
end
```

For an offline browser app, use `Vellum.savehtml("brightness.html", panel; target=:webgpu)` inside the same `try` block in place of `run_window`. The studio also mounts two panels as independently movable windows. [mount and Label](reference/packages/VellumUI/src/VellumUI.md) · [run_window](reference/packages/VellumUI/src/window.md) · [Floating windows tutorial](ui_demo.md#Give-each-window-its-own-controls)

## Interactive workshops

- [Hover live Binance candlesticks](candlesticks.md) and change the host between the browser, Wayland and X11.
- [Orbit a labeled 3D surface](surface_plot.md) built from a depth-tested triangle mesh.
- [Build a reading-light interface](touch_controls.md) with a switch, brightness slider and color selector.
- [Build a retained component studio](ui_demo.md). Share input between pages, capture settings with a button and mix a color on the CPU or in the browser.

The API reference in the sidebar groups public and private definitions by
Julia source file. Use search to find a function, type or constant by name.

[Build a retained signal dashboard](signal_desk.md) to connect gradient meters and trends to one selection.
[Animate a translucent market panel](glass_market.md) to add playback and scrubbing to the same components.
[Build an animated glass toolbar](glass_controls.md) to give reusable map switches pointer, touch and keyboard feedback.

[Build a Liquid Glass UI framework](liquid_glass.md) to implement a sound panel with reusable controls, input feedback, refracted wallpaper and a cast shadow.

## Working with mesh files

- [Model a phone stand from a side profile](mesh_print.md). Change its width, export editable OBJ and binary STL files, and check that the reopened solid is closed.
- [Repaint a faceted crystal](mesh_paint.md). Follow material names from an OBJ and its companion MTL through to the colored facets of a saved GLB.
- [Import, instance and pick a 3D mesh](mesh_interchange.md). Place two navigation markers that share one mesh, then compare the exported glTF and GLB scenes.
