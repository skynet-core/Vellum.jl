"""Compute a row in constant time. Short panels share the available space among all rows."""
function row_bounds(size,count,row)
    w,h = size
    margin = min(12,w/12,h/12)
    pitch = min(54,(h-2margin)/count)
    gap = min(6,pitch/8)
    return (margin, margin+(row-1)*pitch, w-2margin, pitch-gap)
end

"""Horizontal limits for the center of a captured slider thumb."""
function track(rect)
    x,_,w,_ = rect
    inset = min(12,w/6)
    return x+inset,w-2inset
end

"""One keyed row's portable lowering input, shared by initial mount and retained replacement."""
struct WidgetPaint
    widget::Widget
    value::WidgetValue
    rect::NTuple{4,Float64}
    focused::Bool
    font::Vellum.ResourceRef
    text_font::PanelFont
    editor::Union{Nothing,FieldEditor}
    enabled::Bool
    pressed::Bool
    style::Union{String,CodeThemeState}
    design::AbstractDesign
end
WidgetPaint(widget,value,rect,focused,font,text_font,editor,enabled,pressed) =
    WidgetPaint(widget,value,rect,focused,font,text_font,editor,enabled,pressed,"",ClassicDesign())
WidgetPaint(widget,value,rect,focused,font,text_font,editor,enabled,pressed,style) =
    WidgetPaint(widget,value,rect,focused,font,text_font,editor,enabled,pressed,style,ClassicDesign())

"""Lower one widget as an isolated group. The retained top-level ID survives replacements."""
function Vellum.lower!(edit::Vellum.CanvasEdit,paint::WidgetPaint)
    return Vellum.with_group(edit) do group
        x,y,w,h = paint.rect
        paint_row!(group,paint.widget,paint)
        if paint.focused
            if paint.widget isa Union{ColorSwatch,ColorPicker}
                # Place the focus marker on the hex readout edge so it never overlays the color sample.
                if w > 90
                    bar = min(3,w/8)
                    Vellum.rectangle!(group,x+w-bar,y,bar,h;fill=Vellum.Solid(0.07,0.36,0.55))
                else
                    line = min(3,h/8)
                    Vellum.rectangle!(group,x,y+h-line,w,line;fill=Vellum.Solid(0.07,0.36,0.55))
                end
            else
                Vellum.rectangle!(group,x,y,min(3,w/8),h;fill=Vellum.Solid(0.07,0.36,0.55))
            end
        end
    end
end

"""Return text scale, clipped content width and origin with the active caret scrolled into view."""
function field_view(rect,editor,focused,text_size=16)
    x,_,w,h = rect
    scale = min(text_size,h*0.46)/16
    inset = min(10,w/8)
    span = max(0,w-2inset-1)
    caret = caret_position(editor.layout,editor.mark.caret)*scale
    scroll = focused ? max(0,caret-span) : 0.0
    return (;scale,left=x+inset,width=w-2inset,origin=x+inset-scroll)
end

"""Shape the current string in the supplied font and capture its outlines for portable replay."""
function paint_caption!(edit,paint;origin=paint.rect[1]+min(10,paint.rect[3]/8),cliprect=paint.rect,value=paint.value,fontsize=nothing)
    isempty(value) && return
    x,y,w,h = paint.rect
    px = isnothing(fontsize) ? min(paint.text_font.text_size,h*0.46) : fontsize
    Vellum.with_state(edit;font=paint.font,font_size=px,fill=Vellum.Solid(0.10,0.16,0.20)) do text
        Vellum.clip(text,Vellum.rectangle_path(cliprect...))
        capture_ui_text!(text,value,(origin,y+h/2+px*0.33),paint.text_font;size=px)
    end
end

"""Paint selected visual intervals behind captured glyphs, retaining disjoint bidirectional runs."""
function paint_selection!(edit,editor,view,y,h)
    lo,hi = minmax(editor.mark.anchor,editor.mark.caret)
    lo == hi && return
    spans = sort!([minmax(editor.layout.edges[i]...) for i in lo+1:hi])
    left,right = first(spans)
    function band(a,b)
        x = max(view.left,view.origin+a*view.scale)
        stop = min(view.left+view.width,view.origin+b*view.scale)
        x < stop && Vellum.rectangle!(edit,x,y,stop-x,h;fill=Vellum.Solid(0.60,0.79,0.92))
    end
    for (a,b) in Iterators.drop(spans,1)
        if a > right
            band(left,right)
            left = a
        end
        right = max(right,b)
    end
    band(left,right)
end

"""Return a stable syntax palette with adequate contrast for light and dark code surfaces."""
function code_color(theme,kind)
    dark = theme == "Dark" || theme isa CodeThemeState && code_dark(theme)
    color = if theme isa CodeThemeState
        code_rgb(theme,kind)
    elseif kind === :comment
        dark ? 0x87929e : 0x63766a
    elseif kind === :punctuation
        dark ? 0xc6cbd1 : 0x4e5962
    elseif kind === :keyword
        dark ? 0xc792ea : 0x7737a8
    elseif kind === :call
        dark ? 0x82aaff : 0x2359ad
    elseif kind === :string
        dark ? 0xc3e88d : 0x28732f
    elseif kind === :number
        dark ? 0xf78c6c : 0xa34a17
    else
        dark ? 0xe5e9ef : 0x202a33
    end
    return Vellum.Solid(((color>>16)&0xff)/255,((color>>8)&0xff)/255,(color&0xff)/255)
end

"""Draw source tokens independently, retaining the original text as its semantic value."""
function paint_row!(edit,widget::CodeLine,paint)
    x,y,w,h = paint.rect
    dark = paint.style == "Dark" || paint.style isa CodeThemeState && code_dark(paint.style)
    isempty(paint.value) && return
    Vellum.rectangle!(edit,paint.rect...;fill=dark ? Vellum.Solid(0.10,0.12,0.16) : Vellum.Solid(0.98,0.98,0.98))
    px = min(14,h*0.8)
    offset = x+min(6,w/8)
    baseline = y+h/2+px*0.33
    for (token,kind) in widget.tokens
        layout = field_layout(token,panel_mono_font!(paint.text_font))
        advance = caret_position(layout,length(layout.edges))*px/16
        if !all(isspace,token)
            Vellum.with_state(edit;font=panel_mono_ref(edit,paint.text_font,paint.font),font_size=px,fill=code_color(paint.style,kind)) do text
                Vellum.clip(text,Vellum.rectangle_path(paint.rect...))
                Vellum._capture_text!(text,token,(offset,baseline),paint.text_font;fallback_fonts=panel_mono_fallbacks(text,paint.text_font,paint.font))
            end
        end
        offset += advance
    end
end

"""Render a focused field's static caret and selection. Idle focus schedules no animation."""
function paint_row!(edit,::TextField,paint)
    x,y,w,h = paint.rect
    design_surface!(edit,paint.design,(x,y,w,h),Vellum.Solid(0.91,0.94,0.96))
    editor = paint.editor::FieldEditor
    view = field_view(paint.rect,editor,paint.focused,paint.text_font.text_size)
    height = min(h,20view.scale)
    top = y+(h-height)/2
    paint.focused && paint_selection!(edit,editor,view,top,height)
    paint_caption!(edit,paint;origin=view.origin,cliprect=(view.left,y,view.width,h),value=editor.mark.text)
    if paint.focused
        caret = view.origin+caret_position(editor.layout,editor.mark.caret)*view.scale
        Vellum.rectangle!(edit,caret,top,min(1,view.width),height;fill=Vellum.Solid(0.07,0.36,0.55))
    end
end

function paint_row!(edit,widget::NumberField,paint)
    x,y,w,h = paint.rect
    handle = min(20,w/4)
    Vellum.rectangle!(edit,x,y,handle,h;fill=Vellum.Solid(0.78,0.88,0.95))
    Vellum.rectangle!(edit,x+3,y+h/2-1,max(0,handle-6),2;fill=Vellum.Solid(0.07,0.36,0.55))
    text = TextField(widget.key)
    inset = WidgetPaint(text,paint.value,(x+handle,y,max(0,w-handle),h),paint.focused,paint.font,paint.text_font,paint.editor,paint.enabled,paint.pressed,"",paint.design)
    paint_row!(edit,text,inset)
end

"""Draw link text and an underline while keeping its focus marker visible."""
function paint_row!(edit,widget::Link,paint)
    x,y,w,h = paint.rect
    Vellum.rectangle!(edit,paint.rect...;fill=Vellum.Solid(0.96,0.97,0.98))
    px = min(16,h*0.46)
    origin = x+min(10,w/8)
    baseline = y+h/2+px*0.33
    Vellum.with_state(edit;font=paint.font,font_size=px,fill=Vellum.Solid(0.02,0.32,0.67)) do text
        Vellum.clip(text,Vellum.rectangle_path(paint.rect...))
        capture_ui_text!(text,widget.caption,(origin,baseline),paint.text_font;size=px)
        layout = field_layout(widget.caption,paint.text_font)
        advance = caret_position(layout,length(layout.edges))*px/16
        span = max(0,min(advance,x+w-origin))
        span > 0 && Vellum.rectangle!(text,origin,min(y+h-1,baseline+1),span,1;fill=Vellum.Solid(0.02,0.32,0.67))
    end
end

"""Paint each named option and underline the current selection."""
function paint_row!(edit,widget::Choice,paint)
    paint.style == "hidden" && return
    x,y,w,h = paint.rect
    span = w / length(widget.options)
    gap = min(2,span/8)
    inset = min(10,span/8)
    for (i, option) in pairs(widget.options)
        left = x + (i-1)*span
        selected = option == paint.value
        rect = (left,y,span-gap,h)
        fill = selected ? Vellum.Solid(0.78,0.88,0.95) : Vellum.Solid(0.91,0.94,0.96)
        design_surface!(edit,paint.design,rect,fill)
        if selected
            line = min(3,h/8)
            Vellum.rectangle!(edit,left,y+h-line,span-gap,line;fill=Vellum.Solid(0.07,0.36,0.55))
        end
        paint_caption!(edit,paint;origin=left+inset,cliprect=rect,value=option)
    end
end

"""Render a label against an opaque surface so standalone frames preserve text contrast."""
function paint_row!(edit,widget::Union{Label,Reveal},paint)
    Vellum.rectangle!(edit,paint.rect...;fill=Vellum.Solid(0.96,0.97,0.98))
    paint_caption!(edit,paint;fontsize=widget isa Reveal ? min(14,paint.rect[4]*0.8) : nothing)
end

"""Draw the rail, filled extent and thumb at the same range position used by hit testing."""
function paint_row!(edit,widget::Slider,paint)
    _,y,w,h = paint.rect
    design_surface!(edit,paint.design,paint.rect,Vellum.Solid(0.91,0.94,0.96))
    left,span = track(paint.rect)
    fraction = (searchsortedfirst(widget.range,paint.value)-1)/(length(widget.range)-1)
    amount = fraction*span
    rail = min(4,h/5)
    glass = surface_recipe(paint.design,:control).highlight > 0
    thumb = min(glass ? 16 : 12,h/2,w/6)
    center = y+h/2
    accent = Vellum.Solid(0.07,0.36,0.55)
    if glass
        design_surface!(edit,paint.design,(left,center-rail/2,span,rail),Vellum.Solid(0.67,0.73,0.77))
        amount > 0 && design_surface!(edit,paint.design,(left,center-rail/2,amount,rail),accent)
        design_surface!(edit,paint.design,(left+amount-thumb/2,center-thumb/2,thumb,thumb),accent)
    else
        Vellum.rectangle!(edit,left,center-rail/2,span,rail;fill=Vellum.Solid(0.67,0.73,0.77))
        amount > 0 && Vellum.rectangle!(edit,left,center-rail/2,amount,rail;fill=accent)
        Vellum.rectangle!(edit,left+amount-thumb/2,center-thumb/2,thumb,thumb;fill=accent)
    end
end

"""Draw the palette editor as selectable swatches and three RGB tracks."""
function paint_row!(edit,widget::CodeTheme,paint)
    paint.style == "hidden" && return
    x,y,w,h = paint.rect
    state = paint.value::CodeThemeState
    px = min(12,h*0.14)
    design_surface!(edit,paint.design,(x,y,w,h),Vellum.Solid(0.91,0.94,0.96))
    function caption(text,xx,yy,ww)
        Vellum.with_state(edit;font=paint.font,font_size=px,fill=Vellum.Solid(0.1,0.16,0.2)) do e
            Vellum.clip(e,Vellum.rectangle_path(xx,yy,ww,h/5))
            Vellum._capture_text!(e,text,(xx+2,yy+h/10+px*0.33),paint.text_font;fallback_fonts=panel_fallbacks(e,paint.text_font))
        end
    end
    for i in 0:1
        selected = code_dark(state) == (i == 1)
        Vellum.rectangle!(edit,x+i*w/2,y,w/2-1,h/5;fill=selected ? Vellum.Solid(0.68,0.80,0.91) : Vellum.Solid(0.84,0.88,0.91))
        caption(i == 0 ? "Light" : "Dark",x+i*w/2,y,w/2)
    end
    for i in 1:6
        xx = x+(i-1)*w/6
        c = code_rgb(state,CODE_KINDS[i])
        Vellum.rectangle!(edit,xx,y+h/5,w/6-1,h/5;fill=Vellum.Solid(((c>>16)&255)/255,((c>>8)&255)/255,(c&255)/255))
        if i == code_token(state)
            Vellum.rectangle!(edit,xx,y+2h/5-3,w/6-1,3;fill=Vellum.Solid(1,1,1))
            Vellum.rectangle!(edit,xx,y+2h/5-2,w/6-1,1;fill=Vellum.Solid(0,0,0))
        end
        caption(uppercasefirst(String(CODE_KINDS[i])),xx,y+h/5,w/6)
    end
    rgb = code_rgb(state,CODE_KINDS[code_token(state)])
    for i in 1:3
        yy = y+h*(i+1)/5
        v = (rgb >> (8*(3-i))) & 255
        caption(("R","G","B")[i]*" "*string(v),x,yy,w*0.2)
        Vellum.rectangle!(edit,x+w*0.2,yy+h/20,w*0.65,h/10;fill=Vellum.Solid(0.73,0.78,0.82))
        Vellum.rectangle!(edit,x+w*0.2,yy+h/20,w*0.65*v/255,h/10;fill=Vellum.Solid(0.25,0.47,0.66))
    end
    caption("Reset",x+w*0.86,y+h*0.6,w*0.14)
    if paint.focused
        cursor = code_cursor(state)
        yy = y + (cursor == 5 ? 3 : cursor)*h/5
        Vellum.rectangle!(edit,x,yy,w,1;fill=Vellum.Solid(0.07,0.36,0.55))
    end
end

function paint_row!(edit,widget::DateField,paint)
    s = paint.value::DateState
    x,y,w,h = paint.rect
    design_surface!(edit,paint.design,paint.rect,Vellum.Solid(0.91,0.94,0.96))
    paint_caption!(edit,paint;value=string(s.value)*" v")
end

struct DateOverlay
    state::DateState
    rect::NTuple{4,Float64}
    size::Tuple{Float64,Float64}
    font::Vellum.ResourceRef
    text_font::PanelFont
end

function Vellum.lower!(edit::Vellum.CanvasEdit,overlay::DateOverlay)
    return Vellum.with_group(edit) do group
    s = overlay.state
    s.open || return
    widget = DateField(:overlay;value=s.value)
    paint = WidgetPaint(widget,s,overlay.rect,false,overlay.font,overlay.text_font,nothing,true,false)
    g = date_geometry(paint.rect,overlay.size)
    g.scale > 0 || return
    popup = (g.x,g.y,g.width,178*g.scale)
    Vellum.rectangle!(group,popup...;fill=Vellum.Solid(0.96,0.97,0.98))
    function caption(text,rect)
        p = WidgetPaint(widget,s,rect,false,paint.font,paint.text_font,nothing,true,false)
        paint_caption!(group,p;value=text,fontsize=12.0*g.scale,origin=rect[1]+3)
    end
    caption("<",(g.x,g.y,g.width*0.2,g.header))
    caption(string(Dates.month(s.draft)),(g.x+g.width*0.2,g.y,g.width*0.25,g.header))
    caption(string(Dates.year(s.draft)),(g.x+g.width*0.45,g.y,g.width*0.35,g.header))
    caption(">",(g.x+g.width*0.8,g.y,g.width*0.2,g.header))
    if s.select !== :none
        names = ("Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec")
        start = clamp(Dates.year(s.draft)-5,1000,9988)
        for j in 0:11
            label = s.select === :month ? names[j+1] : string(start+j)
            rect = (g.x+mod(j,3)*g.width/3,g.y+(27+fld(j,3)*30.0)*g.scale,g.width/3,30.0*g.scale)
            caption(label,rect)
        end
    else
    firstday = Dates.Date(Dates.year(s.draft),Dates.month(s.draft),1)
    offset = Dates.dayofweek(firstday)-1
    for day in 1:Dates.daysinmonth(firstday)
        index = offset+day-1
        rect = (g.x+mod(index,7)*g.cell,g.y+g.header+fld(index,7)*g.row,g.cell,g.row)
        day == Dates.day(s.draft) && Vellum.rectangle!(group,rect...;fill=Vellum.Solid(0.60,0.79,0.92))
        caption(string(day),rect)
    end
    end
    caption("Cancel",(g.x,g.y+151*g.scale,g.width/2,g.header))
    caption("Save",(g.x+g.width/2,g.y+151*g.scale,g.width/2,g.header))
end
end
