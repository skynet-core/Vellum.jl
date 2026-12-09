"""Geometry, input and painting for the desktop docks and nested Panels example."""
module PortablePanels
using ..BrowserWire
import ..PortableWindowManager as WM
import ..PortableSettings as S
import ..PortableToolbar

# Values are stored as Float64 so layout and gesture snapshots use the same
# units as window geometry. ID zero leaves the event available for other UI.
const ACTIVE=1; const ORIGIN=2; const ORIGINAL=3; const MINIMUM=4; const MAXIMUM=5
const LEFT=6; const RIGHT=7; const TOP=8; const INNER_LEFT=9; const INNER_RIGHT=10
const SCALE=11; const LEFT_PX=12; const RIGHT_PX=13; const WIDTH=14
const PANEL_WINDOW=15; const BODY_X=16; const BODY_Y=17; const BODY_W=18; const BODY_H=19
const TOP_PX=20; const INNER_LEFT_PX=21; const INNER_RIGHT_PX=22; const DOCK_DEMO=23
const SHOW_TOP=24; const SHOW_LEFT=25; const SHOW_RIGHT=26; const SHOW_BACKEND=27
const TOOLBAR_HEIGHT=28
@inline mem()=Ptr{Float64}(UInt(reinterpret(UInt32,BrowserWire.foreign(Val(:wire_panel_layout),Int32))))
@inline readslot(i::Integer)=unsafe_load(mem(),i)
@inline write!(i::Integer,v::Real)=(unsafe_store!(mem(),Float64(v),i);nothing)
@inline capture_part()=Base.unsafe_trunc(Int32,readslot(ACTIVE))
@inline function init!()
    if readslot(SCALE)==0
        write!(LEFT,282);write!(RIGHT,160);write!(TOP,23)
        write!(INNER_LEFT,.2);write!(INNER_RIGHT,.2)
    end
end
@inline function publish!(state,k::Val,v::Float64)
    h=number(v);setprop(state,k,h);release(h)
end
@inline toolbar_height() = readslot(TOOLBAR_HEIGHT)
@inline picker_height(height, bar, scale) = clamp(height-bar-84.0, 0.0, 130.0*scale)
@inline function window_inset(width, height, count, bar, scale)
    width >= 840 && return bar
    columns = max(1.0, floor(width/(70.0*scale)))
    return bar + min(picker_height(height,bar,scale), 26.0*scale*ceil(count/columns))
end
@inline function compactPickerContains(y::Float64, height::Float64)::Int32
    bar = toolbar_height()
    return Int32(bar <= y < bar + picker_height(height,bar,readslot(SCALE)))
end
@inline function prepare!(state,width,height)
    init!()
    base=num(state,:hostTextSize)/16
    app=keyeq(state,:app,Val(:demos))
    scale=keyeq(state,:app,Val(:clock)) && width>=840 ? base : clamp(width/1920,1.0,1.35)*base
    isfinite(scale) && scale>0 || (scale=1.0)
    write!(TOOLBAR_HEIGHT,(@inline PortableToolbar.toolbarHeight(state,width,scale)))
    write!(SCALE,scale);write!(WIDTH,width);write!(DOCK_DEMO,app);write!(PANEL_WINDOW,0)
    show=num(state,:backend)==1
    write!(SHOW_BACKEND,show)
    units=width/scale
    left=width<840 || !show ? 0.0 : clamp(readslot(LEFT),min(220.0,units*.4),max(min(220.0,units*.4),units*.6))
    right=width<840 || !app ? 0.0 : clamp(readslot(RIGHT),min(100.0,units*.15),max(min(100.0,units*.15),units-left-min(180.0,units*.25)))
    write!(LEFT_PX,left*scale);write!(RIGHT_PX,right*scale)
    publish!(state,Val(:dockLeftPixels),left*scale);publish!(state,Val(:dockRightPixels),right*scale)
    nothing
end
@inline function part(state::Int32,manager::Int32,width::Float64,height::Float64,x::Float64,y::Float64)::Int32
    (state==0 || width<=0 || num(state,:demo)!=1 || y>=height) && return Int32(0)
    narrow=width<840; s=readslot(SCALE)
    y<toolbar_height() && return Int32(0)
    if readslot(DOCK_DEMO)==1
        q=WM.wmstate();i=WM.portable_window_hit(q,x,y)
        if i!=0
            if i!=readslot(PANEL_WINDOW) || WM.portable_window_part(q,i,x,y)!=0
                return Int32(0)
            end
            dx=x-readslot(BODY_X);dy=y-readslot(BODY_Y);w=readslot(BODY_W);h=readslot(BODY_H)
            if 0<=dx<w && 0<=dy<h
                top=readslot(TOP_PX)
                readslot(SHOW_TOP)==1 && abs(dy-top)<=4 && return Int32(3)
                if dy>=top
                    readslot(SHOW_LEFT)==1 && abs(dx-readslot(INNER_LEFT_PX))<=4 && return Int32(4)
                    readslot(SHOW_RIGHT)==1 && abs(dx-(w-readslot(INNER_RIGHT_PX)))<=4 && return Int32(5)
                end
            end
            return Int32(0)
        end
    end
    narrow && return Int32(0)
    left=readslot(LEFT_PX);right=readslot(RIGHT_PX);slop=4s
    left>0 && abs(x-left)<=slop && return Int32(1)
    right>0 && abs(x-(width-right))<=slop && return Int32(2)
    return Int32(0)
end
@inline function begin!(id::Int32,x::Float64,y::Float64)
    s=readslot(SCALE);width=readslot(WIDTH)/s;w=readslot(BODY_W)
    initial=id==1 ? readslot(LEFT_PX)/s : id==2 ? readslot(RIGHT_PX)/s : id==3 ? readslot(TOP_PX) : id==4 ? readslot(INNER_LEFT_PX) : readslot(INNER_RIGHT_PX)
    lo=id==1 ? min(220.0,width*.4) : id==2 ? min(100.0,width*.15) : 12.0
    hi=id==1 ? min(width*.6,width-readslot(RIGHT_PX)/s-min(180.0,width*.25)) :
       id==2 ? width-readslot(LEFT_PX)/s-min(180.0,width*.25) :
       id==3 ? readslot(BODY_H)-16.0 : w-32.0-(id==4 ? readslot(INNER_RIGHT_PX) : readslot(INNER_LEFT_PX))
    write!(ACTIVE,id);write!(ORIGIN,id==3 ? y : x);write!(ORIGINAL,initial);write!(MINIMUM,min(lo,max(0.0,hi)));write!(MAXIMUM,max(0.0,hi))
end
@inline function resize!(x::Float64,y::Float64,cancel::Bool)
    id=capture_part();id==0 && return
    delta=(id==3 ? y : x)-readslot(ORIGIN)
    (id==2 || id==5) && (delta=-delta)
    id<=2 && (delta/=readslot(SCALE))
    value=cancel ? readslot(ORIGINAL) : clamp(readslot(ORIGINAL)+delta,readslot(MINIMUM),readslot(MAXIMUM))
    id>=4 && (value/=max(1.0,readslot(BODY_W)))
    write!(LEFT+id-1,value)
end
@inline finish!()=write!(ACTIVE,0)
@inline function toggle!(state,id)
    d=handle(state,Val(:demos));key=id==1 ? Val(:panel_top) : id==2 ? Val(:panel_left) : Val(:panel_right)
    value=handle(d,key);setprop(d,key,value==6 ? Int32(8) : Int32(6));release(value);release(d);return true
end
@inline function toggle_button!(p,key,label,selected,x,y,w,ink,selection,control)
    call_method(p,:round,x,y,w,24.0,4.0,selected ? selection : control)
    call_method(p,:text,label,x+6.0,y+17.0,12.0,ink,max(0.0,w-10.0))
    release(S.hit(p,key,Val(:checkbox),label,x,y,w,24.0))
end
@inline function panel_bounds(x,y,w,h,title,ml,mr,mt,mb)
    px=x+ml;py=y+title+mt;pw=max(0.0,w-ml-mr)
    ph=clamp(min(max(0.0,h-title-90.0),150.0)+10.0-mt-mb,0.0,max(0.0,h-title-mt-mb-80.0))
    return px,py,pw,ph
end
@inline function draw(p::Int32,win::Int32,state::Int32)::Int32
    ml=S.P.number_at(Int32(234));mr=S.P.number_at(Int32(235));mt=S.P.number_at(Int32(236));mb=S.P.number_at(Int32(237))
    isfinite(ml) || (ml=10.0);isfinite(mr) || (mr=10.0);isfinite(mt) || (mt=10.0);isfinite(mb) || (mb=0.0)
    title=num(win,:titleHeight)
    x,y,w,h=panel_bounds(num(win,:x),num(win,:y),num(win,:w),num(win,:h),title,ml,mr,mt,mb)
    d=handle(state,Val(:demos));t=num(d,:panel_top)==1;l=num(d,:panel_left)==1;r=num(d,:panel_right)==1;release(d)
    top=t ? min(max(0.0,h-16),readslot(TOP)) : 0.0
    left=l ? clamp(w*readslot(INNER_LEFT),0.0,max(0.0,w-32)) : 0.0
    right=r ? clamp(w*readslot(INNER_RIGHT),0.0,max(0.0,w-left-32)) : 0.0
    write!(PANEL_WINDOW,num(win,:interactionId));write!(BODY_X,x);write!(BODY_Y,y+62);write!(BODY_W,w);write!(BODY_H,h)
    write!(SHOW_TOP,t);write!(SHOW_LEFT,l);write!(SHOW_RIGHT,r);write!(TOP_PX,top);write!(INNER_LEFT_PX,left);write!(INNER_RIGHT_PX,right)
    colors=handle(p,Val(:c));ink=num(colors,:text);selection=num(colors,:selection);control=num(colors,:control);border=num(colors,:border);surface=num(colors,:white);release(colors)
    call_method(p,:text,Val(Symbol("Toggle panel regions")),x,y+16,13.0,ink,w)
    step=min(86.0,w/3);bw=max(0.0,step-4)
    toggle_button!(p,Val(Symbol("demo-panel-top")),Val(:top),t,x,y+26,bw,ink,selection,control)
    toggle_button!(p,Val(Symbol("demo-panel-left")),Val(:left),l,x+step,y+26,bw,ink,selection,control)
    toggle_button!(p,Val(Symbol("demo-panel-right")),Val(:right),r,x+2step,y+26,bw,ink,selection,control)
    py=y+62;call_method(p,:rect,x,py,w,h,surface)
    if t
        call_method(p,:rect,x,py,w,top,selection)
        top>0 && call_method(p,:rect,x,py+top-1,w,1.0,border)
    end
    if l
        call_method(p,:rect,x,py+top,left,h-top,control)
        left>0 && call_method(p,:rect,x+left-1,py+top,1.0,h-top,border)
    end
    if r
        call_method(p,:rect,x+w-right,py+top,right,h-top,control)
        right>0 && call_method(p,:rect,x+w-right,py+top,1.0,h-top,border)
    end
    call_method(p,:text,Val(Symbol("Central panel")),x+left+6.0,py+(h+top)/2,12.0,ink,max(0.0,w-left-right-12))
    return Int32(1)
end
end
