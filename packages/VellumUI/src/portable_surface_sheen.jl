# Julia/Wasm glass overlay with straight alpha.
@inline function sheen_texture(highlight::Float64)
    chosen=Int32(6)
    for k in Int32(6):Int32(8)
        entry=PickerPaint.cache(k);value=unsafe_load(Ptr{Int32}(entry))
        value!=0 && unsafe_load(Ptr{Float64}(entry+8))==highlight && return value
        value==0 && (chosen=k)
    end
    header=PickerPaint.cache(chosen);slot=Ptr{Int32}(header);old=unsafe_load(slot)
    width=Int32(64);height=Int32(128)
    address=BrowserWire.foreign(Val(:wire_picker_pixels),Int32)
    pixels=Ptr{UInt8}(UInt(reinterpret(UInt32,address)))
    straight=pixels+width*height*Int32(4)
    strength=clamp(highlight,0.0,1.0)
    for row in Int32(0):height-Int32(1), col in Int32(0):width-Int32(1)
        t=Float64(row)/Float64(height-Int32(1))
        if t <= 0.42
            f=t/0.42
            red=1.0-0.17*f;green=1.0-0.08*f;blue=1.0
            alpha=min(1.0,strength*3.0)*(1-f)+strength*0.20*f
        else
            f=(t-0.42)/0.58
            red=0.83-0.67*f;green=0.92-0.60*f;blue=1.0-0.52*f
            alpha=strength*0.20*(1-f)+min(1.0,strength*1.35)*f
        end
        i=4*(width*row+col)
        for (channel,value) in enumerate((red,green,blue))
            unsafe_store!(straight,Base.unsafe_trunc(UInt8,clamp(value*255+0.5,0.0,255.0)),i+channel)
            unsafe_store!(pixels,Base.unsafe_trunc(UInt8,clamp(value*alpha*255+0.5,0.0,255.0)),i+channel)
        end
        a=Base.unsafe_trunc(UInt8,clamp(alpha*255+0.5,0.0,255.0))
        unsafe_store!(straight,a,i+4);unsafe_store!(pixels,a,i+4)
    end
    heap=module_handle(Val(:HEAPU8));start=number(Float64(address));stop=number(Float64(address+width*height*Int32(4)))
    data=call_handle(heap,Val(:slice),start,stop);release(start)
    last=number(Float64(address+width*height*Int32(8)))
    straightdata=call_handle(heap,Val(:slice),stop,last);release(heap);release(stop);release(last)
    src=WM.object();WM.setnum(src,Val(:w),Float64(width));WM.setnum(src,Val(:h),Float64(height))
    uv=WM.array()
    for (i,v) in enumerate((1.0,0.0,0.0,1.0,0.0,0.0));PickerPaint.setat(uv,i-1,v);end
    setprop(src,Val(:pickerUV),uv);release(uv)
    setprop(src,Val(:pixels),data);setprop(src,Val(:straight),straightdata);setprop(src,Val(:smooth),Int32(6));release(data);release(straightdata)
    old!=0 && release(old)
    unsafe_store!(slot,src);unsafe_store!(Ptr{Float64}(header+8),highlight)
    return src
end

@inline function sheen_edge(y::Float64,h::Float64,r::Float64)
    d=min(y,h-y)
    return d < r && r > 0.0 ? r-Base.sqrt_llvm(max(0.0,r*r-(r-d)^2)) : 0.0
end

"""Emit one clipped, rounded transparent gradient mesh."""
@inline function surface_sheen!(ops,x::Float64,y::Float64,w::Float64,h::Float64,radius::Float64,ink::Float64,highlight::Float64,clip=(x,y,w,h))
    highlight > 0.0 && w > 0.0 && h > 0.0 || return nothing
    cx,cy,cw,ch=clip
    cw > 0.0 && ch > 0.0 || return nothing
    xlo=clamp((cx-x)/w,0.0,1.0);xhi=clamp((cx+cw-x)/w,0.0,1.0)
    ylo=clamp((cy-y)/h,0.0,1.0);yhi=clamp((cy+ch-y)/h,0.0,1.0)
    xlo < xhi && ylo < yhi || return nothing
    tex=sheen_texture(clamp(highlight,0.0,1.0))
    address=BrowserWire.foreign(Val(:wire_picker_pixels),Int32)
    data=Ptr{Float32}(UInt(reinterpret(UInt32,address)))
    radius=clamp(radius,0.0,min(w,h)*0.5)
    steps=Int32(8); count=Int32(0); corner=radius/h
    for i in Int32(0):Int32(2)*steps
        a = i < steps ? corner*Float64(i)/Float64(steps) : i == steps ? corner : 1.0-corner+corner*Float64(i-steps-Int32(1))/Float64(steps)
        b = i < steps ? corner*Float64(i+Int32(1))/Float64(steps) : i == steps ? 1.0-corner : 1.0-corner+corner*Float64(i-steps)/Float64(steps)
        y0=max(ylo,a);y1=min(yhi,b)
        y0 < y1 || continue
        e0=sheen_edge(y0*h,h,radius)/w;e1=sheen_edge(y1*h,h,radius)/w
        l0=max(xlo,e0);r0=min(xhi,1-e0);l1=max(xlo,e1);r1=min(xhi,1-e1)
        l0=min(l0,r0);l1=min(l1,r1)
        PickerPaint.trapezoid!(data,6count,l0,r0,l1,r1,y0,y1)
        count+=Int32(1)
    end
    count>0 || return nothing
    shape=PickerPaint.meshcopy(address,6count)
    row=PortableGroups.marker(Int32(3),1.0);mesh=child(row,:mesh)
    setprop(mesh,Val(:pickerTexture),tex);setprop(mesh,Val(:pickerShape),shape);release(shape)
    matrix=WM.array()
    for (i,v) in enumerate((w,0.0,0.0,h,x,y));PickerPaint.setat(matrix,i-1,v);end
    setprop(mesh,Val(:pickerMatrix),matrix);release(matrix);release(mesh)
    release(call_handle(ops,Val(:push),row));release(row)
    nothing
end
