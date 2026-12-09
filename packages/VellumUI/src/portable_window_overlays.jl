# Browser platform resources for controls still using a semantic or editing
# overlay. Floating windows themselves have no element. The window reducer
# supplies all coordinates, visible regions and stacking for the projections.
const OVERLAY_FOCUS = Int32(13_898_960)
@inline overlay_header()=Ptr{Int32}(UInt(reinterpret(UInt32,workspace()))+UInt(OVERLAY_FOCUS))
@inline overlay_handles()=Ptr{Int32}(UInt(reinterpret(UInt32,unsafe_load(overlay_header()))))

@inline function reset_overlay_focus!(n::Int32)
    header=overlay_header()
    oldcount=unsafe_load(header,2)
    old=overlay_handles()
    for i in Int32(1):oldcount
        h=unsafe_load(old,i)
        h!=0 && release(h)
    end
    if n>unsafe_load(header,3)
        address=BrowserWire.foreign(Val(:wire_resize_slots),Int32,unsafe_load(header),Int32(4)*n)
        unsafe_store!(header,address)
        unsafe_store!(header,n,3)
    end
    entries=overlay_handles()
    for i in Int32(1):n
        unsafe_store!(entries,Int32(0),i)
    end
    unsafe_store!(header,n,2)
    return nothing
end

@inline function overlay_id(win::Int32)
    win<=8 && return Int32(0)
    value=num(win,:interactionId)
    return 1<=value<=unsafe_load(overlay_header(),2) ? Base.unsafe_trunc(Int32,value) : Int32(0)
end

function overlayFocus(win::Int32,element::Int32)::Int32
    id=overlay_id(win)
    id==0 && return Int32(2)
    ptr=overlay_handles()
    previous=unsafe_load(ptr,id)
    unsafe_store!(ptr,keep(element),id)
    previous!=0 && release(previous)
    return Int32(2)
end

function overlayLastFocus(win::Int32)::Int32
    id=overlay_id(win)
    id==0 && return Int32(2)
    h=unsafe_load(overlay_handles(),id)
    return h==0 ? Int32(2) : keep(h)
end

@inline function windows_visible(state::Int32,stage::Int32)
    return num(state,:demo)!=1 || (keyeq(state,:app,Val(:demos)) &&
        (num(state,:welcome)!=1 || num(stage,:clientWidth)>=840))
end

function overlayEventWindow(manager::Int32,state::Int32,stage::Int32,event::Int32)::Int32
    windows_visible(state,stage) || return Int32(2)
    x=num(event,:clientX); y=num(event,:clientY)
    if !isfinite(x) || !isfinite(y) || (x==0 && y==0 && num(event,:detail)==0)
        # Keyboard activation of a platform control has no pointer coordinates.
        target=handle(event,Val(:target))
        handles=overlay_handles()
        for i in Int32(1):unsafe_load(overlay_header(),2)
            h=unsafe_load(handles,i)
            if h!=0 && (BrowserWire.foreign(Val(:_emval_strictly_equals),Int32,h,target)&1)!=0
                release(target)
                return window(manager,i)
            end
        end
        release(target)
        return Int32(2)
    end
    rect=call_handle(stage,Val(:getBoundingClientRect))
    x-=num(rect,:left); y-=num(rect,:top)
    release(rect)
    return window(manager,portable_window_hit(wmstate(),x,y))
end

function overlayEventIn(manager::Int32,state::Int32,stage::Int32,event::Int32,key::Int32)::Int32
    win=@inline overlayEventWindow(manager,state,stage,event)
    win<=4 && return Int32(8)
    name=handle(win,Val(:key))
    same=BrowserWire.foreign(Val(:_emval_strictly_equals),Int32,name,key)
    release(name); release(win)
    return (same&1)!=0 ? Int32(6) : Int32(8)
end

@inline function css_length!(style::Int32,key::Val,v::Float64)
    n=number(v)
    digits=call_handle(n,Val(:toString)); px=str(Val(:px))
    value=call_handle(digits,Val(:concat),px)
    setprop(style,key,value)
    release(value); release(px); release(digits); release(n)
end

# The next x/y edges partition a partially obscured control into disjoint
# rectangles. An SVG path made of these rectangles clips both native painting
# and pointer delivery, including where two higher windows overlap.
@inline function window_edges(p,i)
    b=pw_base(i); x=pw_load(p,b+2); y=pw_load(p,b+3)
    return x,y,x+pw_load(p,b+4),y+pw_visible_h(p,b,pw_flags(p,b))
end
@inline function above(p,i,z)
    b=pw_base(i)
    (pw_flags(p,b)&1)!=0 && pw_load(p,b+6)>z
end
@inline function add_path_rect(path::Int32,l::Float64,t::Float64,r::Float64,b::Float64)
    m=str(Val(:M)); space=str(Val(Symbol(" "))); h=str(Val(:H)); v=str(Val(:V)); close=str(Val(:Z))
    left=number(l); top=number(t); right=number(r); bottom=number(b)
    piece=call_handle(path,Val(:concat),m,left,space,top,h,right,v,bottom,h,left,close)
    release(m); release(space); release(h); release(v); release(close)
    release(left); release(top); release(right); release(bottom); release(path)
    return piece
end

@inline function visible_clip(p,n::Int32,z::Float64,l::Float64,t::Float64,r::Float64,b::Float64)
    intersects=false
    for i in Int32(1):n
        above(p,i,z) || continue
        a,c,d,e=window_edges(p,i)
        if a<=l && c<=t && d>=r && e>=b
            return str(Val(Symbol("inset(50%)")))
        end
        intersects |= l<d && a<r && t<e && c<b
    end
    intersects || return str(Val(:none))
    path=str(Val(Symbol("path('")))
    x=l
    drawn=false
    while x<r
        nextx=r
        for i in Int32(1):n
            above(p,i,z) || continue
            a,c,d,e=window_edges(p,i)
            c<b && t<e || continue
            x<a<nextx && (nextx=a)
            x<d<nextx && (nextx=d)
        end
        y=t
        while y<b
            nexty=b; hidden=false
            for i in Int32(1):n
                above(p,i,z) || continue
                a,c,d,e=window_edges(p,i)
                a<=x<d || continue
                hidden |= c<=y<e
                y<c<nexty && (nexty=c)
                y<e<nexty && (nexty=e)
            end
            if !hidden
                path=add_path_rect(path,x-l,y-t,nextx-l,nexty-t)
                drawn=true
            end
            y=nexty
        end
        x=nextx
    end
    if !drawn
        release(path)
        return str(Val(Symbol("inset(50%)")))
    end
    suffix=str(Val(Symbol("')")))
    result=call_handle(path,Val(:concat),suffix)
    release(path); release(suffix)
    return result
end

function overlayPlace(win::Int32,state::Int32,stage::Int32,hit::Int32,el::Int32)::Int32
    id=overlay_id(win); p=wmstate()
    l=num(hit,:x); t=num(hit,:y); w=max(0.0,num(hit,:w)); h=max(0.0,num(hit,:h))
    style=handle(el,Val(:style))
    css_length!(style,Val(:left),l); css_length!(style,Val(:top),t)
    css_length!(style,Val(:width),w); css_length!(style,Val(:height),h)
    z=id==0 ? 0.0 : pw_load(p,pw_base(id)+6)
    rank=number(z); setprop(style,Val(:zIndex),rank); release(rank)
    n=windows_visible(state,stage) ? pw_int(pw_load(p,4)) : Int32(0)
    clip=visible_clip(p,n,z,l,t,l+w,t+h)
    setprop(style,Val(:clipPath),clip)
    release(clip); release(style)
    return Int32(2)
end
