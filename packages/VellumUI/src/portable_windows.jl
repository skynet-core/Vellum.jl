"""Portable window reducer shared by native Julia and standalone WebAssembly.

The caller owns a contiguous Float64 buffer. Header slots 1:16 hold viewport
width, height, top inset, count, captured record index, captured pointer id,
captured part, press x/y, original x/y/w/h, focused window id, last hit id,
and revision. Records begin at slot 33 and occupy 16 slots: stable positive
id, x, y, width, height, z, flags, title height, resize size, minimum width,
minimum height, then five reserved slots. Integer fields must be exactly
representable, count must fit the caller-owned buffer, and coordinates must be finite.
Flags: open=1, collapsed=2, closable=4, collapsible=8, resizable=16, movable=32.
Input phases: down=1, move=2, up=3, cancel=4. The host validates buffer
capacity and event inputs before entering this allocation-free kernel.
"""
const PORTABLE_WINDOW_HEADER = 32
const PORTABLE_WINDOW_STRIDE = 16
const PORTABLE_WINDOW_LIMIT = 128

@inline pw_load(p::Ptr{Float64}, i::Integer) = unsafe_load(p,Int(i))
@inline pw_store!(p::Ptr{Float64}, i::Integer, v::Real) = unsafe_store!(p,Float64(v),Int(i))
@inline pw_int(x::Float64) = Base.unsafe_trunc(Int32,x)
@inline pw_base(i::Int32) = Int32(PORTABLE_WINDOW_HEADER) + (i-Int32(1))*Int32(PORTABLE_WINDOW_STRIDE)
@inline pw_flags(p, b) = pw_int(pw_load(p,b+Int32(7)))
@inline pw_visible_h(p,b,f) = (f & Int32(2)) != 0 ? min(pw_load(p,b+Int32(5)),pw_load(p,b+Int32(8))) : pw_load(p,b+Int32(5))
@inline pw_inside(x,y,left,top,width,height) = x >= left && y >= top && x < left+width && y < top+height

"""Return the topmost open window record index containing a logical point."""
@inline function portable_window_hit(p::Ptr{Float64},x::Float64,y::Float64)::Int32
    count = pw_int(pw_load(p,4)); best = Int32(0); z = -Inf; i = Int32(1)
    while i <= count
        b=pw_base(i); flags=pw_flags(p,b)
        if (flags & Int32(1)) != 0 && pw_inside(x,y,pw_load(p,b+2),pw_load(p,b+3),pw_load(p,b+4),pw_visible_h(p,b,flags))
            layer=pw_load(p,b+6)
            if best==0 || layer>=z
                best=i; z=layer
            end
        end
        i+=Int32(1)
    end
    return best
end

"""Identify window chrome: content=0, title=1, close=2, collapse=3, edges=4:11."""
@inline function portable_window_part(p::Ptr{Float64},i::Int32,x::Float64,y::Float64)::Int32
    b=pw_base(i); flags=pw_flags(p,b)
    left=pw_load(p,b+2); top=pw_load(p,b+3); w=pw_load(p,b+4); h=pw_load(p,b+5)
    title=min(h,pw_load(p,b+8)); corner=pw_load(p,21); side=pw_load(p,22)
    size=min(corner>0 ? corner : pw_load(p,b+9),w/2,h/2)
    edge=((flags & Int32(16)) != 0 && (flags & Int32(2)) == 0) ? min(side>0 ? side : 6.0,size) : 0.0
    if edge>0
        if y<top+edge
            return x<left+size ? Int32(4) : x>=left+w-size ? Int32(6) : Int32(5)
        elseif y>=top+h-size && x<left+size
            return Int32(9)
        elseif y>=top+h-size && x>=left+w-size
            return Int32(11)
        elseif y>=top+h-edge
            return Int32(10)
        elseif x<left+edge
            return Int32(7)
        elseif x>=left+w-edge
            return Int32(8)
        end
    end
    if y<top+title
        both=(flags & Int32(4)) != 0 && (flags & Int32(8)) != 0
        cap=min(title,w/(both ? 2.0 : 1.0))
        (flags & Int32(4)) != 0 && x>=left+w-cap && return Int32(2)
        (flags & Int32(8)) != 0 && x<left+cap && return Int32(3)
        return Int32(1)
    end
    return Int32(0)
end

"""Cursor class for a window part: 1 horizontal, 2 vertical, 3/4 diagonal."""
@inline function portable_window_cursor(part::Int32)::Int32
    part==7 || part==8 ? Int32(1) : part==5 || part==10 ? Int32(2) :
    part==4 || part==11 ? Int32(3) : part==6 || part==9 ? Int32(4) : Int32(0)
end

@inline function pw_fit!(p::Ptr{Float64},b::Int32)
    width=pw_load(p,1); height=pw_load(p,2); inset=pw_load(p,3); f=pw_flags(p,b)
    w=min(pw_load(p,b+4),width); h=min(pw_load(p,b+5),height-inset)
    pw_store!(p,b+4,w); pw_store!(p,b+5,h)
    pw_store!(p,b+2,clamp(pw_load(p,b+2),0.0,width-w))
    pw_store!(p,b+3,clamp(pw_load(p,b+3),inset,height-pw_visible_h(p,b,f)))
    return nothing
end

"""Fit all records to a changed viewport and cancel any active capture."""
@inline function portable_window_viewport!(p::Ptr{Float64},width::Float64,height::Float64,inset::Float64)::Int32
    (width<=0 || height<=0) && return Int32(0)
    inset=clamp(inset,0.0,max(0.0,height-1.0))
    width==pw_load(p,1) && height==pw_load(p,2) && inset==pw_load(p,3) && return Int32(0)
    pw_store!(p,1,width); pw_store!(p,2,height); pw_store!(p,3,inset); pw_store!(p,5,0.0)
    count=pw_int(pw_load(p,4)); i=Int32(1)
    while i<=count
        pw_fit!(p,pw_base(i)); i+=Int32(1)
    end
    pw_store!(p,16,pw_load(p,16)+1.0)
    return Int32(1)
end

"""Apply raw primary-pointer input to window hit testing, stacking and capture.

Returns -1 for no window, 0 for content (host may route to a widget), and 1
when the window manager owns the gesture. Modifier bit 1 means Ctrl. A Ctrl
down in any movable window starts a title drag before its body or edges act.
"""
@inline function portable_window_pointer!(p::Ptr{Float64},phase::Int32,pointerid::Int32,x::Float64,y::Float64,buttons::Int32,mods::Int32)::Int32
    cap=pw_int(pw_load(p,5))
    if phase==Int32(1)
        cap!=0 && return pw_int(pw_load(p,6))==pointerid ? Int32(1) : Int32(0)
        (buttons & Int32(1))==0 && return Int32(0)
        i=portable_window_hit(p,x,y)
        i==0 && return Int32(-1)
        b=pw_base(i); flags=pw_flags(p,b); part=portable_window_part(p,i,x,y)
        if (mods & Int32(2))!=0 && (flags & Int32(32))!=0
            part=Int32(1)
        end
        count=pw_int(pw_load(p,4)); j=Int32(1); top=pw_load(p,b+6)
        while j<=count
            q=pw_base(j); f=pw_flags(p,q)
            if (f & Int32(1))!=0
                top=max(top,pw_load(p,q+6))
            end
            j+=Int32(1)
        end
        if pw_load(p,b+6)<top
            pw_store!(p,b+6,top+1.0)
        end
        pw_store!(p,14,pw_load(p,b+1)); pw_store!(p,15,pw_load(p,b+1)); pw_store!(p,16,pw_load(p,16)+1.0)
        part==0 && return Int32(0)
        pw_store!(p,5,i); pw_store!(p,6,pointerid); pw_store!(p,7,part)
        pw_store!(p,8,x); pw_store!(p,9,y)
        pw_store!(p,10,pw_load(p,b+2)); pw_store!(p,11,pw_load(p,b+3)); pw_store!(p,12,pw_load(p,b+4)); pw_store!(p,13,pw_load(p,b+5))
        return Int32(1)
    end
    (cap==0 || pw_int(pw_load(p,6))!=pointerid) && return Int32(0)
    phase==Int32(4) && (pw_store!(p,5,0.0); return Int32(1))
    (phase!=Int32(2) && phase!=Int32(3)) && return Int32(0)
    b=pw_base(cap); part=pw_int(pw_load(p,7)); flags=pw_flags(p,b)
    ox=pw_load(p,10); oy=pw_load(p,11); ow=pw_load(p,12); oh=pw_load(p,13)
    dx=x-pw_load(p,8); dy=y-pw_load(p,9); width=pw_load(p,1); height=pw_load(p,2); inset=pw_load(p,3)
    if part==Int32(1) && (flags & Int32(32))!=0
        pw_store!(p,b+2,clamp(ox+dx,0.0,width-pw_load(p,b+4)))
        pw_store!(p,b+3,clamp(oy+dy,inset,height-pw_visible_h(p,b,flags)))
    elseif part>=Int32(4) && part<=Int32(11)
        west=part==4 || part==7 || part==9; east=part==6 || part==8 || part==11
        north=part==4 || part==5 || part==6; south=part==9 || part==10 || part==11
        minw=min(pw_load(p,b+10),ow); minh=min(max(pw_load(p,b+11),pw_load(p,b+8)),oh)
        left=west ? min(max(ox+dx,0.0),ox+ow-minw) : ox
        right=east ? max(min(ox+ow+dx,width),ox+minw) : ox+ow
        top=north ? min(max(oy+dy,inset),oy+oh-minh) : oy
        bottom=south ? max(min(oy+oh+dy,height),oy+minh) : oy+oh
        pw_store!(p,b+2,left); pw_store!(p,b+3,top); pw_store!(p,b+4,right-left); pw_store!(p,b+5,bottom-top)
    end
    if phase==Int32(3)
        pw_store!(p,5,0.0)
        if portable_window_hit(p,x,y)==cap && portable_window_part(p,cap,x,y)==part
            if part==Int32(2) && (flags & Int32(4))!=0
                pw_store!(p,b+7,flags & ~Int32(1))
                pw_store!(p,14,0.0)
            elseif part==Int32(3) && (flags & Int32(8))!=0
                pw_store!(p,b+7,flags ⊻ Int32(2)); pw_fit!(p,b)
            end
        end
    end
    pw_store!(p,16,pw_load(p,16)+1.0)
    return Int32(1)
end

"""Open, close, collapse, expand or raise a stable window id.

Commands are open=1, close=2, collapse=3, expand=4, raise=5. Closing or
collapsing respects the window's capability flags. Returns 1 when changed.
"""
@inline function portable_window_command!(p::Ptr{Float64},id::Int32,command::Int32)::Int32
    count=pw_int(pw_load(p,4)); i=Int32(1); found=Int32(0)
    while i<=count
        if pw_int(pw_load(p,pw_base(i)+1))==id
            found=i; break
        end
        i+=Int32(1)
    end
    found==0 && return Int32(0)
    b=pw_base(found); flags=pw_flags(p,b); prior=flags
    if command==1
        flags |= Int32(1)
    elseif command==2
        (flags & Int32(4))==0 && return Int32(0)
        flags &= ~Int32(1)
    elseif command==3
        (flags & Int32(8))==0 && return Int32(0)
        flags |= Int32(2)
    elseif command==4
        (flags & Int32(8))==0 && return Int32(0)
        flags &= ~Int32(2)
    elseif command!=5
        return Int32(0)
    end
    if command==5 && (flags & Int32(1))==0
        return Int32(0)
    end
    pw_store!(p,b+7,flags)
    changed=flags!=prior
    if command==1 || command==5
        top=pw_load(p,b+6); j=Int32(1)
        while j<=count
            q=pw_base(j)
            if (pw_flags(p,q) & Int32(1))!=0
                top=max(top,pw_load(p,q+6))
            end
            j+=Int32(1)
        end
        if pw_load(p,b+6)<top
            pw_store!(p,b+6,top+1); changed=true
        end
        pw_store!(p,14,id)
    elseif command==2 && changed
        pw_int(pw_load(p,5))==found && pw_store!(p,5,0.0)
        pw_int(pw_load(p,14))==id && pw_store!(p,14,0.0)
    elseif (command==3 || command==4) && changed
        pw_int(pw_load(p,5))==found && pw_store!(p,5,0.0)
        pw_fit!(p,b)
    end
    if changed
        pw_store!(p,16,pw_load(p,16)+1.0)
        return Int32(1)
    end
    return Int32(0)
end

"""Validated native owner for the same linear-memory record used by Wasm.

Keys are stable host-facing names. Geometry, stacking, focus and pointer capture
live in `storage`; a host must validate inputs before calling the raw ABI.
"""
struct PortableWindowState
    storage::Vector{Float64}
    keys::Vector{String}
end

function portable_window_state(specs; size::Tuple{<:Real,<:Real},inset::Real=0)
    windows=map(w -> w isa WindowSpec ? window_named_tuple(w) : w, collect(specs))
    width,height=Float64.(size)
    all(isfinite,(width,height,inset)) && width>0 && height>0 || throw(ArgumentError("invalid desktop viewport"))
    all(w->w isa NamedTuple && all(k->haskey(w,k),(:key,:x,:y,:w,:h,:open,:collapsed,:closable,:collapsible,:resizable,:movable,:titleHeight,:resizeSize,:minWidth,:minHeight)),windows) ||
        throw(ArgumentError("expected floating window specifications"))
    keys=String[String(w.key) for w in windows]
    allunique(keys) || throw(ArgumentError("window keys must be unique"))
    data=zeros(Float64,PORTABLE_WINDOW_HEADER+PORTABLE_WINDOW_STRIDE*length(windows))
    data[1:4]=[0,0,0,length(windows)]
    for (i,w) in pairs(windows)
        all(isfinite,(w.x,w.y,w.w,w.h,w.titleHeight,w.resizeSize,w.minWidth,w.minHeight)) && w.w>0 && w.h>0 || throw(ArgumentError("invalid window geometry"))
        flags=Int(w.open)+2Int(w.collapsed)+4Int(w.closable)+8Int(w.collapsible)+16Int(w.resizable)+32Int(w.movable)
        b=PORTABLE_WINDOW_HEADER+(i-1)*PORTABLE_WINDOW_STRIDE
        data[b+1:b+11]=[i,w.x,w.y,w.w,w.h,i,flags,w.titleHeight,w.resizeSize,w.minWidth,w.minHeight]
    end
    state=PortableWindowState(data,keys)
    portable_window_viewport!(state,width,height,inset)
    return state
end

"""Read a window's retained geometry, stacking and flags by stable key."""
function portable_window_snapshot(state::PortableWindowState,key)
    i=findfirst(==(String(key)),state.keys)
    isnothing(i) && return nothing
    b=PORTABLE_WINDOW_HEADER+(i-1)*PORTABLE_WINDOW_STRIDE; v=state.storage
    flags=Int(v[b+7])
    return (;id=i,x=v[b+2],y=v[b+3],w=v[b+4],h=v[b+5],z=v[b+6],
             open=!iszero(flags & 1),collapsed=!iszero(flags & 2))
end

function portable_window_viewport!(state::PortableWindowState,width::Real,height::Real,inset::Real=0)
    all(isfinite,(width,height,inset)) && width>0 && height>0 || throw(ArgumentError("invalid desktop viewport"))
    v=state.storage
    GC.@preserve v portable_window_viewport!(pointer(v),Float64(width),Float64(height),Float64(inset))
end

function portable_window_hit(state::PortableWindowState,x::Real,y::Real)
    all(isfinite,(x,y)) || throw(ArgumentError("pointer coordinates must be finite"))
    v=state.storage
    return GC.@preserve v portable_window_hit(pointer(v),Float64(x),Float64(y))
end

function portable_window_pointer!(state::PortableWindowState,phase::Integer,id::Integer,x::Real,y::Real,buttons::Integer,mods::Integer=0)
    phase in 1:4 && typemin(Int32)<=id<=typemax(Int32) && typemin(Int32)<=buttons<=typemax(Int32) && typemin(Int32)<=mods<=typemax(Int32) && all(isfinite,(x,y)) ||
        throw(ArgumentError("invalid pointer event"))
    v=state.storage
    return GC.@preserve v portable_window_pointer!(pointer(v),Int32(phase),Int32(id),Float64(x),Float64(y),Int32(buttons),Int32(mods))
end

"""Read the prebuilt Julia-compiled, no-import WebAssembly window reducer."""
portable_windows_wasm() = read(joinpath(@__DIR__,"..","assets","portable_windows.wasm"))

"""Update one window's title geometry from scaled font metrics.

The caller supplies the measured title width, ascent and descent in logical
pixels, along with vertical padding and the space reserved for leading and
trailing title controls. Record slots 12:16 retain the base title height,
baseline, text x, text width and whether the title layout was initialized.
The resulting title and its hit area grow together; the full window grows if
needed and the viewport is refit. Text is centered within the remaining width
and clipped there. Shadows should use the window's resulting x/y/visible height.
"""
function portable_title_layout!(p::Ptr{Float64},id::Int32,measured::Float64,ascent::Float64,descent::Float64,padding::Float64,leading::Float64,trailing::Float64)::Int32
    count=pw_int(pw_load(p,4)); i=Int32(1)
    while i<=count
        b=pw_base(i)
        if pw_int(pw_load(p,b+1))==id
            base=pw_load(p,b+12)
            if pw_load(p,b+16)==0
                base=pw_load(p,b+8)
                pw_store!(p,b+12,base)
                pw_store!(p,b+16,1.0)
            end
            available=max(0.0,pw_load(p,2)-pw_load(p,3))
            title=min(available,max(base,ascent+descent+2padding))
            pw_store!(p,b+8,title)
            pw_store!(p,b+5,min(available,max(pw_load(p,b+5),title)))
            pw_fit!(p,b)
            width=pw_load(p,b+4); left=pw_load(p,b+2); top=pw_load(p,b+3)
            usable=max(0.0,width-leading-trailing)
            clipped=min(max(0.0,measured),usable)
            x=left+leading+(usable-clipped)/2
            baseline=top+(title-ascent-descent)/2+ascent
            pw_store!(p,b+13,baseline); pw_store!(p,b+14,x); pw_store!(p,b+15,clipped)
            pw_store!(p,16,pw_load(p,16)+1.0)
            return Int32(1)
        end
        i+=Int32(1)
    end
    return Int32(0)
end

function portable_title_layout!(state::PortableWindowState,key,measured::Real,ascent::Real,descent::Real,padding::Real,leading::Real,trailing::Real)
    numbers=Float64.((measured,ascent,descent,padding,leading,trailing))
    all(isfinite,numbers) && all(>=(0),numbers) || throw(ArgumentError("title metrics must be finite and nonnegative"))
    id=findfirst(==(String(key)),state.keys)
    isnothing(id) && return false
    v=state.storage
    return GC.@preserve v portable_title_layout!(pointer(v),Int32(id),numbers...)==1
end
