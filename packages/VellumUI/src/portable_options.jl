"""Desktop Options used by the compiled layout, input and texture allocators."""
module PortableOptions
using ..BrowserWire
import ..PortableProperties as P
import ..PortableWindowManager as WM

const MAX_PASSES = Int32(98)
const REPAINT_ON_CHANGE = Int32(99)
const ZOOM = Int32(100)
const KEYBOARD_ZOOM = Int32(101)
const WARN_IDS = Int32(102)
const REDUCE_TEXTURE_MEMORY = Int32(103)

# Per-instance storage for the layout signatures, compact and zoom state,
# and the window geometry saved while zoomed.
@inline storage() = Ptr{UInt64}(UInt(reinterpret(UInt32, BrowserWire.foreign(Val(:wire_options), Int32))))
@inline at(list::Int32, index::Int32) = WM.index(list, index)
@inline function pixel_ratio()
    window = global_handle(Val(:window))
    ratio = num(window, :devicePixelRatio)
    release(window)
    return isfinite(ratio) && ratio > 0 ? ratio : 1.0
end

function desktopTextDensity()::Float64
    ratio = pixel_ratio()
    return P.bool_at(REDUCE_TEXTURE_MEMORY) ? min(ratio, 1.0) : ratio
end

@inline function backing_density(w, h, ratio, compact)
    compact && return min(ratio, 1.0)
    twice = 2ratio
    return twice * max(w, h) <= 8192 && twice^2 * w * h <= 8388608 ? twice : ratio
end

function desktopSampling(size::Int32)::Float64
    w = at(size,Int32(0)); h = at(size,Int32(1))
    result = backing_density(valueof(w), valueof(h), pixel_ratio(), P.bool_at(REDUCE_TEXTURE_MEMORY))
    release(w); release(h)
    return result
end

@inline function zoom_shortcut(event::Int32)
    P.bool_at(KEYBOARD_ZOOM) || return false
    (num(event,:ctrlKey) == 1 || num(event,:metaKey) == 1) && num(event,:altKey) != 1 || return false
    value = P.number_at(ZOOM)
    if keyeq(event,:key,Val(Symbol("+"))) || keyeq(event,:key,Val(Symbol("=")))
        value += 0.1
    elseif keyeq(event,:key,Val(Symbol("-")))
        value -= 0.1
    elseif keyeq(event,:key,Val(Symbol("0")))
        value = 1.0
    else
        return false
    end
    P.set_number!(ZOOM,clamp(floor(value*100+0.5)/100,0.1,10.0))
    return true
end

# Keep the unclipped bounds so repeated zooms at a viewport edge are reversible.
# A drag or resize replaces the previously projected value for that dimension.
@inline function zoom_windows!(windows,factor::Float64,remember::Bool)
    n=WM.pw_int(WM.pw_load(windows,4))
    n>0 || return nothing
    data=storage()
    address=unsafe_load(data,5) % Int32
    reusable=WM.pw_load(windows,23)==1.0 && unsafe_load(data,6)==UInt64(n) && address!=0
    if !reusable && remember
        address=BrowserWire.foreign(Val(:wire_resize_slots),Int32,address,Int32(64)*n)
        unsafe_store!(data,UInt64(reinterpret(UInt32,address)),5)
        unsafe_store!(data,UInt64(n),6)
    end
    bounds=Ptr{Float64}(UInt(reinterpret(UInt32,address)))
    for i in Int32(1):n
        record=WM.pw_base(i)
        start=(i-Int32(1))*Int32(8)
        for field in Int32(2):Int32(5)
            j=start+field-Int32(1)
            value=WM.pw_load(windows,record+field)
            if reusable && value==unsafe_load(bounds,j+Int32(4))
                value=unsafe_load(bounds,j)
            end
            desired=value*factor
            WM.pw_store!(windows,record+field,desired)
            remember && address!=0 && unsafe_store!(bounds,desired,j)
        end
        for field in Int32(8):Int32(12)
            WM.pw_store!(windows,record+field,WM.pw_load(windows,record+field)*factor)
        end
        WM.pw_fit!(windows,record)
        if remember && address!=0
            for field in Int32(2):Int32(5)
                unsafe_store!(bounds,WM.pw_load(windows,record+field),start+field+Int32(3))
            end
        end
    end
    WM.pw_store!(windows,23,remember && address!=0 ? 1.0 : 0.0)
    if !remember && address!=0
        BrowserWire.foreign(Val(:wire_free),Nothing,address)
        unsafe_store!(data,zero(UInt64),5);unsafe_store!(data,zero(UInt64),6)
    end
    return nothing
end

@inline function apply_display!(host::Int32,state::Int32,w::Float64,h::Float64)
    host == 0 && return
    data = storage()
    zoom = P.number_at(ZOOM)
    compact = UInt64(P.bool_at(REDUCE_TEXTURE_MEMORY))
    if compact != unsafe_load(data,3)
        call_method(host,:resize,w,h)
        unsafe_store!(data,compact,3)
    end
    isfinite(zoom) || return
    zoom==1.0 && unsafe_load(data,4)==0 && return
    base = num(host,:defaultTextSize)
    current = num(state,:hostTextSize)
    if isfinite(base) && current>0 && base>0
        requested=base*clamp(zoom,0.1,10.0)
        if requested!=current
            WM.setnum(state,Val(:hostTextSize),requested)
            zoom_windows!(WM.wmstate(),requested/current,zoom!=1.0)
        end
        unsafe_store!(data,UInt64(zoom!=1.0),4)
    end
    return nothing
end

const FNV_OFFSET = UInt64(0xcbf29ce484222325)
@inline mix(hash, value::UInt64) = (hash ⊻ value) * UInt64(0x100000001b3)
@inline function hash_field(hash::UInt64, hit::Int32, key::Val)
    value = handle(hit,key)
    if BrowserWire.foreign(Val(:_emval_is_string),Int32,value) & 1 != 0
        address = BrowserWire.foreign(Val(:wire_pack_text),Int32,value)
        text = Ptr{UInt32}(UInt(reinterpret(UInt32,address)))
        length = unsafe_load(text)
        hash = mix(hash, UInt64(length))
        chars = Ptr{UInt16}(text+4)
        for i in UInt32(1):length
            hash = mix(hash,UInt64(unsafe_load(chars,i)))
        end
        BrowserWire.foreign(Val(:wire_free),Nothing,address)
    else
        hash = mix(hash,reinterpret(UInt64,valueof(value)))
    end
    release(value)
    return hash
end

@inline function duplicate_table(count::Int32)
    size = Int32(16)
    while size < Int64(count)*2 && size < Int32(1)<<26
        size *= Int32(2)
    end
    count >= size && return (Ptr{UInt64}(0),Int32(0))
    address = BrowserWire.foreign(Val(:wire_resize_slots),Int32,Int32(0),size*Int32(8))
    address == 0 && return (Ptr{UInt64}(0),Int32(0))
    table = Ptr{UInt64}(UInt(reinterpret(UInt32,address)))
    for i in Int32(1):size
        unsafe_store!(table,zero(UInt64),i)
    end
    return (table,size)
end

@inline function repeated!(table::Ptr{UInt64},size::Int32,id::UInt64)
    size == 0 && return false
    id |= UInt64(id==0)
    mask = (size-Int32(1)) % UInt64
    slot = ((id & mask) % Int32) + Int32(1)
    while true
        entry = unsafe_load(table,slot)
        entry == id && return true
        if entry == 0
            unsafe_store!(table,id,slot)
            return false
        end
        slot = (slot & (size-Int32(1)))+Int32(1)
    end
end

# Hash visible identities and rectangles only when the user requests layout
# diagnostics. Stable time, color and text changes do not cause layout retries.
@inline function audit_layout!(result::Int32,repaint::Bool,warn::Bool)
    hits = handle(result,Val(:hits))
    n = Base.unsafe_trunc(Int32,num(hits,:length))
    table,capacity = warn ? duplicate_table(n) : (Ptr{UInt64}(0),Int32(0))
    signature = FNV_OFFSET
    duplicate = zero(UInt64)
    for i in Int32(0):n-Int32(1)
        hit = at(hits,i)
        id = hash_field(hash_field(FNV_OFFSET,hit,Val(:win)),hit,Val(:key))
        id = hash_field(id,hit,Val(:id))
        if warn && repeated!(table,capacity,id) && duplicate == 0
            duplicate = id
            if duplicate != unsafe_load(storage(),2)
                console = global_handle(Val(:console))
                message = str(Val(Symbol("VellumUI duplicate widget ID")))
                window = handle(hit,Val(:win)); key = handle(hit,Val(:key))
                release(call_handle(console,Val(:warn),message,window,key))
                release(key); release(window); release(message); release(console)
            end
        end
        if repaint
            signature = mix(signature,id)
            signature = mix(signature,reinterpret(UInt64,num(hit,:x)))
            signature = mix(signature,reinterpret(UInt64,num(hit,:y)))
            signature = mix(signature,reinterpret(UInt64,num(hit,:w)))
            signature = mix(signature,reinterpret(UInt64,num(hit,:h)))
        end
        release(hit)
    end
    if capacity != 0
        BrowserWire.foreign(Val(:wire_free),Nothing,(UInt(table) % Int32))
    end
    release(hits)
    previous = unsafe_load(storage(),1)
    unsafe_store!(storage(),repaint ? signature : zero(UInt64),1)
    unsafe_store!(storage(),duplicate,2)
    return repaint && previous != signature
end

@inline function layout(scene,manager,state,width,height,demo)
    result = BrowserWire.invoke(scene,manager,state,width,height)
    demo || return result
    repaint = P.bool_at(REPAINT_ON_CHANGE)
    warn = P.bool_at(WARN_IDS)
    if !repaint && !warn
        unsafe_store!(storage(),zero(UInt64),1);unsafe_store!(storage(),zero(UInt64),2)
        return result
    end
    limit = Base.unsafe_trunc(Int32,clamp(P.number_at(MAX_PASSES),1.0,10.0))
    pass = Int32(1)
    while audit_layout!(result,repaint,warn)
        if pass >= limit
            scheduler = handle(state,Val(:diagnosticInvalidate))
            release(BrowserWire.invoke(scheduler));release(scheduler)
            break
        end
        release(result)
        result = BrowserWire.invoke(scene,manager,state,width,height)
        pass += Int32(1)
    end
    return result
end
end
