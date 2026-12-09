"""Julia-owned markers for isolated compositing in the existing Vellum surface."""
module PortableGroups
using ..BrowserWire

@inline function numeric(object::Int32, key::Val)::Float64
    value=handle(object,key); result=valueof(value); release(value); result
end
@inline function setnumber(object::Int32,key::Val,value::Float64)
    boxed=number(value);setprop(object,key,boxed);release(boxed);nothing
end
@generated function zero_row(row::Int32)
    keys=(:x,:y,:w,:h,:color,:tx,:ty,:px,:ink,:limit,:mono,:shadow,:roundflag,:cx,:cy,:cw,:ch,:imageid,:meshColor)
    Expr(:block, (:(setnumber(row,Val($(QuoteNode(k))),0.0)) for k in keys)..., :(nothing))
end
@inline function marker(kind::Int32,alpha::Float64)::Int32
    ctor=global_handle(Val(:Object)); row=BrowserWire.invoke(ctor); release(ctor)
    # A one-element view is sufficient to route this otherwise empty row through
    # runtime_mesh; the surface consumes its tag before submitting any geometry.
    heap=module_handle(Val(:HEAPF32)); start=number(Float64((workspace()+Int32(13_899_512)) >>> 2)); stop=number(Float64((workspace()+Int32(13_899_512)) >>> 2)+1.0)
    mesh=call_handle(heap,Val(:subarray),start,stop);release(heap);release(start);release(stop)
    setnumber(mesh,Val(:vellumGroupKind),Float64(kind));setnumber(mesh,Val(:vellumGroupAlpha),alpha)
    setprop(row,Val(:mesh),mesh);release(mesh)
    @inline zero_row(row)
    empty=str(Val(Symbol("")));setprop(row,Val(:text),empty);release(empty)
    return row
end

"""Consume tagged runtime meshes as surface push/pop commands; return 0 for ordinary meshes."""
@inline function emit_marker(emit::Int32,item::Int32,mesh::Int32,unit::Int32)::Int32
    kind=numeric(mesh,Val(:vellumGroupKind))
    if kind==1.0
        setnumber(item,Val(:alpha),numeric(mesh,Val(:vellumGroupAlpha)))
        tag=str(Val(:push));setprop(item,Val(:kind),tag);release(tag)
    elseif kind==2.0
        setprop(item,Val(:mesh),unit)
        setprop(item,Val(:clipped),Int32(8));setprop(item,Val(:dynamicMesh),Int32(8))
        setprop(item,Val(:additive),Int32(8));setprop(item,Val(:solid),Int32(2))
        tag=str(Val(:pop));setprop(item,Val(:kind),tag);release(tag)
    else
        return Int32(0)
    end
    result=BrowserWire.invoke(emit,item);release(result)
    return Int32(1)
end
end
