"""Paint the retained color editor on the current Vellum surface."""
module PortablePickerPaint
using ..BrowserWire
import ..PickerCore as C
import ..PortablePickerInput as Input
import ..PortableWindowManager as WM
import ..PortableText as Text
import ..PortableGroups as Groups

@inline color(i)=C.PickerColor(Input.get(i,Int32(1)),Input.get(i,Int32(2)),Input.get(i,Int32(3)),Input.get(i,Int32(4)))
@inline rgb24(r,g,b)=(Base.unsafe_trunc(Int32,r)<<16) | (Base.unsafe_trunc(Int32,g)<<8) | Base.unsafe_trunc(Int32,b)
@inline opaque(rgb)=Float64(rgb24(rgb[1],rgb[2],rgb[3]))
@inline mixbyte(v,bg,a)=Base.unsafe_trunc(Int32,clamp(v*a+bg*(1-a)+0.5,0.0,255.0))
@inline function cache(kind)
    Ptr{UInt8}(UInt(reinterpret(UInt32,BrowserWire.foreign(Val(:wire_picker_textures),Int32)))) + kind*Int32(16)
end
@inline function reset!()
    for k in Int32(0):Int32(8)
        entry=Ptr{Int32}(cache(k));old=unsafe_load(entry)
        old!=0 && release(old)
        unsafe_store!(entry,Int32(0))
    end
    nothing
end
@inline function scan_texture!(pixels,kind,width,height,c)
    r,g,b,_=C.picker_to_srgba(c)
    for row in Int32(0):height-Int32(1), col in Int32(0):width-Int32(1)
        f=Float64(col)/Float64(width-Int32(1))
        if kind==0
            rr,gg,bb,_=C.picker_to_srgba(C.PickerColor(c.h,f,1.0-Float64(row)/Float64(height-Int32(1)),1.0))
        elseif kind==1
            rr,gg,bb,_=C.picker_to_srgba(C.PickerColor(f,1.0,1.0,1.0))
        else
            # For the preview, keep the opaque color beside its checker composite.
            opacity=kind==2 ? f : f<0.5 ? abs(c.a) : 1.0
            bg=isodd(col÷Int32(10)+row÷Int32(10)) ? C.PICKER_CHECKER_DARK : C.PICKER_CHECKER_BRIGHT
            rr=mixbyte(r,bg,opacity);gg=mixbyte(g,bg,opacity);bb=mixbyte(b,bg,opacity)
        end
        i=4*(width*row+col)
        unsafe_store!(pixels,Base.unsafe_trunc(UInt8,rr),i+1)
        unsafe_store!(pixels,Base.unsafe_trunc(UInt8,gg),i+2)
        unsafe_store!(pixels,Base.unsafe_trunc(UInt8,bb),i+3)
        unsafe_store!(pixels,0xff,i+4)
    end
    nothing
end
# Only a hue change regenerates the SV bitmap. The hue strip is immutable.
@inline function texture(kind::Int32,c)::Int32
    key=kind==0 ? c.h : kind==1 ? 0.0 : opaque(C.picker_to_srgba(c))
    kind==3 && (key=key*256.0+floor(abs(c.a)*255+0.5))
    header=cache(kind);slot=Ptr{Int32}(header);old=unsafe_load(slot)
    old!=0 && unsafe_load(Ptr{Float64}(header+8))==key && return old
    width=kind<=1 ? Int32(37) : Int32(275)
    height=kind==0 ? Int32(37) : kind==1 ? Int32(1) : Int32(20)
    address=BrowserWire.foreign(Val(:wire_picker_pixels),Int32)
    scan_texture!(Ptr{UInt8}(UInt(reinterpret(UInt32,address))),kind,width,height,c)
    heap=module_handle(Val(:HEAPU8));start=number(Float64(address));stop=number(Float64(address+width*height*Int32(4)))
    data=call_handle(heap,Val(:slice),start,stop);release(heap);release(start);release(stop)
    src=WM.object()
    WM.setnum(src,Val(:w),Float64(width));WM.setnum(src,Val(:h),Float64(height))
    # Align the endpoint texel centers with the ends of the interactive axes.
    uv=WM.array()
    dx=kind<=1 ? 0.5/Float64(width) : 0.0
    dy=kind==0 ? 0.5/Float64(height) : 0.0
    for (j,v) in enumerate((1-2dx,0.0,0.0,1-2dy,dx,dy))
        setat(uv,j-1,v)
    end
    setprop(src,Val(:pickerUV),uv);release(uv)
    setprop(src,Val(:pixels),data);setprop(src,Val(:straight),data);setprop(src,Val(:smooth),Int32(6));release(data)
    old!=0 && release(old)
    unsafe_store!(slot,src);unsafe_store!(Ptr{Float64}(header+8),key)
    return src
end
@inline function setat(o,i,v)
    h=number(Float64(v));setindex_handle(o,Int32(i),h);release(h);nothing
end
# The renderer accepts trapezoids (left/right at top and bottom, top/bottom).
# Clip the image itself with a normalized rounded mesh, retaining smooth corners
# at every device density without baking an alpha mask into a low-resolution ramp.
@inline function trapezoid!(ptr,offset,l0,r0,l1,r1,y0,y1)
    for (index,value) in enumerate((l0,r0,l1,r1,y0,y1))
        unsafe_store!(ptr,Float32(value),Int(offset)+index)
    end
end
@inline function meshcopy(address,count)
    heap=module_handle(Val(:HEAPF32))
    first=number(Float64(address>>>2));last=number(Float64((address>>>2)+count))
    data=call_handle(heap,Val(:slice),first,last);release(heap);release(first);release(last)
    return data
end
@inline function rounded_mesh(square::Bool)
    slot=Ptr{Int32}(cache(square ? Int32(4) : Int32(5)))
    saved=unsafe_load(slot);saved!=0 && return saved
    address=BrowserWire.foreign(Val(:wire_picker_pixels),Int32)
    data=Ptr{Float32}(UInt(reinterpret(UInt32,address)))
    w=275.0;h=square ? w : 20.0;r=square ? 6.0 : 5.0
    steps=Int32(12)
    for k in Int32(0):steps-Int32(1)
        t0=k/Float64(steps);t1=(k+1)/Float64(steps)
        l0=(r/w)*(1-Base.sqrt_llvm(max(0.0,1.0-(1-t0)^2)))
        l1=(r/w)*(1-Base.sqrt_llvm(max(0.0,1.0-(1-t1)^2)))
        y0=t0*r/h;y1=t1*r/h
        trapezoid!(data,6k,l0,1-l0,l1,1-l1,y0,y1)
        trapezoid!(data,6*(2steps-k),l1,1-l1,l0,1-l0,1-y1,1-y0)
    end
    trapezoid!(data,6steps,0.0,1.0,0.0,1.0,r/h,1-r/h)
    mesh=meshcopy(address,6*(2steps+1));unsafe_store!(slot,mesh)
    return mesh
end
@inline function gradient!(ops,kind,c,rect)
    x,y,w,h=rect
    row=Groups.marker(Int32(3),1.0);mesh=child(row,:mesh)
    setprop(mesh,Val(:pickerTexture),texture(kind,c))
    setprop(mesh,Val(:pickerShape),rounded_mesh(kind==0))
    matrix=WM.array()
    setat(matrix,0,w);setat(matrix,1,0);setat(matrix,2,0);setat(matrix,3,h);setat(matrix,4,x);setat(matrix,5,y)
    setprop(mesh,Val(:pickerMatrix),matrix);release(matrix);release(mesh)
    release(call_handle(ops,Val(:push),row));release(row)
    nothing
end
@inline function submit!(emit,mesh)
    source=handle(mesh,Val(:pickerTexture))
    if source<=8
        release(source);return false
    end
    node=WM.object();kind=str(Val(:image));setprop(node,Val(:kind),kind);release(kind)
    matrix=child(mesh,:pickerMatrix);setprop(node,Val(:m),matrix);release(matrix)
    uv=child(source,:pickerUV);setprop(node,Val(:uv),uv);release(uv)
    tint=WM.array()
    for i in 0:3;setat(tint,i,1);end
    setprop(node,Val(:tint),tint);release(tint)
    setprop(node,Val(:source),source);release(source)
    shape=child(mesh,:pickerShape);setprop(node,Val(:mesh),shape);release(shape)
    release(BrowserWire.invoke(emit,node));release(node)
    return true
end
@inline function hit!(hits,win,key,role,label,rect,which)
    x,y,w,h=rect
    hit=WM.object();k=str(key);r=str(role);l=str(label)
    setprop(hit,Val(:win),win);setprop(hit,Val(:key),k);setprop(hit,Val(:kind),r);setprop(hit,Val(:label),l)
    release(k);release(r);release(l)
    WM.setnum(hit,Val(:x),x);WM.setnum(hit,Val(:y),y);WM.setnum(hit,Val(:w),w);WM.setnum(hit,Val(:h),h)
    WM.setnum(hit,Val(:pickerOwner),Float64(which))
    release(call_handle(hits,Val(:push),hit));release(hit)
    nothing
end
@inline @generated function part_hit!(hits,win,::Val{i},rect,which) where i
    keys=(:u8,:copy,:r,:g,:b,:a,:preview,:normal,:additive,:sv,:hue,:alpha)
    labels=("Numeric color space","Copy color values","Red","Green","Blue","Alpha","Preview","Normal","Additive","Saturation and value","Hue","Alpha")
    key=Symbol("picker-",keys[i]);role=i in (3,4,5,6,10,11,12) ? :slider : :button
    :(hit!(hits,win,Val($(QuoteNode(key))),Val($(QuoteNode(role))),Val($(QuoteNode(Symbol(labels[i])))),rect,which))
end
@inline function swatch!(ops,which,x,y,w,h)
    c=color(which);rgba=C.picker_to_srgba(c);rgb=opaque(rgba)
    radius=min(5.0,h/4,w/4)
    rounded!(ops,x,y,w,h,radius,rgb)
    c.a>=1.0 && return nothing
    cell=max(1.0,h/2);half=w/2
    for row in 0:1
        col=0
        while col*cell<half
            bg=isodd(row+col) ? C.PICKER_CHECKER_DARK : C.PICKER_CHECKER_BRIGHT
            r=mixbyte(rgba[1],bg,c.a);g=mixbyte(rgba[2],bg,c.a);b=mixbyte(rgba[3],bg,c.a)
            clip=(x+col*cell,y+row*h/2,min(cell,half-col*cell),h/2)
            rounded!(ops,x,y,w,h,radius,Float64(rgb24(r,g,b));clip)
            col+=1
        end
    end
    nothing
end
@inline function numeric_label(i,c,floats)
    rgb=floats ? C.picker_to_linear(c) : C.picker_to_srgba(c)
    v=i==3 ? Float64(rgb[1]) : i==4 ? Float64(rgb[2]) : i==5 ? Float64(rgb[3]) : floats ? abs(c.a) : floor(abs(c.a)*255+0.5)
    n=number(v);digits=number(floats ? 3.0 : 0.0);s=call_handle(n,Val(:toFixed),digits);release(digits);release(n)
    prefix=i==3 ? str(Val(Symbol("R "))) : i==4 ? str(Val(Symbol("G "))) : i==5 ? str(Val(Symbol("B "))) : str(Val(Symbol("A ")))
    label=call_handle(prefix,Val(:concat),s);release(prefix);release(s);label
end
@inline function button_label(i,c,floats)
    i==1 && return floats ? str(Val(:F32)) : str(Val(:U8))
    i==2 && return str(Val(Symbol("📋")))
    i==8 && return str(Val(:Normal))
    i==9 && return str(Val(:Additive))
    return numeric_label(i,c,floats)
end
@inline function rounded!(ops,x,y,w,h,r,ink; shadow=0.0,blur=0.0,clip=(x,y,w,h))
    op=WM.object();@inline Groups.zero_row(op)
    WM.setnum(op,Val(:roundflag),shadow>0.0 ? 0.0 : 1.0);WM.setnum(op,Val(:color),r)
    WM.setnum(op,Val(:shadow),shadow);WM.setnum(op,Val(:ink),shadow>0.0 ? blur : ink)
    WM.setnum(op,Val(:tx),x);WM.setnum(op,Val(:ty),y)
    WM.setnum(op,Val(:px),w);WM.setnum(op,Val(:limit),h)
    WM.setnum(op,Val(:cx),clip[1]);WM.setnum(op,Val(:cy),clip[2]);WM.setnum(op,Val(:cw),clip[3]);WM.setnum(op,Val(:ch),clip[4])
    empty=str(Val(Symbol("")));setprop(op,Val(:text),empty);release(empty)
    release(call_handle(ops,Val(:push),op));release(op)
    nothing
end
@inline function disc!(ops,x,y,r,rgb)
    rounded!(ops,x-r,y-r,2r,2r,r,rgb)
end
@inline function triangle!(ops,x,top,bottom,half_width,rgb)
    address=BrowserWire.foreign(Val(:wire_picker_pixels),Int32)
    data=Ptr{Float32}(UInt(reinterpret(UInt32,address)))
    trapezoid!(data,0,x,x,x-half_width,x+half_width,top,bottom)
    mesh=meshcopy(address,6)
    WM.setnum(mesh,Val(:vellumRGB),rgb);WM.setnum(mesh,Val(:vellumAlpha),255.0)
    row=Groups.marker(Int32(0),1.0);setprop(row,Val(:mesh),mesh);release(mesh)
    release(call_handle(ops,Val(:push),row));release(row)
    nothing
end
@inline function marker!(ops,rect,t,u,plane,c)
    x,y,w,h=rect;px=x+t*w;py=y+u*h;rgb=opaque(C.picker_to_srgba(c))
    r,g,b,_=C.picker_to_linear(c)
    outline=(0.3r+0.59g+0.11b)<0.5 ? 16777215.0 : 0.0
    stroke=1.2*w/275
    if plane
        radius=w/12
        disc!(ops,px,py,radius+stroke/2,outline)
        disc!(ops,px,py,radius-stroke/2,rgb)
    else
        radius=h/4
        triangle!(ops,px,y+h/2-stroke,y+h+stroke/2,radius+stroke/2,outline)
        triangle!(ops,px,y+h/2+stroke,y+h-stroke/2,radius-stroke/2,rgb)
    end
    nothing
end
@inline function drawpart!(i::Val{N},ops,hits,win,which,panel,policy,additive,floats,c,control,ink) where N
    rect=C.picker_part_rect(panel,N,policy,additive);x,y,w,h=rect
    (w<=0 || h<=0) && return nothing
    scale=panel[3]/289;size=(3<=N<=6 && floats ? 10.0 : 13.0)*scale
    if N<=6
        label=button_label(N,c,floats)
        Text.textop!(ops,label,x+2scale,y+h/2+0.35size,size,max(0.0,w-2scale),ink)
        release(label)
    elseif N==8 || N==9
        if N==8
            label=str(Val(Symbol("Blending:")));left=panel[1]+7scale
            Text.textop!(ops,label,left,y+h/2+0.35size,size,max(0.0,x-left),ink);release(label)
        end
        radius=7scale;cx=x+radius;cy=y+h/2
        disc!(ops,cx,cy,radius,control)
        ((N==8 && !additive) || (N==9 && additive)) && disc!(ops,cx,cy,2.6scale,ink)
        label=button_label(N,c,floats)
        Text.textop!(ops,label,x+18scale,cy+0.35size,size,max(0.0,w-17scale),ink);release(label)
    elseif N==7
        gradient!(ops,Int32(3),c,rect)
        return nothing
    else
        gradient!(ops,Int32(N-10),c,rect)
        picked=N==11 ? C.PickerColor(c.h,1.0,1.0,1.0) : c
        marker!(ops,rect,N==10 ? c.s : N==11 ? c.h : c.a,N==10 ? 1.0-c.v : 0.5,N==10,picked)
    end
    part_hit!(hits,win,i,rect,which)
end
@inline @generated function drawparts!(args...)
    Expr(:block, (:(drawpart!(Val($i),args...)) for i in 1:12)..., :(nothing))
end
@inline function draw!(model,state,which::Int32,win,ax,ay,aw,ah,vw,vh)
    ops=child(model,:ops);hits=child(model,:hits)
    c=color(which);policy=Base.unsafe_trunc(Int32,Input.get(which,Int32(5)))
    additive=Input.get(which,Int32(6))!=0.0;floats=Input.get(which,Int32(7))!=0.0
    panel=C.picker_popup_layout(ax,ay,aw,ah,vw,vh,policy,additive)
    x,y,w,h=panel;scale=w/289
    dark=keyeq(state,:theme,Val(:dark))
    if keyeq(state,:theme,Val(:system))
        window=global_handle(Val(:window));query=str(Val(Symbol("(prefers-color-scheme: dark)")))
        media=call_handle(window,Val(:matchMedia),query);dark=num(media,:matches)!=0.0
        release(media);release(query);release(window)
    end
    bg=dark ? 2236962.0 : 16316664.0;ink=dark ? 14737632.0 : 4144959.0
    control=dark ? 4144959.0 : 14869218.0
    rounded!(ops,x+6scale,y+10scale,w,h,6scale,0.0;shadow=dark ? 90.0 : 32.0,blur=12scale)
    rounded!(ops,x,y,w,h,6scale,dark ? 6316128.0 : 12303291.0)
    rounded!(ops,x+scale,y+scale,w-2scale,h-2scale,5scale,bg)
    hit!(hits,win,Val(Symbol("picker-panel")),Val(:presentation),Val(Symbol("Color picker")),panel,which)
    drawparts!(ops,hits,win,which,panel,policy,additive,floats,c,control,ink)
    release(hits);release(ops);nothing
end
end
