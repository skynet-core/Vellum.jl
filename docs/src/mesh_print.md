```@meta
EditURL = "../../tutorials/mesh_print.jl"
```

# Turn an OBJ outline into a printable phone stand

A side profile sets the angle of the backrest and the shape of the front
lip. Give that profile a width, keep a polygonal OBJ for editing, and
export a binary STL to open in a slicer. The last cell renders the saved
STL so you can inspect the cradle.

Run from the repository root. Set `VELLUM_TUTORIAL_OUTPUT` to override
the default `tutorials/output/` output directory.

```sh
julia --project=@vellum-mesh -e 'using Pkg; Pkg.develop([PackageSpec(path=p) for p in (".","packages/VellumMeshIO","packages/VellumScene3D")])'
julia --project=@vellum-mesh tutorials/mesh_print.jl
```

To work in Jupyter, register the same environment as a kernel, then open
the notebook and select **Vellum mesh**.

```sh
julia --project=@vellum-mesh -e 'using Pkg; Pkg.add("IJulia"); using IJulia; IJulia.installkernel("Vellum mesh","--project=@vellum-mesh")'
jupyter lab tutorials/mesh_print.ipynb
```

````@example mesh_print
using VellumMeshIO
````

## Read the side profile

The example OBJ contains one face with eleven corners. Follow its corner
indices to trace the outline in order. To try your own profile, point
`profile_path` at an OBJ with one simple polygon in the YZ plane at X = 0.
Use millimetres for the drawing and the width below.

Download the [original OBJ profile](models/mesh_print/phone-stand-profile.obj) to inspect its eleven corners.

````@example mesh_print
profile_path = normpath(joinpath(pkgdir(VellumMeshIO), "..", "..", "tutorials", "assets",
                                 "mesh_print", "phone-stand-profile.obj"))
profile = readmesh(profile_path);
outline = [profile.positions[c.position] for c in only(profile.faces).corners];
@assert all(p -> iszero(p[1]), outline)
````

## Give the stand a width

Try 42 mm in place of 64 mm and rerun from this cell. The lip and backrest
will be narrower while the height and front-to-back depth stay fixed.
Copy the outline to each end. Walk the two caps in opposite directions so
their normals point outwards, then join matching edges with quads.

````@example mesh_print
stand_width = 64.0
function extrude_profile(outline, width)
    isfinite(width) && width > 0 || throw(ArgumentError("width must be finite and positive"))
    n = length(outline)
    edges = [(i, mod1(i + 1, n)) for i in 1:n]
    signed_area2 = sum(outline[i][2]*outline[j][3] - outline[j][2]*outline[i][3] for (i,j) in edges)
    iszero(signed_area2) && throw(ArgumentError("profile has zero area"))
    ring = signed_area2 > 0 ? outline : reverse(outline)
    points = [(x, y, z) for x in (-width/2, width/2) for (_, y, z) in ring]
    face(indices) = MeshFace(MeshCorner.(indices); object="PhoneStand")
    faces = [face(n:-1:1), face(n+1:2n)]
    for (i, j) in edges
        push!(faces, face((i, j, j+n, i+n)))
    end
    return MeshAsset(points, faces)
end
stand = extrude_profile(outline, stand_width);
nothing #hide
````

## Save the editable model and the slicer file

OBJ preserves both cap polygons, the quads and their object name. Binary
STL splits those polygons into triangles, drops the name and stores
coordinates at Float32 precision. Pass `allow_loss=true` for that export.
Both formats leave units implicit. Open the STL in a slicer using
millimetres and place the broad, flat foot on the print bed at Z = 0.

````@example mesh_print
directory = mkpath(get(ENV, "VELLUM_TUTORIAL_OUTPUT",
                       normpath(joinpath(pkgdir(VellumMeshIO), "..", "..", "tutorials", "output"))))
obj_path = writemesh(joinpath(directory, "phone-stand.obj"), stand)
stl_path = writemesh(joinpath(directory, "phone-stand.stl"), stand; allow_loss=true)
````

## Measure the saved solid and check its seams

For the bundled profile, the default stand measures 64 × 74 × 68 mm.
Reopen both files. An outline with `n` corners gives two caps with
`n - 2` triangles each and `n` quads with two triangles each. Every
directed STL edge should have exactly one partner in the opposite direction.

````@example mesh_print
master = readmesh(obj_path);
printed = readmesh(stl_path);
@assert master.positions == stand.positions
@assert [f.corners for f in master.faces] == [f.corners for f in stand.faces]
@assert all(f -> f.object == "PhoneStand", master.faces)
@assert length(printed.faces) == 4 * length(outline) - 4
dimensions(mesh) = ntuple(axis -> maximum(p -> p[axis], mesh.positions) -
                                  minimum(p -> p[axis], mesh.positions), 3)
@assert dimensions(master)[1] == stand_width
@assert all(isapprox.(dimensions(printed), dimensions(master); rtol=2eps(Float32)))
function paired_edges(mesh)
    edges = Set{Tuple{Int,Int}}()
    for face in mesh.faces
        a, b, c = (corner.position for corner in face.corners)
        for edge in ((a,b), (b,c), (c,a))
            edge in edges && return false
            push!(edges, edge)
        end
    end
    return all(edge -> reverse(edge) in edges, edges)
end
@assert paired_edges(printed)
(size_mm=dimensions(printed), triangles=length(printed.faces))
````

## Keep the units in a 3MF print project

To give a slicer the dimensions in millimetres along with the triangles,
install the optional ZIP and XML packages once in the environment running
this lesson. For the command-line setup above, use
`julia --project=@vellum-mesh -e 'using Pkg; Pkg.add(["EzXML", "ZipArchives"])'`.
Then set `save_print_project` to `true` and rerun this cell. The OBJ's
object name is dropped when the polygons are converted to a printable solid.
The reopened project must still have the requested width and the same triangles.

````@example mesh_print
save_print_project = false
if save_print_project
    using EzXML, ZipArchives
    project = ThreeMFAsset(stand; unit=:millimeter, allow_loss=true)
    project_path = writemesh(joinpath(directory, "phone-stand.3mf"), project)
    reopened_project = readmesh(project_path)
    @assert reopened_project.unit === :millimeter
    @assert only(reopened_project.objects).triangles == only(project.objects).triangles
    @assert dimensions(meshgeometry(reopened_project)) == dimensions(master)
    println("Saved ", project_path, " at ", stand_width, " mm wide")
end
````

## Preview the reloaded STL on the CPU

All file operations above use only VellumMeshIO. For this optional preview,
use each STL facet's saved normal to assign a shade of teal to a display copy.
The fixed camera makes the effect of changing the width visible.

````@example mesh_print
import Vellum, VellumScene3D

function shaded_copy(mesh)
    colors = Dict{String,NTuple{3,Float64}}()
    faces = map(mesh.faces) do face
        nx, ny, nz = mesh.normals[first(face.corners).normal]
        light = clamp(0.18nx - 0.64ny + 0.74nz, 0, 1)
        shade = round(Int, 45 + 55light)
        name = "teal-$shade"
        colors[name] = (0.27, 0.83, 0.76) .* (shade/100)
        MeshFace([MeshCorner(c.position) for c in face.corners]; material=name)
    end
    return MeshAsset(mesh.positions, faces; materials=colors)
end
extent = (360, 240)
renderer = VellumScene3D.SceneCPU()
camera = VellumScene3D.Camera((125, -124, 97), (0, 32, 30), (0, 0, 1); fovy=0.52, far=400)
scene = addmesh!(Vellum.Canvas(size=extent), renderer, shaded_copy(printed), camera);
surface = Vellum.make_surface(renderer, extent)
pixels = try
    VellumScene3D.detached_image(wait(Vellum.submit!(renderer, surface, scene)))
finally
    close(surface)
end;
frame = Vellum.drawing(size=extent) do edit
    Vellum.draw_image!(edit, Vellum.resource!(edit, :image, pixels), (0, 0, extent...))
end
preview = Vellum.rasterize(frame);
Vellum.savepng(joinpath(directory, "phone-stand.png"), preview)
preview
````

```@raw html
<p>Download the <a href="apps/phone-stand.obj" download>editable stand (OBJ)</a> or <a href="apps/phone-stand.stl" download>slicer mesh (binary STL)</a>.</p>
```
