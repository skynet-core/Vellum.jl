const PICKER_CHECKER_BRIGHT = 128
const PICKER_CHECKER_DARK = 32

# HSV in the picker uses linear RGB; negative alpha represents additive color.
# Both the Julia and freestanding Wasm targets provide this intrinsic.
@inline function picker_pow(x::Float64, y::Float64)
    Base.llvmcall(("declare double @llvm.pow.f64(double, double)
define double @entry(double %x, double %y) {
 %r = call double @llvm.pow.f64(double %x, double %y)
 ret double %r
}", "entry"), Float64, Tuple{Float64,Float64}, x, y)
end
@inline function picker_srgb_to_linear(x::Real)
    v=abs(Float64(x))
    return copysign(v <= 0.04045 ? v/12.92 : picker_pow((v+0.055)/1.055,2.4), x)
end
@inline function picker_linear_to_srgb(x::Real)
    v=abs(Float64(x))
    return copysign(v <= 0.0031308 ? 12.92v : 1.055*picker_pow(v,1/2.4)-0.055, x)
end

@inline function picker_rgb_to_hsv(r::Real, g::Real, b::Real)
    lo, hi = min(r, g, b), max(r, g, b)
    range = hi - lo
    h = range == 0 ? 0.0 : hi == r ? (g - b) / (6range) :
        hi == g ? (b - r) / (6range) + 1/3 : (r - g) / (6range) + 2/3
    return ((h-floor(h)), hi == 0 ? 0.0 : 1 - lo / hi, hi)
end

@inline function picker_hsv_to_rgb(h::Real, s::Real, v::Real)
    h, s = (h-floor(h)), clamp(s, 0, 1)
    sector = Base.unsafe_trunc(Int32, floor(6h))
    f = 6h - sector
    p, q, t = v * (1-s), v * (1-f*s), v * (1-(1-f)*s)
    return sector == 0 ? (v,t,p) : sector == 1 ? (q,v,p) :
        sector == 2 ? (p,v,t) : sector == 3 ? (p,q,v) :
        sector == 4 ? (t,p,v) : (v,p,q)
end

@inline picker_rgb8_to_hsv(r::Integer, g::Integer, b::Integer) =
    picker_rgb_to_hsv(picker_srgb_to_linear(r/255), picker_srgb_to_linear(g/255), picker_srgb_to_linear(b/255))
@inline function picker_hsv_to_rgb8(h::Real, s::Real, v::Real)
    rgb = picker_hsv_to_rgb(h,s,v)
    return ntuple(i -> Base.unsafe_trunc(Int32, clamp(picker_linear_to_srgb(rgb[i]),0,1)*255 + 0.5), 3)
end

"""Picker HSVA with gamma-encoded value; negative alpha denotes additive blending."""
struct PickerColor
    h::Float64
    s::Float64
    v::Float64
    a::Float64
end

"""Create a picker color from unmultiplied gamma-encoded RGB bytes and linear alpha."""
@inline function picker_from_srgba(r::Integer, g::Integer, b::Integer, a::Integer=255)
    all(x -> 0 <= x <= 255, (r,g,b,a)) || throw(ArgumentError("channels must be in 0:255"))
    h,s,v = picker_rgb8_to_hsv(r,g,b)
    return PickerColor(h,s,picker_linear_to_srgb(v),a/255)
end

"""Return unmultiplied gamma RGB bytes and the magnitude of linear alpha."""
@inline function picker_to_srgba(c::PickerColor)
    r,g,b = picker_hsv_to_rgb8(c.h,c.s,picker_srgb_to_linear(c.v))
    return (r,g,b,Base.unsafe_trunc(Int32,clamp(abs(c.a),0,1)*255+0.5))
end
@inline function picker_hex(c::PickerColor,policy::Int)
    rgba = picker_to_srgba(c)
    return "#" * uppercase(join(string(rgba[i];base=16,pad=2) for i in 1:(policy == 0 ? 3 : 4)))
end

"""Format the currently displayed unmultiplied channels for copying."""
@inline function picker_copy_text(c::PickerColor,policy::Int,linear::Bool)
    count = policy == 0 || c.a < 0 ? 3 : 4
    if !linear
        values = picker_to_srgba(c)
        return join((string(values[i]) for i in 1:count),", ")
    end
    values = picker_to_linear(c)
    format(x) = begin
        n = round(Int,abs(x)*1000)
        (x < 0 ? "-" : "") * string(div(n,1000)) * "." * lpad(string(mod(n,1000)),3,'0')
    end
    return join((format(values[i]) for i in 1:count),", ")
end

"""Return unmultiplied linear RGB and signed alpha for numeric editing."""
@inline function picker_to_linear(c::PickerColor)
    r,g,b = picker_hsv_to_rgb(c.h,c.s,picker_srgb_to_linear(c.v))
    return (r,g,b,c.a)
end

"""Replace RGB from linear numeric channels while retaining the blending mode."""
@inline function picker_with_linear_rgb(c::PickerColor,r::Real,g::Real,b::Real)
    all(isfinite,(r,g,b)) || throw(ArgumentError("RGB channels must be finite"))
    h,s,v = picker_rgb_to_hsv(r,g,b)
    return PickerColor(h,s,picker_linear_to_srgb(v),c.a)
end

"""Replace gamma-byte RGB while retaining alpha, including additive mode."""
@inline function picker_with_rgb8(c::PickerColor,r::Integer,g::Integer,b::Integer)
    all(x -> 0 <= x <= 255,(r,g,b)) || throw(ArgumentError("channels must be in 0:255"))
    return picker_with_linear_rgb(c,picker_srgb_to_linear(r/255),picker_srgb_to_linear(g/255),picker_srgb_to_linear(b/255))
end

"""Change saturation/value, hue, or alpha while preserving the other coordinates."""
@inline function picker_change(c::PickerColor, part::Symbol, x::Real, y::Real=0)
    isfinite(x) && isfinite(y) || throw(ArgumentError("picker coordinates must be finite"))
    if part === :sv
        return PickerColor(c.h,clamp(x,0,1),clamp(1-y,0,1),c.a)
    elseif part === :hue
        return PickerColor(clamp(x,0,1),c.s,c.v,c.a)
    elseif part === :alpha
        return PickerColor(c.h,c.s,c.v,clamp(x,0,1))
    elseif part === :additive
        return PickerColor(c.h,c.s,c.v,-abs(c.a))
    elseif part === :normal
        return PickerColor(c.h,c.s,c.v,abs(c.a))
    elseif part === :opaque
        return PickerColor(c.h,c.s,c.v,1.0)
    end
    throw(ArgumentError("unknown picker part"))
end

# Policy: 0 opaque, 1 blend, 2 blend plus additive.
@inline function picker_popup_layout(ax,ay,aw,ah,vw,vh,policy,additive)
    height = 403.0 - (policy == 2 ? 0.0 : 23.0) - (policy == 0 || additive ? 23.0 : 0.0)
    scale = max(0.0,min(1.0,vw/289,vh/height))
    w, h = 289scale, height*scale
    x = clamp(ax,0,max(0,vw-w))
    below = ay+ah
    y = below+h <= vh ? below : clamp(ay-h,0,max(0,vh-h))
    return (Float64(x),Float64(y),Float64(w),Float64(h))
end

@inline function picker_part_rect(panel,part,policy,additive)
    x,y,w,h = panel
    height = 403.0 - (policy == 2 ? 0.0 : 23.0) - (policy == 0 || additive ? 23.0 : 0.0)
    sx,sy = w/289,h/height
    top = policy == 2 ? 76 : 53
    rect = part == 1 ? (7,7,26,20) : part == 2 ? (34,7,24,20) :
        part == 3 ? (62,7,47,20) : part == 4 ? (111,7,53,20) :
        part == 5 ? (166,7,39,20) : part == 6 ? (207,7,65,20) :
        part == 7 ? (7,30,275,20) : part == 8 ? (69,53,65,20) :
        part == 9 ? (138,53,100,20) : part == 10 ? (7,top,275,275) :
        part == 11 ? (7,top+278,275,20) : part == 12 ? (7,top+301,275,20) : (0,0,0,0)
    if ((part == 6 || part == 12) && (policy == 0 || additive)) || ((part == 8 || part == 9) && policy != 2)
        return (Float64(x),Float64(y),0.0,0.0)
    end
    return (Float64(x+rect[1]*sx),Float64(y+rect[2]*sy),Float64(rect[3]*sx),Float64(rect[4]*sy))
end
