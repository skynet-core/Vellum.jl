# Running the Vellum packages

Use Julia 1.10 or later and run the commands below from the **repository root** (the directory containing `tools/` and `packages/`). If your shell is already in `packages/`, run `cd ..` first. These packages are Julia libraries. You can try each one through its headless test or load it into your own Julia project.

## Run one package

Run any command below to test one package in a temporary Julia project. The runner uses the packages from this checkout. The first run may download dependencies. All commands in the table run without a display or GPU.

| Package | What you’ll exercise | Run from the repository root |
| --- | --- | --- |
| VellumAssetSync | Transfer a raster revision between a client and a service over in-memory streams, then replay the updated scene. | `julia --project=. tools/ci.jl --asset-sync` |
| VellumBrushes | Paint a pressure-sensitive stroke, undo and redo it, and compare the rendered PNG. | `julia --project=. tools/ci.jl --brushes` |
| VellumCanvasViews | Select and recolor a shape, then render the frame through the view scheduler. | `julia --project=. tools/ci.jl --canvas-views` |
| VellumGallery | Export named scenes and an interactive drawing to HTML and WebAssembly. | `julia --project=. tools/ci.jl --gallery` |
| VellumImagePreviews | Read a cached tile and render a zoomed viewport from an image pyramid. | `julia --project=. tools/ci.jl --image-previews` |
| VellumMeshIO | Read and write glTF, GLB, OBJ/MTL, STL and PLY headlessly. Load the optional 3MF provider for unit-aware print files. Preview and pick polygon meshes with a 3D renderer. | `julia --project=. tools/ci.jl --mesh-io` |
| VellumParagraphs | Wrap and align mixed-direction text, draw an ellipsized caption, and check the rendered pixels. | `julia --project=. tools/ci.jl --paragraphs` |
| VellumScene3D | Render the orbiting surface on the CPU and compare its PNG, HTML, and Wasm exports. | `julia --project=. tools/ci.jl --scene3d` |
| [VellumUI](VellumUI/README.md) | Build an app with reusable views, forms, color pickers, tables, pages and floating windows. Check focus, bindings and idle rendering. | `julia --project=. tools/ci.jl --ui` |

To exercise AssetSync over a real TCP connection on localhost, run `julia --project=. tools/ci.jl --asset-sync --loopback`. To compare Scene3D’s Vulkan color, depth, and picking results with the CPU renderer, run `julia --project=. tools/ci.jl --scene3d-vulkan` on a machine with a Vulkan driver that supports `shaderFloat64`.

## Run examples and keep the output

The tests use temporary output directories. To keep an image or open a workshop, set up the named environment once from the repository root. It points to the packages in this checkout; source edits are picked up the next time Julia starts. The setup also installs JSON for the candlestick lesson and HarfBuzz for text shaping.

```sh
julia --project=@vellum-examples -e 'using Pkg; Pkg.develop(path=pwd()); local_packages = [Pkg.PackageSpec(path=dir) for dir in readdir("packages"; join=true) if isfile(joinpath(dir, "Project.toml"))]; Pkg.develop(local_packages); Pkg.add(["HarfBuzz_jll", "JSON"])'
```

See the [workshop command table](../README.md#interactive-workshops) for every lesson, its script and notebook, and the files it writes. Those commands use this same environment.

To run a notebook, install IJulia in the same environment and register its kernel, then select the **Vellum examples** kernel (with its Julia version) in Jupyter:

```sh
julia --project=@vellum-examples -e 'using Pkg; Pkg.add("IJulia"); using IJulia; IJulia.installkernel("Vellum examples", "--project=@vellum-examples")'
```

Run any of these from the same directory in your shell.

```sh
julia --project=@vellum-examples packages/VellumBrushes/examples/paint_layer.jl paint.png
julia --project=@vellum-examples packages/VellumCanvasViews/examples/selection.jl selected.png
julia --project=@vellum-examples tutorials/surface_plot.jl
julia --project=@vellum-examples tutorials/ui_demo.jl
```

Open `paint.png` to see the brush stroke or `selected.png` to see the recolored shape. The surface workshop writes `tutorials/output/surface-plot.html` and `tutorials/output/surface-plot.wasm` by default. Open the HTML in a WebGL2-capable browser and drag the orbit slider.

The component studio saves `panel.png`, `ui-demo.html` and `ui-demo.wasm` under `tutorials/output/`.
Open the HTML offline. Choose a shape and weight in **Widget gallery** and
press **Apply style** to capture those settings. Edit the name in **Text editor**
and return to see it in the gallery. In **Color mixer**, drag the RGB channels
to change the swatch and its hex value. Set `VELLUM_TUTORIAL_RENDERER` to `canvas`, `webgl2` or `webgpu` before
running the lesson to select a browser renderer. On Linux, run `julia --project=. tools/ci.jl --ui --window` for the CPU-rendered native label editor or `julia --project=. tools/ci.jl --ui --vulkan` for Vulkan. Both commands open on Wayland by default. Append `--x11` to use X11.
For automated desktop checks, use `julia --project=. tools/ci.jl --ui --vulkan --test` on a Vulkan host, or
`julia --project=. tools/ci.jl --ui --window --smoke` on Linux with Xvfb, Weston and libXtst. [Julia lesson](../tutorials/ui_demo.jl) · [Editable notebook](../tutorials/ui_demo.ipynb)

To serve the floating desktop from the checkout root, run the following command and open the localhost URL it prints.

```sh
julia tools/cli.jl serve ui
```

The default is WebGL2 on port 8000. Use `--renderer canvas` or `--renderer webgpu` to select the starting renderer. Use `--port 0` to pick a free port, or pass a port number of your choice. Ctrl-C stops the server. The bundled HTML and Julia’s standard library are sufficient to serve the demo. [WebGL2 file](../public/playground/previews/ui_demo-webgl2.html) · [WebGPU file](../public/playground/previews/ui_demo-webgpu.html)

For live development, prepare the playground environment and install Revise once. Run these commands from the checkout root.

```sh
julia --project=public/playground -e 'using Pkg; Pkg.instantiate()'
julia --project=@vellum-watch -e 'using Pkg; Pkg.add("Revise")'
julia tools/cli.jl serve ui --watch
```

Open the printed address and save an edit to `tutorials/ui_demo.jl` or the VellumUI sources. Each successful export reloads connected tabs with the new initial state. The server keeps the last working page if a save introduces an error. Lesson edits and revisable methods reuse a warm Julia worker. Changes to generated browser code and type definitions start a fresh worker. [Watch implementation](../tools/ui_watch.jl)

To rebuild the desktop from Julia in the example environment, run the lesson with the desktop presentation selected.

```sh
VELLUM_TUTORIAL_PRESENTATION=desktop VELLUM_TUTORIAL_RENDERER=webgpu julia --project=@vellum-examples tutorials/ui_demo.jl
```

The same lesson exports a consumer application to `floating-windows/desktop.html`. It mounts **Code Example** and **Widget Gallery** together. Change the name in each window, drag one over the other, then close and reopen it from the picker. Each window owns its controls and remembers its edits. In Julia, pass the mounted panels to `floating_window(...; body=panel)`, combine the windows with `mount_desktop`, then call `Vellum.savehtml(path, desktop; target=:webgpu)`.

Open `table/stations.html` to scroll a 10,000-row station list. Station 3 starts selected near the end of the reversed list. Resize a column or change the row count to 100,000 and inspect the selection. The public `Table` generates the visible rows as you scroll. [Editable station table](../tutorials/ui_demo.ipynb)

In the offline demo, open **Code Example** from the picker. Edit Arthur’s name, type or drag the age and press **Increment**. The live sentence follows both edits. The runnable Julia sample stays visible. Expand **Theme** to edit the six syntax colors for either palette. Reset restores the palette you are editing. The notebook also exports a leap-day appointment form with a retained date picker. The studio notebook’s birthday card demonstrates `NumberField`, `Increment` and a bound label. Set `starting_age = 119` and rerun the cell to exercise the upper limit. [Studio source](../tutorials/ui_demo.jl) · [Studio notebook](../tutorials/ui_demo.ipynb)

To open those same two windows on your desktop, add the GLFW host once and run the lesson with native presentation enabled.

```sh
julia --project=@vellum-examples -e 'using Pkg; Pkg.add("GLFW_jll")'
VELLUM_TUTORIAL_HOST=native julia --project=@vellum-examples tutorials/ui_demo.jl
```

For these examples, start `julia --project=@vellum-examples` again and paste in the linked Julia snippets.

- **VellumGallery** — Export two named drawings to `gallery.html`, then open the file and switch scenes. [Gallery example](../docs/wiki/Library-usage.md#export-a-browser-gallery)
- **VellumImagePreviews** — Supply a `source.png` or change the input path to the `paint.png` created above. The example writes the zoomed viewport to `preview.png`. [Image preview example](../docs/wiki/Library-usage.md#prepare-a-zoomed-image-viewport)
- **VellumParagraphs** — Use the bundled font to draw a wrapped paragraph to `paragraph.png`. [Paragraph example](../docs/wiki/Library-usage.md#lay-out-styled-paragraphs)

The AssetSync command in the table runs both ends of the connection. Its test shows how to connect the streams, publish a revision, and read it on the receiving end. [Runnable client and service](VellumAssetSync/test/runtests.jl)

## Run a Julia-authored scene effect

The example brightens one color channel on a triangle and prints the warmed submission and completion time. Run it on CPU in the `@vellum-examples` environment set up above. On a machine with a supported Vulkan driver, add the provider packages once and change the final argument to `vulkan`. [Example source](VellumScene3D/examples/scene_effect.jl)

```sh
julia --project=@vellum-examples packages/VellumScene3D/examples/scene_effect.jl cpu
julia --project=@vellum-examples -e 'using Pkg; Pkg.add(["VulkanCore", "Shaderc_jll"])'
julia --project=@vellum-examples packages/VellumScene3D/examples/scene_effect.jl vulkan
```

To see a parameter change on an imported model, open the crystal notebook and set `preview_effect = true` in its last section. It displays the highlighted crystal and saves `crystal-effect.png`. The material colors in the exported GLB come from the earlier palette edit. The guide also shows how to supply a native Vulkan shader with a Julia implementation for CPU consumers. [Crystal notebook](../tutorials/mesh_paint.ipynb) · [Scene effects guide](../docs/wiki/Scene-effects.md)

## Convert a mesh or add it to a 3D scene

For a headless converter, start `julia --project=packages/VellumMeshIO` from the checkout root and run `using Pkg; Pkg.instantiate()` once. This example loads an OBJ triangle from memory, interprets its coordinates as millimetres and writes a binary STL in the same units. Supply the units to the application that opens the STL. Both formats store coordinates without a physical unit.

```julia
using VellumMeshIO

asset = readmesh(IOBuffer("v -1 -1 2\nv 1 -1 2\nv 0 1 2\nf 1 2 3\n"); format=:obj)
writemesh("triangle.stl", asset)
restored = readmesh("triangle.stl")
@assert restored.positions == asset.positions
```

Use `meshformats()` to inspect the installed read/write profiles. OBJ preserves polygon corners, independent UV and normal indices, object and group names, smoothing and named diffuse RGB materials. Reading a richer MTL returns a diagnostic. Material-bearing OBJ exports publish a companion MTL alongside the OBJ. STL stores triangles and facet normals, and ASCII STL also supports solid names. For a colored OBJ, `writemesh("geometry.stl", asset; allow_loss=true)` explicitly allows dropping the material. The same option permits triangulation and binary32 rounding where needed. Use `format=:stl_ascii` for text output. [OBJ checks](VellumMeshIO/test/obj.jl) · [STL checks](VellumMeshIO/test/stl.jl)

To preview the same triangle, use the `@vellum-examples` environment above. Re-run the snippet that defines `asset`, then paste the following.

```julia
import Vellum, VellumScene3D
renderer = VellumScene3D.SceneCPU()
canvas = Vellum.Canvas(size=(32, 32))
camera = VellumScene3D.Camera((0, 0, 0), (0, 0, 2), (0, 1, 0))
scene = addmesh!(canvas, renderer, asset, camera)
surface = Vellum.make_surface(renderer, (32, 32))
try
    frame = wait(Vellum.submit!(renderer, surface, scene))
    @assert VellumScene3D.pick(frame, 16, 16).id == 1
finally
    close(surface)
end
```

Pass the current `scene` in place of `camera` to append another mesh. The scene profile checks the triangle and resource budgets before publishing the edit. On a configured Vulkan host, run `VELLUM_TEST_VULKAN=required julia --project=. tools/ci.jl --mesh-io` to check the same imported geometry, colors and picking on both backends. [Scene tests](VellumMeshIO/test/scene.jl)

Both scene backends default to 256 triangles. For a larger preview, choose `VellumScene3D.SceneCPU(faces=16_384)` or `VellumScene3D.SceneVulkan(faces=16_384)`. A budget above 512 triangles admits up to 128 indexed mesh parts. The 3D tool checks available space before adding to a scene. The original mesh stays available for conversion at its full resolution. [Measured large-mesh example](../docs/wiki/Profiling.md#measure-a-mesh-to-its-first-visible-frame)

To edit assets interactively, open the retained mesh editor. Its file path field and command buttons support import, export, preview and picking on the selected scene backend. [Run the desktop mesh editor](../docs/wiki/Mesh-providers.md#use-the-retained-mesh-editor)

### Edit and export a glTF scene

Use `readmesh("model.gltf")` or `readmesh("model.glb")` to get a `GLTFAsset`. Its document preserves named nodes, transforms, shared meshes, materials, texture bindings and encoded PNG/JPEG images. Inputs can use relative sidecars or embedded data. For streams, supply `resolver=name -> bytes_or_io` when the document references files. Both output formats embed their core buffers and images. Custom files referenced only by vendor extension metadata require separate handling.

This example starts with the `asset` triangle above. It converts millimetres to glTF metres, then adds a translated node that shares the first node's mesh. glTF references stored in `document` use zero-based indices.

```julia
metres = MeshAsset([map(x -> x / 1000, p) for p in asset.positions], asset.faces)
writemesh("triangle.glb", metres; allow_loss=true)  # Round metre coordinates to Float32.
model = readmesh("triangle.glb")
push!(model.document["nodes"], Dict("mesh"=>0, "translation"=>[0.003, 0, 0]))
push!(model.document["scenes"][1]["nodes"], 1)
writemesh("pair.gltf", model)
@assert length(readmesh("pair.gltf").document["meshes"]) == 1
```

`meshgeometry(model; scene=1, allow_loss=true)` bakes a selected scene into metre coordinates. The Julia keyword `scene` is one-based. For OBJ or STL, `writemesh("pair.stl", model; scene=1, allow_loss=true)` explicitly allows flattening the hierarchy and discarding material properties. To preview the original, pass `model` directly to `addmesh!`. Both Vellum scene renderers currently draw opaque triangles with flat colors. Texture sampling, lighting effects, transparency and face culling can change appearance and need an explicit loss choice.

The interchange profile handles indexed and unindexed triangles, node matrices and TRS, normals, UVs and core metallic-roughness material data. It rejects animations, skins, morph targets, other primitive modes and unknown required extensions. The supported required extension is `KHR_materials_unlit`. [Independent viewer and validator checks](../docs/wiki/Testing.md#qualify-gltf-interchange)

### Work with model files

For a unit-aware print file, install the two optional packages in the workshop environment.

```sh
julia --project=@vellum-examples -e 'using Pkg; Pkg.add(["EzXML", "ZipArchives"])'
```

In the phone-stand lesson set `save_print_project = true`. The new cell saves `phone-stand.3mf`, reopens it, and checks its triangles and dimensions in millimetres. The default width is 64 mm. Try 42 mm and compare the files in a slicer. [Phone stand script](../tutorials/mesh_print.jl) · [Jupyter notebook](../tutorials/mesh_print.ipynb)

Run the [mesh workshops in the shared command table](../README.md#interactive-workshops) to export a phone stand, a recolored crystal, or instanced navigation markers. Each command uses the `@vellum-examples` environment above and writes a PNG preview alongside the model files.
