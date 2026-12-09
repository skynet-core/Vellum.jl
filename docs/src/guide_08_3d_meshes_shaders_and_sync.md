# Lesson 08: 3D Rendering, Julia Shaders (`@scene_effect`), Mesh IO & AssetSync

Runnable script: `tutorials/guide/08_3d_meshes_shaders_and_sync.jl`

In the final lesson, you combine Vellum's 3D renderer, mesh format converter, custom device shader DSL, and multi-process raster synchronization protocol.

## 1. Custom Per-Pixel Effects Written in Julia (`@scene_effect`)

Under `AGENTS.md`, Vulkan effects are authored in Julia—never raw GLSL strings. `VellumScene3D.@scene_effect` compiles one typed `UInt32` Julia kernel so the exact same shading logic executes on `SceneCPU` and lowers to SPIR-V on `SceneVulkan`:

```julia
using VellumScene3D: @scene_effect, effect_red, effect_green, effect_blue, effect_rgb

tint_by_id = @scene_effect function rim_tint(
        color::UInt32, id::UInt32, x::UInt32, y::UInt32,
        p0::UInt32, p1::UInt32, p2::UInt32, p3::UInt32)::UInt32
    boost::UInt32 = UInt32(0)
    if id == UInt32(1)
        boost = min(p0, UInt32(120))
    end
    r::UInt32 = min(effect_red(color) + boost, UInt32(255))
    return effect_rgb(r, effect_green(color), effect_blue(color))
end
```

Pass `effect=tint_by_id` to `make_surface`, update `p0..p3` at zero compile cost via `set_effect_params!(surface, (40, 0, 0, 0))`, and test hit objects cleanly via `pick(ticket, x, y)`.

## 2. Loading, Painting & Converting Meshes (`VellumMeshIO`)

`VellumMeshIO` handles lossless/verified conversions across **OBJ/MTL**, **STL** (binary & ASCII), **PLY**, **glTF**, **GLB**, and **3MF**:
- `readmesh(path)` imports meshes, normals, UVs, textures, and named materials.
- Mutate materials programmatically (`painted.materials["Crown"] = (0.12, 0.72, 0.84)`) and re-export to `.glb` (`writemesh`) or geometry-only `.stl` (`allow_loss=true`).
- Pass an imported mesh to `addmesh!(canvas3d, backend3d, painted, cam)` to render with `SceneCPU` / `SceneVulkan`, composite `detached_image(ticket)` onto a 2D `Frame` (for overlays + PNG/HTML), or launch `mount_mesh_editor` for an interactive UI.

## 3. Streaming Tiled Rasters Across Processes (`VellumAssetSync` + `Wire`)

When a producer app generates raster revisions in one task or process and a viewer displays them in another, `AssetService` and `AssetClient` transfer only missing tile chunks over bidirectional streams (`Wire.export_asset!`, `AssetSync.import_asset!`, `Wire.encode_delta`, `Wire.apply_delta`), while immutable `Frame` snapshots keep prior views valid until explicitly closed.

```sh
julia --project=@vellum-examples tutorials/guide/08_3d_meshes_shaders_and_sync.jl
```

Congratulations—you have covered the entire Vellum.jl stack from raw pixels to Vulkan 3D and WebAssembly desktops! Explore the full workshop library in [Home](index.md) or search definitions in the API reference sidebar.
