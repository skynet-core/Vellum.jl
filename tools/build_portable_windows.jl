# Compile the same allocation-free Julia window transitions used by native
# callers to a no-import Wasm module. This is a development/build tool; the
# generated artifact is loaded directly by the runtime.
using VellumUI, InteractiveUtils

const FUNCTIONS = (
    ("vellum_window_hit", VellumUI.portable_window_hit, Tuple{Ptr{Float64},Float64,Float64}),
    ("vellum_window_viewport", VellumUI.portable_window_viewport!, Tuple{Ptr{Float64},Float64,Float64,Float64}),
    ("vellum_window_pointer", VellumUI.portable_window_pointer!, Tuple{Ptr{Float64},Int32,Int32,Float64,Float64,Int32,Int32}),
    ("vellum_window_command", VellumUI.portable_window_command!, Tuple{Ptr{Float64},Int32,Int32}),
    ("vellum_title_layout", VellumUI.portable_title_layout!, Tuple{Ptr{Float64},Int32,Float64,Float64,Float64,Float64,Float64,Float64}),
)

function compile_ir(name,f,signature)
    # raw=false strips Julia's safepoint prologue. Validate the raw function
    # first: these bounded kernels may contain no allocation or Julia calls.
    full=sprint(io->code_llvm(io,f,signature;raw=true,debuginfo=:none,dump_module=true))
    start=findfirst(r"(?m)^define .*@(?:\"julia_[^\"]+\"|julia_[^ (]+)\(",full)
    isnothing(start) && error("cannot find Julia LLVM function for $name")
    tail=SubString(full,first(start))
    stop=findfirst(r"(?m)^}\s*$",tail)
    isnothing(stop) && error("unterminated Julia LLVM function for $name")
    raw=String(SubString(tail,1,last(stop)))
    occursin(r"\b(alloca|invoke|landingpad)\b|@ijl_|@jl_|@j_[A-Za-z_]",raw) &&
        error("$name requires Julia runtime or stack allocation; refusing Wasm compilation")
    calls=collect(eachmatch(r"\bcall\b[^\n]*?@([A-Za-z_][A-Za-z0-9_.]*)",raw))
    all(m->startswith(m.captures[1],"llvm.") || m.captures[1]=="julia.safepoint",calls) ||
        error("$name contains a nonportable call")
    body=sprint(io->code_llvm(io,f,signature;raw=false,debuginfo=:none))
    names=collect(eachmatch(r"@(?:\"julia_[^\"]+\"|julia_[A-Za-z0-9_.]+)",body))
    length(names)==1 || error("$name references another Julia function")
    implementation="impl_"*name
    body=replace(body,only(names).match=>"@"*implementation;count=1)
    body=replace(body,r" #\d+ \{"=>" {")
    pointerabi=match(Regex("@"*implementation*raw"\((ptr|i64)\b"),body)
    isnothing(pointerabi) && error("unsupported Julia pointer ABI for $name")
    types=map(signature.parameters[2:end]) do type
        type===Int32 ? "i32" : type===Float64 ? "double" : error("unsupported argument type $type")
    end
    declarations=join((type*" %a"*string(i) for (i,type) in enumerate(types)),", ")
    values=join((type*" %a"*string(i) for (i,type) in enumerate(types)),", ")
    address=pointerabi.captures[1]=="ptr" ? "%base = inttoptr i32 %addr to ptr" : "%base = zext i32 %addr to i64"
    arguments=pointerabi.captures[1]*" %base"*(isempty(values) ? "" : ", "*values)
    wrapper="define i32 @"*name*"(i32 %addr"*(isempty(declarations) ? "" : ", "*declarations)*") {\n"*
            "  "*address*"\n  %result = call i32 @"*implementation*"("*arguments*")\n  ret i32 %result\n}\n"
    body *= "\n"*wrapper
    refs=Set(m.captures[1] for m in eachmatch(r"@(llvm\.[A-Za-z0-9_.]+)",body))
    declarations=Dict{String,String}()
    for line in split(full,'\n')
        matchline=match(r"^declare .*@(llvm\.[A-Za-z0-9_.]+)\(",line)
        isnothing(matchline) && continue
        declarations[matchline.captures[1]]=replace(line,r" #\d+\s*$"=>"")
    end
    all(haskey(declarations,ref) for ref in refs) || error("missing LLVM intrinsic declaration for $name")
    return body,Dict(ref=>declarations[ref] for ref in refs)
end

function build_portable_windows(path)
    clang=get(ENV,"VELLUM_WASM_CLANG",something(Sys.which("clang"),""))
    isempty(clang) && error("clang with the wasm32 target is required to rebuild the portable window kernel")
    bodies=String[]; declarations=Dict{String,String}()
    for (name,f,signature) in FUNCTIONS
        body,decls=compile_ir(name,f,signature)
        push!(bodies,body)
        for (key,value) in decls
            haskey(declarations,key) && declarations[key]!=value && error("incompatible LLVM intrinsic declarations for $key")
            declarations[key]=value
        end
    end
    mktempdir() do dir
        ir=joinpath(dir,"portable-windows.ll")
        write(ir,join(bodies,"\n")*"\n"*join([declarations[k] for k in sort!(collect(keys(declarations)))],"\n")*"\n")
        exports=["-Wl,--export="*name for (name,_,_) in FUNCTIONS]
        run(`$clang --target=wasm32-unknown-unknown -O2 -nostdlib -Wno-override-module -Wl,--no-entry -Wl,--export-memory $exports $ir -o $path`)
    end
    return path
end

if abspath(PROGRAM_FILE)==@__FILE__
    length(ARGS)==1 || error("usage: julia --project=public/playground tools/build_portable_windows.jl OUTPUT.wasm")
    build_portable_windows(abspath(only(ARGS)))
end
