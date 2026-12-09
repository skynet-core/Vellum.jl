"""Mount mutable fields of serialized consumer widgets in Wasm before the host starts."""
module PortableWidgetProperties
using ..BrowserWire
import ..PortableProperties as Props
import ..PortableWidgetRegistry as Registry

@inline function field!(owner::Int32,object::Int32,field::Val,row::Int32,fieldid::Int32,nullable::Bool=false)
    k=str(field)
    value=BrowserWire.foreign(Val(:_emval_get_property),Int32,owner,k)
    kind=Props.kindof(value)
    if kind!=0 || nullable
        kind==0 && (kind=Props.EXTERNAL)
        Props.adopt!(owner,k,value,kind,object)
        Registry.setslot!(row,fieldid,Props.total())
    end
    release(value)
    release(k)
end

# These are the editable fields of browser_widgets. Captions, ranges and
# dependency lists are immutable widget configuration.
@inline @generated function widget!(owner::Int32,object::Int32,row::Int32)
    fields=(:text,:anchor,:caret,:number,:draft,:open,:select,:index,:dark,
            :selected,:checked,:count,:enabled)
    Expr(:block, (:(field!(owner,object,Val($(QuoteNode(key))),row,Int32($i))) for (i,key) in enumerate(fields))..., nothing)
end

@inline function rows!(rows::Int32,object::Int32,win::Int32,workspace::Int32=Int32(0))
    rows<=4 && return
    count=Base.unsafe_trunc(Int32,num(rows,:length))
    active=Int32(0)
    for i in Int32(0):count-Int32(1)
        index=number(Float64(i))
        row=BrowserWire.foreign(Val(:_emval_get_property),Int32,rows,index)
        record=Registry.add!(win,i)
        widget!(row,object,record)
        if workspace>8 && keyeq(row,:kind,Val(:tab))
            if active==0
                field!(workspace,object,Val(:active),record,Int32(18))
                active=Registry.slot(record,Int32(18))
            else
                Registry.setslot!(record,Int32(18),active)
            end
        end
        table=handle(row,Val(:state))
        if table>8
            field!(table,object,Val(:count),record,Int32(14))
            field!(table,object,Val(:first_row),record,Int32(15))
            field!(table,object,Val(:selected),record,Int32(16),true)
            field!(table,object,Val(:reversed),record,Int32(17))
            field!(table,object,Val(:width),record,Int32(18))
        end
        release(table); release(row); release(index)
    end
end

@inline function body!(body::Int32,object::Int32,win::Int32)
    if body>8 && !Props.wire(Val(:_emval_is_string),body)
        field!(body,object,Val(:focus),Int32(-1),Int32(1))
        widgets=handle(body,Val(:widgets))
        workspace=handle(body,Val(:workspace))
        rows!(widgets,object,win,workspace)
        release(workspace); release(widgets)
    end
end

function widgetHost(driver::Int32,host::Int32)::Int32
    config=handle(host,Val(:config)); object=global_handle(Val(:Object))
    Registry.reset!()
    rows=handle(config,Val(:widgets))
    panelname=str(Val(:__panel));rows!(rows,object,panelname);release(panelname)
    release(rows)
    windows=handle(config,Val(:extraWindows))
    if windows>4
        count=Base.unsafe_trunc(Int32,num(windows,:length))
        for i in Int32(0):count-Int32(1)
            index=number(Float64(i))
            window=BrowserWire.foreign(Val(:_emval_get_property),Int32,windows,index)
            body=handle(window,Val(:body))
            name=handle(window,Val(:key));body!(body,object,name);release(name)
            release(body); release(window); release(index)
        end
    end
    release(windows); release(object); release(config)
    return BrowserWire.invoke(driver,host)
end

function bindWidgets(driver::Int32)::Int32
    return Props.bindid(Val(:widgetHost),driver)
end
end
