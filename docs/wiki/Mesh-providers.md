# Mesh interchange provider evaluation

Keep the bounded codecs in VellumMeshIO as the default for the asset tools. MeshIO.jl is a useful bridge for consumers that already work with GeometryBasics meshes. GLTF.jl is useful for editing typed glTF JSON. Neither candidate covered the four required interchange formats, preservation of metadata, and loading from a caller-owned stream with a sidecar resolver in this evaluation. Consumers can install either package independently. [VellumMeshIO usage](../../packages/README.md#convert-a-mesh-or-add-it-to-a-3d-scene)

## Round trips

These runs used Julia 1.13.4 on Linux x86_64 on 27 November 2026. FileIO 1.20.0 dispatched to MeshIO 0.5.5 with GeometryBasics 0.5.13. GLTF 0.4.1 ran in a separate Julia project with JSON 1.13.4. Resolving GLTF alongside VellumMeshIO's JSON 0.21.4 selected GLTF 0.4.0. Both versions ran the same glTF checks.

| Fixture | Observed result |
| --- | --- |
| OBJ with MTL, two triangles and a UV/normal seam | MeshIO read Vellum's export, including diffuse red, object, group and shading metadata. After MeshIO saved the mesh, Vellum recovered every ordered triangle position and per-corner UV and normal. The position and UV pools each grew from four to six. The material, object, groups and smoothing assignment were absent from the saved OBJ. |
| OBJ polygon, relative indices and smoothing groups | FileIO's default MeshIO importer split a quad into two triangles. In separate tests it rejected a valid negative position index and a smoothing group of 7. Vellum read each variant. An OBJ passed as a FileIO stream around an IOBuffer had no matching MeshIO loader in this stack. [MeshIO OBJ reader and writer](https://github.com/JuliaIO/MeshIO.jl/blob/v0.5.5/src/io/obj.jl) |
| ASCII and binary STL | The packages exchanged an oriented tetrahedron through files in both directions. The four triangles retained their positions and winding. Binary facet normals matched exactly. The ASCII writer printed the sloped normal's first component as 0.8571429 and emitted the solid name `vcg` for an originally unnamed solid. [MeshIO STL writer](https://github.com/JuliaIO/MeshIO.jl/blob/v0.5.5/src/io/stl.jl) |
| Textured glTF with shared geometry | Starting with Khronos BoxTextured, we added a second node referencing mesh 0, with translation (3, 4, 5) and scale (−1, 1, 1). Both GLTF versions loaded and saved the self-contained JSON. The parsed output matched the entire input document. Vellum reloaded the image and flattened both instances into 24 triangles. Khronos glTF Validator 2.0.0-dev.3.10 reported zero errors and zero warnings for each output. [Khronos BoxTextured](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/BoxTextured) · [Khronos validator](https://github.com/KhronosGroup/glTF-Validator) |
| External buffer and binary GLB | GLTF preserved the external `box.bin` URI when saving to a new directory. It left the binary in the original directory, and Vellum required the missing file to open the copy. Both GLTF versions rejected Khronos's GLB as invalid JSON. Saving to a `.glb` filename produced JSON bytes. FileIO reported an unknown format for both `.gltf` and `.glb` with the tested providers. [GLTF.jl](https://github.com/Gnimuc/GLTF.jl) |

MeshIO and GLTF.jl use the MIT license. MeshIO adds GeometryBasics, ColorTypes and FileIO, and GeometryBasics depends on EarCut_jll. GLTF 0.4.1 adds JSON 1, StructUtils and PrecompileTools. Its typed schema would still need a binary container reader, accessor checks, byte/count budgets and resource resolution to serve the Vellum workflow. [MeshIO dependencies](https://github.com/JuliaIO/MeshIO.jl/blob/v0.5.5/Project.toml) · [GeometryBasics dependencies](https://github.com/JuliaGeometry/GeometryBasics.jl/blob/v0.5.13/Project.toml) · [GLTF dependencies](https://github.com/Gnimuc/GLTF.jl/blob/v0.4.1/Project.toml)

## OBJ path performance

The input was the 14,372-face `matball_base.obj` identified in the profiling guide. On an AMD Ryzen 9 9950X3D, each operation ran once for warm-up and nine times for measurement. Each writer received the native mesh produced by its own reader. Times include filesystem calls on a warm page cache. Allocations are median cumulative Julia bytes per call, expressed in decimal MB. [Fixture identity](Profiling.md#measure-mesh-import-and-export)

| Provider | Read | Write |
| --- | --- | --- |
| VellumMeshIO 0.1.0 | 56.9 ms, 115.4 MB | 25.4 ms, 71.1 MB |
| MeshIO 0.5.5 via FileIO | 51.3 ms, 76.0 MB | 54.0 ms, 92.4 MB |

MeshIO's lower read allocations make OBJ tokenization and corner storage worth profiling in Vellum. The writers preserve different information. Recheck polygon boundaries and corner metadata with each performance change. [Vellum OBJ regression tests](../../packages/VellumMeshIO/test/obj.jl)

To repeat a cross-read in an isolated project, start Julia from the checkout root and prepare the packages below. Use `FileIO.File{FileIO.format"STL_ASCII"}(path)` or `FileIO.File{FileIO.format"STL_BINARY"}(path)` to select the STL writer explicitly. Use a second fresh project with only `Pkg.add(name="GLTF",version="0.4.1")` to exercise the newer typed JSON provider.

```julia
using Pkg
Pkg.activate(; temp=true)
Pkg.develop(path="packages/VellumMeshIO")
Pkg.add([PackageSpec(name="MeshIO", version="0.5.5"),
         PackageSpec(name="GeometryBasics", version="0.5.13"),
         PackageSpec(name="FileIO", version="1.20.0"),
         PackageSpec(name="GLTF", version="0.4.0")])
import VellumMeshIO, FileIO, MeshIO, GLTF

function check_obj(path, output)
    asset = VellumMeshIO.readmesh(path)
    VellumMeshIO.writemesh(joinpath(output, "source.obj"), asset)
    mesh = FileIO.load(joinpath(output, "source.obj"))
    FileIO.save(joinpath(output, "converted.obj"), mesh)
    return asset, VellumMeshIO.readmesh(joinpath(output, "converted.obj"))
end
```

## Use the retained mesh editor

The editor keeps the imported document available for export and renders a separate, bounded preview. Select the document and scene renderer explicitly.

| Context | Commands |
| --- | --- |
| An ordinary Vellum 2D canvas, including a GPU-backed canvas | No mesh commands |
| `MeshTool()` | Import, then export the loaded asset. The converter runs with VellumMeshIO alone. |
| `MeshTool(SceneCPU())` or `MeshTool(SceneVulkan())` | Import, export and preview polygon geometry. Point-only PLY scans offer import and export. Picking becomes available after a successful preview on a renderer advertising object IDs. |

Run the following from the repository root to set up the desktop example.

```sh
julia --project=@vellum-mesh-editor -e 'using Pkg; Pkg.develop([PackageSpec(path=p) for p in (".", "packages/VellumMeshIO", "packages/VellumScene3D", "packages/VellumCanvasViews", "packages/VellumUI")]); Pkg.add("GLFW_jll")'
julia --project=@vellum-mesh-editor
```

At the Julia prompt, open an editor on the bundled model.

```julia
using VellumMeshIO, VellumScene3D, VellumUI
tool = MeshTool(SceneCPU())
path = joinpath(pkgdir(VellumMeshIO), "test", "fixtures", "BoxTextured.glb")
editor = mount_mesh_editor(tool; path)
try
    run_window(editor)
finally
    close(editor)
    close(tool)
end
```

Click **Import**. BoxTextured contains a texture, so turn **Allow loss** on and click **Preview** to view its flat geometry. Click a triangle to read its object ID and depth. To save the original scene, edit the path, set the destination extension to `.gltf` or `.glb`, and click **Export**. A failed import leaves the previous document and pickable preview available. An over-budget preview leaves the imported document available for export. Enter imports, F5 previews, F6 toggles **Allow loss**, and Ctrl+S (Cmd+S on macOS) exports.

Preview runs on the owning UI thread and fits its camera to the admitted geometry. Supply `camera=Camera(eye,look,up)` or `size=(width,height)` to `MeshTool` for a specific view. Both supported renderers admit edges up to 384 pixels. Resizing the editor fits that raster to the window and maps clicks back to its original physical pixels. For queue rendering, add `VulkanCore` and `Shaderc_jll` to the example project and select `MeshTool(SceneVulkan())`. The optional `platform=:x11` or `:wayland` keyword on `run_window` selects the Linux window system independently.

Headless applications can use paths or caller-owned streams. The same commands accept a mounted editor and update its visible state. `meshcommands(document)` returns the enabled commands.

```julia
using VellumMeshIO
tool = MeshTool()
try
    importmesh!(tool, IOBuffer("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n"); format=:obj)
    output = IOBuffer()
    exportmesh!(tool, output; format=:glb)
    @assert readmesh(seekstart(output); format=:glb) isa GLTFAsset
finally
    close(tool)
end
```

A path export publishes the completed file with an atomic rename. Stream export stages the encoding before its first write. Destination I/O failures can leave partial output on arbitrary streams. For material-bearing OBJ streams, pass separate `material_io` and `material_name` keywords to export, and a `resolver` to import.

Run `julia --project=. tools/ci.jl --mesh-io` for headless format, scene and editor coverage. On a host with a Vulkan device supporting shaderFloat64, set `VELLUM_TEST_VULKAN=required` to compare preview colors and picks with the CPU. On Linux with Xvfb, Weston and libXtst, set `VELLUM_TEST_MESH_WINDOW=required` to click Import, Preview, pick a visible object, type a new path and click Export on both private displays. The native check also asserts that frames and scheduled work stay constant over a settled interval. [Headless editor checks](../../packages/VellumMeshIO/test/editor.jl) · [Native input checks](../../packages/VellumMeshIO/test/editor_window.jl)

### Measure retained mesh commands

Each public Button keeps its shaped caption in a retained node and updates a separate pressed marker. On Linux x86_64, Julia 1.13.4 and an AMD Ryzen 9 9950X3D, the migrated editor measured a median of 0.00586 ms, p95 of 0.00705 ms and 12,912 allocated bytes per press/cancel pair. A second process measured 0.00614 ms, p95 0.00746 ms and the same allocation. The first Button implementation reshaped the active caption on each transition and measured 0.0701 ms and 104,192 bytes; retaining the marker separately removed that cost. The previous handwritten strip measured 0.0056 ms and 11,568 bytes. Each measurement used one Julia thread, three warm-up pairs and 50 measured pairs on a 560 × 400 panel. It covers retained input updates before rasterization or native presentation.

Set up the shared example environment in the [package guide](../../packages/README.md#run-examples-and-keep-the-output), then run:

```sh
julia --threads=1 --project=@vellum-examples packages/VellumMeshIO/benchmark/editor.jl --profile
```

The benchmark prints raw samples, median and p95 latency, median allocations and an optional Julia sampling profile. The native tests cover the separate path to visible pixels. [Benchmark](../../packages/VellumMeshIO/benchmark/editor.jl) · [Mesh loading and first-visible-frame benchmark](Profiling.md#measure-a-mesh-to-its-first-visible-frame)

## Scan and print workflows

| Profile | Read and write | Dependencies and qualification |
| --- | --- | --- |
| PLY scan | ASCII and both binary byte orders. A `PLYAsset` retains polygon indices, point clouds, RGB(A), named scalar measurements in their original types, and comment and `obj_info` lines. Edit `asset.vertices["red"]` and save the original asset to preserve the other channels. | First-party Julia codec under the project's Apache 2.0 license. PLY adds no dependencies to VellumMeshIO. On Linux x86-64, 91 checks exercised scalar types, geometry conversion, byte order and malformed inputs. [PLY checks](../../packages/VellumMeshIO/test/ply.jl) · [Independent scan reader comparison](../../tools/mesh/check_ply.jl) |
| 3MF single-model print project | Reads and writes triangle meshes, build units, component references, transforms and Core metadata. `meshformats()` offers this profile after loading `EzXML` and `ZipArchives`. The package rejects unsupported extra parts, required extensions and geometry that exceeds the supplied limits. | First-party codec under Apache 2.0, with MIT-licensed EzXML 1.2.3 and ZipArchives 2.6.1. On Linux x86-64 with Julia 1.13.4, the optional dependency closure added 1.67 MB of package source and 9.31 MB of libxml2 and libiconv artifacts, counting regular files and excluding Julia's standard libraries and compiled caches. Native phone execution is unmeasured. [Provider dependencies](../../packages/VellumMeshIO/Project.toml) · [Setup and notebook](../../packages/README.md#work-with-model-files) |

A separate check loaded Stanford's `bun_zipper_res4.ply` with PlyIO.jl 1.2.0 and Vellum. It retained all 453 vertices, 948 polygons, confidence and intensity values. After adding four UInt8 color channels, Python plyfile 1.1.5 read Vellum's ASCII, little-endian and big-endian exports and Vellum read its independently written versions. All nine typed columns, polygons and header metadata matched. The 23,523-byte little-endian file took 0.263 ms median to read and 0.162 ms to write on this Linux host over 11 samples. [Scan data](https://graphics.stanford.edu/data/3Dscanrep/) · [Comparison and timings](../../tools/mesh/check_ply.jl)

The phone-stand notebook writes the same solid at 64 and 42 mm widths. The Consortium's lib3mf 2.5.0 strict reader accepted both files with zero warnings. Each contained 22 vertices, 40 triangles and one manifold, consistently oriented build item. Their depths and heights stayed at 74 and 68 mm. [Printable model lesson](../../tutorials/mesh_print.ipynb) · [Consortium reader](https://github.com/3MFConsortium/lib3mf)

The same reader rewrote both projects with its default Production UUIDs. Julia reopened and exported those files, preserving the object, build and item identifiers. A component assembly exercised per-instance UUIDs and transforms as well. The optional format profile accepts these identifiers in a single-model file. Required Production extensions and references to another model part are outside its supported profile. [Strict lib3mf round trip](../../tools/mesh/check_3mf.py) · [Assembly fixture](../../packages/VellumMeshIO/test/fixtures/3mf/README.md)

## Evaluate FBX for animated DCC assets

Julia loaded Assimp’s C API from `assimp_jll` 6.0.4+2 on Linux x86-64. Its 195,420-byte animated skeleton fixture produced 647,728 bytes of binary FBX and 862,930 bytes of ASCII FBX. Both exports reopened. Comparing the unprocessed scene dumps in Assimp 6.0.6 preserved 1,056 ordered polygons, 21 node paths, 14 named bones, 20,051 vertex weights and 126 key times across 15 channels. Positions, normals, UVs and weights matched at the six-decimal precision of the dumps. **The largest inverse-bind matrix component difference was 7.489603** in both FBX exports. ASCII also changed translation key components by up to 0.003906. [Pinned source FBX](https://github.com/assimp/assimp/blob/v6.0.2/test/models/FBX/animation_with_skeleton.fbx) · [Julia qualification program](../../tools/mesh/check_fbx.jl)

The 219,100-byte GLB intermediate reopened in the originating build. Khronos glTF Validator 2.0.0-dev.3.10 reported 2,585 errors, including six inverse-bind matrix errors and 2,464 unnormalized weight errors. Assimp 6.0.6 also rejected an inverse-bind matrix in this GLB. Keep FBX as a candidate for explicit conversion. Rig editing needs pose comparisons in an independent DCC application before claiming round-trip fidelity. The Linux artifact used 14,868,493 regular-file bytes, with a 3.5 MiB download and a Zlib dependency. The 18 wrappers cover Linux, Windows, macOS and FreeBSD. Native Android and iOS artifacts remain unavailable in this version. Assimp uses the BSD 3-Clause license. [Julia artifact matrix](https://github.com/JuliaBinaryWrappers/assimp_jll.jl) · [Assimp license](https://github.com/assimp/assimp/blob/master/LICENSE) · [Khronos validator](https://github.com/KhronosGroup/glTF-Validator)

```sh
julia --project=@vellum-fbx-probe -e 'using Pkg; Pkg.add(PackageSpec(name="assimp_jll",version=v"6.0.4+2"))'
julia --project=@vellum-fbx-probe tools/mesh/check_fbx.jl animation_with_skeleton.fbx fbx-results
assimp dump animation_with_skeleton.fbx source.assxml
assimp dump fbx-results/binary.fbx binary.assxml
assimp dump fbx-results/text.fbx text.assxml
```

## Evaluate USD and USDZ for a textured asset

OpenUSD_jll 25.11.0+0 opened the upstream 107,232-byte `simpleMaterial.usdz` through its C++ libraries on Linux x86-64. The fixture contains a crate layer and a PNG. The probe edited the card’s display name, wrote an ASCII layer, a binary crate and a new USDZ package. It reopened all three and compared every point, polygon count, corner index, UV and interpolation mode, the scene scale and up axis, and the bound material and diffuse texture connection. All 104,567 texture bytes matched. The USDZ resolver opened the texture inside the new archive. [Pinned fixture](https://github.com/PixarAnimationStudios/OpenUSD/blob/363a7c8da8d1937072a5f0989e91faf72eb1fa76/pxr/usd/usdUtils/testenv/testUsdUtilsCreateNewUsdzPackage/nestedUsdz/simpleMaterial.usdz) · [Round-trip probe](../../tools/mesh/check_usd.cpp)

This qualifies a candidate for desktop tools that read and write textured assets. A consumer-facing adapter needs a Julia API for stage ownership and asset resolution, bounded input, and tests for composition, instancing and animation. AR Quick Look and physical phone display remain unmeasured. The Linux x86-64 artifact used 61,742,379 regular-file bytes, with a 9.2 MiB download plus oneTBB. The six wrappers cover macOS ARM64, Linux ARM64/x86-64 on glibc and musl, and Windows x86-64. The artifact’s OpenUSD license is the Tomorrow Open Source Technology License 1.0. [Julia artifact matrix](https://github.com/JuliaBinaryWrappers/OpenUSD_jll.jl) · [OpenUSD license](https://openusd.org/license)

On Linux, install a C++17 compiler and oneTBB development headers, then run the following with a new output directory.

```sh
julia --project=@vellum-usd-probe -e 'using Pkg; Pkg.add(PackageSpec(name="OpenUSD_jll",version=v"25.11.0+0"))'
usd_root=$(julia --project=@vellum-usd-probe -e 'using OpenUSD_jll; print(OpenUSD_jll.artifact_dir)')
c++ -std=c++17 -O2 -I"$usd_root/include" -L"$usd_root/lib" -Wl,-rpath,"$usd_root/lib" \
    tools/mesh/check_usd.cpp -lusd_usdUtils -lusd_usdGeom -lusd_usdShade -lusd_usd \
    -lusd_ar -lusd_sdf -lusd_vt -lusd_gf -lusd_tf -lusd_arch -ltbb -o check-usd
./check-usd simpleMaterial.usdz usd-results
```
