export RGBPicker, NumberStepper

"""
    RGBPicker(key; value=(0, 0, 0))
    RGBPicker(parent, name; value=(0, 0, 0))

Create a reusable view with three independently editable integer sliders and a
live color swatch that opens a picker. `value` is an RGB tuple with channels in `0:255`. Use
`viewkey(picker, :red)`, `:green`, `:blue`, or `:swatch` to address a child
when reading values, binding labels, or positioning controls. The swatch value
is an uppercase `#RRGGBB` string. Mounting the same view more than once creates
independent panel state. The two-argument form creates a view in a parent scope.

```julia
picker = RGBPicker(:accent; value=(42, 120, 200))
panel = mount(picker)
try
    @assert value(panel, viewkey(picker, :swatch)) == "#2A78C8"
finally
    close(panel)
end
```
"""
function RGBPicker end

function rgb_picker(scope::Tuple; value=(0,0,0))
    value isa Tuple && length(value) == 3 && all(x -> x isa Integer && !(x isa Bool) && 0 <= x <= 255,value) ||
        throw(ArgumentError("RGB value must be a tuple of three integers in 0:255"))
    return View(scope...) do k
        (Slider(k(:red),0:255;value=value[1]),
         Slider(k(:green),0:255;value=value[2]),
         Slider(k(:blue),0:255;value=value[3]),
         ColorSwatch(k(:swatch),(k(:red),k(:green),k(:blue)),true))
    end
end

RGBPicker(key::Symbol; kwargs...) = rgb_picker((key,);kwargs...)
RGBPicker(parent::ViewScope, name::Symbol; kwargs...) = rgb_picker((parent,name);kwargs...)

"""
    NumberStepper(key, range; value=first(range), caption="+1", enabled=true)
    NumberStepper(parent, name, range; ...)

Create a bounded integer field and an increment button. The button advances the
field by one and saturates at the range's upper bound. The field and button
are addressed with `viewkey(stepper, :field)` and `viewkey(stepper, :increment)`.
The button's activation count and enabled state use the ordinary `value`,
`enabled`, and `set_enabled!` APIs. The range follows `NumberField`'s rules.
"""
function NumberStepper end

function number_stepper(scope::Tuple, range::UnitRange{Int}; value=first(range), caption="+1", enabled::Bool=true)
    return View(scope...) do k
        (NumberField(k(:field),range;value),
         Button(k(:increment),caption;enabled,command=Increment(k(:field))))
    end
end
NumberStepper(key::Symbol, range::UnitRange{Int}; kwargs...) = number_stepper((key,),range;kwargs...)
NumberStepper(parent::ViewScope, name::Symbol, range::UnitRange{Int}; kwargs...) = number_stepper((parent,name),range;kwargs...)
