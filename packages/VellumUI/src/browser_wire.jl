"""Stock Embind handle and scalar ABI used by Julia code compiled to Wasm.

Julia callers own each returned object handle. Arguments are borrowed for the
duration of a call. Browser strings here are link-time constants.
"""
module BrowserWire
export workspace, handle, setprop, valueof, number, str, release, keep, call_handle,
       invoke, global_handle, module_handle, setindex_handle, keyeq, num, child,
       call_method, now_ms, submit_mesh

# Declare calls in LLVM directly so these resolve at static link time.
@generated function foreign(::Val{name}, ::Type{R}, args::Vararg{Any,N}) where {name,R,N}
    abi(T) = T === Int32 ? "i32" : T === Float64 ? "double" : T === Nothing ? "void" : error("wire type $T")
    ret = abi(R)
    types = abi.(args)
    decl = join(types, ", ")
    params = join((t * " %" * string(i-1) for (i,t) in enumerate(types)), ", ")
    expr = "call $ret @$name($params)"
    body = R === Nothing ? "$expr\nret void" : "%result = $expr\nret $ret %result"
    ir = "declare $ret @$name($decl)\ndefine $ret @entry($decl) {\n$body\n}"
    tupletype = Tuple{args...}
    return :(Base.llvmcall(($ir,"entry"),$R,$tupletype,$((:(args[$i]) for i in 1:N)...)))
end

@generated function address(::Val{name}) where name
    fn = Symbol("wire_string_", bytes2hex(codeunits(String(name))))
    return :(foreign(Val($(QuoteNode(fn))), Int32))
end
@generated function str(key::Val{name}) where name
    text = String(name)
    isascii(text) && return :(foreign(Val(:_emval_new_cstring),Int32,address(key)))
    label = Symbol("wire_wide_",bytes2hex(codeunits(text)))
    return :(foreign(Val(:wire_copy_text),Int32,foreign(Val($(QuoteNode(label))),Int32)))
end
@inline release(h::Int32) = foreign(Val(:_emval_decref),Nothing,h)
@inline keep(h::Int32) = (foreign(Val(:_emval_incref),Nothing,h); h)
@inline global_handle(k::Val) = foreign(Val(:_emval_get_global),Int32,address(k))
@inline module_handle(k::Val) = foreign(Val(:_emval_get_module_property),Int32,address(k))
@inline function handle(obj::Int32, k::Val)
    key = str(k)
    val = foreign(Val(:_emval_get_property),Int32,obj,key)
    release(key)
    return val
end
@inline function setprop(obj::Int32,k::Val,val::Int32)
    key = str(k)
    foreign(Val(:_emval_set_property),Nothing,obj,key,val)
    release(key)
end
@inline function setindex_handle(obj::Int32,i::Int32,val::Int32)
    index = number(Float64(i))
    foreign(Val(:_emval_set_property),Nothing,obj,index,val)
    release(index)
end
@inline number(v::Float64) = foreign(Val(:wire_number),Int32,v)
@inline valueof(h::Int32) = foreign(Val(:wire_value),Float64,h)
@inline workspace() = foreign(Val(:wire_workspace),Int32)
@inline now_ms() = foreign(Val(:emscripten_get_now),Float64)
@inline child(obj::Int32,k::Symbol) = handle(obj,Val(k))
@inline function num(obj::Int32,k::Symbol)
    h = child(obj,k)
    v = valueof(h)
    release(h)
    return v
end
@inline function keyeq(obj::Int32,k::Symbol,expected::Val)
    h = child(obj,k)
    s = str(expected)
    equal = foreign(Val(:_emval_strictly_equals),Int32,h,s)
    release(h)
    release(s)
    return (equal & 1) != 0
end
@generated function call_handle(obj::Int32,k::Val,args::Vararg{Int32,N}) where N
    fn=Symbol("wire_method_",N)
    :(foreign(Val($(QuoteNode(fn))), Int32, obj,address(k),args...))
end
@generated function invoke(obj::Int32,args::Vararg{Int32,N}) where N
    fn=Symbol("wire_invoke_",N)
    :(foreign(Val($(QuoteNode(fn))), Int32, obj,Int32(0),args...))
end
@inline owned_arg(x::Float64) = number(x)
@inline owned_arg(x::Val) = str(x)
@inline @generated function release_args(hs::T) where {T<:Tuple}
    Expr(:block, (:(release(hs[$i])) for i in 1:fieldcount(T))..., nothing)
end

# Rectangle fills cross this boundary for each run in a rasterized icon.
# An Embind scalar signature passes all five numbers in one call.
@inline function call_method(obj::Int32, k::Symbol, x::Float64, y::Float64,
                             width::Float64, height::Float64, color::Float64)
    release(foreign(Val(:wire_method_5double), Int32, obj, address(Val(k)), x, y, width, height, color))
    return nothing
end

@inline function call_method(obj::Int32,k::Symbol,args...)
    hs = map(owned_arg,args)
    release(call_handle(obj,Val(k),hs...))
    release_args(hs)
end

@inline function submit_mesh(p::Int32,ptr::Int32,n::Int32,color::Int32,alpha::Int32,additive::Int32)
    heap = module_handle(Val(:HEAPF32))
    start = number(Float64(ptr >>> 2))
    stop = number(Float64((ptr >>> 2) + n))
    mesh = call_handle(heap,Val(:subarray),start,stop)
    release(heap)
    release(start)
    release(stop)
    rgb = number(Float64(color))
    a = number(Float64(alpha))
    add = number(Float64(additive))
    setprop(mesh,Val(:vellumRGB),rgb)
    setprop(mesh,Val(:vellumAlpha),a)
    setprop(mesh,Val(:vellumAdditive),add)
    release(call_handle(p,Val(:mesh),mesh,add))
    release(rgb)
    release(a)
    release(add)
    release(mesh)
end
end
