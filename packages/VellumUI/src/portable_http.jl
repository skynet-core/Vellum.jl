module PortableHTTP
using ..BrowserWire
using ..PortablePanels
using ..PortableCanvasDemo

# httpPending is a retained PortableProperties projection owned by Wasm.
@inline is_pending(state::Int32) = num(state, :httpPending) != 0
@inline function set_pending!(state::Int32, pending::Bool)
    setprop(state, Val(:httpPending), pending ? Int32(6) : Int32(8))
    return nothing
end
@inline classify(hit::Int32,state::Int32)::Int32 = keyeq(hit,:key,Val(Symbol("app-http-send"))) ? Int32(1) : keyeq(hit,:key,Val(Symbol("app-http-random"))) ? Int32(2) : Int32(0)
@inline function bind(name::Val,a::Int32,b::Int32)
    f=module_handle(name)
    u=global_handle(Val(:undefined))
    v=call_handle(f,Val(:bind),u,a,b)
    release(f)
    release(u)
    v
end
@inline function bind(name::Val,a::Int32,b::Int32,c::Int32)
    f=module_handle(name)
    u=global_handle(Val(:undefined))
    v=call_handle(f,Val(:bind),u,a,b,c)
    release(f)
    release(u)
    v
end
@inline function invalidate_view(f::Int32)
    release(BrowserWire.invoke(f))
    nothing
end
@inline function text!(o::Int32,k::Val,v::Val)
    h=str(v)
    setprop(o,k,h)
    release(h)
    nothing
end
@inline function attach_callbacks(p::Int32,success::Int32,state::Int32,invalidate::Int32)
    next=call_handle(p,Val(:then),success)
    bad=bind(Val(:httpError),state,invalidate)
    release(call_handle(next,Val(:catch),bad))
    release(next)
    release(bad)
    nothing
end
@inline function request_failed!(state::Int32,invalidate::Int32,msg::Int32)
    prefix=str(Val(Symbol("Request failed: ")))
    s=call_handle(prefix,Val(:concat),msg)
    setprop(state,Val(:httpStatus),s)
    set_pending!(state,false)
    release(prefix)
    release(s)
    invalidate_view(invalidate)
    nothing
end
function httpError(state::Int32,invalidate::Int32,error::Int32)::Int32
    msg=handle(error,Val(:message))
    if msg==Int32(2) || msg==Int32(4)
        release(msg)
        f=global_handle(Val(:String))
        msg=BrowserWire.invoke(f,error)
        release(f)
    end
    request_failed!(state,invalidate,msg)
    release(msg)
    return keep(error)
end
function httpText(state::Int32,invalidate::Int32,body::Int32)::Int32
    start=number(0.0)
    limit=number(16384.0)
    text=call_handle(body,Val(:slice),start,limit)
    setprop(state,Val(:httpResult),text)
    set_pending!(state,false)
    release(start)
    release(limit)
    release(text)
    invalidate_view(invalidate)
    return keep(body)
end
function httpBitmap(state::Int32,host::Int32,invalidate::Int32,bitmap::Int32)::Int32
    w=num(bitmap,:width)
    h=num(bitmap,:height)
    if w<=0 || h<=0 || w*h>16777216
        release(call_handle(bitmap,Val(:close)))
        msg=str(Val(Symbol("Image dimensions exceed the display limit")))
        request_failed!(state,invalidate,msg)
        release(msg)
    else
        width=number(w)
        height=number(h)
        setprop(state,Val(:httpImageWidth),width)
        setprop(state,Val(:httpImageHeight),height)
        release(width)
        release(height)
        id=call_handle(host,Val(:registerImage),bitmap)
        setprop(state,Val(:httpImageId),id)
        release(id)
        set_pending!(state,false)
        invalidate_view(invalidate)
    end
    return keep(bitmap)
end
function httpBlob(state::Int32,host::Int32,invalidate::Int32,blob::Int32)::Int32
    if num(blob,:size)>33554432
        msg=str(Val(Symbol("Image response exceeds 32 MiB")))
        request_failed!(state,invalidate,msg)
        release(msg)
        return keep(blob)
    end
    f=global_handle(Val(:globalThis))
    p=call_handle(f,Val(:createImageBitmap),blob)
    cb=bind(Val(:httpBitmap),state,host,invalidate)
    attach_callbacks(p,cb,state,invalidate)
    release(f)
    release(p)
    release(cb)
    return keep(blob)
end
function httpResponse(state::Int32,host::Int32,invalidate::Int32,response::Int32)::Int32
    f=global_handle(Val(:String))
    code=handle(response,Val(:status))
    n=BrowserWire.invoke(f,code)
    prefix=str(Val(Symbol("HTTP ")))
    space=str(Val(Symbol(" ")))
    status=handle(response,Val(:statusText))
    with_code=call_handle(prefix,Val(:concat),n)
    with_space=call_handle(with_code,Val(:concat),space)
    status_text=call_handle(with_space,Val(:concat),status)
    setprop(state,Val(:httpStatus),status_text)
    release(f)
    release(code)
    release(n)
    release(prefix)
    release(space)
    release(status)
    release(with_code)
    release(with_space)
    release(status_text)
    headers=handle(response,Val(:headers))
    key=str(Val(Symbol("content-type")))
    mime=call_handle(headers,Val(:get),key)
    image=false
    if mime!=Int32(2) && mime!=Int32(4)
        trimmed=call_handle(mime,Val(:trim))
        lower=call_handle(trimmed,Val(:toLowerCase))
        release(trimmed)
        needle=str(Val(Symbol("image/")))
        test=call_handle(lower,Val(:startsWith),needle)
        image=valueof(test)!=0
        release(test)
        release(needle)
        release(lower)
    end
    release(mime)
    release(key)
    release(headers)
    p=call_handle(response,image ? Val(:blob) : Val(:text))
    cb=image ? bind(Val(:httpBlob),state,host,invalidate) : bind(Val(:httpText),state,invalidate)
    attach_callbacks(p,cb,state,invalidate)
    release(p)
    release(cb)
    return keep(response)
end
@inline function activate(state::Int32,host::Int32,invalidate::Int32,id::Int32)::Int32
    is_pending(state) && return Int32(1)
    id==2 && text!(state,Val(:httpUrl),Val(Symbol("https://picsum.photos/640")))
    raw = handle(state, Val(:httpUrl))
    constructor = global_handle(Val(:URL))
    valid = call_handle(constructor, Val(:canParse), raw)
    if valueof(valid) == 0
        message = str(Val(Symbol("enter an HTTP or HTTPS URL")))
        request_failed!(state, invalidate, message)
        release(message)
        release(valid)
        release(constructor)
        release(raw)
        return Int32(1)
    end
    release(valid)
    array = global_handle(Val(:Array))
    arguments = BrowserWire.invoke(array, raw)
    reflect = global_handle(Val(:Reflect))
    url = call_handle(reflect, Val(:construct), constructor, arguments)
    release(reflect)
    release(arguments)
    release(array)
    release(constructor)
    release(raw)
    if !(keyeq(url, :protocol, Val(Symbol("http:"))) || keyeq(url, :protocol, Val(Symbol("https:"))))
        message = str(Val(Symbol("enter an HTTP or HTTPS URL")))
        request_failed!(state, invalidate, message)
        release(message)
        release(url)
        return Int32(1)
    end
    set_pending!(state,true)
    text!(state,Val(:httpStatus),Val(Symbol("Loading…")))
    text!(state,Val(:httpResult),Val(Symbol("")))
    zero=number(0.0)
    setprop(state,Val(:httpImageId),zero)
    release(zero)
    release(call_handle(host,Val(:clearImages)))
    invalidate_view(invalidate)
    f=global_handle(Val(:globalThis))
    obj=global_handle(Val(:Object))
    opts=BrowserWire.invoke(obj)
    text!(opts,Val(:method),Val(:GET))
    text!(opts,Val(:credentials),Val(:omit))
    href=handle(url,Val(:href))
    p=call_handle(f,Val(:fetch),href,opts)
    release(href)
    release(obj)
    release(opts)
    cb=bind(Val(:httpResponse),state,host,invalidate)
    attach_callbacks(p,cb,state,invalidate)
    release(f)
    release(url)
    release(p)
    release(cb)
    return Int32(1)
end
# The painter and text input use borrowed browser handles; layout and selection
# of the output rows remain in Julia.
@inline function paint_text(painter::Int32, text::Int32, x::Float64, y::Float64,
                            size::Float64, color::Float64, width::Float64)
    hx=number(x); hy=number(y); hs=number(size); hc=number(color); hw=number(width)
    release(call_handle(painter,Val(:text),text,hx,hy,hs,hc,hw))
    release(hx); release(hy); release(hs); release(hc); release(hw)
    return nothing
end

@inline function value_hit(painter::Int32, key::Val, kind::Val, value::Int32,
                           label::Val, x::Float64, y::Float64, width::Float64, height::Float64)
    hk=str(key); ht=str(kind); hl=str(label)
    hx=number(x); hy=number(y); hw=number(width); hh=number(height)
    hit=call_handle(painter,Val(:hit),hk,ht,value,hl,hx,hy,hw,hh)
    release(hk); release(ht); release(hl); release(hx); release(hy); release(hw); release(hh)
    return hit
end

@inline function draw(p::Int32,state::Int32,width::Float64,height::Float64,scale::Float64)::Int32
    keyeq(state,:app,Val(:http)) || return Int32(0)
    left=num(state,:dockLeftPixels)
    bar=PortablePanels.toolbar_height()
    x=left+16scale
    y=bar+14scale
    w=max(1.0,width-left-32scale)
    h=max(1.0,height-y-16scale)
    field=max(80scale,min(600scale,w-160scale))
    colors=handle(p,Val(:c))
    background=num(colors,:bg); control=num(colors,:control); ink=num(colors,:text)
    white=num(colors,:white); muted=num(colors,:muted)
    release(colors)
    call_method(p,:rect,left,bar,width-left,height-bar,background)
    call_method(p,:text,Val(Symbol("HTTP GET")),x,y+22scale,20scale,ink,w)
    call_method(p,:text,Val(:URL),x,y+54scale,13scale,ink,45scale)
    call_method(p,:round,x+45scale,y+37scale,field,25scale,4scale,white)
    url=handle(state,Val(:httpUrl))
    if keyeq(state,:httpUrl,Val(Symbol("")))
        call_method(p,:text,Val(Symbol("https://example.com/")),x+50scale,y+54scale,13scale,muted,field-10scale)
    else
        paint_text(p,url,x+50scale,y+54scale,13scale,ink,field-10scale)
    end
    hit=value_hit(p,Val(Symbol("app-http-url")),Val(:text),url,Val(Symbol("HTTP URL")),x+45scale,y+37scale,field,25scale)
    field_name=str(Val(:httpUrl)); setprop(hit,Val(:appField),field_name)
    release(field_name); release(hit); release(url)

    pending=is_pending(state)
    for id in Int32(1):Int32(2)
        bx=id==1 ? x+52scale+field : x
        by=y+(id==1 ? 37scale : 68scale)
        bw=(id==1 ? 90.0 : 130.0)*scale
        call_method(p,:round,bx,by,bw,24scale,4scale,control)
        label=id==1 ? (pending ? Val(Symbol("Loading…")) : Val(Symbol("Send GET"))) : Val(Symbol("Random image"))
        call_method(p,:text,label,bx+6scale,by+16scale,13scale,ink,bw-12scale)
        key=id==1 ? Val(Symbol("app-http-send")) : Val(Symbol("app-http-random"))
        hit=PortableCanvasDemo.wire_hit(p,key,Val(:button),label,bx,by,bw,24scale)
        setprop(hit,Val(:disabled),pending ? Int32(6) : Int32(8))
        release(hit)
    end
    status=handle(state,Val(:httpStatus))
    paint_text(p,status,x,y+110scale,13scale,ink,w)
    hit=value_hit(p,Val(Symbol("app-http-status")),Val(:output),status,Val(Symbol("HTTP status")),x,y+93scale,w,20scale)
    release(hit); release(status)
    image_id=num(state,:httpImageId)
    if image_id>0
        image_w=num(state,:httpImageWidth); image_h=num(state,:httpImageHeight)
        available=max(0.0,h-125scale)
        fit=min(w/image_w,available/image_h)
        display_w=image_w*fit; display_h=image_h*fit
        call_method(p,:image,image_id,x+(w-display_w)/2,y+120scale,display_w,display_h)
        string=global_handle(Val(:String)); iw=number(image_w); ih=number(image_h)
        ws=BrowserWire.invoke(string,iw); hs=BrowserWire.invoke(string,ih); separator=str(Val(Symbol(" × ")))
        description=call_handle(ws,Val(:concat),separator,hs)
        hit=value_hit(p,Val(Symbol("app-http-image")),Val(:output),description,Val(Symbol("HTTP image")),x,y+115scale,w,max(1.0,available))
        release(hit); release(description); release(separator); release(ws); release(hs); release(iw); release(ih); release(string)
    else
        result=handle(state,Val(:httpResult))
        hit=value_hit(p,Val(Symbol("app-http-result")),Val(:output),result,Val(Symbol("HTTP response")),x,y+115scale,w,max(1.0,h-115scale))
        release(hit)
        newline=str(Val(Symbol("\n"))); rows=call_handle(result,Val(:split),newline)
        count=min(Int32(18),Base.unsafe_trunc(Int32,num(rows,:length)))
        for i in 0:count-1
            index=number(Float64(i)); row=call_handle(rows,Val(:at),index)
            paint_text(p,row,x,y+(134+i*17)*scale,12scale,ink,w)
            release(index); release(row)
        end
        release(rows); release(newline); release(result)
    end
    return Int32(1)
end

end
