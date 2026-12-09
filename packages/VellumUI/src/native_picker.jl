# Native popup painting and hit testing share the same geometry as the portable picker.
is_native_picker(widget) = widget isa ColorPicker || widget isa ColorSwatch && widget.picker

const PICKER_IMAGE_CACHE = Dict{Any,Vellum.ImageData}()
const PICKER_IMAGE_LOCK = ReentrantLock()
@noinline picker_pixel(h,s,v) = picker_hsv_to_rgb8(h,s,v)
function picker_image(kind::Symbol,c::PickerColor)
    rgb = picker_hsv_to_rgb8(c.h,c.s,picker_srgb_to_linear(c.v))
    key = kind === :sv ? (kind,c.h) : kind === :hue ? (kind,) : (kind,rgb)
    return lock(PICKER_IMAGE_LOCK) do
        get!(PICKER_IMAGE_CACHE,key) do
            length(PICKER_IMAGE_CACHE) >= 24 && empty!(PICKER_IMAGE_CACHE)
            w,h = kind === :sv ? (192,192) : (256,16)
            image = Vellum.Image(w,h)
            for y in 0:h-1, x in 0:w-1
                r,g,b = if kind === :sv
                    picker_pixel(c.h,x/(w-1),picker_srgb_to_linear(1-y/(h-1)))
                elseif kind === :hue
                    picker_pixel(x/(w-1),1,1)
                else
                    # A checkerboard under the straight-alpha color.
                    base = iseven(div(x,8)+div(y,8)) ? PICKER_CHECKER_BRIGHT : PICKER_CHECKER_DARK
                    a = x/(w-1)
                    ntuple(i -> round(Int,a*rgb[i]+(1-a)*base),3)
                end
                image[y+1,x+1] = Vellum.rgbx(Int(r),Int(g),Int(b),255)
            end
            Vellum.ImageData(image)
        end
    end
end
struct PickerOverlay
    state::NativePickerState
    rect::NTuple{4,Float64}
    size::Tuple{Float64,Float64}
    font::Vellum.ResourceRef
    text_font::PanelFont
    policy::Int
    refs::Dict{Symbol,Vellum.ResourceRef}
end
PickerOverlay(state,rect,size,font,text_font,policy) = PickerOverlay(state,rect,size,font,text_font,policy,Dict{Symbol,Vellum.ResourceRef}())

function picker_image_ref!(edit,p::PickerOverlay,kind::Symbol,data::Vellum.ImageData)
    old = get(p.state.image_refs,kind,nothing)
    ref = if !isnothing(old) && any(record -> record.reference == old && record.payload === data,edit.resources)
        old
    else
        Vellum.resource!(edit,:image,data)
    end
    p.refs[kind] = ref
    return ref
end

function replace_picker_overlay!(edit,id,state,rect,size,font,text_font,policy)
    overlay = PickerOverlay(state,rect,size,font,text_font,policy)
    Vellum.replace_node!(edit,id,overlay)
    for old in values(state.image_refs)
        old in values(overlay.refs) || Vellum.release_resource!(edit,old)
    end
    return overlay.refs
end

function Vellum.lower!(edit::Vellum.CanvasEdit, p::PickerOverlay)
    return Vellum.with_group(edit) do edit
    p.state.open || return
    c = p.state.color
    popup = picker_popup_layout(p.rect...,p.size...,p.policy,c.a < 0)
    scale = popup[3]/289
    shadow = picker_image_ref!(edit,p,:shadow,NATIVE_SHADOW_ATLAS)
    native_window_shadow!(edit,shadow,popup...,scale)
    Vellum.rounded_rect!(edit,popup...,6scale;fill=Vellum.Solid(0.72,0.72,0.72))
    Vellum.rounded_rect!(edit,popup[1]+scale,popup[2]+scale,max(0,popup[3]-2scale),max(0,popup[4]-2scale),5scale;fill=Vellum.Solid(0.98,0.98,0.98))
    selected = picker_part_rect(popup,p.state.part,p.policy,c.a < 0)
    selected[3] > 0 && 3 <= p.state.part <= 6 && !isempty(p.state.buffer) && Vellum.rounded_rect!(edit,selected...,3scale;fill=Vellum.Solid(0.87,0.90,0.95))
    function caption(text,part)
        rect = picker_part_rect(popup,part,p.policy,c.a < 0)
        rect[3] <= 0 && return
        px = (p.state.linear && 3 <= part <= 6 ? 10 : 13)*scale
        workspace_text!(edit,text,p.font,p.text_font,rect[1]+2scale,rect[2]+rect[4]/2+0.35px,px,Vellum.Solid(0.25,0.25,0.25),rect[3]-2scale)
    end
    caption(p.state.linear ? "F32" : "U8",1)
    caption("📋",2)
    rgba = picker_to_srgba(c)
    linear = split(picker_copy_text(c,p.policy,true),", ")
    for i in 1:4
        text = p.state.part == i+2 && !isempty(p.state.buffer) ? p.state.buffer : p.state.linear && i <= length(linear) ? linear[i] : string(rgba[i])
        caption(("R ","G ","B ","A ")[i]*text,i+2)
    end
    preview = picker_part_rect(popup,7,p.policy,c.a < 0)
    rgb = picker_hsv_to_rgb8(c.h,c.s,picker_srgb_to_linear(c.v))
    cell = max(1.0,preview[4]/2)
    half = preview[3]/2
    Vellum.with_state(edit) do e
        Vellum.clip(e,Vellum.rounded_rect_path(preview...,4scale))
        for iy in 0:1, ix in 0:ceil(Int,half/cell)-1
            bg = (iseven(ix+iy) ? PICKER_CHECKER_BRIGHT : PICKER_CHECKER_DARK)/255
            a = abs(c.a)
            color = c.a < 0 ? ntuple(i -> min(1.0,bg+rgb[i]/255),3) : ntuple(i -> a*rgb[i]/255+(1-a)*bg,3)
            Vellum.rectangle!(e,preview[1]+ix*cell,preview[2]+iy*preview[4]/2,min(cell,half-ix*cell),preview[4]/2;fill=Vellum.Solid(color...))
        end
        Vellum.rectangle!(e,preview[1]+half,preview[2],preview[3]-half,preview[4];fill=Vellum.Solid((rgb ./ 255)...))
    end
    if p.policy == 2
        workspace_text!(edit,"Blending:",p.font,p.text_font,popup[1]+7scale,popup[2]+67scale,13scale,Vellum.Solid(0.25,0.25,0.25),65scale)
        for (part,label,active) in ((8,"Normal",c.a >= 0),(9,"Additive",c.a < 0))
            rect = picker_part_rect(popup,part,p.policy,c.a < 0)
            cx,cy = rect[1]+7scale,rect[2]+rect[4]/2
            Vellum.circle!(edit,cx,cy,6scale;fill=Vellum.Solid(0.55,0.55,0.55))
            Vellum.circle!(edit,cx,cy,5scale;fill=Vellum.Solid(0.90,0.90,0.90))
            active && Vellum.circle!(edit,cx,cy,3scale;fill=Vellum.Solid(0.25,0.25,0.25))
            workspace_text!(edit,label,p.font,p.text_font,cx+10scale,rect[2]+rect[4]*0.72,13scale,Vellum.Solid(0.25,0.25,0.25),rect[3]-17scale)
        end
    end
    sv = picker_part_rect(popup,10,p.policy,c.a < 0)
    function rounded_image(rect,kind)
        Vellum.with_state(edit) do e
            Vellum.clip(e,Vellum.rounded_rect_path(rect...,6scale))
            Vellum.draw_image!(e,picker_image_ref!(e,p,kind,picker_image(kind,c)),rect)
        end
    end
    rounded_image(sv,:sv)
    for part in (11,12)
        rect = picker_part_rect(popup,part,p.policy,c.a < 0)
        rect[3] <= 0 && continue
        rounded_image(rect,part == 11 ? :hue : :alpha)
    end
    # Contrast markers remain visible over both dark and bright colors.
    for (part,u,v) in ((10,c.s,1-c.v),(11,c.h,0.5),(12,abs(c.a),0.5))
        rect = picker_part_rect(popup,part,p.policy,c.a < 0)
        rect[3] <= 0 && continue
        px,py = rect[1]+clamp(u,0,1)*rect[3],rect[2]+clamp(v,0,1)*rect[4]
        marker = part == 11 ? picker_hsv_to_rgb8(c.h,1,1) : rgb
        color = Vellum.Solid((marker ./ 255)...)
        lin = part == 11 ? picker_hsv_to_rgb(c.h,1,1) : picker_to_linear(c)[1:3]
        outline = 0.3lin[1]+0.59lin[2]+0.11lin[3] < 0.5 ? Vellum.Solid(1,1,1) : Vellum.Solid(0,0,0)
        if part == 10
            radius = rect[3]/12
            Vellum.circle!(edit,px,py,radius+0.6scale;fill=outline)
            Vellum.circle!(edit,px,py,max(0,radius-0.6scale);fill=color)
        else
            function triangle(radius,top,bottom,fill)
                path = Vellum.PathData(((:move,px,top),(:line,px-radius,bottom),(:line,px+radius,bottom),(:close,)))
                Vellum.with_state(edit;fill) do e
                    Vellum.lower!(e,path)
                end
            end
            radius = rect[4]/4
            triangle(radius+0.6scale,rect[2]+rect[4]/2-scale,rect[2]+rect[4]+0.6scale,outline)
            triangle(max(0,radius-0.6scale),rect[2]+rect[4]/2+scale,rect[2]+rect[4]-0.6scale,color)
        end
    end
    end
end

function paint_row!(edit,widget::ColorPicker,p)
    x,y,w,h = p.rect
    rgb = picker_to_srgba(p.value)
    compact = w <= 90
    tile = compact ? w : min(w*0.52,max(0,w-90))
    design_surface!(edit,p.design,(x,y,w,h),studio_rail)
    Vellum.rectangle!(edit,x,y,tile,h;fill=Vellum.Solid(rgb[1]/255,rgb[2]/255,rgb[3]/255))
    compact || workspace_text!(edit,picker_hex(p.value,widget.policy),p.font,p.text_font,x+tile+min(10,w/10),y+h/2+min(16,h*0.46)*0.33,min(16,h*0.46),studio_ink,w-tile-min(10,w/10))
end

function picker_redraw!(panel,key)
    widget = panel.widgets[panel.rows[key]]
    state = panel.picker_states[key]
    rect = bounds(panel,key)
    policy = widget isa ColorPicker ? widget.policy : 0
    refs = Vellum.transaction!(panel.canvas) do edit
        replace_picker_overlay!(edit,panel.picker_overlays[key],state,rect,panel.size,panel.font,panel.text_font,policy)
    end
    state.image_refs = refs
    VellumCanvasViews.invalidate!(panel.view)
    return true
end

function picker_hit(panel,widget,x,y)
    state = panel.picker_states[widget.key]
    rect = bounds(panel,widget.key)
    policy = widget isa ColorPicker ? widget.policy : 0
    if state.open
        popup = picker_popup_layout(rect...,panel.size...,policy,state.color.a < 0)
        for part in 1:12
            a,b,c,d = picker_part_rect(popup,part,policy,state.color.a < 0)
            a <= x < a+c && b <= y < b+d && return part
        end
        a,b,c,d = popup
        a <= x < a+c && b <= y < b+d && return 99
    end
    left,top,w,h = rect
    left <= x < left+w && top <= y < top+h && return 100
    return 0
end

"""Keep the remembered hue when channels are unchanged or become achromatic."""
function picker_reconcile_rgb(c::PickerColor,rgb)
    picker_to_srgba(c)[1:3] == rgb && return c
    next = picker_with_rgb8(c,rgb...)
    return next.s == 0 ? PickerColor(c.h,next.s,next.v,next.a) : next
end

function picker_apply!(panel,widget,part,x,y)
    state = panel.picker_states[widget.key]
    policy = widget isa ColorPicker ? widget.policy : 0
    1 <= part <= 12 && (state.part = part)
    if part == 100
        state.open = !state.open
        if widget isa ColorSwatch
            rgb = map(k -> value(panel,k),widget.dependencies)
            state.color = picker_reconcile_rgb(state.color,rgb)
        end
        return picker_redraw!(panel,widget.key)
    elseif part == 1
        next = !state.linear
        for (key,other) in panel.picker_states
            other.linear = next
            key !== widget.key && other.open && picker_redraw!(panel,key)
        end
    elseif part == 2
        isnothing(panel.clipboard) && return false
        panel.clipboard(picker_copy_text(state.color,policy,state.linear))
        return true
    elseif 3 <= part <= 6
        state.part = part
        state.buffer = ""
        state.drag_x = x
        state.drag_value = state.linear ? picker_to_linear(state.color)[part-2] : picker_to_srgba(state.color)[part-2]
        return picker_redraw!(panel,widget.key)
    elseif part == 8 || part == 9
        state.color = picker_change(state.color,part == 8 ? :normal : :additive,0)
    elseif part in (10,11,12)
        popup = picker_popup_layout(bounds(panel,widget.key)...,panel.size...,policy,state.color.a < 0)
        a,b,w,h = picker_part_rect(popup,part,policy,state.color.a < 0)
        w > 0 && h > 0 || return false
        state.color = picker_change(state.color,part == 10 ? :sv : part == 11 ? :hue : :alpha,(x-a)/w,(y-b)/h)
    else
        return false
    end
    if widget isa ColorSwatch
        rgb = picker_to_srgba(state.color)
        set_rgb_inputs!(panel,widget.dependencies,rgb)
    else
        set_input!(panel,widget.key,state.color)
    end
    return picker_redraw!(panel,widget.key)
end

function picker_number_value!(panel,widget,parsed)
    state = panel.picker_states[widget.key]
    3 <= state.part <= 6 || return false
    i = state.part-2
    c = state.color
    if i == 4
        state.color = PickerColor(c.h,c.s,c.v,clamp(state.linear ? parsed : parsed/255,0,1))
    elseif state.linear
        rgb = collect(picker_to_linear(c)[1:3])
        rgb[i] = clamp(parsed,0,1)
        state.color = picker_with_linear_rgb(c,rgb...)
    else
        rgb = collect(picker_to_srgba(c)[1:3])
        rgb[i] = floor(Int,clamp(parsed,0,255)+0.5)
        state.color = picker_with_rgb8(c,rgb...)
    end
    if i != 4 && state.color.s == 0
        next = state.color
        state.color = PickerColor(c.h,next.s,next.v,next.a)
    end
    if widget isa ColorSwatch
        rgba = picker_to_srgba(state.color)
        set_rgb_inputs!(panel,widget.dependencies,rgba)
    else
        set_input!(panel,widget.key,state.color)
    end
    return picker_redraw!(panel,widget.key)
end

function picker_number!(panel,widget,text)
    state = panel.picker_states[widget.key]
    3 <= state.part <= 6 || return false
    all(c -> isdigit(c) || c == '.',text) || return false
    next = state.buffer * text
    parsed = tryparse(Float64,next)
    state.buffer = next
    isnothing(parsed) && return picker_redraw!(panel,widget.key)
    return picker_number_value!(panel,widget,parsed)
end
