```@meta
EditURL = "../../tutorials/mesh_paint.jl"
```

# Recolor a faceted crystal and export a game asset

An artist has supplied a lavender crystal as an OBJ with a companion material
library. Make a lagoon-blue or ember-orange variant for a game, deliver it as
a single GLB, and compare it with the original in a PNG.

From the repository root, set up the local packages and run the lesson.

```sh
julia --project=@vellum-mesh -e 'using Pkg; Pkg.develop([PackageSpec(path=p) for p in (".","packages/VellumMeshIO","packages/VellumScene3D")])'
julia --project=@vellum-mesh tutorials/mesh_paint.jl
```

To run the notebook, register the same project and select **Vellum mesh** in Jupyter.

```sh
julia --project=@vellum-mesh -e 'using Pkg; Pkg.add("IJulia"); using IJulia; IJulia.installkernel("Vellum mesh","--project=@vellum-mesh")'
jupyter lab tutorials/mesh_paint.ipynb
```

Set `VELLUM_TUTORIAL_OUTPUT` to override the default `tutorials/output/` folder
for `crystal.glb` and `crystal.png`.

````@example mesh_paint
using VellumMeshIO
````

## Read the artist's OBJ and inspect the paint assignments

The OBJ describes the shape and assigns each face a material by name.
`readmesh` follows its `mtllib` line to the MTL file alongside it. The table
is the flat top, the crown surrounds it, and the pavilion tapers to a point.
The artist gave some facets a fourth material for highlights.

Download the [crystal OBJ](models/mesh_paint/faceted-crystal.obj) and its [MTL palette](models/mesh_paint/faceted-crystal.mtl) into the same folder to try them with another viewer.
To use your own triangulated OBJ, change `source_path` and use the material
names printed below in your palette.

````@example mesh_paint
checkout = dirname(dirname(pkgdir(VellumMeshIO)))
source_path = joinpath(checkout, "tutorials", "assets", "mesh_paint", "faceted-crystal.obj")
original = readmesh(source_path);
for name in sort!(collect(keys(original.materials)))
    facets = count(face -> face.material == name, original.faces)
    println(name, " covers ", facets, " triangles in RGB ", original.materials[name])
end
````

## Paint a variant

Each diffuse color is an sRGB triple with channels between zero and one.
Edit `:lagoon` to `:ember` and rerun this cell and those below it. Changing a
named material recolors every face assigned to it. Working on a copy keeps
the imported colors available for the comparison.

````@example mesh_paint
palette = :lagoon
finishes = (
    lagoon = Dict("Table" => (0.75, 1.00, 0.92), "Glint" => (0.38, 0.92, 0.92),
                  "Crown" => (0.09, 0.65, 0.77), "Pavilion" => (0.07, 0.34, 0.58)),
    ember  = Dict("Table" => (1.00, 0.95, 0.69), "Glint" => (1.00, 0.73, 0.40),
                  "Crown" => (0.95, 0.39, 0.16), "Pavilion" => (0.60, 0.16, 0.22)),
)
painted = deepcopy(original);
@assert issubset(keys(finishes[palette]), keys(original.materials)) "Choose material names from the OBJ."
merge!(painted.materials, finishes[palette]);
nothing #hide
````

## Save, reopen, and check each facet

GLB embeds the geometry and all four colors. This OBJ already uses triangles
and coordinates in metres that fit glTF's 32-bit floats exactly. Strict
export can therefore preserve its geometry. Files can number vertices
differently across material boundaries, so compare each triangle's three
positions and its assigned color after import.

````@example mesh_paint
directory = mkpath(get(ENV, "VELLUM_TUTORIAL_OUTPUT", joinpath(checkout, "tutorials", "output")))
glb_path = writemesh(joinpath(directory, "crystal.glb"), painted)
restored = readmesh(glb_path);
geometry = meshgeometry(restored);
@assert Set(material["name"] for material in restored.document["materials"]) == keys(painted.materials)
@assert length(geometry.faces) == length(painted.faces)
for (before, after) in zip(painted.faces, geometry.faces)
    @assert [painted.positions[c.position] for c in before.corners] ==
            [geometry.positions[c.position] for c in after.corners]
    @assert all(isapprox.(painted.materials[before.material], geometry.materials[after.material]; atol=1e-12))
end
println("Verified ", length(geometry.faces), " painted triangles in ", basename(glb_path))
````

## Compare the original and delivered colors

The file work above runs headlessly with VellumMeshIO alone. For the contact
sheet, render the original on the left and the reopened geometry on the right
with the same camera. The 3D CPU backend can do this without a display or GPU.

````@example mesh_paint
import Vellum, VellumScene3D
renderer = VellumScene3D.SceneCPU()
extent = (256, 240)
camera = VellumScene3D.Camera((1.5, 1.25, 3.1), (0, -0.18, 0), (0, 1, 0); fovy=0.69)

function crystal_view(asset, renderer, extent, camera)
    scene = addmesh!(Vellum.Canvas(size=extent), renderer, asset, camera)
    surface = Vellum.make_surface(renderer, extent)
    try
        ticket = wait(Vellum.submit!(renderer, surface, scene))
        return VellumScene3D.detached_image(ticket)
    finally
        close(surface)
    end
end

frame = Vellum.drawing(size=(2 * extent[1], extent[2])) do edit
    for (offset, asset) in ((0, original), (extent[1], geometry))
        pixels = crystal_view(asset, renderer, extent, camera)
        image = Vellum.resource!(edit, :image, pixels)
        Vellum.draw_image!(edit, image, (offset, 0, extent...))
    end
end;
preview = Vellum.rasterize(frame);
Vellum.savepng(joinpath(directory, "crystal.png"), preview)
preview
````

```@raw html
<p>Download the <a href="apps/crystal.glb" download>painted crystal GLB</a>.</p>
```

## Highlight one part in an optional preview

Brighten one material group in the preview. The GLB keeps its palette from the export step.
Set `VELLUM_CRYSTAL_EFFECT=1` (or change `preview_effect` below) to save a
separate `crystal-effect.png`. Set `VELLUM_CRYSTAL_RENDERER=vulkan` to run
the same effect on the owned Vulkan queue. Install VulkanCore and Shaderc_jll
in this environment first. The CPU renderer remains the default.

````@example mesh_paint
preview_effect = get(ENV, "VELLUM_CRYSTAL_EFFECT", "0") == "1"
preview_renderer = Symbol(get(ENV, "VELLUM_CRYSTAL_RENDERER", "cpu"))
highlight_part = UInt32(1)
highlight_strength = UInt32(48)
````

`addmesh!` assigns stable scene instance IDs to its material/mesh parts. The
ID parameter chooses one. Change `highlight_part` after inspecting the IDs
printed below. Each visible pixel receives the winning ID and its material
color. The channel helpers work on opaque sRGB8 values. The typed Julia
function runs on CPU or is lowered to
Vulkan, and the four parameters can change without recompiling the effect.

````@example mesh_paint
highlight = VellumScene3D.@scene_effect function highlight_crystal(color::UInt32,id::UInt32,x::UInt32,y::UInt32,part::UInt32,amount::UInt32,p2::UInt32,p3::UInt32)::UInt32
    if id==part
        red::UInt32 = min(effect_red(color)+min(amount,UInt32(255)),UInt32(255))
        return effect_rgb(red,effect_green(color),effect_blue(color))
    else
        return color
    end
end

if preview_effect
    preview_renderer in (:cpu,:vulkan) || error("VELLUM_CRYSTAL_RENDERER must be cpu or vulkan")
    if preview_renderer === :vulkan
        @eval import VulkanCore, Shaderc_jll
    end
    selected_backend = preview_renderer === :cpu ? VellumScene3D.SceneCPU() : VellumScene3D.SceneVulkan()
    highlighted_scene = addmesh!(Vellum.Canvas(size=extent),selected_backend,geometry,camera)
    println("Preview part IDs: ", [instance.id for instance in highlighted_scene.instances])
    highlighted_surface = Vellum.make_surface(selected_backend,extent;effect=highlight)
    try
        VellumScene3D.set_effect_params!(highlighted_surface,(highlight_part,highlight_strength,0,0))
        ticket = wait(Vellum.submit!(selected_backend,highlighted_surface,highlighted_scene))
        # Capture a copy for the PNG. Vulkan presentation can use the GPU surface directly.
        captured = VellumScene3D.detached_image(ticket)
        effect_frame = Vellum.drawing(size=extent) do edit
            image = Vellum.resource!(edit,:image,captured)
            Vellum.draw_image!(edit,image,(0,0,extent...))
        end
        highlighted_preview = Vellum.rasterize(effect_frame)
        Vellum.savepng(joinpath(directory,"crystal-effect.png"),highlighted_preview)
        highlighted_preview
    finally
        close(highlighted_surface)
    end
end
````
