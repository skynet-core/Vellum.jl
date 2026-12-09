"""Julia-owned portable canvas demos over the narrow BrowserWire drawing ABI.

The host supplies borrowed handles. All demo state and stroke geometry live in
Wasm linear memory; the wire is used only to emit drawing and input regions.
"""
module PortableCanvasDemo
using ..BrowserWire
using ..PaintGeometryKernel
using ..PortablePanels
using ..PortableSettings
const G=PaintGeometryKernel

"""Draw the Dancing Strings window; return 1 if handled, otherwise 0."""
@inline function draw_at(p::Int32,win::Int32,state::Int32,memory::Ptr{UInt8},arena::Int32)::Int32
    keyeq(win,:key,Val(Symbol("dancing-strings"))) || return Int32(0)
    x=num(win,:x)+10.0;y=num(win,:y)+num(win,:titleHeight)+10.0
    w=max(0.0,num(win,:w)-20.0);h=max(0.0,num(win,:h)-num(win,:titleHeight)-20.0)
    colors=child(p,:c)
    fg=num(colors,:text);surface=num(colors,:white)
    call_method(p,:text,Val(Symbol("Animated strings")),x,y+16.0,12.0,fg,w)
    ax=x;ay=y+25.0;aw=w;ah=max(0.0,h-30.0)
    call_method(p,:rect,ax,ay,aw,ah,surface)
    rgb=Base.unsafe_trunc(UInt32,surface)
    red=(rgb>>16)&0xff;green=(rgb>>8)&0xff;blue=rgb&0xff
    dark=red*UInt32(299)+green*UInt32(587)+blue*UInt32(114)<UInt32(128000)
    count=G.strings_render(memory,now_ms()/1000.0,Float32(ax),Float32(ay),Float32(aw),Float32(ah),dark ? Int32(1) : Int32(0))
    for i in Int32(0):count-Int32(1)
        row=G.BATCHES+i*Int32(20)
        start=G.K.i32(memory,row);length=G.K.i32(memory,row+Int32(4))
        color=G.K.i32(memory,row+Int32(8));alpha=G.K.i32(memory,row+Int32(12));additive=G.K.i32(memory,row+Int32(16))
        submit_mesh(p,arena+G.K.MESH+start*Int32(4),length,color,alpha,additive)
    end
    release(colors)
    return Int32(1)
end
draw_at(p::Int32,win::Int32,state::Int32,memory::Ptr{UInt8}) = draw_at(p,win,state,memory,workspace())
function draw(p::Int32,win::Int32,state::Int32)::Int32
    if keyeq(win,:key,Val(:modals))
        x=num(win,:x)+10.0;y=num(win,:y)+num(win,:titleHeight)+10.0
        colors=child(p,:c);fg=num(colors,:text);control=num(colors,:control);w=max(0.0,num(win,:w)-20.0)
        call_method(p,:round,x,y,145.0,24.0,4.0,control)
        call_method(p,:text,Val(Symbol("Open User Modal")),x+5.0,y+17.0,12.0,fg,135.0)
        call_method(p,:round,x+152.0,y,145.0,24.0,4.0,control)
        call_method(p,:text,Val(Symbol("Open Save Modal")),x+157.0,y+17.0,12.0,fg,135.0)
        hit=wire_hit(p,Val(Symbol("modal-open-user")),Val(:button),Val(Symbol("Open User Modal")),x,y,145.0,24.0);release(hit)
        hit=wire_hit(p,Val(Symbol("modal-open-save")),Val(:button),Val(Symbol("Open Save Modal")),x+152.0,y,145.0,24.0);release(hit)
        call_method(p,:text,Val(Symbol("Click one of the buttons to open a modal.")),x,y+46.0,12.0,fg,w)
        call_method(p,:text,Val(Symbol("Modals have a backdrop and prevent")),x,y+65.0,12.0,fg,w)
        call_method(p,:text,Val(Symbol("interaction with the rest of the UI.")),x,y+82.0,12.0,fg,w)
        call_method(p,:text,Val(Symbol("Modals can be shown on top of each other.")),x,y+101.0,12.0,fg,w)
        release(colors);return Int32(1)
    end
    keyeq(win,:key,Val(:panels)) && return @inline PortablePanels.draw(p,win,state)
    keyeq(win,:key,Val(:settings)) && return @inline PortableSettings.draw(p,win,state)
    arena=workspace()
    return draw_at(p,win,state,Ptr{UInt8}(UInt(reinterpret(UInt32,arena))),arena)
end
@inline function wire_hit(p::Int32,::Val{K},::Val{T},::Val{L},x::Float64,y::Float64,w::Float64,h::Float64) where {K,T,L}
    key=str(Val(K));kind=str(Val(T));value=str(Val(Symbol("")));label=str(Val(L))
    a=number(x);b=number(y);c=number(w);d=number(h)
    hit=call_handle(p,Val(:hit),key,kind,value,label,a,b,c,d)
    release(key);release(kind);release(value);release(label);release(a);release(b);release(c);release(d)
    return hit
end
@inline function prop_number(hit::Int32,field::Val,v::Float64)
    value=number(v);setprop(hit,field,value);release(value);return nothing
end
@inline function ui_hit(p,memory,id::Int32,key::Val,kind::Val,label::Val)
    x=G.paint_ui_rect(memory,id,Int32(0));y=G.paint_ui_rect(memory,id,Int32(1))
    w=G.paint_ui_rect(memory,id,Int32(2));h=G.paint_ui_rect(memory,id,Int32(3))
    return wire_hit(p,key,kind,label,x,y,w,h)
end
@inline function fill_ui(p,memory,id::Int32,color::Float64)
    x=G.paint_ui_rect(memory,id,Int32(0));y=G.paint_ui_rect(memory,id,Int32(1))
    w=G.paint_ui_rect(memory,id,Int32(2));h=G.paint_ui_rect(memory,id,Int32(3))
    call_method(p,:rect,x,y,w,h,color)
    return nothing
end
@inline function paint_ui(p::Int32,memory::Ptr{UInt8},scale::Float64,fg::Float64,panel::Float64,control::Float64,border::Float64,selection::Float64)
    fill_ui(p,memory,Int32(1),control);fill_ui(p,memory,Int32(2),control)
    x=G.paint_ui_rect(memory,Int32(1),Int32(0));y=G.paint_ui_rect(memory,Int32(1),Int32(1))
    if G.paint_get(memory,Int32(0))==0
        call_method(p,:text,Val(Symbol("Mode: Paint")),x+6scale,y+16scale,13scale,fg,100scale)
    else
        call_method(p,:text,Val(Symbol("Mode: Rotate")),x+6scale,y+16scale,13scale,fg,100scale)
    end
    x=G.paint_ui_rect(memory,Int32(2),Int32(0));y=G.paint_ui_rect(memory,Int32(2),Int32(1))
    call_method(p,:text,Val(Symbol("Clear")),x+6scale,y+16scale,13scale,fg,52scale)
    x=G.paint_ui_rect(memory,Int32(3),Int32(0));y=G.paint_ui_rect(memory,Int32(3),Int32(1));w=G.paint_ui_rect(memory,Int32(3),Int32(2))
    call_method(p,:text,Val(Symbol("Width")),x+2scale,y+16scale,12scale,fg,48scale)
    left=x+51scale;track=max(1.0,w-100scale);fraction=(G.paint_get(memory,Int32(2))-0.5)/29.5
    call_method(p,:rect,left,y+10scale,track,4scale,border)
    call_method(p,:rect,left+fraction*max(0.0,track-8scale),y+5scale,8scale,14scale,selection)
    call_method(p,:text,G.paint_get(memory,Int32(2)),x+w-42scale,y+16scale,12scale,fg,40scale)
    fill_ui(p,memory,Int32(4),G.paint_get(memory,Int32(3)))
    hit=ui_hit(p,memory,Int32(1),Val(Symbol("app-paint-mode")),Val(Symbol("button")),Val(Symbol("Paint or rotate")));release(hit)
    hit=ui_hit(p,memory,Int32(2),Val(Symbol("app-paint-clear")),Val(Symbol("button")),Val(Symbol("Clear painting")));release(hit)
    hit=ui_hit(p,memory,Int32(3),Val(Symbol("app-paint-width")),Val(Symbol("slider")),Val(Symbol("Brush width")))
    prop_number(hit,Val(:min),0.5);prop_number(hit,Val(:max),30.0);prop_number(hit,Val(:step),0.5);prop_number(hit,Val(:current),G.paint_get(memory,Int32(2)));release(hit)
    hit=ui_hit(p,memory,Int32(4),Val(Symbol("app-paint-color")),Val(Symbol("button")),Val(Symbol("Brush color")));release(hit)
    return nothing
end
"""Paint the selected 3D app and its brush controls; caller routes input separately."""
@inline function draw_app_at(p::Int32,state::Int32,width::Float64,height::Float64,scale::Float64,memory::Ptr{UInt8},arena::Int32)::Int32
    keyeq(state,:app,Val(Symbol("paint3d"))) || return Int32(0)
    left=clamp(num(state,:dockLeftPixels),0.0,width)
    right=clamp(num(state,:dockRightPixels),0.0,width-left)
    x=left+16scale;y=PortablePanels.toolbar_height()+14scale
    w=max(0.0,width-left-right-32scale);h=max(0.0,height-y-16scale)
    # There is no usable view if even its margins and heading do not fit.
    # In particular, do not publish a one-pixel canvas outside the desktop.
    (w<24scale || h<120scale) && return Int32(1)
    colors=child(p,:c);fg=num(colors,:text);surface=num(colors,:white);panel=num(colors,:panel);control=num(colors,:control);border=num(colors,:border);selection=num(colors,:selection)
    call_method(p,:text,Val(Symbol("3D painting")),x,y+22scale,20scale,fg,w)
    uiwidth=w-10scale
    uiscale=min(scale,uiwidth/180.0)
    G.paint_ui_layout(memory,Float32(x+5scale),Float32(y+33scale),Float32(uiwidth),Float32(uiscale))
    uiheight=G.paint_ui_height(memory)
    call_method(p,:text,Val(Symbol("Wheel to zoom · Ctrl-drag to pan")),x,y+33scale+uiheight+22scale,13scale,fg,w)
    vx=x+5scale;vy=y+33scale+uiheight+32scale;vw=w-10scale;vh=max(0.0,h-(vy-y)-10scale)
    vh<=0 && (release(colors);return Int32(1))
    call_method(p,:rect,vx,vy,vw,vh,surface)
    G.paint_set(memory,Int32(11),border)
    count=G.paint_render(memory,Float32(vx),Float32(vy),Float32(vw),Float32(vh))
    for i in Int32(0):count-Int32(1)
        row=G.BATCHES+i*Int32(20);start=G.K.i32(memory,row);length=G.K.i32(memory,row+Int32(4))
        color=G.K.i32(memory,row+Int32(8));alpha=G.K.i32(memory,row+Int32(12));additive=G.K.i32(memory,row+Int32(16))
        submit_mesh(p,arena+G.K.MESH+start*Int32(4),length,color,alpha,additive)
    end
    hit=wire_hit(p,Val(Symbol("app-paint-canvas")),Val(Symbol("paint3d")),Val(Symbol("Paint or rotate 3D view")),vx,vy,vw,vh);release(hit)
    paint_ui(p,memory,uiscale,fg,panel,control,border,selection)
    release(colors)
    return Int32(1)
end
draw_app_at(p::Int32,state::Int32,width::Float64,height::Float64,scale::Float64,memory::Ptr{UInt8}) = draw_app_at(p,state,width,height,scale,memory,workspace())
function draw_app(p::Int32,state::Int32,width::Float64,height::Float64,scale::Float64)::Int32
    arena=workspace()
    return draw_app_at(p,state,width,height,scale,Ptr{UInt8}(UInt(reinterpret(UInt32,arena))),arena)
end
end
