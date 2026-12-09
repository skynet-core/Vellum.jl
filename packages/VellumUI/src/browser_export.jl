browser_program_bindings(;mesh=false) = (;script=joinpath(@__DIR__,"..","assets","wasm","browser-programs.js"),
                                          mesh=mesh ? "Module.presentMesh" : nothing,
                                          sampling="Module.desktopSampling",text_density="Module.desktopTextDensity")

"""Describe unsupported label operations at export, including the key needed to locate the binding."""
function unsupported_binding(label)
    throw(ArgumentError("browser label $(repr(label.key)) supports literal text, its arguments, string(...) and interpolation; use those operations or run this formatter in Julia"))
end

"""Lower the selected Julia method to literal text and positional input slots for the browser."""
function browser_binding(label::Label,panel)
    isempty(label.dependencies) && return [String(value(panel,label.key))]
    inputs = map(k -> panel.rows[k],label.dependencies)
    types = Tuple{map(k -> typeof(value(panel,k)),label.dependencies)...}
    methods = Base.code_lowered(label.format,types;generated=false)
    length(methods) == 1 || unsupported_binding(label)
    code = only(methods).code
    results = Any[]
    function operand(v)
        v isa Core.SSAValue && 1 <= v.id <= length(results) && return results[v.id]
        v isa Core.SlotNumber && 2 <= v.id <= length(inputs)+1 && return [inputs[v.id-1]-1]
        v isa Union{String,Char,Number,Bool} && return [string(v)]
        v isa GlobalRef && isconst(v.mod,v.name) && isdefined(v.mod,v.name) &&
            getfield(v.mod,v.name) === string && return string
        unsupported_binding(label)
    end
    for statement in code
        part = if isnothing(statement) || statement isa LineNumberNode
            nothing
        elseif statement isa Core.ReturnNode
            isdefined(statement,:val) || unsupported_binding(label)
            template = operand(statement.val)
            template isa Vector || unsupported_binding(label)
            return template
        elseif Meta.isexpr(statement,:call)
            operand(first(statement.args)) === string || unsupported_binding(label)
            tokens = Union{String,Int}[]
            for arg in statement.args[2:end]
                piece = operand(arg)
                piece isa Vector || unsupported_binding(label)
                append!(tokens,piece)
            end
            tokens
        else
            operand(statement)
        end
        push!(results,part)
    end
    unsupported_binding(label)
end

"""Export exact slider display strings; ordinary integer ranges need constant storage."""
function browser_slider(widget,initial)
    range = widget.range
    n = length(range)
    safe = big(2)^53-1
    n <= safe || throw(ArgumentError("browser slider $(widget.key) exceeds the exact integer index range"))
    exact = eltype(range) <: Integer && abs(big(first(range))) <= safe &&
        abs(big(last(range))) <= safe && big(last(range))-big(first(range)) <= safe
    index = searchsortedfirst(range,initial)-1
    if exact
        return (;index,stops=n,first=Int64(first(range)),step=Int64(step(range)),strings=nothing,numbers=nothing)
    end
    # Preserve Julia's formatting for floats, rationals and large integers.
    # This table describes a single slider's stops independently of other widgets.
    n <= 65536 || throw(ArgumentError("browser slider $(widget.key) exceeds 65536 explicitly formatted stops; use an exactly representable integer range"))
    numbers = Float64.(collect(range))
    all(isfinite,numbers) || throw(ArgumentError("slider values must be finite browser numbers"))
    return (;index,stops=n,first=0,step=1,strings=string.(range),numbers)
end

"""Serialize the portable parts of a Link; Julia openers remain on the Julia host."""
browser_link(widget::Link;dependents=Int[],count=0) =
    (;kind="link",key=String(widget.key),caption=widget.caption,url=widget.url,dependents,count)

"""Freeze initial model values and the dependency graph. Preserve mounted keys and focus."""
function browser_widgets(panel; desktop_picker=false)
    for widget in panel.widgets
        widget isa Button && !(isnothing(widget.command) || widget.command isa Increment) && throw(ArgumentError("button $(repr(widget.key)) has a Julia command; standalone browser export cannot perform Julia or filesystem actions"))
        widget isa Label && any(k -> panel.widgets[panel.rows[k]] isa CodeTheme,widget.dependencies) &&
            throw(ArgumentError("browser label $(repr(widget.key)) cannot bind CodeTheme state; use the theme controls"))
        widget isa Label && any(k -> panel.widgets[panel.rows[k]] isa Table,widget.dependencies) &&
            throw(ArgumentError("browser label $(repr(widget.key)) cannot bind table state; use the table's accessible row controls"))
    end
    (isnothing(panel.layout) || panel.layout isa BoxLayout) || throw(ArgumentError("custom Julia panel layout is not supported in standalone browser export"))
    widgets = map(eachindex(panel.widgets)) do i
        widget = panel.widgets[i]
        key = String(widget.key)
        dependents = panel.subscribers[i] .- 1
        if widget isa TextField
            editor = panel.editors[widget.key]
            text = editor.mark.text
            # HTMLInputElement indexes UTF-16 code units. Preserve reverse selections too.
            utf16(offset) = length(transcode(UInt16,String(SubString(text,1,prevind(text,editor.layout.bytes[offset+1]+1)))))
            return (;kind="text",key,dependents,text,anchor=utf16(editor.mark.anchor),caret=utf16(editor.mark.caret))
        elseif widget isa NumberField
            editor = panel.editors[widget.key]
            return (;kind="number",key,dependents,number=value(panel,widget.key),text=editor.mark.text,
                     min=first(widget.range),max=last(widget.range),anchor=editor.mark.anchor,caret=editor.mark.caret)
        elseif widget isa DateField
            state = panel.values[i]::DateState
            return (;kind="date",key,dependents,text=string(state.value),draft=string(state.draft),open=state.open,select="")
        elseif widget isa Slider
            return (;kind="slider",key,dependents,browser_slider(widget,value(panel,widget.key))...)
        elseif widget isa CodeTheme
            state = value(panel,widget.key)
            light = code_edit(state;palette=:light)
            dark = code_edit(state;palette=:dark)
            return (;kind="codetheme",key,dependents,visible=isnothing(widget.visible) ? -1 : panel.rows[widget.visible]-1,
                    dark=code_dark(state),selected=code_token(state)-1,light=[code_rgb(light,k) for k in CODE_KINDS],
                    darkColors=[code_rgb(dark,k) for k in CODE_KINDS],lightDefault=collect(CODE_LIGHT),darkDefault=collect(CODE_DARK))
        elseif widget isa Choice
            return (;kind="choice",key,dependents,options=collect(widget.options),text=value(panel,widget.key),visible=isnothing(widget.visible) ? -1 : panel.rows[widget.visible]-1)
        elseif widget isa CheckBox
            return (;kind="checkbox",key,dependents,caption=widget.caption,checked=value(panel,widget.key))
        elseif widget isa Link
            return browser_link(widget;dependents,count=value(panel,widget.key))
        elseif widget isa Button
            (isnothing(widget.command) || widget.command isa Increment) || throw(ArgumentError("button $(repr(widget.key)) has a Julia command; standalone browser export cannot perform Julia or filesystem actions"))
            increment = widget.command isa Increment ? panel.rows[widget.command.target]-1 : -1
            return (;kind="button",key,dependents,caption=widget.caption,count=value(panel,widget.key),enabled=enabled(panel,widget.key),increment)
        elseif widget isa Table
            widget.source isa IndexedRows || throw(ArgumentError("table $(repr(widget.key)) uses Julia callbacks; standalone browser export requires IndexedRows"))
            return (;kind="table",key,dependents,counts=collect(widget.counts),columns=collect(widget.columns),
                    rowHeight=widget.row_height,prefix=widget.source.prefix,state=panel.values[i])
        elseif widget isa CodeLine
            tokens = map(widget.tokens) do (token,kind)
                layout = field_layout(token,panel_mono_font!(panel.text_font))
                (;text=token,kind=String(kind),advance=caret_position(layout,length(layout.edges)))
            end
            return (;kind="code",key,text=value(panel,widget.key),toggle=length(widget.dependencies) == 1 ? -1 : panel.rows[first(widget.dependencies)]-1,
                     theme=panel.rows[last(widget.dependencies)]-1,source=widget.text,tokens)
        elseif widget isa Reveal
            return (;kind="reveal",key,text=value(panel,widget.key),toggle=panel.rows[only(widget.dependencies)]-1,revealed=widget.text)
        elseif widget isa ColorPicker
            c=value(panel,widget.key)
            return (;kind="button",key,dependents,caption="",count=0,enabled=true,increment=-1,
                    picker=1,pickerH=c.h,pickerS=c.s,pickerV=c.v,pickerA=abs(c.a),pickerAdditive=c.a<0,pickerPolicy=widget.policy,channels=Int[])
        elseif widget isa ColorSwatch && desktop_picker && widget.picker
            channels=[panel.rows[k]-1 for k in widget.dependencies]
            r,g,b=Int.(value.(Ref(panel),widget.dependencies))
            h,s,v=picker_rgb8_to_hsv(r,g,b)
            return (;kind="button",key,dependents,caption="",count=0,enabled=true,increment=-1,
                    picker=1,pickerH=h,pickerS=s,pickerV=picker_linear_to_srgb(v),pickerA=1.0,pickerAdditive=false,pickerPolicy=0,channels)
        elseif widget isa ColorSwatch
            return (;kind="swatch",key,channels=[panel.rows[k]-1 for k in widget.dependencies])
        elseif widget isa PageTab
            return (;kind="tab",key,text=widget.title)
        end
        widget isa Label || throw(ArgumentError("unsupported browser widget $(typeof(widget)) for key $(repr(widget.key))"))
        return (;kind="label",key,text=value(panel,widget.key),parts=browser_binding(widget,panel))
    end
    return isnothing(panel.layout) ? widgets : map((spec,widget)->merge(spec,(;rect=collect(panel.layout.boxes[widget.key]))),widgets,panel.widgets)
end

"""Build the Wasm drawing program for backgrounds, slider parts, clipped glyphs and focus."""
function panel_drawing(panel,title)
    layers = [
        Vellum.drawing_layer(:backgrounds) do e,r,_
            Vellum.rectangle!(e,r.x,r.y,r.w,r.h;fill=r.color)
        end,
        Vellum.drawing_layer(:sliders) do e,r,_
            Vellum.rectangle!(e,r.left,r.center-r.rail/2,r.span,r.rail;fill=0xabbac4)
            Vellum.rectangle!(e,r.left,r.center-r.rail/2,r.amount,r.rail;fill=0x125c8c)
            Vellum.rectangle!(e,r.left+r.amount-r.thumb/2,r.center-r.thumb/2,r.thumb,r.thumb;fill=0x125c8c)
        end,
        Vellum.drawing_layer(:captions) do e,r,_
            Vellum.draw_label!(e,r.text,r.x,r.y;size=r.px,fill=r.color,max_width=r.width)
        end,
        Vellum.drawing_layer(:focus) do e,r,_
            Vellum.rectangle!(e,r.x,r.y,r.w,r.h;fill=r.color)
        end,
    ]
    font = Vellum.resource(Vellum.snapshot(panel.canvas),panel.font)
    return Vellum.DataDrawing(title,ceil.(Int,panel.size),font,layers)
end

"""Serialize the workspace theme and stable page memberships once, including hidden pages."""
function browser_workspace(panel)
    layout = panel.pages
    isnothing(layout) && return nothing
    function packed(paint)
        r,g,b,_ = round.(Int,255 .* paint.color.channels)
        return (r << 16) | (g << 8) | b
    end
    theme = (;ink=packed(studio_ink),paper=packed(studio_paper),rail=packed(studio_rail),
              accent=packed(studio_accent),muted=packed(studio_muted))
    pages = [(;key=String(p.key),title=p.title,description=p.description,captions=p.captions) for p in layout.pages]
    return (;title=layout.title,pages,active=panel.active-1,owner=layout.owner .- 1,slot=layout.slot .- 1,theme)
end

"""
    Vellum.savehtml(path, panel; target=:canvas, title="Vellum UI", module_path=nothing, semantics=:auto)

Write a self-contained retained browser panel for Canvas 2D, WebGL2 or WebGPU.
The live controls accept committed browser text and pointer or keyboard changes.
Label formatters can interpolate or concatenate literals and input arguments with
`string`. Other Julia code receives a diagnostic before output is written.
Exactly representable integer sliders use a compact range. Other numeric ranges
preserve Julia's display strings for up to 65536 stops. Choose targets with
`:canvas`, `:webgl2` or `:webgpu`. An optional module path saves the drawing Wasm.

For standalone panels containing only checkboxes and labels, the default
`:auto` uses one focusable canvas and a Wasm-owned interaction store. Use
`semantics=:dom` to add a per-control semantic projection backed by the same
store. `semantics=:canvas` requires this checkbox/label-only panel shape;
unsupported panels raise `ArgumentError`. For other panels built with `View`
(including views within pages), `:auto` uses the portable panel host. Other
panel shapes retain their existing browser host under `:auto`. `:dom` retains
the existing host behavior for non-checkbox panels. Explicit `:canvas` and
`:dom` checkbox exports retain their existing checkbox host and render its
classic surfaces; use `:auto` to export a custom surface design.
"""
function Vellum.savehtml(path::AbstractString,panel::Panel;
                         target=:canvas,title::AbstractString="Vellum UI",module_path=nothing,semantics=:auto)
    require_open(panel)
    semantics in (:auto,:canvas,:dom) || throw(ArgumentError("semantics must be :auto, :canvas or :dom"))
    checks = isnothing(panel.pages) && any(w -> w isa CheckBox,panel.widgets) && all(w -> w isa Union{CheckBox,Label},panel.widgets)
    semantics===:canvas && !checks && throw(ArgumentError("canvas semantics currently supports standalone CheckBox and Label panels"))
    # The portable panel renderer consumes the same surface recipe as Julia.
    # The older checkbox-only host cannot express custom recipes.
    custom_design = !(panel.design isa ClassicDesign)
    custom_design && (!checks || semantics === :auto) && return save_table_panel(path,panel;target,title,module_path)
    if checks
        count(w -> w isa CheckBox,panel.widgets) <= 2048 || throw(ArgumentError("canvas checkbox panels support at most 2048 checkboxes"))
        return save_canvas_checkboxes(path,panel;target,title,module_path,semantics=semantics===:dom ? :dom : :canvas)
    end
    semantics === :auto && panel.has_views && return save_table_panel(path,panel;target,title,module_path)
    (panel.layout isa BoxLayout || any(w -> w isa Choice && !isnothing(w.visible),panel.widgets) || any(w -> w isa Union{Table,NumberField,DateField,Reveal,CodeLine,CodeTheme,Link,ColorPicker} || (w isa Button && w.command isa Increment),panel.widgets)) && return save_table_panel(path,panel;target,title,module_path)
    widgets = browser_widgets(panel)
    focus = isnothing(panel.focus) ? -1 : panel.rows[panel.focus]-1
    view = panel_drawing(panel,String(title))
    workspace = browser_workspace(panel)
    iconFont = Vellum.base64encode(read(joinpath(pkgdir(VellumUI),"assets","egui-icons.ttf")))
    fontLicense = join((read(joinpath(pkgdir(VellumUI),"assets",name),String) for name in ("UFL.txt","emoji-icon-font-mit-license.txt","NotoEmoji-OFL.txt")),"\n\n")
    Vellum.savehtml(path,view;target,module_path,program_bindings=browser_program_bindings(),
        config=(;widgets,focus,workspace,iconFont,fontLicense,uiText=true,rendererSwitch=true),
        driver="Module.bindWidgets(" * panel_driver * ")")
end
