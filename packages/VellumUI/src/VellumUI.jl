"""Retained Julia widgets backed by a Vellum canvas and its event-driven view."""
module VellumUI

import Vellum, VellumCanvasViews
# Initialize HarfBuzz_jll (and Libmount_jll/Glib_jll) on module load so host GTK4 libraries
# cannot lock an older system libmount.so.1 before VellumUI shapes text.
import HarfBuzz_jll
using Unicode: graphemes
import Dates

export DateField, TextField, Slider, NumberField, BoxLayout, Reveal, CodeLine, Choice, Label, Panel, mount, value, focused, bounds, nodeid,
       focus!, input_text!, key!, pointer!, selection, selected_text

"""A keyed widget description. Mounting creates independent state for each panel."""
abstract type Widget end

include("design.jl")

"""
    BoxLayout(key => (x, y, width, height), ...)

A portable fixed layout whose rectangles use normalized panel coordinates.
Supply one rectangle for every mounted widget. Geometry scales with the panel.
"""
struct BoxLayout
    boxes::Dict{Symbol,NTuple{4,Float64}}
    function BoxLayout(boxes::Pair...)
        dict = Dict{Symbol,NTuple{4,Float64}}()
        for (key,rect) in boxes
            key isa Symbol && length(rect)==4 || throw(ArgumentError("invalid layout entry"))
            r = Tuple(Float64.(rect))
            all(isfinite,r) && all(x -> 0 <= x <= 1,r) && r[1]+r[3] <= 1 && r[2]+r[4] <= 1 || throw(ArgumentError("layout bounds must lie in the unit square"))
            haskey(dict,key) && throw(ArgumentError("duplicate layout key"))
            dict[key] = r
        end
        new(dict)
    end
end
function (layout::BoxLayout)(key,size)
    x,y,w,h = layout.boxes[key]
    return (x*size[1],y*size[2],w*size[1],h*size[2])
end

"""`Reveal(key, checkbox_key, text)` displays a single line only when its mounted checkbox is checked."""
struct Reveal <: Widget
    key::Symbol
    dependencies::Tuple{Symbol}
    text::String
    Reveal(key::Symbol,toggle::Symbol,text::AbstractString) = new(key,(toggle,),single_line(text))
end

"""
    CodeLine(key, visible, theme, text)
    CodeLine(key, theme, text)

A retained Julia source line colored using a named `CodeTheme`, or a `Choice`
with `"Light"` and `"Dark"` options. The four-argument form is visible while the named
checkbox is checked; the three-argument form is always visible. The source
is displayed verbatim. The small highlighter colors quoted strings, decimal
digit runs, comments, punctuation, selected keywords and function-call names;
it is not a full Julia lexer and does not parse interpolation or fractional literals.
"""
struct CodeLine <: Widget
    key::Symbol
    dependencies::Tuple{Vararg{Symbol}}
    text::String
    tokens::Tuple{Vararg{Pair{String,Symbol}}}
    function CodeLine(key::Symbol,visible::Union{Nothing,Symbol},theme::Symbol,text::AbstractString)
        visible === theme && throw(ArgumentError("code visibility and theme require distinct controls"))
        source = single_line(text)
        tokens = Pair{String,Symbol}[]
        pattern = r"#.*|\"(?:\\.|[^\"])*\"|[\p{L}_][\p{L}\p{N}\p{M}_]*|[0-9]+|."
        for match in eachmatch(pattern,source)
            token = String(match.match)
            nextpos = match.offset + ncodeunits(token)
            call = (isletter(first(token)) || first(token) == '_') && nextpos <= ncodeunits(source) &&
                occursin(r"^\s*\(",SubString(source,nextpos))
            kind = startswith(token,"#") ? :comment : startswith(token,"\"") ? :string : all(isdigit,token) ? :number :
                token in ("using","function","end","let","if","else") ? :keyword :
                call ? :call :
                all(ispunct,token) ? :punctuation : :plain
            if !isempty(tokens) && last(tokens).second === kind
                tokens[end] = (last(tokens).first*token)=>kind
            else
                push!(tokens,token=>kind)
            end
        end
        new(key,isnothing(visible) ? (theme,) : (visible,theme),source,Tuple(tokens))
    end
end
CodeLine(key::Symbol,theme::Symbol,text::AbstractString) = CodeLine(key,nothing,theme,text)

include("code_theme.jl")

"""A single-line editor initialized with `TextField(key; text="")`."""
struct TextField <: Widget
    key::Symbol
    text::String
    TextField(key::Symbol; text::AbstractString="") = new(key,single_line(text))
end

"""A keyed slider over a finite ascending Julia range, initialized with one member of the range."""
struct Slider{R<:AbstractRange} <: Widget
    key::Symbol
    range::R
    initial::Int
    function Slider(key::Symbol, range::R; value=first(range)) where {R<:AbstractRange{<:Real}}
        length(range) >= 2 && isfinite(first(range)) && isfinite(last(range)) &&
            first(range) < last(range) || throw(ArgumentError("expected an ascending finite slider range"))
        initial = searchsortedfirst(range,value)
        initial in eachindex(range) && range[initial] == value ||
            throw(ArgumentError("initial slider value must belong to its range"))
        new{R}(key,range,initial)
    end
end

"""
    NumberField(key, range; value=first(range))

A bounded integer field with a draggable handle and editable decimal text.
Ranges must be nonempty and lie within `0:9_007_199_254_740_991` for exact
browser representation. Values clamp to the range; a blank edit preserves the
last value and is restored on blur. Dragging uses nearest-even rounding.
"""
struct NumberField <: Widget
    key::Symbol
    range::UnitRange{Int}
    initial::Int
    function NumberField(key::Symbol, range::UnitRange{Int}; value=first(range))
        !isempty(range) && 0 <= first(range) <= last(range) <= 9_007_199_254_740_991 || throw(ArgumentError("number range must be nonempty and within 0:2^53-1"))
        value in range || throw(ArgumentError("initial number outside range"))
        new(key,range,value)
    end
end

"""
    Choice(key, options; value=first(options), visible=nothing)

Show a horizontal group of named alternatives. Exactly one is selected.
Read its string with `value(panel, key)` or bind a label to the key.
Options must be distinct, nonempty single-line strings. `visible=:key` hides
the choice until the named mounted checkbox is checked while retaining its value.
"""
struct Choice <: Widget
    key::Symbol
    options::Tuple{Vararg{String}}
    initial::String
    visible::Union{Nothing,Symbol}
    function Choice(key::Symbol, options; value=nothing, visible::Union{Nothing,Symbol}=nothing)
        options isa AbstractString && throw(ArgumentError("supply a collection of choice names"))
        names = Tuple(single_line(name) for name in options)
        isempty(names) && throw(ArgumentError("a choice requires at least one option"))
        allunique(names) && all(!isempty, names) ||
            throw(ArgumentError("choice names must be distinct and nonempty"))
        selected = isnothing(value) ? first(names) : value
        selected in names || throw(ArgumentError("initial choice must be one of its options"))
        new(key, names, selected, visible)
    end
end

"""
    Label(key, dependencies, format; on=nothing)

Display the string returned by `format(values...)` for the named inputs.
The formatter must be a pure function of those inputs. Supply a button key
as `on` to capture the initial values and refresh only when that button fires.
"""
struct Label{F} <: Widget
    key::Symbol
    dependencies::Tuple{Vararg{Symbol}}
    format::F
    on::Union{Nothing,Symbol}
end
Label(key::Symbol,deps::Tuple{Vararg{Symbol}},format::F;on=nothing) where F = Label{F}(key,deps,format,on)
Label{F}(key,deps,format) where F = Label{F}(key,deps,format,nothing)
"""Create a static, single-line label with no dependencies."""
Label(key::Symbol,text::AbstractString) = Label(key,(),let value=single_line(text); () -> value; end)

"""Require valid single-line Unicode for text slots. Keep the supplied normalization."""
function single_line(text::AbstractString)
    string = String(text)
    isvalid(string) && all(c -> !iscntrl(c) && c != '\u2028' && c != '\u2029',string) ||
        throw(ArgumentError("expected single-line Unicode text"))
    return string
end

include("date_field.jl")
include("text_editing.jl")
include("buttons.jl")
include("links.jl")
include("views.jl")
include("picker_model.jl")

export Page, ColorSwatch, activepage, selectpage!

"""A retained page of widgets and views. Set row names with `captions=(key="Label",)`; use generated keys from `viewkey` for view children."""
struct Page
    key::Symbol
    title::String
    description::String
    widgets::Vector{Widget}
    captions::Vector{String}
    has_views::Bool
    function Page(key::Symbol,title::AbstractString,first::Union{Widget,View},rest::Union{Widget,View}...;description="",captions::NamedTuple=(;))
        isempty(strip(title)) && throw(ArgumentError("a page requires a title"))
        widgets = Widget[]
        foreach(item -> append_view_items!(widgets,item), (first,rest...))
        all(k -> any(w -> w.key === k, widgets), keys(captions)) || throw(ArgumentError("unknown page caption key"))
        names = map(widgets) do w
            default = w isa Union{Button,CheckBox,Link} ? "" : uppercasefirst(replace(view_key_name(w.key),'_'=>' '))
            single_line(get(captions,w.key,default))
        end
        new(key,single_line(title),single_line(description),widgets,names,any(item -> item isa View, (first,rest...)))
    end
    Page(p::Page) = new(p.key,p.title,p.description,copy(p.widgets),copy(p.captions),p.has_views)
end

"""A read-only RGB preview bound to three integer sliders in the range 0 through 255."""
struct ColorSwatch <: Widget
    key::Symbol
    dependencies::NTuple{3,Symbol}
    picker::Bool
end
ColorSwatch(key::Symbol,dependencies::NTuple{3,Symbol}) = ColorSwatch(key,dependencies,false)

export ColorPicker, PickerColor, picker_to_srgba, picker_to_linear
"""
    ColorPicker(key; value=(0,0,0,255), alpha=:blend)

A standalone picker initialized from unmultiplied sRGB bytes or a previously
returned `PickerColor`. `alpha` is
`:opaque`, `:blend`, or `:additive` (the last permits either blending mode).
When omitted, it defaults to `:blend`, or `:additive` for a negative-alpha
`PickerColor`, preserving the saved blending mode and achromatic hue.
`value(panel,key)` returns a `PickerColor`, whose `h`, `s`, and `v` fields use
egui's gamma-value HSV representation; a negative `a` indicates additive mode.
Supply `clipboard=text->...` to `mount` to handle the native Copy button.
"""
struct ColorPicker <: Widget
    key::Symbol
    initial::PickerColor
    policy::Int
    function ColorPicker(key::Symbol; value=(0,0,0,255), alpha::Union{Nothing,Symbol}=nothing)
        alpha in (nothing,:opaque,:blend,:additive) || throw(ArgumentError("unknown alpha policy"))
        c = if value isa PickerColor
            all(isfinite,(value.h,value.s,value.v,value.a)) && 0 <= value.h <= 1 && 0 <= value.s <= 1 && 0 <= value.v <= 1 && -1 <= value.a <= 1 || throw(ArgumentError("picker color components are outside their valid ranges"))
            value
        else
            value isa Tuple && length(value) in (3,4) && all(x -> x isa Integer && !(x isa Bool) && 0 <= x <= 255,value) || throw(ArgumentError("color must contain three or four bytes"))
            bytes = length(value) == 3 ? (value...,255) : value
            picker_from_srgba(bytes...)
        end
        policy = alpha === :opaque ? 0 : alpha === :additive || (isnothing(alpha) && c.a < 0) ? 2 : 1
        policy == 1 && c.a < 0 && throw(ArgumentError("additive color requires alpha=:additive"))
        new(key,policy == 0 ? picker_change(c,:opaque,0) : c,policy)
    end
end

mutable struct NativePickerState
    color::PickerColor
    open::Bool
    part::Int
    linear::Bool
    buffer::String
    drag_x::Float64
    drag_value::Float64
    image_refs::Dict{Symbol,Vellum.ResourceRef}
end

"""One persistent keyboard and pointer navigation target."""
struct PageTab <: Widget
    key::Symbol
    title::String
end

"""Map stable widget indices to their containing page and position within it."""
struct PageLayout
    pages::Vector{Page}
    title::String
    owner::Vector{Int}
    slot::Vector{Int}
end

"""Panel-owned font resources and parsed faces, shared by editing and captured text."""
mutable struct PanelFont
    source::Vellum.FontData
    text_size::Float64
    parsed::Union{Nothing,Vellum.Font}
    fallbacks::Vector{Vellum.FontData}
    parsed_fallbacks::Vector{Vellum.Typeface}
    mono::Union{Nothing,Vellum.Font}
    references::Dict{UInt64,Tuple}
    emoji_references::Dict{UInt64,Dict{String,Vellum.ResourceRef}}
    layout_cache::Union{Nothing,Vellum._CapturedTextCache}
end

const UI_FONT_DATA = Vellum.FontData("Ubuntu Light",read(joinpath(@__DIR__,"..","assets","Ubuntu-Light.ttf")))
const UI_FALLBACKS = (Vellum.FontData("Liberation Sans",read(joinpath(pkgdir(Vellum),"test","fixtures","LiberationSans-Regular.ttf"))),
                      Vellum.FontData("egui icons",read(joinpath(@__DIR__,"..","assets","egui-icons.ttf"))),
                      Vellum.FontData("Noto Emoji",read(joinpath(@__DIR__,"..","assets","NotoEmoji-Regular.ttf"))),
                      Vellum.FontData("Hack",read(joinpath(@__DIR__,"..","assets","Hack-Regular.ttf"))))
PanelFont(source::Vellum.FontData,parsed::Nothing,text_size::Real=16) = PanelFont(source,Float64(text_size),parsed,
    source.data.bytes == UI_FONT_DATA.data.bytes ? collect(UI_FALLBACKS) : Vellum.FontData[],Vellum.Typeface[],nothing,Dict{UInt64,Tuple}(),Dict{UInt64,Dict{String,Vellum.ResourceRef}}(),nothing)

"""Register this owner's fallbacks once in each canvas that captures its text."""
function panel_fallbacks!(edit,owner::PanelFont)
    owner.references[edit.canvas] = Tuple(Vellum.resource!(edit,:font,data) for data in owner.fallbacks)
end
panel_fallbacks(edit,owner::PanelFont) = get(owner.references,edit.canvas,())

"""Share one 16 px reference font and its fallback faces between caret layout and caption capture."""
function panel_font!(owner::PanelFont)
    if isnothing(owner.parsed)
        font = Vellum.new_font(Vellum._parseTextFace(Vellum._textFaceBytes(owner.source)))
        font.size = 16
        for data in owner.fallbacks
            face = Vellum._parseTextFace(Vellum._textFaceBytes(data))
            push!(owner.parsed_fallbacks,face)
            push!(font.typeface.fallbacks,face)
        end
        owner.parsed = font
    end
    return owner.parsed::Vellum.Font
end

"""Return the bundled monospace face, preserving an explicitly supplied custom face."""
function panel_mono_font!(owner::PanelFont)
    base = panel_font!(owner)
    isempty(owner.fallbacks) && return base
    if isnothing(owner.mono)
        # Keep the shared Hack fallback face unchanged; the separate measurement
        # face falls back to the primary (and its ordered fallback chain).
        face = Vellum.Typeface(owner.parsed_fallbacks[4].opentype,"",Vellum.Typeface[base.typeface])
        font = Vellum.new_font(face)
        font.size = 16
        owner.mono = font
    end
    return owner.mono::Vellum.Font
end
panel_mono_ref(edit,owner::PanelFont,primary) = isempty(owner.fallbacks) ? primary : panel_fallbacks(edit,owner)[4]
panel_mono_fallbacks(edit,owner::PanelFont,primary) = isempty(owner.fallbacks) ? () : (primary,panel_fallbacks(edit,owner)[1:3]...)

"""Borrow the appropriate mounted face after resolving its immutable revision."""
function Vellum._parsedTextFace(bytes,key,owner::PanelFont)
    primary = panel_font!(owner).typeface
    bytes == owner.source.data.bytes && return primary
    i = findfirst(data -> bytes == data.data.bytes,owner.fallbacks)
    isnothing(i) && throw(ArgumentError("caption font differs from the mounted fonts"))
    return owner.parsed_fallbacks[i]
end

"""Reuse shaped layouts across captures instead of re-running HarfBuzz.

The panel owns the borrowed faces, so this cache never evicts: eviction would
retire a mounted face that later captures still borrow. It is dropped when the
panel closes, and a long-lived field's growth is bounded by clearing it."""
function Vellum._textLayout(run,faces,keys,node,owner::PanelFont)
    cache = owner.layout_cache
    if isnothing(cache)
        cache = owner.layout_cache = Vellum._CapturedTextCache(typemax(Int))
    elseif length(cache.entries) >= 8192
        empty!(cache.entries); empty!(cache.order); cache.bytes = 0
    end
    return Vellum._textLayout(run,faces,keys,node,cache)
end

"""Retire the native faces when the panel closes."""
function Base.close(owner::PanelFont)
    if !isnothing(owner.parsed)
        Vellum._hbRetireFont!(owner.parsed.typeface.opentype)
        foreach(face -> Vellum._hbRetireFont!(face.opentype),owner.parsed_fallbacks)
        empty!(owner.parsed_fallbacks)
        owner.parsed = nothing
        owner.mono = nothing
    end
    owner.layout_cache = nothing
    empty!(owner.references)
    empty!(owner.emoji_references)
    return nothing
end

"""Immutable table state; `first_row` is one-based and `selected` is a stable record ID."""
struct TableState
    count::Int
    first_row::Int
    selected::Union{Nothing,Int,String}
    reversed::Bool
    width::Float64
end
const WidgetValue = Union{String,Real,TableState,DateState,CodeThemeState,PickerColor}

"""Mounted widget rows. A host serializes input and resize on its UI task; workers may complete view tickets."""
mutable struct Panel
    canvas::Vellum.Canvas
    view::VellumCanvasViews.CanvasView
    widgets::Vector{Widget}
    rows::Dict{Symbol,Int}
    ids::Vector{UInt64}
    values::Vector{WidgetValue}
    subscribers::Vector{Vector{Int}}
    font::Vellum.ResourceRef
    text_font::PanelFont
    editors::Dict{Symbol,FieldEditor}
    size::Tuple{Float64,Float64}
    focus::Union{Nothing,Symbol}
    capture::Union{Nothing,Symbol,Pair{Symbol,Int}}
    closed::Bool
    pages::Union{Nothing,PageLayout}
    enabled::Dict{Symbol,Bool}
    commanding::Set{Symbol}
    button_overlays::Dict{Symbol,UInt64}
    date_overlays::Dict{Symbol,UInt64}
    picker_states::Dict{Symbol,NativePickerState}
    picker_overlays::Dict{Symbol,UInt64}
    clipboard::Any
    link_return::Union{Nothing,Symbol}
    link_awaiting::Bool
    wheel_carry::Dict{Symbol,Float64}
    layout::Any
    active::Int
    chrome::UInt64
    has_views::Bool
    design::AbstractDesign
end

include("table.jl")
include("components.jl")

"""Size of the logical panel in screen coordinates before device scaling."""
function panel_size(size)
    size isa Tuple{Real,Real} || throw(ArgumentError("expected a (width,height) pair"))
    dimensions = Float64.(size)
    all(x -> isfinite(x) && x > 0, dimensions) || throw(ArgumentError("panel dimensions must be positive and finite"))
    return dimensions
end

"""Bundled Ubuntu Light with fallback fonts. Supply FontData at mount time for another face."""
default_font() = UI_FONT_DATA

"""
    mount(widgets_or_views...; size=(320,180), font=default_font(), wake=nothing, layout=nothing)

Expand views and mount rows once, using unique Symbol keys. Supply a Vellum.FontData covering
the desired script. The host schedules an initial pass and may provide a
thread-safe `wake()` callback for later input or completed render tickets.
Render `work.frame` with the usual Vellum backend. For a custom flat-panel
layout, pass `layout=(key,size)->(x,y,width,height)` in logical units. Custom
Julia layouts and commands require the Julia host and cannot be exported to a
standalone browser.
The optional `clipboard` callback receives text copied by native widgets. Supply
`design=LiquidGlassDesign()` or a custom `AbstractDesign` to choose surfaces;
`design!(panel, design)` switches them while retaining the mounted state.
"""
function mount(items::Union{Widget,View}...; size=(320,180), font::Vellum.FontData=default_font(), wake=nothing, layout=nothing, text_size::Real=16, clipboard=nothing, design::AbstractDesign=ClassicDesign())
    widgets = Widget[]
    foreach(item -> append_view_items!(widgets,item), items)
    return mount_panel(widgets,nothing,size,font,wake,layout,text_size,any(item -> item isa View,items),clipboard,design)
end

"""Mount the flat widget registry shared by plain panels and paged workspaces."""
function mount_panel(widgets,layout,size,font,wake,geometry=nothing,text_size::Real=16,has_views::Bool=false,clipboard=nothing,design::AbstractDesign=ClassicDesign())
    design_recipe_values(design)
    isfinite(text_size) && text_size > 0 || throw(ArgumentError("text_size must be positive and finite"))
    isempty(widgets) && throw(ArgumentError("a panel requires at least one widget"))
    rows = Dict(widget.key => i for (i,widget) in pairs(widgets))
    length(rows) == length(widgets) || throw(ArgumentError("widget keys must be unique"))
    geometry isa BoxLayout && Set(keys(geometry.boxes)) != Set(keys(rows)) &&
        throw(ArgumentError("box layout must provide each mounted key exactly once"))
    values = Vector{WidgetValue}(undef,length(widgets))
    subscribers = [Int[] for _ in widgets]
    for (i,widget) in pairs(widgets)
        if is_output(widget)
            for key in unique(widget.dependencies)
                source = get(rows,key,0)
                source > 0 && !is_output(widgets[source]) && !(widgets[source] isa PageTab) ||
                    throw(ArgumentError("dependencies must name mounted input controls"))
                if widget isa Reveal
                    widgets[source] isa CheckBox || throw(ArgumentError("reveal dependency must name a checkbox"))
                end
                if widget isa CodeLine
                    if length(widget.dependencies) == 2 && key === first(widget.dependencies)
                        widgets[source] isa CheckBox || throw(ArgumentError("code visibility must name a checkbox"))
                    else
                        (widgets[source] isa CodeTheme || widgets[source] isa Choice && widgets[source].options == ("Light","Dark")) ||
                            throw(ArgumentError("code theme must name a Light/Dark choice"))
                    end
                end
                if widget isa ColorSwatch
                    channel = widgets[source]
                    channel isa Slider && eltype(channel.range) <: Integer &&
                        0 <= first(channel.range) <= last(channel.range) <= 255 ||
                        throw(ArgumentError("swatch channels require integer sliders between 0 and 255"))
                end
                if !(widget isa Label) || isnothing(widget.on)
                    push!(subscribers[source],i)
                end
            end
            if widget isa Label && !isnothing(widget.on)
                trigger = get(rows,widget.on,0)
                trigger > 0 && widgets[trigger] isa Button ||
                    throw(ArgumentError("label activation must name a mounted button"))
                push!(subscribers[trigger],i)
            end
        elseif widget isa PageTab
            values[i] = widget.title
        elseif widget isa DateField
            values[i] = DateState(widget.initial)
        elseif widget isa ColorPicker
            values[i] = widget.initial
        elseif widget isa TextField
            values[i] = widget.text
        elseif widget isa NumberField
            values[i] = widget.initial
        elseif widget isa CodeTheme
            values[i] = CODE_DEFAULT
            if !isnothing(widget.visible)
                source = get(rows,widget.visible,0)
                source > 0 && widgets[source] isa CheckBox || throw(ArgumentError("theme visibility must name a checkbox"))
                push!(subscribers[source],i)
            end
        elseif widget isa Choice
            values[i] = widget.initial
            if !isnothing(widget.visible)
                source = get(rows,widget.visible,0)
                source > 0 && widgets[source] isa CheckBox || throw(ArgumentError("choice visibility must name a checkbox"))
                push!(subscribers[source],i)
            end
        elseif widget isa CheckBox
            values[i] = widget.checked
        elseif widget isa Union{Button,Link}
            values[i] = 0
        elseif widget isa Table
            values[i] = initial_table_state(widget)
        else
            values[i] = widget.range[widget.initial]
        end
    end
    for widget in widgets
        if widget isa Button && widget.command isa Increment
            target = get(rows,widget.command.target,0)
            target > 0 && widgets[target] isa Union{Slider,NumberField} || throw(ArgumentError("increment target must name a mounted numeric control"))
        end
    end
    for (i,widget) in pairs(widgets)
        is_output(widget) || continue
        values[i] = output_value(widget,map(key -> values[rows[key]] isa DateState ? values[rows[key]].value : values[rows[key]],widget.dependencies))
    end
    dimensions = panel_size(size)
    canvas = Vellum.Canvas(size=dimensions)
    ids = UInt64[]
    text_font = PanelFont(font,nothing,text_size)
    try
        editors = Dict(w.key => FieldEditor(w isa TextField ? w.text : string(w.initial),text_font) for w in widgets if w isa Union{TextField,NumberField})
        overlays = Dict{Symbol,UInt64}()
        date_overlays = Dict{Symbol,UInt64}()
        picker_states = Dict{Symbol,NativePickerState}()
        picker_overlays = Dict{Symbol,UInt64}()
        for widget in widgets
            if widget isa ColorPicker
                picker_states[widget.key] = NativePickerState(widget.initial,false,10,false,"",0,0,Dict{Symbol,Vellum.ResourceRef}())
            elseif widget isa ColorSwatch && widget.picker
                rgb = map(k -> values[rows[k]],widget.dependencies)
                picker_states[widget.key] = NativePickerState(picker_from_srgba(rgb...),false,10,false,"",0,0,Dict{Symbol,Vellum.ResourceRef}())
            end
        end
        face,chrome = Vellum.transaction!(canvas) do edit
            fontref = Vellum.resource!(edit,:font,font)
            panel_fallbacks!(edit,text_font)
            chrome = isnothing(layout) ? UInt64(0) : Vellum.draw(edit,WorkspacePaint(layout,1,dimensions,fontref,text_font,design))
            for (i,widget) in pairs(widgets)
                rect = isnothing(geometry) ? widget_rect(widget,layout,dimensions,length(widgets),i,1) : Float64.(geometry(widget.key,dimensions))
                style = widget isa CodeLine ? values[rows[last(widget.dependencies)]] :
                        widget isa Union{Choice,CodeTheme} && !isnothing(widget.visible) && !values[rows[widget.visible]] ? "hidden" : ""
                paint = WidgetPaint(widget,values[i],rect,false,fontref,text_font,get(editors,widget.key,nothing), !(widget isa Button) || widget.enabled,false,style,design)
                push!(ids,Vellum.draw(edit,page_paint(paint,layout,i,1)))
            end
            for (i,widget) in pairs(widgets)
                widget isa Button || continue
                rect = isnothing(geometry) ? widget_rect(widget,layout,dimensions,length(widgets),i,1) : Float64.(geometry(widget.key,dimensions))
                overlays[widget.key] = Vellum.draw(edit,ButtonOverlay(rect,false))
            end
            for widget in widgets
                widget isa DateField || continue
                i = rows[widget.key]
                rect = isnothing(geometry) ? widget_rect(widget,layout,dimensions,length(widgets),i,1) : Float64.(geometry(widget.key,dimensions))
                date_overlays[widget.key] = Vellum.draw(edit,DateOverlay(values[i],rect,dimensions,fontref,text_font))
            end
            for widget in widgets
                is_native_picker(widget) || continue
                i = rows[widget.key]
                rect = isnothing(geometry) ? widget_rect(widget,layout,dimensions,length(widgets),i,1) : Float64.(geometry(widget.key,dimensions))
                picker_overlays[widget.key] = Vellum.draw(edit,PickerOverlay(picker_states[widget.key],rect,dimensions,fontref,text_font,widget isa ColorPicker ? widget.policy : 0))
            end
            (fontref,chrome)
        end
        view = VellumCanvasViews.CanvasView(canvas;wake)
        return Panel(canvas,view,widgets,rows,ids,values,subscribers,face,text_font,editors,dimensions,nothing,nothing,false,layout,Dict(w.key=>w.enabled for w in widgets if w isa Button),Set{Symbol}(),overlays,date_overlays,picker_states,picker_overlays,clipboard,nothing,false,Dict{Symbol,Float64}(),geometry,1,chrome,has_views,design)
    catch
        close(text_font)
        rethrow()
    end
end

"""Return the current input value or computed label for a mounted key."""
value(panel::Panel,key::Symbol) = (v = panel.values[panel.rows[key]]; v isa DateState ? v.value : v)

"""Return the keyboard focus key, or nothing."""
focused(panel::Panel) = panel.focus

"""Return the stable Vellum node ID for a mounted widget."""
nodeid(panel::Panel,key::Symbol) = panel.ids[panel.rows[key]]

"""Return the widget's logical (x,y,width,height) input and drawing rectangle."""
bounds(panel::Panel,key::Symbol) = panel_bounds(panel,key,panel.size,panel.active)
function panel_bounds(panel,key,size,active)
    i = panel.rows[key]
    isnothing(panel.layout) ? widget_rect(panel.widgets[i],panel.pages,size,length(panel.widgets),i,active) : Float64.(panel.layout(key,size))
end

function widget_rect(widget,layout,size,count,i,active)
    if widget isa Table && isnothing(layout) && count == 1
        w,h = size
        margin = min(12,w/12,h/12)
        return (margin,margin,w-2margin,h-2margin)
    end
    return widget_bounds(layout,size,count,i,active)
end

"""Release the scheduler and its host wake callback. Existing immutable frames remain usable."""
function Base.close(panel::Panel)
    close(panel.view)
    close(panel.text_font)
    panel.capture = panel.focus = panel.link_return = nothing
    panel.link_awaiting = false
    empty!(panel.wheel_carry)
    panel.closed = true
    return nothing
end

"""Return the panel’s latest immutable frame, including after the panel is closed."""
Vellum.snapshot(panel::Panel) = Vellum.snapshot(panel.canvas)

"""Save the panel’s latest frame as a PNG using Vellum’s frame renderer."""
Vellum.savepng(path::AbstractString, panel::Panel; kwargs...) = Vellum.savepng(path,Vellum.snapshot(panel);kwargs...)

include("color_emoji.jl")
include("painting.jl")
include("native_picker.jl")
include("workspace.jl")
include("input.jl")
include("window.jl")
include("gtk_modal.jl")
include("gtk_window.jl")
include("browser_driver.jl")
include("browser_export.jl")
include("resize_axis.jl")
include("portable_windows.jl")
include("window_desktop.jl")
include("native_shadow.jl")
include("debug_hud.jl")
include("native_desktop.jl")
include("desktop_chrome.jl")
include("desktop_initial_model.jl")
include("desktop_scene.jl")
include("code_example.jl")
include("demo_windows.jl")
include("interaction_store.jl")
include("canvas_checkbox.jl")
include("browser_desktop.jl")

export save_desktop

# Precompile fixed-arity and keyword entry points into the pkgimage without
# triggering HarfBuzz or FriBidi dlopen handles during precompilation.
if ccall(:jl_generating_output, Cint, ()) == 1
    precompile(mount_panel, (Vector{Widget}, Nothing, Tuple{Int,Int}, Vellum.FontData, Nothing))
    precompile(mount_panel, (Vector{Widget}, PageLayout, Tuple{Int,Int}, Vellum.FontData, Nothing))
    precompile(mount_desktop, (WindowSpec, WindowSpec))
    precompile(Tuple{typeof(Core.kwcall), NamedTuple{(:size,), Tuple{Tuple{Int,Int}}}, typeof(mount_desktop), WindowSpec, WindowSpec})
    precompile(selectpage!, (Panel, Symbol))
    precompile(focus!, (Panel, Symbol))
    precompile(focus!, (Panel, Nothing))
    precompile(key!, (Panel, Symbol))
    precompile(pointer!, (Panel, Symbol, Float64, Float64))
    precompile(pointer!, (Desktop, Symbol, Float64, Float64))
    precompile(input_text!, (Panel, String))
    precompile(scroll_wheel!, (Panel, Float64, Float64, Float64))
    precompile(Base.resize!, (Panel, Tuple{Int,Int}))
    precompile(Base.resize!, (Desktop, Tuple{Int,Int}))
    precompile(design!, (Panel, ClassicDesign))
    precompile(design!, (Panel, LiquidGlassDesign))
    precompile(design!, (Desktop, ClassicDesign))
    precompile(design!, (Desktop, LiquidGlassDesign))
    precompile(set_rgb_inputs!, (Panel, NTuple{3,Symbol}, NTuple{4,Int32}))
    for T in (String, Int, Bool, PickerColor, TableState, DateState, CodeThemeState)
        precompile(set_input!, (Panel, Symbol, T))
    end
    precompile(Vellum.snapshot, (Panel,))
    precompile(Vellum.snapshot, (Desktop,))
    precompile(Vellum.savepng, (String, Panel))
    precompile(save_table_panel, (String, Panel))
    precompile(save_desktop, (String,))
    precompile(Vellum.savehtml, (String, Panel))
    precompile(Vellum.savehtml, (String, Desktop))
    precompile(Tuple{typeof(Core.kwcall), NamedTuple{(:target, :title, :module_path), Tuple{Symbol, String, String}}, typeof(Vellum.savehtml), String, Panel})
    precompile(Tuple{typeof(Core.kwcall), NamedTuple{(:target,), Tuple{Symbol}}, typeof(Vellum.savehtml), String, Desktop})
    for O in (WidgetPaint, WorkspacePaint, ButtonOverlay, DateOverlay, PickerOverlay)
        precompile(Vellum.lower!, (Vellum.CanvasEdit, O))
    end
    for W in (TextField, NumberField, Slider, Choice, CheckBox, Button, Label, Link, CodeTheme, CodeLine, DateField, Table, ColorPicker, ColorSwatch)
        precompile(paint_row!, (Vellum.CanvasEdit, W, WidgetPaint))
    end
    precompile(browser_widgets, (Panel,))
    precompile(browser_desktop_windows, (Vector{WindowSpec},))
    precompile(desktop_browser_runtime, ())
end

end
