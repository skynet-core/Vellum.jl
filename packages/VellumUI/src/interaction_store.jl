# Built from interaction_store_kernel.jl by tools/build_interaction_store.jl.
interaction_store_wasm() = read(joinpath(@__DIR__,"..","assets","wasm","interaction-store.wasm"))
