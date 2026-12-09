"""Discover the runnable Literate lessons by their opening Markdown title."""
function tutorial_names(root)
    dir = joinpath(root,"tutorials")
    return [first(splitext(file)) for file in readdir(dir) if endswith(file,".jl") &&
            startswith(open(readline,joinpath(dir,file)),"# # ")]
end

"""Files produced by the local mesh workshops, including their notebook preview."""
const mesh_lesson_outputs = Dict(
    "mesh_interchange" => ("markers.gltf","markers.glb","markers.png"),
    "mesh_paint" => ("crystal.glb","crystal.png"),
    "mesh_print" => ("phone-stand.obj","phone-stand.stl","phone-stand.png"),
)

"""Lessons that provide a Wasm replay for each playground renderer."""
browser_tutorial_names(root) = filter(name -> !haskey(mesh_lesson_outputs,name), tutorial_names(root))
