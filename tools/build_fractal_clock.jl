# Compile allocation-free Julia clock functions to a standalone Wasm module.
# LLVM forwarding wrappers only bind the instance's linear-memory base and ABI.
using InteractiveUtils: code_llvm
include(joinpath(@__DIR__,"..","packages","VellumUI","src","fractal_clock_kernel.jl"))
const K = FractalClockKernel
const P = Ptr{UInt8}
const BASE = 262144
const defs = [
    (:get, K.clock_get, Tuple{P,Int32}, "double", ["i32"]),
    (:set, K.clock_set, Tuple{P,Int32,Float64}, "void", ["i32","double"]),
    (:tick, K.clock_tick, Tuple{P,Float64}, "void", ["double"]),
    (:time, K.clock_time, Tuple{P}, "double", String[]),
    (:reset, K.clock_reset, Tuple{P}, "void", String[]),
    (:drag, K.clock_drag, Tuple{P,Int32,Float64}, "void", ["i32","double"]),
    (:render, K.clock_render, Tuple{P,Float32,Float32,Float32,Float32}, "i32", fill("float",4)),
    (:generate, K.clock_generate, Tuple{P,Float64,Float32,Float32,Float32,Float32,Float32,Float32,Int32,Float32,Float32,Float32}, "i32", ["double",fill("float",6)...,"i32",fill("float",3)...]),
    (:level_start, K.clock_level_start, Tuple{P,Int32}, "i32", ["i32"]),
    (:level_length, K.clock_level_length, Tuple{P,Int32}, "i32", ["i32"]),
    (:level_color, K.clock_level_color, Tuple{P,Int32}, "i32", ["i32"]),
]
function compile_clock(output; definitions=defs,pointer_offsets=(:mesh_ptr=>K.MESH,), base=BASE, initial_memory=16777216, max_memory=16777216)
    mktempdir() do dir
        objects=String[]
        base_types=Dict{Symbol,String}()
        for (name,fn,signature,ret,args) in definitions
            llvm=sprint(io->code_llvm(io,fn,signature;raw=false,debuginfo=:none,dump_module=true))
            matches=collect(eachmatch(r"(?ms)^define [^\n]*@julia_[^\n]*\n.*?^\}",llvm))
            isempty(matches) && error("Julia emitted no leaf for $name")
            body=matches[1].match
            symbol=only(match(r"@julia_[^ (]+",body).match for _ in 1:1)
            body=replace(body,symbol=>"@clock_impl_"*String(name))
            body=replace(body,r" #\d+(?= \{)"=>"")
            base_match=match(r"@clock_impl_[A-Za-z0-9_]+\((ptr|i64)\b",body)
            isnothing(base_match) && error("unsupported Julia pointer ABI for $name")
            base_types[name]=base_match.captures[1]
            occursin(r"@\"",body) && error("$name references a Julia-owned global")
            refs=Set(m.match for m in eachmatch(r"@[A-Za-z_][A-Za-z0-9_.!]*",body))
            allowed=Set(["@clock_impl_"*String(name)])
            all(r->r in allowed || startswith(r,"@llvm."),refs) || error("$name depends on the Julia runtime: $(collect(setdiff(refs,allowed)))")
            occursin(r"\b(invoke|alloca|gcstack)\b",body) && error("$name is outside the allocation-free Wasm profile")
            declarations=String[]
            for line in split(llvm,'\n')
                startswith(line,"declare ") && occursin("@llvm.",line) || continue
                push!(declarations,replace(line,r" #\d+$"=>""))
            end
            path=joinpath(dir,String(name)*".ll")
            write(path,"target triple = \"wasm32-unknown-unknown\"\n",body,"\n",join(declarations,"\n"),"\n")
            obj=joinpath(dir,String(name)*".o")
            run(`llc -mtriple=wasm32-unknown-unknown -mattr=+simd128,+bulk-memory -filetype=obj $path -o $obj`)
            push!(objects,obj)
        end
        io=IOBuffer();println(io,"target triple = \"wasm32-unknown-unknown\"")
        for (name,_,_,ret,args) in definitions
            impl="@clock_impl_"*String(name)
            base_type=base_types[name]
            println(io,"declare ",ret," ",impl,"(",base_type,join((", "*t for t in args)),")")
            params=join((t*" %a"*string(i) for (i,t) in enumerate(args)),", ")
            passed=join((", "*t*" %a"*string(i) for (i,t) in enumerate(args)))
            println(io,"define ",ret," @",name,"(",params,") {")
            base_arg=base_type=="ptr" ? "ptr inttoptr (i32 "*string(base)*" to ptr)" : "i64 "*string(base)
            call="call "*ret*" "*impl*"("*base_arg*passed*")"
            if ret=="void"
                println(io,"  ",call,"\n  ret void")
            else
                println(io,"  %result = ",call,"\n  ret ",ret," %result")
            end
            println(io,"}")
        end
        for (name,offset) in pointer_offsets
            println(io,"define i32 @",name,"() { ret i32 ",base+Int(offset)," }")
        end
        wrappers=joinpath(dir,"wrappers.ll");write(wrappers,String(take!(io)))
        obj=joinpath(dir,"wrappers.o");run(`llc -mtriple=wasm32-unknown-unknown -filetype=obj $wrappers -o $obj`);push!(objects,obj)
        exports=["--export="*String(d[1]) for d in definitions];append!(exports,["--export="*String(name) for (name,_) in pointer_offsets])
        memory_flags=["--initial-memory="*string(initial_memory)]
        isnothing(max_memory) || push!(memory_flags,"--max-memory="*string(max_memory))
        run(`wasm-ld --fatal-warnings --no-entry --export-memory $memory_flags $exports $objects -o $output`)
    end
    return output
end
if abspath(PROGRAM_FILE)==@__FILE__
    output=length(ARGS)==0 ? joinpath(@__DIR__,"..","packages","VellumUI","assets","wasm","fractal-clock.wasm") : abspath(only(ARGS))
    compile_clock(output)
    println("Built Julia Fractal Clock Wasm: ",output)
end
