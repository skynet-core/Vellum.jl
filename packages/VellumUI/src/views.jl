export View, ViewScope, viewkey

"""A callable namespace supplied to a `View` builder; call it with a child Symbol."""
struct ViewScope
    path::Tuple{Vararg{Symbol}}
end

"""
    View(:instance) do key
        (TextField(key(:name)), Label(key(:greeting), (key(:name),), name -> string("Hello ", name)))
    end

Build a reusable group under an instance-specific key scope. The builder runs
once and returns widgets, views, or tuples or vectors containing them. Use
`key(:name)` for widget keys and dependencies. `View(key, :nested) do child
... end` creates a nested scope. Distinct paths produce distinct keys. Each
mount owns independent state. Pass views alongside widgets to `mount` or
`Page`; retrieve keys with `viewkey(view, :name)` or
`viewkey(view, :nested, :name)`. Avoid flat keys equal to generated keys.
"""
struct View
    scope::ViewScope
    widgets::Vector{Widget}
end

"""Return the generated widget key at a path relative to a view or its scope."""
function viewkey(scope::ViewScope, names::Symbol...)
    isempty(names) && throw(ArgumentError("a view key requires a child name"))
    return Symbol("__vellum_view__", join((string(ncodeunits(String(part)), ":", String(part)) for part in (scope.path..., names...))))
end
(scope::ViewScope)(name::Symbol) = viewkey(scope,name)
viewkey(view::View, names::Symbol...) = viewkey(view.scope,names...)

function append_view_items!(widgets::Vector{Widget}, item)
    if item isa Widget
        push!(widgets,item)
    elseif item isa View
        append!(widgets,item.widgets)
    elseif item isa Union{Tuple,AbstractVector}
        for child in item
            append_view_items!(widgets,child)
        end
    else
        throw(ArgumentError("a view must contain widgets, views, tuples or vectors"))
    end
    return widgets
end

function build_view(builder, scope::ViewScope)
    widgets = append_view_items!(Widget[],builder(scope))
    isempty(widgets) && throw(ArgumentError("a view requires at least one widget"))
    return View(scope,widgets)
end
View(builder::Function, name::Symbol) = build_view(builder,ViewScope((name,)))
View(builder::Function, parent::ViewScope, name::Symbol) = build_view(builder,ViewScope((parent.path...,name)))

# Decode valid generated paths for human-readable default page captions.
function view_key_name(key::Symbol)
    raw = String(key)
    prefix = "__vellum_view__"
    startswith(raw,prefix) || return raw
    bytes = codeunits(raw)
    pos = ncodeunits(prefix)+1
    lastpart = nothing
    count = 0
    while pos <= length(bytes)
        start = pos
        while pos <= length(bytes) && UInt8('0') <= bytes[pos] <= UInt8('9')
            pos += 1
        end
        (pos > start && pos <= length(bytes) && bytes[pos] == UInt8(':')) || return raw
        len = tryparse(Int,String(Vector{UInt8}(bytes[start:pos-1])))
        (isnothing(len) || len > length(bytes)-pos) && return raw
        pos += 1
        part = String(Vector{UInt8}(bytes[pos:pos+len-1]))
        isvalid(part) || return raw
        lastpart = part
        pos += len
        count += 1
    end
    return count >= 2 ? lastpart : raw
end
