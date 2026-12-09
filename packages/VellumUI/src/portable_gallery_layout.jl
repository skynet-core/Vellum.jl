"""Julia-owned gallery geometry and painting, shared by Gallery and Scene."""
module PortableGalleryLayout
using ..BrowserWire
using ..PortableProperties
using ..PortableSettingsTypography
using ..PortableGalleryChoices
using ..PortableGalleryDetails
using ..PortableGalleryViewport
const P=PortableProperties
const TY=PortableSettingsTypography
const C=PortableGalleryChoices
const D=PortableGalleryDetails
@inline function prop!(obj::Int32, k::Val, v::Float64)
    n=number(v)
    setprop(obj, k, n)
    release(n)
    nothing
end
@inline function hit(p::Int32, key::Val, kind::Val, label::Val, x::Float64, y::Float64, w::Float64,
                     h::Float64; value::Float64=0.0)
    C.hit(p, key, kind, label, value, x, y, max(0.0, w), max(0.0, h))
end
@inline function dynamic_text(p::Int32, text::Int32, x::Float64, y::Float64, px::Float64, ink::Float64,
                              w::Float64)
    a=number(x)
    b=number(y)
    c=number(px)
    d=number(ink)
    e=number(max(0.0, w))
    release(call_handle(p, Val(:text), text, a, b, c, d, e))
    release(a)
    release(b)
    release(c)
    release(d)
    release(e)
    nothing
end
@inline function valtext(p::Int32, v::Float64, x::Float64, y::Float64, z::Float64, ink::Float64, w::Float64,
                         suffix::Val=Val(Symbol("")))
    n=number(v)
    s=call_handle(n, Val(:toString))
    tail=str(suffix)
    t=call_handle(s, Val(:concat), tail)
    dynamic_text(p, t, x, y, 13z, ink, w)
    release(t)
    release(tail)
    release(s)
    release(n)
    nothing
end
@inline function dragtext(p::Int32, v::Float64, x::Float64, y::Float64, z::Float64, ink::Float64,
                          w::Float64, suffix::Val=Val(Symbol("")))
    role=C.drag_role()
    adjusted=TY.size(role, 13z)*(role==TY.SMALL || role==TY.BUTTON ? 12.0/13.0 : 1.0)
    n=number(v)
    digits=call_handle(n, Val(:toString))
    tail=str(suffix)
    text=call_handle(digits, Val(:concat), tail)
    a=number(x)
    b=number(y)
    c=number(adjusted)
    d=number(ink)
    e=number(max(0.0, w))
    release(call_handle(p, TY.mono(role) ? Val(:code) : Val(:text), text, a, b, c, d, e))
    release(a)
    release(b)
    release(c)
    release(d)
    release(e)
    release(text)
    release(tail)
    release(digits)
    release(n)
    nothing
end
@inline function label(p::Int32, i::Int32, x::Float64, y::Float64, z::Float64, ink::Float64, w::Float64)
    if i == 0
        call_method(p, :text, Val(:Label), x, y, 13z, ink, w)
    elseif i == 1
        call_method(p, :text, Val(:Hyperlink), x, y, 13z, ink, w)
    elseif i == 2
        call_method(p, :text, Val(:TextEdit), x, y, 13z, ink, w)
    elseif i == 3
        call_method(p, :text, Val(:Button), x, y, 13z, ink, w)
    elseif i == 4
        call_method(p, :text, Val(:Link), x, y, 13z, ink, w)
    elseif i == 5
        call_method(p, :text, Val(:Checkbox), x, y, 13z, ink, w)
    elseif i == 6
        call_method(p, :text, Val(:RadioButton), x, y, 13z, ink, w)
    elseif i == 7
        call_method(p, :text, Val(:SelectableLabel), x, y, 13z, ink, w)
    elseif i == 8
        call_method(p, :text, Val(:ComboBox), x, y, 13z, ink, w)
    elseif i == 9
        call_method(p, :text, Val(:Slider), x, y, 13z, ink, w)
    elseif i == 10
        call_method(p, :text, Val(:RangeSlider), x, y, 13z, ink, w)
    elseif i == 11
        call_method(p, :text, Val(:DragValue), x, y, 13z, ink, w)
    elseif i == 12
        call_method(p, :text, Val(:ProgressBar), x, y, 13z, ink, w)
    elseif i == 13
        call_method(p, :text, Val(Symbol("Color picker")), x, y, 13z, ink, w)
    elseif i == 14
        call_method(p, :text, Val(:Image), x, y, 13z, ink, w)
    elseif i == 15
        call_method(p, :text, Val(Symbol("Button with image")), x, y, 13z, ink, w)
    elseif i == 16
        call_method(p, :text, Val(:Date), x, y, 13z, ink, w)
    elseif i == 17
        call_method(p, :text, Val(:Separator), x, y, 13z, ink, w)
    elseif i == 18
        call_method(p, :text, Val(:CollapsingHeader), x, y, 13z, ink, w)
    else
        call_method(p, :text, Val(Symbol("Custom widget")), x, y, 13z, ink, w)
    end
    return nothing
end
@inline function button(p::Int32, key::Val, label::Val, x::Float64, y::Float64, w::Float64, h::Float64,
                        z::Float64, baseline::Float64, ink::Float64, control::Float64)
    call_method(p, :round, x, y, w, h, 5z, control)
    call_method(p, :text, label, x+6z, baseline, 13z, ink, max(0.0, w-12z))
    hit(p, key, Val(:button), label, x, y, w, h)
end
@inline function slider(p::Int32, key::Val, current::Float64, x::Float64, y::Float64, w::Float64,
                        h::Float64, z::Float64, control::Float64, border::Float64, white::Float64)
    yy=y+(h-22z)/2
    call_method(p, :round, x, yy+8z, w, 6z, 3z, control)
    fraction=clamp(current/360.0, 0.0, 1.0)
    call_method(p, :round, x+fraction*(w-12z), yy+3z, 12z, 16z, 6z, border)
    call_method(p, :round, x+fraction*(w-12z)+z, yy+4z, 10z, 14z, 5z, white)
    a=hit(p, key, Val(:slider), key, x, y, w, h; value=current)
    prop!(a, Val(:min), 0.0)
    prop!(a, Val(:max), 360.0)
    prop!(a, Val(:step), 1.0)
    prop!(a, Val(:current), current)
    prop!(a, Val(:fraction), fraction)
    release(a)
    nothing
end
@inline function choice(p::Int32, key::Val, label::Val, index::Int32, active::Int32, x::Float64, y::Float64,
                        w::Float64, row::Float64, z::Float64, baseline::Float64, radio::Bool, ink::Float64,
                        control::Float64, selection::Float64)
    if radio
        call_method(p, :round, x, y+(row-13z)/2, 13z, 13z, 7z, control)
        index==active && call_method(p, :round, x+4z, y+(row-5z)/2, 5z, 5z, 3z, ink)
        TY.text(p, TY.BODY, label, x+16z, baseline, 13z, ink, max(0.0, w-16z))
    else
        index==active && call_method(p, :round, x, y+2z, w, row-4z, 5z, selection)
        TY.text(p, TY.BODY, label, x+5z, baseline, 13z, ink, max(0.0, w-10z))
    end
    h=hit(p, key, radio ? Val(:radio) : Val(:button), label, x, y, w, row; value=Float64(index))
    radio && C.checked!(h, index==active)
    release(h)
    nothing
end
@inline function positions(a::Float64, b::Float64, c::Float64, available::Float64, gap::Float64)
    x1=0.0
    y1=0.0
    x2=a+gap
    y2=0.0
    if x2+b>available
        x2=0.0
        y2=1.0
    end
    x3=x2+b+gap
    y3=y2
    if x3+c>available
        x3=0.0
        y3+=1.0
    end
    return (x1, y1, x2, y2, x3, y3, y3+1.0)
end
# Return one fitting line and the remaining text. A single character is
# consumed even when the viewport is narrower than any glyph.
@inline function welcome_line_parts(text::Int32, ctx::Int32, width::Float64)
    part=C.cut_text(text, ctx, width, true)
    n=num(part, :length)
    if n==0.0
        release(part)
        part=C.cut_text(text, ctx, width, false)
        n=num(part, :length)
    end
    if n==0.0
        release(part)
        first=number(0.0); last=number(1.0)
        part=call_handle(text, Val(:slice), first, last)
        release(first); release(last)
        n=1.0
    end
    start=number(n)
    tail=call_handle(text, Val(:slice), start)
    release(start)
    rest=call_handle(tail, Val(:trimStart))
    release(tail)
    return part, rest
end
@inline function measured_line_count(ctx::Int32, width::Float64, value::Val)::Int32
    rest=str(value)
    count=Int32(0)
    while num(rest, :length)>0.0
        part, next=welcome_line_parts(rest, ctx, width)
        release(part); release(rest)
        rest=next
        count+=Int32(1)
    end
    release(rest)
    return count
end
@inline welcome_offset(factor::Float64, available::Float64, width::Float64) =
    factor*max(0.0, available-width)
@inline function measured_width(ctx::Int32, text::Int32)
    metrics=call_handle(ctx, Val(:measureText), text)
    width=num(metrics, :width)
    release(metrics)
    return width
end
# Full icons use a cached texture. Partial icons retain per-run clipping in p.rect.
@inline function galleryDraw(p::Int32, state::Int32, g::Int32, which::Int32, x::Float64, y::Float64,
                             w::Float64, z::Float64, viewport_height::Float64)::Int32
    colors=child(p, :c)
    ink=num(colors, :text)
    link=num(colors, :link)
    control=num(colors, :control)
    selection=num(colors, :selection)
    border=num(colors, :border)
    white=num(colors, :white)
    panel=num(colors, :panel)
    muted=num(colors, :muted)
    scale=num(state, :fontScale)/100.0
    isfinite(scale) && scale>0 || (scale=1.0)
    proportional=num(state, :settingsProportionalScale)
    isfinite(proportional) && proportional>0 || (proportional=1.0)
    family=TY.mono(TY.BODY) ? num(state, :settingsMonospaceScale) : proportional
    isfinite(family) && family>0 || (family=1.0)
    body=TY.size(TY.BODY, 13z)*scale*family
    dragrole=C.drag_role()
    dragfamily=TY.mono(dragrole) ? num(state, :settingsMonospaceScale) :
               num(state, :settingsProportionalScale)
    isfinite(dragfamily) && dragfamily>0 || (dragfamily=1.0)
    dragheight=TY.size(dragrole, 13z)*scale*dragfamily*(dragrole==TY.SMALL || dragrole==TY.BUTTON ?
                                                        12.0/13.0 : 1.0)
    row=max(24z, max(13z*scale*proportional, dragheight)+11z)
    choice_row=max(row, body+11z)
    left=x+7z
    split=x+min(148z, max(40z, w*0.42))
    # Keep right-aligned content clear of the standalone Gallery scrollbar.
    right=x+w-(which==0 ? 12z : 7z)
    available=max(1.0, right-split)
    a, b, c=C.measure_labels(p, state, z)
    gap=P.number_at(Int32(91))
    gap=isfinite(gap) ? max(0.0, gap*z) : 0.0
    padding=P.number_at(Int32(121))
    padding=isfinite(padding) ? max(0.0, padding*z) : 0.0
    ra=min(available, 16z+a+4z)
    rb=min(available, 16z+b+4z)
    rc=min(available, 16z+c+4z)
    sa=min(available, a+10z+padding)
    sb=min(available, b+10z+padding)
    sc=min(available, c+10z+padding)
    r1, ry1, r2, ry2, r3, ry3, rn=positions(ra, rb, rc, available, 4z+gap)
    s1, sy1, s2, sy2, s3, sy3, sn=positions(sa, sb, sc, available, 4z+gap)
    # Measure the footer and welcome before deciding the scrollable extent.
    ctx=child(state, :measure)
    C.setfont_for!(ctx, 13z*scale*proportional, false)
    welcome_width=C.measured(ctx, Val(Symbol("Welcome to the widget gallery!")))
    footer_available=max(1.0, w-14z)
    visible_width=min(footer_available, 17z+C.measured(ctx, Val(:Visible))+2z)
    interactive_width=min(footer_available, 17z+C.measured(ctx, Val(:Interactive))+2z)
    opacity_width=min(footer_available, C.measured(ctx, Val(Symbol("1.00  Opacity")))+2z)
    wrap=P.number_at(Int32(242))
    wrap_welcome=num(g, :visible)!=0.0 && (wrap==0.0 || wrap==2.0) && welcome_width>available
    line_count=wrap_welcome ? measured_line_count(ctx, available, Val(Symbol("Welcome to the widget gallery!"))) : Int32(1)
    combo=min(available, max(100z, max(a, max(b, c))+28z))
    caption_width=C.measured(ctx, Val(Symbol("Take your pick")))+2z
    caption_below=combo+8z+caption_width>available
    caption_lines=caption_below ? measured_line_count(ctx, available, Val(Symbol("Take your pick"))) : Int32(0)
    caption_pitch=13z*scale*proportional+2z
    combo_extra=caption_below ? max(row, Float64(caption_lines)*caption_pitch+2z) : 0.0
    release(ctx)
    f1, fy1, f2, fy2, f3, fy3, footer_lines=positions(visible_width, interactive_width, opacity_width,
                                                      footer_available, 8z)
    welcome_font=13z*scale*proportional
    welcome_pitch=welcome_font+2z
    welcome_height=wrap_welcome ? max(row, Float64(line_count)*welcome_pitch+2z) : row
    welcome_extra=welcome_height-row
    extra=(rn+sn+1.0)*choice_row-3row+combo_extra
    expanded=num(g, :expanded)!=0.0
    tail=which==1 ? -1.0 : 0.0
    total=(20.0+tail+(expanded ? 1.0 : 0.0))*row+extra+welcome_extra+(footer_lines+1.0)*row+13z
    original_y=y
    which==0 && (y-=PortableGalleryViewport.arrange!(total, viewport_height))
    active=C.selected(C.memory(), which)
    visible=num(g, :visible)!=0.0
    base=clamp(max((row-24z)/2+16z, 13z*scale*proportional+z), z, row-z)
    align=P.number_at(Int32(217))
    choicebaseline=align==1.0 ? body+2z :
                   align==2.0 ? (choice_row+body)/2 : (choice_row-24z)/2+16z+max(0.0, body-13z)/2
    choicebaseline=clamp(choicebaseline, min(body+z, choice_row-z), choice_row-z)
    choicebase=choicebaseline-TY.baseline(TY.BODY, 0.0, 13z)
    if visible
        cursor=y
        for i in Int32(0):Int32(19)
            which==1 && i==16 && continue
            i==19 && expanded && (cursor+=row)
            rh=i==0 ? welcome_height : i==6 ? rn*choice_row :
               i==7 ? sn*choice_row : i==8 ? choice_row+combo_extra : row
            isodd(i-(which==1 && i>16 ? 1 : 0)) &&
                call_method(p, :rect, x+5z, cursor, max(0.0, w-10z), rh,
                            panel<Float64(0x808080) ? Float64(0x2a2a2a) : Float64(0xfcfcfc))
            label(p, i, left, cursor+base, z, link, max(0.0, split-left-5z))
            cursor+=rh
        end
        yy=y
        ctx=child(state, :measure)
        C.setfont_for!(ctx, 13z*scale*proportional, false)
        align_factor=keyeq(state, :textAlign, Val(:Center)) ? 0.5 :
                     keyeq(state, :textAlign, Val(:Right)) ? 1.0 : 0.0
        offset=welcome_offset(align_factor, available, welcome_width)
        welcome=str(Val(Symbol("Welcome to the widget gallery!")))
        if wrap_welcome
            remaining=str(Val(Symbol("Welcome to the widget gallery!")))
            for line in Int32(0):line_count-Int32(1)
                part, next=welcome_line_parts(remaining, ctx, available)
                line_offset=welcome_offset(align_factor, available, measured_width(ctx, part))
                dynamic_text(p, part, split+line_offset, yy+2z+welcome_font+Float64(line)*welcome_pitch,
                             13z, ink, available-line_offset)
                release(part); release(remaining)
                remaining=next
            end
            release(remaining)
        elseif wrap==3.0 && welcome_width>available
            ellipsis=str(Val(Symbol("…")))
            metrics=call_handle(ctx, Val(:measureText), ellipsis)
            ellwidth=num(metrics, :width)
            release(metrics)
            part=C.cut_text(welcome, ctx, max(0.0, available-ellwidth), false)
            shortened=call_handle(part, Val(:concat), ellipsis)
            short_offset=welcome_offset(align_factor, available, measured_width(ctx, shortened))
            dynamic_text(p, shortened, split+short_offset, yy+base, 13z, ink, available-short_offset)
            release(shortened)
            release(part)
            release(ellipsis)
        else
            call_method(p, :text, Val(Symbol("Welcome to the widget gallery!")), split+offset, yy+base,
                        13z, ink, wrap==1.0 ? max(available, welcome_width+2z) : available-offset)
        end
        release(ctx)
        h=hit(p, Val(Symbol("welcome-preview")), Val(:output), Val(Symbol("Gallery welcome")), split, yy,
              available, welcome_height)
        setprop(h, Val(:value), welcome)
        release(welcome)
        prop!(h, Val(:quiet), 1.0)
        release(h)
        y+=welcome_extra
        yy=y+row
        call_method(p, :text, Val(Symbol("\ue624")), split, yy+base, 13z, link, 16z)
        spec=child(state, :galleryLink)
        a1=number(split+15z)
        a2=number(yy)
        a3=number(max(0.0, available-15z))
        a4=number(row)
        a5=number(13z)
        release(call_handle(p, Val(:link), spec, a1, a2, a3, a4, a5))
        release(spec)
        release(a1)
        release(a2)
        release(a3)
        release(a4)
        release(a5)
        yy=y+2row
        call_method(p, :round, split, yy+2z, available, row-4z, 4z, white)
        text=child(g, :text)
        isempty=num(text, :length)==0.0
        isempty ?
        call_method(p, :text, Val(Symbol("Write something here")), split+7z, yy+base, 13z, muted,
                    max(0.0, available-14z)) :
        dynamic_text(p, text, split+7z, yy+base, 13z, ink, max(0.0, available-14z))
        h=hit(p, Val(:text), Val(:text), Val(:TextEdit), split, yy+2z, available, row-4z)
        setprop(h, Val(:value), text)
        release(text)
        prop!(h, Val(:textX), split+7z)
        prop!(h, Val(:textBaseline), yy+base)
        prop!(h, Val(:textSize), 13z)
        prop!(h, Val(:lineHeight), row)
        release(h)
        yy=y+3row
        count=num(g, :count)
        ctx=child(state, :measure)
        C.setfont_for!(ctx, 13z*scale*proportional, false)
        prefix=str(Val(Symbol("Clicked ")))
        n=number(count)
        digits=call_handle(n, Val(:toString))
        caption=call_handle(prefix, Val(:concat), digits)
        sample=count>0 ? caption : str(Val(Symbol("Click me!")))
        metrics=call_handle(ctx, Val(:measureText), sample)
        buttonwidth=max(68z, num(metrics, :width)+14z)
        release(metrics)
        count==0 && release(sample)
        release(ctx)
        call_method(p, :round, split, yy+2z, buttonwidth, row-4z, 5z, control)
        if count>0
            dynamic_text(p, caption, split+6z, yy+base, 13z, ink, buttonwidth-12z)
        else
            call_method(p, :text, Val(Symbol("Click me!")), split+6z, yy+base, 13z, ink, buttonwidth-12z)
        end
        release(caption)
        release(digits)
        release(n)
        release(prefix)
        h=hit(p, Val(:click), Val(:button), Val(Symbol("Click me!")), split, yy+2z, buttonwidth, row-4z)
        release(h)
        yy=y+4row
        ctx=child(state, :measure)
        C.setfont_for!(ctx, 13z*scale*proportional, false)
        linkwidth=min(available, C.measured(ctx, Val(Symbol("Click me!")))+2z)
        checkwidth=min(available, 19z+C.measured(ctx, Val(:Checkbox))+2z)
        release(ctx)
        call_method(p, :text, Val(Symbol("Click me!")), split, yy+base, 13z, link, linkwidth)
        h=hit(p, Val(:link), Val(:openurl), Val(Symbol("Click me")), split, yy, linkwidth, row)
        url=str(Val(Symbol("https://github.com/skynet-core/Vellum.jl")))
        setprop(h, Val(:value), url)
        release(url)
        release(h)
        yy=y+5row
        call_method(p, :round, split, yy+(row-14z)/2, 14z, 14z, 4z, control)
        num(g, :check)!=0.0 && call_method(p, :check, split, yy+(row-14z)/2, 14z, ink)
        call_method(p, :text, Val(:Checkbox), split+19z, yy+base, 13z, ink, max(0.0, checkwidth-19z))
        h=hit(p, Val(:check), Val(:checkbox), Val(:Checkbox), split, yy, checkwidth, row)
        C.checked!(h, num(g, :check)!=0.0)
        release(h)
        yy=y+6row
        choice(p, Val(:radio0), Val(:First), Int32(0), active, split+r1, yy+ry1*choice_row, ra, choice_row,
               z, yy+ry1*choice_row+choicebase, true, ink, control, selection)
        choice(p, Val(:radio1), Val(:Second), Int32(1), active, split+r2, yy+ry2*choice_row, rb, choice_row,
               z, yy+ry2*choice_row+choicebase, true, ink, control, selection)
        choice(p, Val(:radio2), Val(:Third), Int32(2), active, split+r3, yy+ry3*choice_row, rc, choice_row,
               z, yy+ry3*choice_row+choicebase, true, ink, control, selection)
        yy+=rn*choice_row
        choice(p, Val(:select0), Val(:First), Int32(0), active, split+s1, yy+sy1*choice_row, sa, choice_row,
               z, yy+sy1*choice_row+choicebase, false, ink, control, selection)
        choice(p, Val(:select1), Val(:Second), Int32(1), active, split+s2, yy+sy2*choice_row, sb,
               choice_row, z, yy+sy2*choice_row+choicebase, false, ink, control, selection)
        choice(p, Val(:select2), Val(:Third), Int32(2), active, split+s3, yy+sy3*choice_row, sc, choice_row,
               z, yy+sy3*choice_row+choicebase, false, ink, control, selection)
        yy+=sn*choice_row
        call_method(p, :round, split, yy+2z, combo, choice_row-4z, 4z, control)
        active==0 ?
        TY.text(p, TY.BODY, Val(:First), split+6z, yy+choicebase, 13z, ink, max(0.0, combo-20z)) :
        active==1 ?
        TY.text(p, TY.BODY, Val(:Second), split+6z, yy+choicebase, 13z, ink, max(0.0, combo-20z)) :
        TY.text(p, TY.BODY, Val(:Third), split+6z, yy+choicebase, 13z, ink, max(0.0, combo-20z))
        call_method(p, :text, Val(Symbol("▾")), split+combo-15z, yy+base, 13z, ink, 13z)
        h=hit(p, Val(:combo), Val(:button), Val(Symbol("Choose an option")), split, yy+2z, combo,
              choice_row-4z)
        release(h)
        if caption_below
            ctx=child(state, :measure)
            C.setfont_for!(ctx, 13z*scale*proportional, false)
            remaining=str(Val(Symbol("Take your pick")))
            for line in Int32(0):caption_lines-Int32(1)
                part, next=welcome_line_parts(remaining, ctx, available)
                dynamic_text(p, part, split, yy+choice_row+2z+13z*scale*proportional+Float64(line)*caption_pitch,
                             13z, ink, available)
                release(part); release(remaining)
                remaining=next
            end
            release(remaining); release(ctx)
        else
            call_method(p, :text, Val(Symbol("Take your pick")), split+combo+8z, yy+choicebase, 13z, ink,
                        max(0.0, available-combo-8z))
        end
        angle=num(g, :angle)
        low=num(g, :low)
        high=num(g, :high)
        ctx=child(state, :measure)
        C.setfont_for!(ctx, dragheight, TY.mono(dragrole))
        av=number(angle); digits=call_handle(av, Val(:toString)); degree=str(Val(Symbol("°")))
        degree_text=call_handle(digits, Val(:concat), degree)
        metrics=call_handle(ctx, Val(:measureText), degree_text)
        anglewidth=max(42z, num(metrics, :width)+14z)
        release(metrics); release(degree_text); release(degree)
        metrics=call_handle(ctx, Val(:measureText), digits)
        dragwidth=max(40z, num(metrics, :width)+14z)
        release(metrics); release(digits); release(av)
        C.setfont_for!(ctx, 13z*scale*proportional, false)
        lo=number(low); hi=number(high); deg=str(Val(Symbol("°")))
        lodigits=call_handle(lo, Val(:toString)); hidigits=call_handle(hi, Val(:toString))
        lotext=call_handle(lodigits, Val(:concat), deg); hitext=call_handle(hidigits, Val(:concat), deg)
        lometrics=call_handle(ctx, Val(:measureText), lotext); himetrics=call_handle(ctx, Val(:measureText), hitext)
        lowwidth=max(40z, num(lometrics, :width)+2z); highwidth=max(40z, num(himetrics, :width)+2z)
        release(lometrics); release(himetrics); release(lotext); release(hitext)
        release(lodigits); release(hidigits); release(lo); release(hi); release(deg); release(ctx)
        sliderwidth=max(0.0, min(100z, available-anglewidth-8z))
        badgex=split+sliderwidth+8z
        yy=y+9row+extra
        slider(p, Val(:angle), angle, split, yy, sliderwidth, row, z, control, border, white)
        call_method(p, :round, badgex, yy+2z, anglewidth, row-4z, 5z, control)
        dragtext(p, angle, badgex+6z, yy+base+max(0.0, dragheight-13z)/2, z, ink, anglewidth-12z, Val(Symbol("°")))
        h=hit(p, Val(:drag), Val(:button), Val(:drag), badgex, yy+2z, anglewidth, row-4z)
        release(h)
        yy=y+10row+extra
        rangewidth=max(0.0, min(45z, (available-lowwidth-highwidth-14z)/2))
        valtext(p, low, split, yy+base, z, ink, lowwidth, Val(Symbol("°")))
        slider(p, Val(:low), low, split+lowwidth+8z, yy, rangewidth, row, z, control, border, white)
        slider(p, Val(:high), high, split+lowwidth+8z+rangewidth, yy, rangewidth, row, z, control, border, white)
        valtext(p, high, split+lowwidth+14z+2rangewidth, yy+base, z, ink, highwidth, Val(Symbol("°")))
        yy=y+11row+extra
        call_method(p, :round, split, yy+2z, dragwidth, row-4z, 5z, control)
        dragtext(p, angle, split+6z, yy+base+max(0.0, dragheight-13z)/2, z, ink, dragwidth-12z)
        h=hit(p, Val(:drag), Val(:button), Val(:drag), split, yy+2z, dragwidth, row-4z)
        release(h)
        yy=y+12row+extra
        call_method(p, :round, split, yy+(row-18z)/2, max(10z, available), 18z, 8z, control)
        call_method(p, :round, split, yy+(row-18z)/2, max(20z, available*angle/360.0), 18z, 8z, selection)
        valtext(p, floor(angle/360.0*100.0), split+7z, yy+base, z, ink, 45z, Val(Symbol("%")))
        yy=y+13row+extra
        h=button(p, Val(:colorOpen), Val(Symbol("")), split, yy+2z, 40z, row-4z, z, yy+base, ink, control)
        release(h)
        yy=y+14row+extra
        D.icon(p, split, yy+(row-16z)/2, z, white)
        yy=y+15row+extra
        ctx=child(state, :measure)
        C.setfont_for!(ctx, 13z*scale*proportional, false)
        imagewidth=max(88z, C.measured(ctx, Val(Symbol("Click me!")))+32z)
        release(ctx)
        call_method(p, :round, split, yy+2z, imagewidth, row-4z, 5z, control)
        D.icon(p, split+4z, yy+(row-16z)/2, z, control)
        call_method(p, :text, Val(Symbol("Click me!")), split+24z, yy+base, 13z, ink, imagewidth-30z)
        h=hit(p, Val(Symbol("click-image")), Val(:button), Val(Symbol("Click me!")), split, yy+2z,
              imagewidth, row-4z)
        release(h)
        if which==0
            yy=y+16row+extra
            date=child(g, :date)
            ctx=child(state, :measure)
            C.setfont_for!(ctx, 13z*scale*proportional, false)
            metrics=call_handle(ctx, Val(:measureText), date)
            datewidth=max(110z, num(metrics, :width)+28z)
            release(metrics)
            release(ctx)
            call_method(p, :round, split, yy+2z, datewidth, row-4z, 5z, control)
            dynamic_text(p, date, split+6z, yy+base, 13z, ink, datewidth-26z)
            release(date)
            call_method(p, :text, Val(Symbol("▾")), split+datewidth-16z, yy+base, 13z, ink, 14z)
            h=hit(p, Val(Symbol("date-open")), Val(:button), Val(Symbol("Select date")), split, yy+2z,
                  datewidth, row-4z)
            prop!(h, Val(:expanded), num(g, :dateOpen))
            release(h)
        end
        yy=y+(17.0+tail)*row+extra
        call_method(p, :rect, split, yy+row/2, max(0.0, available), z, border)
        yy=y+(18.0+tail)*row+extra
        call_method(p, :text,
                    expanded ? Val(Symbol("▾ Click to see what is hidden!")) :
                    Val(Symbol("▸ Click to see what is hidden!")), split, yy+base, 13z, ink, available)
        h=hit(p, Val(:expanded), Val(:button), Val(Symbol("Show hidden content")), split, yy, available,
              row)
        release(h)
        if expanded
            call_method(p, :text, Val(Symbol("Hello from Vellum!")), split+8z, yy+row+base, 13z, link,
                        max(0.0, available-8z))
        end
        yy=y+((expanded ? 20.0 : 19.0)+tail)*row+extra
        toggle=num(g, :toggle)!=0.0
        call_method(p, :round, split, yy+(row-18z)/2, 40z, 18z, 9z, toggle ? selection : control)
        call_method(p, :round, split+(toggle ? 22z : 2z), yy+(row-14z)/2, 14z, 14z, 7z, white)
        h=hit(p, Val(:toggle), Val(:checkbox), Val(Symbol("Custom widget")), split, yy, 40z, row)
        C.checked!(h, toggle)
        release(h)
    end
    foot=y+(20.0+tail+(expanded ? 1.0 : 0.0))*row+extra+5z
    call_method(p, :rect, x+6z, foot, max(0.0, w-12z), z, border)
    for i in Int32(0):Int32(1)
        xx=x+7z+(i==0 ? f1 : f2)
        yy=foot+4z+(i==0 ? fy1 : fy2)*row
        width=i==0 ? visible_width : interactive_width
        checked=i==0 ? visible : num(g, :interactive)!=0.0
        call_method(p, :round, xx, yy+(row-13z)/2, 13z, 13z, 3z, control)
        checked && call_method(p, :check, xx, yy+(row-13z)/2, 13z, ink)
        i==0 ? call_method(p, :text, Val(:Visible), xx+17z, yy+base, 13z, ink, max(0.0, width-17z)) :
        call_method(p, :text, Val(:Interactive), xx+17z, yy+base, 13z, ink, max(0.0, width-17z))
        h=i==0 ? hit(p, Val(:visible), Val(:checkbox), Val(:visible), xx, yy, width, row) :
          hit(p, Val(:interactive), Val(:checkbox), Val(:interactive), xx, yy, width, row)
        C.checked!(h, checked)
        release(h)
    end
    call_method(p, :text, Val(Symbol("1.00  Opacity")), x+7z+f3, foot+4z+fy3*row+base,
                13z, ink, opacity_width)
    footer_bottom=foot+footer_lines*row
    call_method(p, :rect, x+6z, footer_bottom+7z, max(0.0, w-12z), z, border)
    ctx=child(state, :measure)
    C.setfont_for!(ctx, 13z*scale*proportional, false)
    docwidth=min(footer_available, C.measured(ctx, Val(Symbol("Vellum documentation")))+2z)
    release(ctx)
    docx=x+(w-docwidth)/2
    call_method(p, :text, Val(Symbol("Vellum documentation")), docx, footer_bottom+8z+base, 13z, link, docwidth)
    h=hit(p, Val(:docs), Val(:openurl), Val(Symbol("Vellum documentation")), docx, footer_bottom+8z, docwidth,
          row)
    url=str(Val(Symbol("https://github.com/skynet-core/Vellum.jl/wiki")))
    setprop(h, Val(:value), url)
    release(url)
    release(h)
    which==0 && PortableGalleryViewport.scrollbar!(p, x+w, original_y, viewport_height, z, border)
    if visible && num(g, :combo)!=0.0
        yy=y+9row+extra-combo_extra
        cw=min(available, max(100z, max(a, max(b, c))+28z))
        for i in Int32(0):Int32(2)
            py=yy+Float64(i)*choice_row
            call_method(p, :round, split, py, cw, choice_row, 2z, i==active ? selection : panel)
            if i==0
                TY.text(p, TY.BODY, Val(:First), split+6z, py+choicebase, 13z, ink, max(0.0, cw-12z))
                h=hit(p, Val(:option0), Val(:button), Val(:First), split, py, cw, choice_row; value=0.0)
            elseif i==1
                TY.text(p, TY.BODY, Val(:Second), split+6z, py+choicebase, 13z, ink, max(0.0, cw-12z))
                h=hit(p, Val(:option1), Val(:button), Val(:Second), split, py, cw, choice_row; value=1.0)
            else
                TY.text(p, TY.BODY, Val(:Third), split+6z, py+choicebase, 13z, ink, max(0.0, cw-12z))
                h=hit(p, Val(:option2), Val(:button), Val(:Third), split, py, cw, choice_row; value=2.0)
            end
            release(h)
        end
    end
    if visible && which==0 && num(g, :dateOpen)!=0.0
        D.date_popup(p, g, state, which, split, right, y+extra, row, z)
    end
    release(colors)
    return Int32(1)
end
end
