"""
    SceneEffect{F}

A scene color program with a CPU callable of type `F`, optional Vulkan GLSL text and four immutable UInt32 parameters.

The callable receives `(color, id, x, y, p0, p1, p2, p3)` as UInt32 values,
returns a packed RGB word, and runs only for visible scene pixels. Alpha is
forced to 255. `vulkan_glsl` optionally supplies the corresponding function
`uint user_effect(uint,uint,uint,uint,uint,uint,uint,uint)`. `fallback=:error`
is currently the only supported fallback policy. A GPU-only effect has
`cpu=nothing` and is rejected on CPU before a target is reserved.
"""
struct SceneEffect{F}
    cpu::F
    vulkan_glsl::Union{Nothing,String}
    params::NTuple{4,UInt32}
end

"""
    effect_params(params) -> NTuple{4,UInt32}

Copy four integer parameters into the scene ABI. Boolean values, out-of-range
values and lengths other than four raise an `ArgumentError`.
"""
function effect_params(params)
    length(params)==4 || throw(ArgumentError("scene effects require four UInt32 parameters"))
    all(x -> x isa Integer && !(x isa Bool) && 0<=x<=typemax(UInt32),params) ||
        throw(ArgumentError("scene effect parameters must be UInt32 values"))
    return Tuple(UInt32.(params))
end

"""
    SceneEffect(; cpu=nothing, vulkan_glsl=nothing, params=(0,0,0,0), fallback=:error)

Create a scene effect with one or both renderer variants. The CPU callable receives
eight UInt32 arguments. The native string defines `uint user_effect(...)`. Opening
a surface selects the matching variant and propagates errors from shader compilation.
"""
function SceneEffect(;cpu=nothing,vulkan_glsl=nothing,params=(0,0,0,0),fallback=:error)
    fallback === :error || throw(ArgumentError("only fallback=:error is currently supported"))
    (cpu !== nothing || vulkan_glsl !== nothing) || throw(ArgumentError("supply a CPU function or Vulkan shader"))
    cpu === nothing || applicable(cpu,ntuple(_->UInt32(0),8)...) ||
        throw(ArgumentError("CPU effect must accept eight UInt32 arguments"))
    vulkan_glsl === nothing || vulkan_glsl isa AbstractString || throw(ArgumentError("Vulkan shader must be GLSL text"))
    return SceneEffect(cpu,isnothing(vulkan_glsl) ? nothing : String(vulkan_glsl),effect_params(params))
end

"""
    SceneEffect(effect::SceneEffect; params=effect.params, fallback=:error)

Reuse the existing programs and copy four parameter values for a new descriptor.
"""
function SceneEffect(effect::SceneEffect;params=effect.params,fallback=:error)
    return SceneEffect(;cpu=effect.cpu,vulkan_glsl=effect.vulkan_glsl,params,fallback)
end

"""
    effect_red(color::UInt32) -> UInt32

Return the least-significant eight bits, the red sRGB channel.
"""
effect_red(color::UInt32) = color & UInt32(255)
"""
    effect_green(color::UInt32) -> UInt32

Return the green sRGB channel as an integer between zero and 255.
"""
effect_green(color::UInt32) = (color >> 8) & UInt32(255)
"""
    effect_blue(color::UInt32) -> UInt32

Return the blue sRGB channel as an integer between zero and 255.
"""
effect_blue(color::UInt32) = (color >> 16) & UInt32(255)
"""
    effect_rgb(r::UInt32, g::UInt32, b::UInt32) -> UInt32

Clamp each channel to 255 and pack RGB with red in the low byte. The scene renderer supplies opacity.
"""
effect_rgb(r::UInt32,g::UInt32,b::UInt32) = min(r,UInt32(255)) | (min(g,UInt32(255)) << 8) | (min(b,UInt32(255)) << 16)

"""
    validate_effect_expr(ex, locals)

Validate an effect expression and return its result category. Declarations extend the current scope.
Each branch gets a copy, and unsupported syntax or type combinations raise an `ArgumentError`.
"""
function validate_effect_expr(ex,locals)
    ex isa LineNumberNode && return :void
    ex isa Bool && return :bool
    ex isa Integer && throw(ArgumentError("use UInt32(...) for effect integer constants"))
    ex isa Symbol && return get(locals,ex) do
        throw(ArgumentError("unsupported effect variable $ex"))
    end
    ex isa Expr || throw(ArgumentError("unsupported scene effect expression $ex"))
    a = ex.args
    if ex.head === :block
        for child in a
            validate_effect_expr(child,locals)
        end
        return :void
    elseif ex.head === :return
        length(a)==1 && validate_effect_expr(a[1],locals) === :uint ||
            throw(ArgumentError("scene effects must return a UInt32 expression"))
        return :void
    elseif ex.head === :if || ex.head === :elseif
        condition = a[1]
        if ex.head === :elseif && Meta.isexpr(condition,:block)
            expressions = filter(child -> !(child isa LineNumberNode),condition.args)
            length(expressions)==1 || throw(ArgumentError("invalid effect elseif condition"))
            condition = only(expressions)
        end
        validate_effect_expr(condition,locals) === :bool || throw(ArgumentError("effect conditions must be Boolean"))
        foreach(child->validate_effect_expr(child,copy(locals)),a[2:end])
        return :void
    elseif ex.head in (:&&,:||)
        all(child->validate_effect_expr(child,locals)===:bool,a) || throw(ArgumentError("effect logical operands must be Boolean"))
        return :bool
    elseif ex.head === :(=)
        lhs,rhs = a
        validate_effect_expr(rhs,locals) === :uint || throw(ArgumentError("effect assignments must be UInt32"))
        if Meta.isexpr(lhs,:(::))
            name,type = lhs.args
            name isa Symbol && type === :UInt32 && !haskey(locals,name) || throw(ArgumentError("effect locals must be unique and typed UInt32"))
            locals[name] = :uint
        elseif !(lhs isa Symbol && get(locals,lhs,nothing) === :uint)
            throw(ArgumentError("unsupported effect assignment"))
        end
        return :void
    elseif ex.head === :call
        op = first(a)
        op in (:min,:max,:UInt32,:effect_red,:effect_green,:effect_blue,:effect_rgb) && haskey(locals,op) && throw(ArgumentError("effect argument or local shadows an intrinsic: $op"))
        if op === :UInt32 && length(a)==2 && a[2] isa Integer && !(a[2] isa Bool) && 0<=a[2]<=typemax(UInt32)
            return :uint
        elseif op in (:effect_red,:effect_green,:effect_blue) && length(a)==2
            validate_effect_expr(a[2],locals) === :uint || throw(ArgumentError("effect color must be UInt32"))
            return :uint
        elseif op === :effect_rgb && length(a)==4
            all(child->validate_effect_expr(child,locals)===:uint,a[2:end]) || throw(ArgumentError("effect channels must be UInt32"))
            return :uint
        elseif op in (:<<,:>>) && length(a)==3 && a[3] isa Integer && !(a[3] isa Bool) && 0<=a[3]<=31
            validate_effect_expr(a[2],locals) === :uint || throw(ArgumentError("shift value must be UInt32"))
            return :uint
        elseif op === :! && length(a)==2
            validate_effect_expr(a[2],locals) === :bool || throw(ArgumentError("! requires a Boolean"))
            return :bool
        elseif op in (:<,:>,:<=,:>=,:(==),:(!=)) && length(a)==3
            all(child->validate_effect_expr(child,locals)===:uint,a[2:end]) || throw(ArgumentError("comparison operands must be UInt32"))
            return :bool
        elseif op in (:+,:-,:*,:&,:|,:min,:max) && length(a)==3
            all(child->validate_effect_expr(child,locals)===:uint,a[2:end]) || throw(ArgumentError("effect arithmetic operands must be UInt32"))
            return :uint
        end
        throw(ArgumentError("unsupported scene effect operation $op"))
    end
    throw(ArgumentError("unsupported scene effect expression $(ex.head)"))
end

"""
    effect_returns(ex) -> Bool

Return true if each path through the supported block ends in an explicit return.
"""
function effect_returns(ex)
    ex isa Expr || return false
    ex.head === :return && return true
    if ex.head === :block
        statements = filter(x -> !(x isa LineNumberNode),ex.args)
        return !isempty(statements) && effect_returns(last(statements))
    elseif ex.head in (:if,:elseif)
        return length(ex.args)==3 && effect_returns(ex.args[2]) && effect_returns(ex.args[3])
    end
    return false
end

"""
    effect_names!(mapping, ex)

Record each user-declared local with a private GLSL name and return the updated mapping.
A duplicate declaration raises an `ArgumentError`.
"""
function effect_names!(mapping,ex)
    ex isa Expr || return mapping
    if ex.head === :(=) && Meta.isexpr(ex.args[1],:(::))
        name = ex.args[1].args[1]
        haskey(mapping,name) && throw(ArgumentError("effect locals must be unique across branches"))
        mapping[name] = Symbol("_ve_local_",length(mapping)+1)
    end
    foreach(child->effect_names!(mapping,child),ex.args)
    return mapping
end

"""
    effect_rename(ex, mapping)

Build a renamed expression for the GPU compiler, preserving operator and type bindings.
"""
function effect_rename(ex,mapping)
    ex isa Symbol && return get(mapping,ex,ex)
    ex isa Expr || return ex
    if ex.head === :call
        return Expr(:call,ex.args[1],(effect_rename(x,mapping) for x in ex.args[2:end])...)
    elseif ex.head === :(::)
        return Expr(:(::),effect_rename(ex.args[1],mapping),ex.args[2])
    end
    return Expr(ex.head,(effect_rename(x,mapping) for x in ex.args)...)
end

"""
    effect_cpu_body(ex)

Build a CPU expression with arithmetic and scene helpers bound to their defining modules.
"""
function effect_cpu_body(ex)
    ex isa Expr || return ex
    if ex.head === :call
        op = ex.args[1]
        intrinsics = (:effect_red,:effect_green,:effect_blue,:effect_rgb)
        owner = op in intrinsics ? (@__MODULE__) : op === :UInt32 ? Core : Base
        return Expr(:call,GlobalRef(owner,op),(effect_cpu_body(x) for x in ex.args[2:end])...)
    elseif ex.head === :(::)
        return Expr(:(::),effect_cpu_body(ex.args[1]),GlobalRef(Core,:UInt32))
    end
    return Expr(ex.head,(effect_cpu_body(x) for x in ex.args)...)
end

"""
    @scene_effect(fn)

Build a `SceneEffect` from a typed Julia function. Its UInt32 arguments are packed color,
object ID, zero-based x and y, and four parameters. Return a packed RGB word from every path.
The macro validates the expression before either renderer can use it.
"""
macro scene_effect(fn)
    Meta.isexpr(fn,:function) || throw(ArgumentError("@scene_effect expects a function definition"))
    signature,body = fn.args
    Meta.isexpr(signature,:(::)) && signature.args[2] === :UInt32 || throw(ArgumentError("scene effect must return UInt32"))
    call = signature.args[1]
    Meta.isexpr(call,:call) && length(call.args)==9 || throw(ArgumentError("scene effect requires eight typed UInt32 arguments"))
    args = call.args[2:end]
    all(a -> Meta.isexpr(a,:(::)) && a.args[1] isa Symbol && a.args[2] === :UInt32,args) ||
        throw(ArgumentError("scene effect arguments must all be typed UInt32"))
    names = [a.args[1] for a in args]
    allunique(names) || throw(ArgumentError("scene effect argument names must be unique"))
    validate_effect_expr(body,Dict(n=>:uint for n in names))
    effect_returns(body) || throw(ArgumentError("every scene effect path must return UInt32"))
    mapping = Dict(n=>Symbol("_ve_arg_",i) for (i,n) in pairs(names))
    effect_names!(mapping,body)
    renamed = effect_rename(body,mapping)
    code = "uint user_effect("*join(("uint "*String(mapping[n]) for n in names),", ")*") {\n"*
           VulkanBackend.QueueKernel.shader_stmt(renamed)*"}\n"
    call.args[1] isa Symbol || throw(ArgumentError("scene effect function must have a name"))
    private = gensym(:scene_effect)
    cpuargs = [Expr(:(::),n,GlobalRef(Core,:UInt32)) for n in names]
    cpucall = Expr(:call,private,cpuargs...)
    cpufn = Expr(:function,Expr(:(::),cpucall,GlobalRef(Core,:UInt32)),effect_cpu_body(body))
    constructor = GlobalRef(@__MODULE__,:SceneEffect)
    return esc(quote
        let
            $cpufn
            $constructor(;cpu=$private,vulkan_glsl=$code)
        end
    end)
end
