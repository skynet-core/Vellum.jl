export CheckBox, Button, Increment, enabled, set_enabled!, set_caption!, activate!

"""
    CheckBox(key, caption; checked=false)

Mount a labeled on/off control. Its Boolean value can be read with `value`
or used as a label dependency. Click the control or press Space to toggle it.
"""
struct CheckBox <: Widget
    key::Symbol
    caption::String
    checked::Bool
    function CheckBox(key::Symbol,caption::AbstractString;checked::Bool=false)
        isempty(strip(caption)) && throw(ArgumentError("a checkbox requires a caption"))
        new(key,single_line(caption),checked)
    end
end

"""
    Increment(target::Symbol)

A portable button command that advances a mounted `Slider` or `NumberField`
by one stop and saturates at its upper bound. The button count, target and
bound labels commit together. Standalone browser exports support this command.
"""
struct Increment
    target::Symbol
end

"""
    Button(key, caption; enabled=true, command=nothing)

Mount a push button. Its value counts activations, starting at zero. Click it
or focus it and press Enter or Space. Use `set_enabled!(panel,key,flag)` to
change its panel-owned enabled state. An optional `command(panel)` runs once
per activation on the Julia host after the count is updated. Standalone browser
export supports buttons without commands and the declarative `Increment`
command. Arbitrary Julia commands can use file I/O and require the Julia host.
"""
struct Button{F} <: Widget
    key::Symbol
    caption::String
    enabled::Bool
    command::F
    function Button(key::Symbol,caption::AbstractString;enabled::Bool=true,command=nothing)
        isempty(strip(caption)) && throw(ArgumentError("a button requires a caption"))
        new{typeof(command)}(key,single_line(caption),enabled,command)
    end
end

activate!(panel,widget::CheckBox) = set_input!(panel,widget.key,!value(panel,widget.key))
function activate!(panel,widget::Button)
    enabled(panel,widget.key) || return false
    widget.key in panel.commanding && return false
    push!(panel.commanding,widget.key)
    try
        if widget.command isa Increment
            activate_increment!(panel,widget)
        else
            set_input!(panel,widget.key,Base.checked_add(value(panel,widget.key),1))
            isnothing(widget.command) || widget.command(panel)
        end
        return true
    finally
        delete!(panel.commanding,widget.key)
    end
end

"""Return the two centered segments of a check mark in a square indicator."""
checkbox_mark_segments(x,y,side) = ((x+0.23side,y+0.51side,x+0.43side,y+0.70side),
                                     (x+0.43side,y+0.70side,x+0.78side,y+0.30side))

"""Draw a labeled square with a centered vector check mark."""
function paint_row!(edit,widget::CheckBox,paint)
    x,y,w,h = paint.rect
    inset = min(10,w/8)
    side = min(18,h*0.55,w*0.22)
    left,top = x+inset,y+(h-side)/2
    border = min(2,side/8)
    accent = Vellum.Solid(0.07,0.36,0.55)
    design_surface!(edit,paint.design,paint.rect,Vellum.Solid(0.91,0.94,0.96))
    if surface_recipe(paint.design,:control).highlight > 0
        design_surface!(edit,paint.design,(left,top,side,side),accent)
        design_surface!(edit,paint.design,(left+border,top+border,side-2border,side-2border),Vellum.Solid(1,1,1))
    else
        Vellum.rectangle!(edit,left,top,side,side;fill=accent)
        Vellum.rectangle!(edit,left+border,top+border,side-2border,side-2border;fill=Vellum.Solid(1,1,1))
    end
    if paint.value
        for (x1,y1,x2,y2) in checkbox_mark_segments(left,top,side)
            Vellum.line!(edit,x1,y1,x2,y2;stroke=accent,width=max(1,0.10side))
        end
    end
    paint_caption!(edit,paint;origin=left+side+min(8,w/10),value=widget.caption)
end

"""Draw a labeled action with a contrasting lower edge."""
function paint_row!(edit,widget::Button,paint)
    x,y,w,h = paint.rect
    line = min(3,h/8)
    color = !paint.enabled ? Vellum.Solid(0.82,0.83,0.84) : Vellum.Solid(0.78,0.88,0.95)
    design_surface!(edit,paint.design,paint.rect,color)
    if surface_recipe(paint.design,:control).highlight == 0
        Vellum.rectangle!(edit,x,y+h-line,w,line;fill=paint.enabled ? Vellum.Solid(0.07,0.36,0.55) : Vellum.Solid(0.58,0.60,0.62))
    end
    paint_caption!(edit,paint;value=widget.caption)
end

"""Activate a button or an injected-opener link by key."""
function activate!(panel,key::Symbol)
    require_open(panel)
    widget = panel.widgets[panel.rows[key]]
    widget isa Union{Button,Link} || throw(ArgumentError("expected a button or link key"))
    activate!(panel,widget)
end

"""A separate pressed marker avoids reshaping the button caption during capture."""
struct ButtonOverlay
    rect::NTuple{4,Float64}
    pressed::Bool
end
function Vellum.lower!(edit::Vellum.CanvasEdit,overlay::ButtonOverlay)
    Vellum.with_group(edit) do group
        if overlay.pressed
            x,y,w,h = overlay.rect
            strip = min(4,h)
            w > 0 && strip > 0 && Vellum.rectangle!(group,x,y+h-strip,w,strip;fill=Vellum.Solid(0.42,0.84,0.97))
        end
    end
end
