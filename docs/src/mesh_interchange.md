```@meta
EditURL = "../../tutorials/mesh_interchange.jl"
```

# Import, instance and pick a 3D mesh

Build two navigation markers from one OBJ triangle, store the scene as glTF
and GLB, and pick each marker on a 3D surface. Only the preview opens a
renderer. The file conversion also works on a headless machine.

From the repository root, set up a local example project once.

```sh
julia --project=@vellum-mesh -e 'using Pkg; Pkg.develop([PackageSpec(path=p) for p in (".","packages/VellumMeshIO","packages/VellumScene3D")])'
julia --project=@vellum-mesh tutorials/mesh_interchange.jl
```

For Jupyter, register this project as a kernel, open the notebook and
select **Vellum mesh**. The notebook shows the preview inline.

```sh
julia --project=@vellum-mesh -e 'using Pkg; Pkg.add("IJulia"); using IJulia; IJulia.installkernel("Vellum mesh","--project=@vellum-mesh")'
jupyter lab tutorials/mesh_interchange.ipynb
```

Set `VELLUM_TUTORIAL_OUTPUT` to override the default `tutorials/output/` folder
where the lesson writes its two model files and the PNG preview.

````@example mesh_interchange
using VellumMeshIO
````

## Import a mesh from Julia streams

OBJ uses one-based corner indices. Declare the source coordinates to be
metres for glTF. The resolver supplies the material library from memory.
A path-based import resolves companion files relative to the OBJ.

````@example mesh_interchange
marker = readmesh(IOBuffer("""
    mtllib marker.mtl
    o Marker
    v -0.5 -0.375 0
    v  0.5 -0.375 0
    v  0.0  0.625 0
    usemtl Amber
    f 1 2 3
    """); format=:obj, resolver=name -> begin
        name == "marker.mtl" || error("unrecognized companion file")
        IOBuffer("newmtl Amber\nKd 1 0.65 0.125\n")
    end)
@assert length(marker.faces) == 1
````

## Instance the triangle without copying its vertices

Convert to a GLB stream and read its scene document. Each node refers to
mesh zero. Julia's array indices start at one, while references **inside
the glTF document** start at zero. Move `separation` from 0.75 to 1.0 to
place the two markers farther apart. Run the remaining cells again.

````@example mesh_interchange
encoded = IOBuffer()
writemesh(encoded, marker; format=:glb)
seekstart(encoded)
model = readmesh(encoded; format=:glb)
separation = 0.75
nodes = model.document["nodes"]
nodes[1]["name"] = "Port marker"
nodes[1]["translation"] = [-separation, 0, 0]
push!(nodes, Dict("mesh"=>0, "name"=>"Starboard marker", "translation"=>[separation, 0, 0]))
model.document["scenes"][1]["nodes"] = [0, 1]
@assert length(model.document["meshes"]) == 1 && all(n -> n["mesh"] == 0, nodes)
````

## Save and reopen the scene

Both exports embed their buffers. The text file is convenient to inspect,
and the binary file packages the scene in one compact container. Reload the
GLB and check its node transforms before opening a drawing surface.

````@example mesh_interchange
directory = mkpath(get(ENV, "VELLUM_TUTORIAL_OUTPUT",
                       normpath(joinpath(pkgdir(VellumMeshIO), "..", "..", "tutorials", "output"))))
writemesh(joinpath(directory, "markers.gltf"), model)
binary_path = writemesh(joinpath(directory, "markers.glb"), model)
restored = readmesh(binary_path)
@assert restored.document["nodes"] == nodes
@assert readmesh(joinpath(directory, "markers.gltf")).buffers == restored.buffers
````

## Render and pick on the selected 3D backend

The default uses the CPU. To repeat on Vulkan, add the optional packages
in the same project and select the backend when launching the lesson.

```sh
julia --project=@vellum-mesh -e 'using Pkg; Pkg.add(["VulkanCore","Shaderc_jll"])'
VELLUM_MESH_RENDERER=vulkan julia --project=@vellum-mesh tutorials/mesh_interchange.jl
```

The current Vulkan renderer requires a device supporting `shaderFloat64`.
The camera, scene insertion, submission and picking calls are shared. This
preview uses opaque, two-sided flat color. Passing `allow_loss=true` lets it
display the base color of the exported material. The saved model retains its
material and both original node transforms.

````@example mesh_interchange
import Vellum, VellumScene3D
const Scenes = VellumScene3D
mode = get(ENV, "VELLUM_MESH_RENDERER", "cpu")
renderer = if mode == "cpu"
    Scenes.SceneCPU()
elseif mode == "vulkan"
    Scenes.SceneVulkan()
else
    throw(ArgumentError("choose cpu or vulkan for VELLUM_MESH_RENDERER"))
end
extent = (256, 160)
camera = Scenes.Camera((0, 0, 3), (0, 0, 0), (0, 1, 0))
scene = addmesh!(Vellum.Canvas(size=extent), renderer, restored, camera; allow_loss=true);
nothing #hide
````

A hit contains the object ID and camera-space depth. The centers are three
metres in front of the eye. Project their world-space x positions onto
the horizontal centerline and check that they pick two distinct instances.

````@example mesh_interchange
function render_markers(renderer, scene, extent, separation, camera)
    surface = Vellum.make_surface(renderer, extent)
    try
        ticket = wait(Vellum.submit!(renderer, surface, scene))
        scale = extent[2] / (2 * camera.half_height * 3)
        hits = map((-separation, separation)) do x
            Scenes.pick(ticket, round(Int, extent[1]/2 + x*scale), extent[2] ÷ 2)
        end
        @assert map(hit -> hit.id, hits) == (1, 2)
        @assert all(hit -> isapprox(hit.depth, 3; atol=1e-4), hits)
        return Scenes.detached_image(ticket)
    finally
        close(surface)
    end
end
pixels = render_markers(renderer, scene, extent, separation, camera);
nothing #hide
````

Compose the detached 3D pixels into a Vellum frame, save it and inspect
it inline. The object IDs stay the same when you change the spacing.

````@example mesh_interchange
frame = Vellum.drawing(size=extent) do edit
    Vellum.draw_image!(edit, Vellum.resource!(edit, :image, pixels), (0, 0, extent...))
end
preview = Vellum.rasterize(frame);
Vellum.savepng(joinpath(directory, "markers.png"), preview)
preview
````

```@raw html
<p>Download the generated <a href="apps/markers.gltf" download>glTF model</a> or <a href="apps/markers.glb" download>GLB model</a>.</p>
```
