# Standard Wasm C API values contain a kind byte, alignment padding and one
# 64-bit numeric payload; no imports, callbacks or reference values are used.
struct WindowWasmValue
    kind::UInt64
    bits::UInt64
end
window_i32(x::Integer)=WindowWasmValue(0,UInt64(reinterpret(UInt32,Int32(x))))
window_f32(x::Float32)=WindowWasmValue(2,UInt64(reinterpret(UInt32,x)))
window_f64(x::Real)=WindowWasmValue(3,reinterpret(UInt64,Float64(x)))

function with_window_wasm(f,bytes)
    Libdl.dlopen(Vellum._wasmtime_library()) do lib
        symbol(name)=Libdl.dlsym(lib,name)
        engine=ccall(symbol(:wasm_engine_new),Ptr{Cvoid},())
        store=ccall(symbol(:wasm_store_new),Ptr{Cvoid},(Ptr{Cvoid},),engine)
        moduleptr=C_NULL; instance=C_NULL
        imports=Ref(Vellum._WasmBytes(0,C_NULL)); exports=Ref(Vellum._WasmBytes(0,C_NULL)); types=Ref(Vellum._WasmBytes(0,C_NULL))
        try
            binary=Ref(Vellum._WasmBytes(length(bytes),pointer(bytes)))
            moduleptr=GC.@preserve bytes ccall(symbol(:wasm_module_new),Ptr{Cvoid},(Ptr{Cvoid},Ref{Vellum._WasmBytes}),store,binary)
            moduleptr==C_NULL && error("Wasmtime rejected the compiled Julia window module")
            ccall(symbol(:wasm_module_imports),Cvoid,(Ptr{Cvoid},Ref{Vellum._WasmBytes}),moduleptr,imports)
            @test imports[].size==0
            trap=Ref{Ptr{Cvoid}}(C_NULL); empty=Ref(Vellum._WasmBytes(0,C_NULL))
            instance=ccall(symbol(:wasm_instance_new),Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid},Ref{Vellum._WasmBytes},Ref{Ptr{Cvoid}}),store,moduleptr,empty,trap)
            instance!=C_NULL && trap[]==C_NULL || error("Wasmtime could not instantiate the window module")
            ccall(symbol(:wasm_instance_exports),Cvoid,(Ptr{Cvoid},Ref{Vellum._WasmBytes}),instance,exports)
            ccall(symbol(:wasm_module_exports),Cvoid,(Ptr{Cvoid},Ref{Vellum._WasmBytes}),moduleptr,types)
            externs=unsafe_wrap(Vector{Ptr{Cvoid}},Ptr{Ptr{Cvoid}}(exports[].data),exports[].size)
            definitions=unsafe_wrap(Vector{Ptr{Cvoid}},Ptr{Ptr{Cvoid}}(types[].data),types[].size)
            names=map(definitions) do definition
                ptr=ccall(symbol(:wasm_exporttype_name),Ptr{Vellum._WasmBytes},(Ptr{Cvoid},),definition)
                value=unsafe_load(ptr); unsafe_string(value.data,value.size)
            end
            function item(name)
                index=findfirst(==(name),names)
                isnothing(index) && error("missing Wasm export $name")
                return externs[index]
            end
            memory=ccall(symbol(:wasm_extern_as_memory),Ptr{Cvoid},(Ptr{Cvoid},),item("memory"))
            @test memory!=C_NULL
            base=ccall(symbol(:wasm_memory_data),Ptr{UInt8},(Ptr{Cvoid},),memory)
            capacity=ccall(symbol(:wasm_memory_data_size),Csize_t,(Ptr{Cvoid},),memory)
            @test capacity>=8192
            function invoke(name,args...)
                func=ccall(symbol(:wasm_extern_as_func),Ptr{Cvoid},(Ptr{Cvoid},),item(name))
                @test func!=C_NULL
                arguments=WindowWasmValue[a isa Integer ? window_i32(a) : a isa Float32 ? window_f32(a) : window_f64(a) for a in args]
                results=WindowWasmValue[WindowWasmValue(0,0)]
                GC.@preserve arguments results begin
                    input=Ref(Vellum._WasmBytes(length(arguments),Ptr{UInt8}(pointer(arguments))))
                    output=Ref(Vellum._WasmBytes(1,Ptr{UInt8}(pointer(results))))
                    trap=ccall(symbol(:wasm_func_call),Ptr{Cvoid},(Ptr{Cvoid},Ref{Vellum._WasmBytes},Ref{Vellum._WasmBytes}),func,input,output)
                    trap==C_NULL || error("Wasm window reducer trapped")
                end
                return reinterpret(Int32,UInt32(results[1].bits & 0xffffffff))
            end
            f(base,invoke)
        finally
            ccall(symbol(:wasm_exporttype_vec_delete),Cvoid,(Ref{Vellum._WasmBytes},),types)
            ccall(symbol(:wasm_extern_vec_delete),Cvoid,(Ref{Vellum._WasmBytes},),exports)
            ccall(symbol(:wasm_importtype_vec_delete),Cvoid,(Ref{Vellum._WasmBytes},),imports)
            instance==C_NULL || ccall(symbol(:wasm_instance_delete),Cvoid,(Ptr{Cvoid},),instance)
            moduleptr==C_NULL || ccall(symbol(:wasm_module_delete),Cvoid,(Ptr{Cvoid},),moduleptr)
            ccall(symbol(:wasm_store_delete),Cvoid,(Ptr{Cvoid},),store)
            ccall(symbol(:wasm_engine_delete),Cvoid,(Ptr{Cvoid},),engine)
        end
    end
end

