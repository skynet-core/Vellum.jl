"""
    mount(first::Page, pages...; title="Workspace", size=(840,520), font=default_font(), wake=nothing)

Mount every page once. At desktop widths navigation occupies a side rail. At
narrow widths the same tabs sit above the content. Controls can subscribe to
inputs on another page. Page and widget keys must be unique across the workspace.
"""
function mount(first::Page,rest::Page...;title="Workspace",size=(840,520),font::Vellum.FontData=default_font(),wake=nothing,text_size::Real=16,clipboard=nothing,design::AbstractDesign=ClassicDesign())
    # Own the lists so editing a caller's page description cannot change the mounted layout.
    pages = Page.(collect((first,rest...)))
    widgets = Widget[PageTab(p.key,p.title) for p in pages]
    owner = zeros(Int,length(pages))
    slot = collect(eachindex(pages))
    for (i,page) in pairs(pages)
        append!(widgets,page.widgets)
        append!(owner,fill(i,length(page.widgets)))
        append!(slot,eachindex(page.widgets))
    end
    layout = PageLayout(pages,single_line(title),owner,slot)
    return mount_panel(widgets,layout,size,font,wake,nothing,text_size,any(p -> p.has_views,pages),clipboard,design)
end

"""Return the visible page key, or nothing for a flat panel."""
activepage(panel::Panel) = isnothing(panel.pages) ? nothing : panel.pages.pages[panel.active].key

"""Select a page, focus its tab and release any captured pointer. Controls retain their values."""
function selectpage!(panel::Panel,key::Symbol)
    require_open(panel)
    layout = panel.pages
    i = get(panel.rows,key,0)
    !isnothing(layout) && i in eachindex(layout.pages) || throw(ArgumentError("unknown page $key"))
    i == panel.active && return false
    if !isnothing(panel.focus)
        current = panel.widgets[panel.rows[panel.focus]]
        current isa DateField && date_command!(panel,current,:cancel)
        if is_native_picker(current) && panel.picker_states[current.key].open
            panel.picker_states[current.key].open = false
            picker_redraw!(panel,current.key)
        end
    end
    affected = findall(j -> layout.owner[j] in (panel.active,i) ||
                      j in (panel.active,i) || panel.widgets[j].key === panel.focus,eachindex(layout.owner))
    commit!(panel,affected;active=i,focus=key)
    panel.capture = nothing
    return true
end

"""An output reads inputs and takes no keyboard focus."""
is_output(widget) = widget isa Union{Label,Reveal,CodeLine,ColorSwatch}
output_value(widget::Label,values) = single_line(widget.format(values...))
output_value(widget::Reveal,values) = only(values) ? widget.text : ""
output_value(widget::CodeLine,values) = length(values) == 1 || first(values) ? widget.text : ""
output_value(::ColorSwatch,values) = "#" * uppercase(join(string(x;base=16,pad=2) for x in values))
onpage(panel,i) = isnothing(panel.pages) || panel.pages.owner[i] in (0,panel.active)

"""Geometry shared by tab hit testing, control placement and the page heading."""
function workspace_geometry(size)
    w,h = size
    wide = w >= 620
    pad = min(w/24,24)
    mast = min(58,h*0.14)
    rail = wide ? clamp(w*0.22,144,208) : 0.0
    nav = wide ? 0.0 : min(48,h*0.12)
    heading = min(96,h*0.19)
    return (;w,h,wide,pad,mast,rail,nav,heading)
end

"""Return an empty rectangle for an inactive control."""
function widget_bounds(layout,size,count,i,active)
    isnothing(layout) && return row_bounds(size,count,i)
    g = workspace_geometry(size)
    n = length(layout.pages)
    if layout.owner[i] == 0
        if g.wide
            pitch = min(48,(g.h-g.mast)/n)
            return (8.0,g.mast+(i-1)*pitch,g.rail-16,pitch)
        end
        return ((i-1)*g.w/n,g.mast,g.w/n,g.nav)
    end
    layout.owner[i] == active || return (0.0,0.0,0.0,0.0)
    top = g.mast+g.nav+g.heading
    pitch = min(81,(g.h-top)/length(layout.pages[active].widgets))
    legend = min(19,pitch*0.27)
    gap = min(10,pitch*0.12)
    return (g.rail+g.pad,top+(layout.slot[i]-1)*pitch+legend,
            min(720.0,g.w-g.rail-2g.pad),pitch-legend-gap)
end

"""Page background, title and row captions share one retained drawing node."""
struct WorkspacePaint
    layout::PageLayout
    active::Int
    size::NTuple{2,Float64}
    font::Vellum.ResourceRef
    text_font::PanelFont
    design::AbstractDesign
end
WorkspacePaint(layout,active,size,font,text_font) = WorkspacePaint(layout,active,size,font,text_font,ClassicDesign())

"""Clip and capture a single line of workspace text at its baseline."""
function workspace_text!(edit,text,font,owner,x,y,px,color,width)
    isempty(text) && return
    Vellum.with_state(edit;font,font_size=px,fill=color) do e
        Vellum.clip(e,Vellum.rectangle_path(x,y-px,width,px*1.4))
        capture_ui_text!(e,text,(x,y),owner;size=px)
    end
end

const studio_ink = Vellum.Solid(0.09,0.16,0.18)
const studio_paper = Vellum.Solid(0.98,0.98,0.96)
const studio_rail = Vellum.Solid(0.88,0.91,0.90)
const studio_accent = Vellum.Solid(0.08,0.34,0.37)
const studio_muted = Vellum.Solid(0.28,0.36,0.37)

function Vellum.lower!(edit::Vellum.CanvasEdit,paint::WorkspacePaint)
    g = workspace_geometry(paint.size)
    layout = paint.layout
    page = layout.pages[paint.active]
    return Vellum.with_group(edit) do e
        design_surface!(e,paint.design,(0.0,0.0,g.w,g.h),studio_paper;role=:panel)
        Vellum.rectangle!(e,0,0,g.w,g.mast;fill=studio_ink)
        mast_px = min(23,g.mast*0.46)
        workspace_text!(e,layout.title,paint.font,paint.text_font,g.pad,g.mast/2+mast_px*0.33,
                        mast_px,studio_paper,g.w-2g.pad)
        if g.wide
            Vellum.rectangle!(e,0,g.mast,g.rail,g.h-g.mast;fill=studio_rail)
        end
        x = g.rail+g.pad
        width = g.w-x-g.pad
        top = g.mast+g.nav
        workspace_text!(e,page.title,paint.font,paint.text_font,x,top+g.heading*0.45,
                        min(28,g.heading*0.38),studio_ink,width)
        workspace_text!(e,page.description,paint.font,paint.text_font,x,top+g.heading*0.75,
                        min(14,g.heading*0.18),studio_muted,width)
        pitch = min(81,(g.h-top-g.heading)/length(page.widgets))
        legend = min(19,pitch*0.27)
        for (j,label) in pairs(page.captions)
            workspace_text!(e,label,paint.font,paint.text_font,x,top+g.heading+(j-1)*pitch+legend*0.77,
                            min(13,legend*0.8),studio_muted,width)
        end
    end
end

"""Paint a page navigation target with its selected state."""
struct TabPaint
    paint::WidgetPaint
    selected::Bool
end

"""An empty retained node holds the identity of a hidden widget."""
struct HiddenPaint end
Vellum.lower!(edit::Vellum.CanvasEdit,::HiddenPaint) = Vellum.with_group(identity,edit)

function page_paint(paint,layout,i,active)
    isnothing(layout) && return paint
    layout.owner[i] == 0 && return TabPaint(paint,i==active)
    return layout.owner[i] == active ? paint : HiddenPaint()
end

function Vellum.lower!(edit::Vellum.CanvasEdit,tab::TabPaint)
    p = tab.paint
    x,y,w,h = p.rect
    return Vellum.with_group(edit) do e
        design_surface!(e,p.design,(x,y,w,h),tab.selected ? studio_accent : studio_rail)
        px = min(16,h*0.46)
        inset = min(12,w/10)
        workspace_text!(e,p.value,p.font,p.text_font,x+inset,y+h/2+px*0.33,px,
                        tab.selected ? studio_paper : studio_ink,w-2inset)
        p.focused && Vellum.rectangle!(e,x,y+h-min(3,h/8),w,min(3,h/8);fill=Vellum.Solid(0.91,0.65,0.26))
    end
end

"""Render the mixed color and its text value side by side."""
function paint_row!(edit,::ColorSwatch,p)
    x,y,w,h = p.rect
    rgb = ntuple(i -> parse(Int,p.value[2i:2i+1];base=16)/255,3)
    tile = min(w*0.52,max(0,w-90))
    design_surface!(edit,p.design,(x,y,w,h),studio_rail)
    Vellum.rectangle!(edit,x,y,tile,h;fill=Vellum.Solid(rgb...))
    inset = min(10,w/10)
    px = min(16,h*0.46)
    workspace_text!(edit,p.value,p.font,p.text_font,x+tile+inset,y+h/2+px*0.33,px,studio_ink,w-tile-inset)
end
