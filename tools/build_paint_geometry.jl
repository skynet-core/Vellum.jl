# Compile the Julia-owned Dancing Strings and 3D painting model/geometry.
include(joinpath(@__DIR__,"build_fractal_clock.jl"))
include(joinpath(@__DIR__,"..","packages","VellumUI","src","paint_geometry_kernel.jl"))
const G=PaintGeometryKernel
const drawing_defs=[
    (:batch_count,G.batch_count,Tuple{P},"i32",String[]),
    (:batch_value,G.batch_value,Tuple{P,Int32,Int32},"i32",["i32","i32"]),
    (:strings_set_colored,G.strings_set_colored,Tuple{P,Int32},"void",["i32"]),
    (:strings_colored,G.strings_colored,Tuple{P},"i32",String[]),
    (:strings_render,G.strings_render,Tuple{P,Float64,Float32,Float32,Float32,Float32,Int32},"i32",["double",fill("float",4)...,"i32"]),
    (:paint_ui_layout,G.paint_ui_layout,Tuple{P,Float32,Float32,Float32,Float32},"void",fill("float",4)),
    (:paint_ui_rect,G.paint_ui_rect,Tuple{P,Int32,Int32},"double",["i32","i32"]),
    (:paint_ui_height,G.paint_ui_height,Tuple{P},"double",String[]),
    (:paint_ui_pointer,G.paint_ui_pointer,Tuple{P,Int32,Float32,Float32},"i32",["i32","float","float"]),
    (:paint_ui_key,G.paint_ui_key,Tuple{P,Int32,Int32},"i32",["i32","i32"]),
    (:paint_get,G.paint_get,Tuple{P,Int32},"double",["i32"]),
    (:paint_set,G.paint_set,Tuple{P,Int32,Float64},"void",["i32","double"]),
    (:paint_clear,G.paint_clear,Tuple{P},"void",String[]),
    (:paint_history,G.paint_history,Tuple{P,Int32},"i32",["i32"]),
    (:paint_pointer,G.paint_pointer,Tuple{P,Int32,Float32,Float32},"void",["i32","float","float"]),
    (:paint_pan_pointer,G.paint_pointer,Tuple{P,Int32,Float32,Float32,Int32},"void",["i32","float","float","i32"]),
    (:paint_wheel,G.paint_wheel,Tuple{P,Float64,Float32,Float32},"i32",["double","float","float"]),
    (:paint_render,G.paint_render,Tuple{P,Float32,Float32,Float32,Float32},"i32",fill("float",4)),
]
output=length(ARGS)==0 ? joinpath(@__DIR__,"..","packages","VellumUI","assets","wasm","paint-geometry.wasm") : abspath(only(ARGS))
compile_clock(output;definitions=drawing_defs,pointer_offsets=(:mesh_ptr=>K.MESH,:batch_ptr=>G.BATCHES))
println("Built Julia painting geometry Wasm: ",output)
