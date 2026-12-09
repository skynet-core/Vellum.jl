# Compile the Julia interaction kernel to Wasm; wrappers only bind its state pointer.
include(joinpath(@__DIR__, "build_fractal_clock.jl"))
include(joinpath(@__DIR__, "..", "packages", "VellumUI", "src", "interaction_store_kernel.jl"))
const I = InteractionStoreKernel
const I32 = Int32
const F64 = Float64
const definitions = [
    (:frame_begin,I.frame_begin,Tuple{P},"i32",String[]),
    (:frame_end,I.frame_end,Tuple{P},"void",String[]),
    (:window_put,I.window_put,Tuple{P,I32,I32,F64,F64,F64,F64,I32},"i32",["i32","i32",fill("double",4)...,"i32"]),
    (:control_put,I.control_put,Tuple{P,I32,I32,I32,F64,F64,F64,F64,I32,I32},"i32",[fill("i32",3)...,fill("double",4)...,fill("i32",2)...]),
    (:hit,I.hit,Tuple{P,F64,F64},"i32",fill("double",2)),
    (:hit_window,I.hit_window,Tuple{P},"i32",String[]),
    (:focus_window,I.focus_window,Tuple{P},"i32",String[]),
    (:focus_control,I.focus_control,Tuple{P},"i32",String[]),
    (:focus_set,I.focus_set,Tuple{P,I32,I32},"i32",fill("i32",2)),
    (:focus_move,I.focus_move,Tuple{P,I32,I32},"i32",fill("i32",2)),
    (:get_i32,I.get_i32,Tuple{P,I32,I32,I32},"i32",fill("i32",3)),
    (:set_i32,I.set_i32,Tuple{P,I32,I32,I32,I32},"i32",fill("i32",4)),
    (:get_f64,I.get_f64,Tuple{P,I32,I32,I32},"double",fill("i32",3)),
    (:set_f64,I.set_f64,Tuple{P,I32,I32,I32,F64},"i32",[fill("i32",3)...,"double"]),
    (:pointer,I.pointer,Tuple{P,I32,I32,F64,F64,I32,I32},"i32",["i32","i32","double","double","i32","i32"]),
    (:key,I.key,Tuple{P,I32,I32,I32},"i32",fill("i32",3)),
    (:control_forget,I.control_forget,Tuple{P,I32,I32},"i32",fill("i32",2)),
    (:window_forget,I.window_forget,Tuple{P,I32},"i32",["i32"]),
    (:event_i32,I.event_i32,Tuple{P,I32},"i32",["i32"]),
    (:event_f64,I.event_f64,Tuple{P,I32},"double",["i32"]),
]
output=isempty(ARGS) ? joinpath(@__DIR__,"..","packages","VellumUI","assets","wasm","interaction-store.wasm") : abspath(only(ARGS))
compile_clock(output;definitions,pointer_offsets=(),base=4096,initial_memory=393216,max_memory=nothing)
println("Built Julia interaction store Wasm: ",output)
