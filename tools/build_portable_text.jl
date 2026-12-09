# Build the portable Julia UTF-16 editing state as a no-import Wasm module.
include(joinpath(@__DIR__,"..","packages","VellumUI","src","portable_text_model.jl"))
include(joinpath(@__DIR__,"build_portable_windows.jl"))
@inline text_address(i::Int32) = Ptr{UInt16}(UInt(reinterpret(UInt32,i)))
text_replace_wasm(p::Ptr{UInt8},a::Int32,b::Int32,src::Int32,n::Int32) = portable_text_replace!(p,a,b,text_address(src),n)
text_update_wasm(p::Ptr{UInt8},src::Int32,n::Int32) = portable_text_composition_update!(p,text_address(src),n)
const TEXT_FUNCTIONS=(
    ("text_init",portable_text_init!,Tuple{Ptr{UInt8},Int32,Int32}),
    ("text_select",portable_text_select!,Tuple{Ptr{UInt8},Int32,Int32}),
    ("text_replace",text_replace_wasm,Tuple{Ptr{UInt8},Int32,Int32,Int32,Int32}),
    ("text_composition_begin",portable_text_composition_begin!,Tuple{Ptr{UInt8}}),
    ("text_composition_update",text_update_wasm,Tuple{Ptr{UInt8},Int32,Int32}),
    ("text_composition_end",portable_text_composition_end!,Tuple{Ptr{UInt8},Int32}),
    ("text_history",portable_text_history!,Tuple{Ptr{UInt8},Int32}),
)
function build_portable_text(path)
    clang=get(ENV,"VELLUM_WASM_CLANG",something(Sys.which("clang"),"")); isempty(clang) && error("clang required")
    bodies=String[]; declarations=Dict{String,String}()
    for (name,f,signature) in TEXT_FUNCTIONS
        body,decls=compile_ir(name,f,signature); push!(bodies,body); merge!(declarations,decls)
    end
    mktempdir() do dir
        ir=joinpath(dir,"portable-text.ll")
        write(ir,join(bodies,"\n")*"\n"*join([declarations[k] for k in sort!(collect(keys(declarations)))],"\n")*"\n")
        exports=["-Wl,--export="*name for (name,_,_) in TEXT_FUNCTIONS]
        run(`$clang --target=wasm32-unknown-unknown -msimd128 -O2 -nostdlib -Wno-override-module -Wl,--no-entry -Wl,--export-memory $exports $ir -o $path`)
    end
    path
end
if abspath(PROGRAM_FILE)==@__FILE__
    length(ARGS)==1 || error("usage: julia --project=public/playground tools/build_portable_text.jl OUTPUT.wasm")
    build_portable_text(abspath(only(ARGS)))
end
