export mount_desktop

"""
    NativeWindow

Live geometry and focus history of one floating window. Its bounds use desktop
logical coordinates. Closing a window hides its borrowed body and keeps its
model available to the picker.
"""
mutable struct NativeWindow
    spec::WindowSpec
    x::Float64; y::Float64; w::Float64; h::Float64
    open::Bool; collapsed::Bool
    minimized::Bool; maximized::Bool
    restore_bounds::Union{Nothing,NTuple{4,Float64}}
    restore_collapsed::Bool
    last_focus::Union{Nothing,Symbol}
end

"""
    Desktop

A mounted collection of floating windows. `windows` holds their stacking
order, back to front, and `picker` keeps their declaration order. The desktop
owns its canvas and scheduler and borrows the panels passed to `mount_desktop`.
"""
# The start coordinates retain the caller's Real type, including BigFloat and rationals.
const DesktopCapture = Tuple{Symbol,NativeWindow,Real,Real,Float64,Float64,Float64,Float64}

mutable struct Desktop
    canvas::Vellum.Canvas
    view::VellumCanvasViews.CanvasView
    size::Tuple{Float64,Float64}
    windows::Vector{NativeWindow}
    picker::Vector{NativeWindow}
    layers::Vector{Pair{UInt64,Tuple}}
    fonts::IdDict{Panel,Vellum.ResourceRef}
    text_font::Union{Nothing,PanelFont}
    text_ref::Union{Nothing,Vellum.ResourceRef}
    shadow_ref::Vellum.ResourceRef
    focus::Union{Nothing,NativeWindow}
    launcher_focus::Union{Nothing,NativeWindow}
    capture::Union{Nothing,DesktopCapture}
    closed::Bool
    dirty::Threads.Atomic{Bool}
    batch_input::Bool
    hooks::IdDict{Panel,Any}
    design::AbstractDesign
    body_cache::Dict{Any,Tuple{Any,Vellum.CompositeGroup}}
    picker_refs::Dict{Tuple{Panel,Symbol},Dict{Symbol,Vellum.ResourceRef}}
    pixel_scale::Union{Nothing,Tuple{Float64,Float64}}
end
"""
    desktop_attachments

Panels reserved by a live desktop or standalone native window, indexed by panel identity.
"""
const desktop_attachments = IdDict{Panel,Bool}()
"""
    desktop_attachments_lock

Guard for reserving and releasing desktop panel ownership.
"""
const desktop_attachments_lock = ReentrantLock()

"""
    mount_desktop(specs...; size=(900,640), wake=nothing)

Mount floating window specifications whose bodies are text or mounted panels. Windows
are painted in argument order, with the last on top. The picker remains
available after closing windows. Panels retain their values and widget keys;
the caller owns and closes them after closing the desktop. A panel can belong
to only one live desktop. `wake` receives coalesced view notifications.
Use `run_window(desktop; target=:cpu)` for a native GLFW window. Use
`Vellum.savehtml(path, desktop; target=:webgpu)` for a standalone browser
application. Browser export currently accepts panels using the default font.
Pass `design=LiquidGlassDesign()` to style chrome and bodies, and use
`design!(desktop, design)` to switch without replacing their state.
"""
function mount_desktop(specs...;size=(900,640),wake=nothing,design::AbstractDesign=ClassicDesign())
    design_recipe_values(design)
    dimensions = panel_size(size)
    isempty(specs) && throw(ArgumentError("a desktop requires at least one window"))
    all(s -> s isa WindowSpec ? s.body isa Union{Panel,AbstractString} :
             s isa NamedTuple && hasproperty(s,:body) && s.body isa Union{Panel,AbstractString},specs) || throw(ArgumentError("window bodies must be text or mounted panels"))
    # Normalize raw named-tuple specifications so every field read below and
    # in NativeWindow is static.
    specs = map(s -> s isa WindowSpec ? s : window_spec(s), specs)
    allunique(map(s -> s.key,specs)) || throw(ArgumentError("window keys must be unique"))
    panels = [s.body for s in specs if s.body isa Panel]
    allunique(panels) || throw(ArgumentError("each window requires a distinct panel"))
    foreach(require_open,panels)
    for p in panels
        lock(p.canvas.lock) do
            p.view.wake isa PanelWindowWake && throw(ArgumentError("the panel already has a native window"))
        end
    end
    lock(desktop_attachments_lock) do
        any(p -> haskey(desktop_attachments,p),panels) && throw(ArgumentError("a panel is already attached to a desktop"))
        foreach(p -> (desktop_attachments[p] = true),panels)
    end
    original = [(p,p.size,focused(p)) for p in panels]
    d = nothing
    canvas = nothing
    try
    windows = [NativeWindow(s,s.x,s.y,s.w,s.h,s.open,s.collapsed,false,false,nothing,false,s.body isa Panel ? focused(s.body) : nothing) for s in specs]
    canvas = Vellum.Canvas(size=dimensions)
    fonts = IdDict{Panel,Vellum.ResourceRef}()
    text_font = any(s -> s.body isa AbstractString,specs) ? PanelFont(default_font(),nothing) : nothing
    text_ref,shadow_ref = Vellum.transaction!(canvas) do e
        shadow = Vellum.resource!(e,:image,NATIVE_SHADOW_ATLAS)
        for p in panels
            fonts[p] = Vellum.resource!(e,:font,p.text_font.source)
            panel_fallbacks!(e,p.text_font)
        end
        if isnothing(text_font)
            (nothing,shadow)
        else
            ref = Vellum.resource!(e,:font,text_font.source)
            panel_fallbacks!(e,text_font)
            (ref,shadow)
        end
    end
    view = VellumCanvasViews.CanvasView(canvas;wake)
    d = Desktop(canvas,view,dimensions,copy(windows),copy(windows),Pair{UInt64,Tuple}[],fonts,text_font,text_ref,shadow_ref,nothing,nothing,nothing,false,Threads.Atomic{Bool}(false),false,IdDict{Panel,Any}(),design,Dict{Any,Tuple{Any,Vellum.CompositeGroup}}(),Dict{Tuple{Panel,Symbol},Dict{Symbol,Vellum.ResourceRef}}(),nothing)
    fit_windows!(d)
    d.focus = front_body(d)
    for w in windows
        w === d.focus || !(w.spec.body isa Panel) || focus!(w.spec.body,nothing)
    end
    record_desktop!(d)
    for p in panels
        lock(p.canvas.lock) do
            old = p.view.wake
            hook = () -> begin
                d.dirty[] = true
                VellumCanvasViews.invalidate!(d.view)
                isnothing(old) || old()
            end
            d.hooks[p] = (hook,old)
            p.view.wake = hook
            p.view.wake_pending = false
        end
    end
    return d
    catch
        if !isnothing(canvas)
            for p in panels
                delete!(p.text_font.references,canvas.frame.canvas)
                delete!(p.text_font.emoji_references,canvas.frame.canvas)
            end
        end
        if !isnothing(d)
            for (p,(hook,old)) in d.hooks
                lock(p.canvas.lock) do
                    p.view.wake === hook && (p.view.wake = old; p.view.wake_pending = false)
                end
            end
            empty!(d.body_cache)
        close(d.view)
            isnothing(d.text_font) || close(d.text_font)
        elseif @isdefined(text_font)
            isnothing(text_font) || close(text_font)
        end
        try
            for (p,oldsize,oldfocus) in original
                if !p.closed
                    resize!(p,oldsize)
                    focus!(p,oldfocus)
                end
            end
        finally
            lock(desktop_attachments_lock) do
                foreach(p -> delete!(desktop_attachments,p),panels)
            end
        end
        rethrow()
    end
end
"""Lower a single retained desktop slot using its window's paint state."""
struct DesktopLayer
    record::Any
end
Vellum.lower!(e::Vellum.CanvasEdit,layer::DesktopLayer) = layer.record(e)

"""
    picker_height(d)

Return the height in logical units reserved for all rows of picker buttons.
"""
picker_height(d) = 28.0 * ceil(length(d.picker)/max(1,floor(Int,d.size[1]/110)))
"""
    visible_height(w)

Return the full window height, or its visible title height while collapsed.
"""
visible_height(w) = w.collapsed ? min(w.h,Float64(w.spec.titleHeight)) : w.h
"""
    fit_windows!(d)

Fit windows below the picker and resize expanded panels to their body extents.
"""
function fit_windows!(d)
    width,height = d.size
    inset = min(picker_height(d),max(0,height-1))
    for w in d.windows
        if w.maximized
            w.x,w.y,w.w,w.h = 0.0,inset,width,height-inset
        else
            w.w = min(w.w,width); w.h = min(w.h,height-inset)
            w.x = clamp(w.x,0,width-w.w); w.y = clamp(w.y,inset,height-visible_height(w))
        end
        if w.spec.body isa Panel && !w.minimized && !w.collapsed && w.h > w.spec.titleHeight
            resize!(w.spec.body,(w.w,w.h-w.spec.titleHeight))
        end
    end
end
"""Record the changed slots only. Canvas order follows window stacking, then picker order."""
function _close_open_pickers!(panel::Panel)
    panel.closed && return false
    closed = false
    for (key,state) in panel.picker_states
        if state.open
            state.open = false
            picker_redraw!(panel,key)
            closed = true
        end
    end
    return closed
end

function record_desktop!(d)
    previous = d.layers
    layers = Pair{UInt64,Tuple}[]
    retired_picker_refs = Vellum.ResourceRef[]
    active_pickers = Set{Tuple{Panel,Symbol}}()
    Vellum.transaction!(d.canvas;size=d.size) do edit
        function layer(record,signature)
            i = length(layers)+1
            if i <= length(previous)
                id,old = previous[i]
                old === signature || Vellum.replace_node!(edit,id,DesktopLayer(record))
            else
                id = Vellum.draw(edit,DesktopLayer(record))
            end
            push!(layers,id=>signature)
            nothing
        end
        layer((:background,d.size)) do e
            Vellum.rectangle!(e,0,0,d.size...;fill=Vellum.Solid(0.84,0.87,0.89))
        end
        for w in d.windows
            w.open && !w.minimized && record_window_layers!(layer,d,w,active_pickers,retired_picker_refs)
        end
        cols = max(1,floor(Int,d.size[1]/110))
        cell = d.size[1]/cols
        for (i,w) in pairs(d.picker)
            layer((:picker,w,cols,cell,w.open,w.minimized,w === d.launcher_focus,d.design)) do edit
                Vellum.with_group(edit) do e
                    x = mod(i-1,cols)*cell; y = fld(i-1,cols)*28.0
                    fill = w.open && !w.minimized ? Vellum.Solid(0.58,0.72,0.8) : Vellum.Solid(0.75,0.78,0.8)
                    if w === d.launcher_focus && cell > 5
                        design_surface!(e,d.design,(x,y,cell-1,27.0),Vellum.Solid(0.1,0.16,0.2))
                        design_surface!(e,d.design,(x+2,y+2,cell-5,23.0),fill)
                    else
                        design_surface!(e,d.design,(x,y,max(0,cell-1),27.0),fill)
                    end
                    p = w.spec.body
                    font = p isa Panel ? d.fonts[p] : d.text_ref
                    owner = p isa Panel ? p.text_font : d.text_font
                    workspace_text!(e,(w.minimized ? "▁ " : "")*w.spec.title,font,owner,x+5,y+18,12,Vellum.Solid(0.1,0.16,0.2),max(0,cell-10))
                end
            end
        end
        for i in length(layers)+1:length(previous)
            Vellum.remove_node!(edit,first(previous[i]))
        end
        for (pkey,refs) in collect(d.picker_refs)
            if !(pkey in active_pickers)
                append!(retired_picker_refs,values(refs))
                delete!(d.picker_refs,pkey)
            end
        end
        if !isempty(retired_picker_refs)
            roots = Vellum.SceneNodes(edit.nodes.root)
            for ref in unique(retired_picker_refs)
                any(r -> r.reference == ref,edit.resources) || continue
                any(node -> Vellum.references_resource(node,ref),roots) && continue
                Vellum.release_resource!(edit,ref)
            end
        end
    end
    # Publish the slot map only after its canvas transaction succeeds.
    d.layers = layers
    nothing
end

"""Project the panel's retained row revisions into desktop coordinates under its body clip."""
function translated_layer!(record,layer,d,w,cache_key,content_sig,dx,dy,clip_path)
    signature = (w,dx,dy,content_sig)
    layer(signature) do e
        cached = get(d.body_cache,(w,cache_key),nothing)
        if cached === nothing || cached[1] != content_sig
            group = Vellum.capture_group(record,e)
            d.body_cache[(w,cache_key)] = (content_sig,group)
        else
            group = cached[2]
        end
        Vellum.emit_translated_group!(e,group,dx,dy,clip_path)
    end
end

function record_window_layers!(layer,d,w,active_pickers=nothing,retired_picker_refs=nothing)
    s = w.spec
    p = s.body
    title = min(w.h,Float64(s.titleHeight))
    owner = p isa Panel ? p.text_font : d.text_font
    font = p isa Panel ? d.fonts[p] : d.text_ref
    vh = visible_height(w)
    frame_sig = (:frame,w.w,vh,w.collapsed,w.maximized,d.design)
    translated_layer!(layer,d,w,:frame,frame_sig,w.x,w.y,nothing) do edit
        Vellum.with_group(edit) do e
            native_window_shadow!(e,d.shadow_ref,0.0,0.0,w.w,vh,s.titleHeight/34)
            design_surface!(e,d.design,(0.0,0.0,w.w,vh),Vellum.Solid(0.98,0.98,0.98);role=:window)
            design_surface!(e,d.design,(0.0,0.0,w.w,title),Vellum.Solid(0.20,0.28,0.34);role=:window)
            cap = title_button_width(w)
            count = Int(s.closable)+Int(s.maximizable)+Int(s.minimizable)
            workspace_text!(e,(s.collapsible ? (w.collapsed ? "> " : "v ") : "") * s.title,font,owner,5.0,title*0.7,min(15,title*0.5),Vellum.Solid(1,1,1),max(0,w.w-count*cap-8))
            right = w.w
            for (enabled,label) in ((s.closable,"x"),(s.maximizable,w.maximized ? "o" : "□"),(s.minimizable,"−"))
                enabled || continue
                right -= cap
                workspace_text!(e,label,font,owner,right+5,title*0.7,min(15,title*0.5),Vellum.Solid(1,1,1),max(0,cap-5))
            end
        end
    end
    (w.collapsed || w.h <= title) && return
    clip_path = Vellum.rectangle_path(w.x,w.y+title,w.w,w.h-title)
    function body_layer(record,key)
        cache_key = key isa Tuple ? key[1] : key
        content_sig = (w.w,w.h,d.design,key,p isa AbstractString ? p : nothing)
        translated_layer!(record,layer,d,w,cache_key,content_sig,w.x,w.y+title,clip_path)
    end
    if p isa AbstractString
        body_layer(:text) do body
            Vellum.with_group(body) do e
                workspace_text!(e,p,font,owner,8,18,14,Vellum.Solid(0.1,0.16,0.2),max(0,w.w-16))
            end
        end
        return
    end
    frame = Vellum.snapshot(p)
    revision(id) = Vellum.find_node(frame.nodes.root,id).revision
    if !isnothing(p.pages)
        body_layer((p.chrome,revision(p.chrome))) do body
            Vellum.lower!(body,WorkspacePaint(p.pages,p.active,p.size,font,owner,d.design))
        end
    end
    for (i,widget) in pairs(p.widgets)
        id = p.ids[i]
        focused = w === d.focus && widget.key === p.focus
        body_layer((id,revision(id),focused)) do body
            rect = panel_bounds(p,widget.key,p.size,p.active)
            style = widget isa CodeLine ? p.values[p.rows[last(widget.dependencies)]] :
                widget isa Union{Choice,CodeTheme} && !isnothing(widget.visible) && !value(p,widget.visible) ? "hidden" : ""
            row = WidgetPaint(widget,p.values[i],rect,focused,font,owner,get(p.editors,widget.key,nothing),
                              enabled(p,widget.key),p.capture === widget.key,style,d.design)
            Vellum.lower!(body,page_paint(row,p.pages,i,p.active))
        end
        if widget isa Button
            overlay = p.button_overlays[widget.key]
            body_layer((overlay,revision(overlay))) do body
                rect = panel_bounds(p,widget.key,p.size,p.active)
                Vellum.lower!(body,ButtonOverlay(rect,enabled(p,widget.key) && p.capture === widget.key))
            end
        end
    end
    for (i,widget) in pairs(p.widgets)
        widget isa DateField && onpage(p,i) || continue
        id = p.date_overlays[widget.key]
        body_layer((id,revision(id))) do body
            rect = panel_bounds(p,widget.key,p.size,p.active)
            Vellum.lower!(body,DateOverlay(p.values[i],rect,p.size,font,owner))
        end
    end
    for (i,widget) in pairs(p.widgets)
        is_native_picker(widget) && onpage(p,i) || continue
        id = p.picker_overlays[widget.key]
        state = p.picker_states[widget.key]
        policy = widget isa ColorPicker ? widget.policy : 0
        active_pickers === nothing || push!(active_pickers,(p,widget.key))
        desktop_refs = get!(() -> Dict{Symbol,Vellum.ResourceRef}(),d.picker_refs,(p,widget.key))
        state_view = NativePickerState(state.color,state.open,state.part,state.linear,
                                       state.buffer,state.drag_x,state.drag_value,copy(desktop_refs))
        body_layer((id,revision(id))) do body
            rect = panel_bounds(p,widget.key,p.size,p.active)
            overlay = PickerOverlay(state_view,rect,p.size,font,owner,policy)
            Vellum.lower!(body,overlay)
            if retired_picker_refs !== nothing
                for old in values(desktop_refs)
                    old in values(overlay.refs) || push!(retired_picker_refs,old)
                end
            end
            empty!(desktop_refs)
            merge!(desktop_refs,overlay.refs)
        end
    end
end
"""
    refresh_desktop!(d)

Request a desktop frame from its current bodies. Native input batches publish once
after dispatch so each event observes preceding changes to the model.
"""
function refresh_desktop!(d)
    if d.batch_input
        d.dirty[] = true
        return true
    end
    return publish_desktop!(d)
end

"""Lower the current desktop state and notify the view."""
function publish_desktop!(d)
    d.dirty[] = false
    for p in keys(d.hooks)
        lock(p.canvas.lock) do
            p.view.wake_pending = false
        end
    end
    d.closed && return false
    record_desktop!(d)
    VellumCanvasViews.invalidate!(d.view)
    true
end
"""
    resize!(d::Desktop, size::Tuple{Real,Real})

Resize the desktop in logical units and fit the windows below its picker.
A resize cancels active pointer capture. Return whether the extent changed.
"""
function Base.resize!(d::Desktop,size::Tuple{Real,Real})
    require_open(d); dimensions = panel_size(size)
    dimensions == d.size && return false
    cancel_desktop_capture!(d)
    d.size = dimensions
    fit_windows!(d)
    if d.focus !== nothing && !has_panel_body(d.focus)
        focus_remaining!(d,d.focus)
    end
    return refresh_desktop!(d)
end
"""
    close(d::Desktop)

Release the desktop view, detach its panels and restore their wake callbacks.
The caller can reuse or close the panels independently. Repeated calls are safe.
"""
function Base.close(d::Desktop)
    d.closed && return nothing
    d.closed = true
    for (p,(hook,old)) in d.hooks
        lock(p.canvas.lock) do
            if p.view.wake === hook
                p.view.wake = old
                p.view.wake_pending = false
            end
        end
    end
    try
        cancel_desktop_capture!(d)
        focus_window!(d,nothing)
    finally
        for p in keys(d.fonts)
            delete!(p.text_font.references,d.canvas.frame.canvas)
            delete!(p.text_font.emoji_references,d.canvas.frame.canvas)
        end
        close(d.view)
        isnothing(d.text_font) || close(d.text_font)
        lock(desktop_attachments_lock) do
            foreach(p -> delete!(desktop_attachments,p),keys(d.hooks))
        end
    end
    nothing
end

"""
    has_panel_body(w)

Test whether a window can route input to an expanded, live panel.
"""
has_panel_body(w) = w.spec.body isa Panel && w.open && !w.minimized && !w.collapsed && w.h > w.spec.titleHeight && !w.spec.body.closed
"""
    front_body(d)

Return the topmost open window if it can own panel focus.
"""
function front_body(d)
    i = findlast(w -> w.open && !w.minimized,d.windows)
    return isnothing(i) || !has_panel_body(d.windows[i]) ? nothing : d.windows[i]
end

"""
    focus_window!(d, w)

Transfer keyboard focus while remembering the last control in each window.
"""
function focus_window!(d,w)
    previous = d.focus
    had_launcher_focus = d.launcher_focus !== nothing
    d.launcher_focus = nothing
    previous === w && return had_launcher_focus
    if previous !== nothing && !previous.spec.body.closed
        p = previous.spec.body
        previous.last_focus = focused(p)
        focus!(p,nothing)
    end
    d.focus = w
    if w !== nothing && w.last_focus !== nothing
        p = w.spec.body
        row = p.rows[w.last_focus]
        if onpage(p,row) && visible_input(p,p.widgets[row]) && (!(p.widgets[row] isa PageTab) || row == p.active) &&
           (!(p.widgets[row] isa Button) || enabled(p,w.last_focus))
            focus!(p,w.last_focus)
        end
    end
    return true
end

"""
    focus_remaining!(d, w)

Return focus to an exposed body or the launcher for the window that just closed.
"""
function focus_remaining!(d,w)
    focus_window!(d,front_body(d))
    isnothing(d.focus) && (d.launcher_focus = w)
    return nothing
end

"""
    cancel_desktop_capture!(d)

Cancel capture in the child before discarding the desktop's gesture.
"""
function cancel_desktop_capture!(d)
    capture = d.capture
    d.capture = nothing
    if capture !== nothing
        part,w = capture
        if part === :body && w.spec.body isa Panel && !w.spec.body.closed
            pointer!(w.spec.body,:cancel,0,0)
        end
    end
    return nothing
end
"""
    raise_window!(d, w)

Move an attached window to the front and return whether stacking changed.
"""
function raise_window!(d,w)
    index = findfirst(x -> x === w,d.windows)
    index == findlast(x -> x.open && !x.minimized,d.windows) && return false
    deleteat!(d.windows,index)
    push!(d.windows,w)
    return true
end

"""
    toggle_launcher!(d, w)

Close a closable window or reopen it from the picker, transferring focus.
"""
function toggle_launcher!(d,w)
    if w.open && w.minimized
        w.minimized = false
        fit_windows!(d)
        raise_window!(d,w)
        focus_window!(d,has_panel_body(w) ? w : nothing)
    elseif w.open
        w.spec.closable || return false
        w.open = false
        if d.focus === w || isnothing(d.focus)
            focus_remaining!(d,w)
        end
    else
        w.open = true
        raise_window!(d,w)
        focus_window!(d,has_panel_body(w) ? w : nothing)
    end
    return true
end

"""Look up a window without transferring ownership of its body."""
function desktop_window(d::Desktop,key)
    i = findfirst(w -> w.spec.key == String(key),d.windows)
    isnothing(i) ? nothing : d.windows[i]
end

"""Minimize a window to its picker entry without discarding its model or bounds."""
function minimize!(d::Desktop,key)
    require_open(d)
    w = desktop_window(d,key)
    (isnothing(w) || !w.open || w.minimized || !w.spec.minimizable) && return false
    cancel_desktop_capture!(d)
    w.minimized = true
    (d.focus === w || isnothing(d.focus)) && focus_remaining!(d,w)
    refresh_desktop!(d)
    return true
end

"""Maximize a window to the usable desktop; remember its previous bounds."""
function maximize!(d::Desktop,key)
    require_open(d)
    w = desktop_window(d,key)
    (isnothing(w) || !w.open || !w.spec.maximizable || w.maximized && !w.minimized) && return false
    cancel_desktop_capture!(d)
    if !w.maximized
        w.restore_bounds = (w.x,w.y,w.w,w.h)
        w.restore_collapsed = w.collapsed
        w.maximized = true
        w.collapsed = false
    end
    w.minimized = false
    fit_windows!(d)
    raise_window!(d,w)
    focus_window!(d,has_panel_body(w) ? w : nothing)
    refresh_desktop!(d)
    return true
end

"""Restore a minimized window, or restore a maximized window's saved bounds."""
function restore!(d::Desktop,key)
    require_open(d)
    w = desktop_window(d,key)
    (isnothing(w) || !w.open || (!w.minimized && !w.maximized)) && return false
    cancel_desktop_capture!(d)
    if w.minimized
        w.minimized = false
    else
        w.maximized = false
        if !isnothing(w.restore_bounds)
            w.x,w.y,w.w,w.h = w.restore_bounds
            w.collapsed = w.restore_collapsed
            w.restore_bounds = nothing
        end
    end
    fit_windows!(d)
    raise_window!(d,w)
    focus_window!(d,has_panel_body(w) ? w : nothing)
    refresh_desktop!(d)
    return true
end

export minimize!, maximize!, restore!

"""Width of one title action, clamped to avoid overlaps in narrow windows."""
title_button_width(w::NativeWindow) = min(w.h,Float64(w.spec.titleHeight),w.w/max(1,Int(w.spec.closable)+Int(w.spec.minimizable)+Int(w.spec.maximizable)+Int(w.spec.collapsible)))

"""Find the title action at a point."""
function native_title_part(w::NativeWindow,x)
    s = w.spec
    cap = title_button_width(w)
    right = w.x+w.w
    for (enabled,part) in ((s.closable,:close),(s.maximizable,:maximize),(s.minimizable,:minimize))
        enabled || continue
        x >= right-cap && return part
        right -= cap
    end
    return s.collapsible && x < w.x+cap ? :collapse : :title
end

"""
    launcher_at(d, x, y)

Find the picker button at a desktop position in logical units.
"""
function launcher_at(d,x,y)
    0 <= x < d.size[1] && 0 <= y < picker_height(d) || return nothing
    cols = max(1,floor(Int,d.size[1]/110))
    i = floor(Int,y/28)*cols+floor(Int,x/(d.size[1]/cols))+1
    return i <= length(d.picker) ? d.picker[i] : nothing
end

"""Return an edge or corner resize part without covering title buttons."""
function desktop_resize_part(w::NativeWindow,x,y)
    s = w.spec
    s.resizable && !w.collapsed && !w.maximized || return nothing
    size = min(Float64(s.resizeSize),w.w/2,w.h/2)
    edge = min(6.0,size)
    edge > 0 || return nothing
    left,right,top,bottom = w.x,w.x+w.w,w.y,w.y+w.h
    if y < top+edge
        return x < left+size ? :resize_nw : x >= right-size ? :resize_ne : :resize_n
    elseif y >= bottom-size && x < left+size
        return :resize_sw
    elseif y >= bottom-size && x >= right-size
        return :resize
    elseif y >= bottom-edge
        return :resize_s
    elseif x < left+edge
        return :resize_w
    elseif x >= right-edge
        return :resize_e
    end
    return nothing
end

"""Return the native resize cursor at a logical point, respecting stacking and capture."""
function native_cursor(d::Desktop,x::Real,y::Real)
    require_open(d)
    all(isfinite,(x,y)) || return :arrow
    if !isnothing(d.capture)
        part=d.capture[1]
    else
        y < picker_height(d) && return :arrow
        i=findlast(w -> w.open && !w.minimized && w.x <= x < w.x+w.w &&
                       w.y <= y < w.y+visible_height(w),d.windows)
        isnothing(i) && return :arrow
        part=desktop_resize_part(d.windows[i],x,y)
    end
    part in (:resize_w,:resize_e) && return :ew
    part in (:resize_n,:resize_s) && return :ns
    part in (:resize_nw,:resize) && return :nwse
    part in (:resize_ne,:resize_sw) && return :nesw
    return :arrow
end

"""Align a logical window edge to whole physical pixels when host device scaling is known."""
@inline snap_window_coord(value,scale::Nothing) = Float64(value)
@inline snap_window_coord(value,scale::Float64) = round(Float64(value)*scale)/scale

"""Snap only the moving edge(s) of a resized span to physical pixels while respecting limits."""
@inline function snap_resize_span(lo,hi,min_span,bound_lo,bound_hi,left_moving,right_moving,scale::Union{Nothing,Float64})
    scale === nothing && return lo,hi
    left_moving && (lo = clamp(snap_window_coord(lo,scale),bound_lo,hi-min_span))
    right_moving && (hi = clamp(snap_window_coord(hi,scale),lo+min_span,bound_hi))
    return lo,hi
end

"""
    pointer!(d::Desktop, phase::Symbol, x::Real, y::Real)

Route a pointer event in desktop logical coordinates. Pressing a window raises
it. Its title, resize handle or body keeps the gesture until release or cancel.
Use `:down`, `:move`, `:up` or `:cancel` and finite coordinates.
"""
function pointer!(d::Desktop,phase::Symbol,x::Real,y::Real; modifiers::Integer=0)
    require_open(d)
    phase in (:down,:move,:up,:cancel) || throw(ArgumentError("unknown pointer phase"))
    all(isfinite,(x,y)) || throw(ArgumentError("pointer coordinates must be finite"))
    scale = d.pixel_scale
    sx_scale = isnothing(scale) ? nothing : scale[1]
    sy_scale = isnothing(scale) ? nothing : scale[2]
    if phase === :cancel
        cancel_desktop_capture!(d)
        return false
    elseif phase === :down
        cancel_desktop_capture!(d)
        if y < picker_height(d)
            w = launcher_at(d,x,y)
            if w !== nothing
                d.capture = (:picker,w,x,y,w.x,w.y,w.w,w.h)
            end
            return false
        end
        i = findlast(w -> w.open && !w.minimized && w.x <= x < w.x+w.w && w.y <= y < w.y+visible_height(w),d.windows)
        if isnothing(i)
            return focus_window!(d,nothing) && refresh_desktop!(d)
        end
        win = d.windows[i]
        changed = raise_window!(d,win)
        changed = focus_window!(d,has_panel_body(win) ? win : nothing) || changed
        s = win.spec; title = min(win.h,Float64(s.titleHeight))
        if !iszero(modifiers & 2) && s.movable
            has_panel_body(win) && (changed = _close_open_pickers!(s.body) || changed)
            if win.maximized
                ratio = clamp((x-win.x)/max(win.w,1),0,1)
                restore!(d,win.spec.key)
                win.x = clamp(snap_window_coord(x-ratio*win.w,sx_scale),0,d.size[1]-win.w)
                win.y = clamp(snap_window_coord(y-min(title/2,win.h/2),sy_scale),min(picker_height(d),d.size[2]-1),d.size[2]-visible_height(win))
                changed = true
            end
            d.capture = (:title,win,x,y,win.x,win.y,win.w,win.h)
            return changed && refresh_desktop!(d)
        end
        edge = desktop_resize_part(win,x,y)
        part = !isnothing(edge) ? edge : y < win.y+title ? native_title_part(win,x) : :body
        d.capture = (part,win,x,y,win.x,win.y,win.w,win.h)
        if part === :body && has_panel_body(win)
            changed = pointer!(s.body,:down,x-win.x,y-win.y-title) || changed
        elseif has_panel_body(win)
            changed = _close_open_pickers!(s.body) || changed
        end
        return changed && refresh_desktop!(d)
    end
    isnothing(d.capture) && return false
    part,w,sx,sy,ox,oy,ow,oh = d.capture
    changed = false
    if part === :body
        changed = has_panel_body(w) && pointer!(w.spec.body,phase,x-w.x,y-w.y-w.spec.titleHeight)
    elseif part === :title && w.spec.movable && !w.maximized
        xx = clamp(snap_window_coord(ox+x-sx,sx_scale),0,d.size[1]-w.w)
        yy = clamp(snap_window_coord(oy+y-sy,sy_scale),min(picker_height(d),d.size[2]-1),d.size[2]-visible_height(w))
        changed = (w.x,w.y) != (xx,yy)
        w.x, w.y = xx,yy
    elseif startswith(String(part),"resize")
        edge = part === :resize ? "se" : String(part)[8:end]
        west,east = occursin("w",edge),occursin("e",edge)
        north,south = occursin("n",edge),occursin("s",edge)
        min_w = min(Float64(w.spec.minWidth),ow)
        min_h = min(Float64(w.spec.minHeight),oh)
        inset = min(picker_height(d),d.size[2]-1)
        lo,hi = resize_axis(ox,ox+ow,x-sx,min_w,0.0,d.size[1],west ? 1.0 : 0.0,east ? 1.0 : 0.0)
        top,bottom = resize_axis(oy,oy+oh,y-sy,min_h,inset,d.size[2],north ? 1.0 : 0.0,south ? 1.0 : 0.0)
        lo,hi = snap_resize_span(lo,hi,min_w,0.0,d.size[1],west,east,sx_scale)
        top,bottom = snap_resize_span(top,bottom,min_h,inset,d.size[2],north,south,sy_scale)
        changed = (w.x,w.y,w.w,w.h) != (lo,top,hi-lo,bottom-top)
        w.x,w.y,w.w,w.h = lo,top,hi-lo,bottom-top
        changed && has_panel_body(w) && resize!(w.spec.body,(w.w,w.h-w.spec.titleHeight))
    end
    if phase === :up
        d.capture = nothing
        if part === :picker
            return launcher_at(d,x,y) === w && toggle_launcher!(d,w) && refresh_desktop!(d)
        elseif part in (:close,:minimize,:maximize) && w.y <= y < w.y+w.spec.titleHeight && native_title_part(w,x) === part
            part === :close && return toggle_launcher!(d,w) && refresh_desktop!(d)
            part === :minimize && return minimize!(d,w.spec.key)
            return w.maximized ? restore!(d,w.spec.key) : maximize!(d,w.spec.key)
        elseif part === :collapse && w.x <= x < w.x+title_button_width(w) && w.y <= y < w.y+w.spec.titleHeight
            w.collapsed = !w.collapsed
            changed = true
            fit_windows!(d)
            if has_panel_body(w)
                focus_window!(d,w)
            elseif d.focus === w || isnothing(d.focus)
                focus_remaining!(d,w)
            end
        end
    end
    return changed && refresh_desktop!(d)
end
"""
    key!(d::Desktop, key::Symbol)

Route a key to the focused panel, or navigate and activate the picker.
"""
function key!(d::Desktop,key::Symbol)
    require_open(d)
    changed = if d.focus !== nothing && has_panel_body(d.focus)
        key!(d.focus.spec.body,key)
    elseif key in (:tab,:shift_tab)
        step = key === :tab ? 1 : -1
        i = findfirst(w -> w === d.launcher_focus,d.picker)
        next = mod1(something(i,step>0 ? 0 : 1)+step,length(d.picker))
        d.launcher_focus = d.picker[next]
        true
    else
        key in (:space,:enter) && d.launcher_focus !== nothing && toggle_launcher!(d,d.launcher_focus)
    end
    changed && refresh_desktop!(d)
    changed
end
"""Send wheel motion only to the topmost window body under the pointer."""
function scroll_wheel!(d::Desktop,x::Real,y::Real,delta::Real)
    require_open(d)
    all(isfinite,(x,y,delta)) || throw(ArgumentError("wheel coordinates and delta must be finite"))
    iszero(delta) && return false
    index = findlast(w -> w.open && !w.minimized && w.x <= x < w.x+w.w && w.y <= y < w.y+visible_height(w),d.windows)
    isnothing(index) && return false
    win = d.windows[index]
    has_panel_body(win) && y >= win.y+win.spec.titleHeight || return false
    changed = scroll_wheel!(win.spec.body,x-win.x,y-win.y-win.spec.titleHeight,delta)
    return changed && refresh_desktop!(d)
end

"""
    input_text!(d::Desktop, text::AbstractString)

Commit text to the focused panel and schedule a redraw when the value changes.
"""
function input_text!(d::Desktop,text::AbstractString)
    require_open(d)
    (isnothing(d.focus) || !has_panel_body(d.focus)) && return false
    changed = input_text!(d.focus.spec.body,text)
    changed && refresh_desktop!(d)
    changed
end
"""
    blur_window!(d::Desktop)

Cancel the current gesture and clear child focus when the native window blurs.
"""
function blur_window!(d::Desktop;preserve_link=false)
    owner = d.focus
    if preserve_link && isnothing(owner)
        index = findlast(w -> w.spec.body isa Panel && w.spec.body.link_awaiting,d.windows)
        owner = isnothing(index) ? nothing : d.windows[index]
    end
    key = if preserve_link && !isnothing(owner) && has_panel_body(owner)
        p = owner.spec.body
        (p.link_awaiting || p.link_return === focused(p)) ? p.link_return : nothing
    else
        nothing
    end
    cancel_desktop_capture!(d)
    focus_window!(d,nothing) && refresh_desktop!(d)
    clear_link_return!(d)
    if !isnothing(key)
        owner.spec.body.link_return = key
        owner.spec.body.link_awaiting = true
    end
    return nothing
end
input_panels(d::Desktop,::Any) = Panel[w.spec.body for w in d.windows if w.spec.body isa Panel]

"""Discard pending link restoration on every child panel."""
function clear_link_return!(d::Desktop)
    for w in d.windows
        w.spec.body isa Panel && clear_link_return!(w.spec.body)
    end
    return nothing
end

"""Restore the previously activated link if its window remains open and visible."""
function restore_link_focus!(d::Desktop)
    target = findlast(w -> w.spec.body isa Panel && !w.spec.body.closed &&
        w.spec.body.link_awaiting && !isnothing(w.spec.body.link_return),d.windows)
    if !isnothing(target)
        win = d.windows[target]
        key = win.spec.body.link_return
        clear_link_return!(d)
        if has_panel_body(win) && onpage(win.spec.body,win.spec.body.rows[key])
            focus_window!(d,win)
            focus!(win.spec.body,key)
            refresh_desktop!(d)
        end
    end
    return nothing
end

"""
    native_key!(d::Desktop, window, key, mods, copied)

Forward a GLFW key and modifiers to the focused panel or the picker.
"""
function native_key!(d::Desktop,window,key,mods,copied)
    if isnothing(d.focus) || !has_panel_body(d.focus)
        iszero(mods & 14) || return false
        command = get(PANEL_KEYS,key,nothing)
        isnothing(command) && return false
        return key!(d,command === :tab && !iszero(mods & 1) ? :shift_tab : command)
    end
    changed = native_key!(d.focus.spec.body,window,key,mods,copied)
    changed && refresh_desktop!(d)
    changed
end
"""
    run_window(d::Desktop; kwargs...)

Present all mounted windows in a single native host. Accepts the same
`platform`, `target`, `provider` and `before_swap` keywords as the panel host.
The desktop and its panels can be reused after the native window closes.
"""
function run_window(d::Desktop;kwargs...)
    warm_drag_path!(get(kwargs,:target,:cpu))
    return run_panel_window(d,d;kwargs...)
end

const DRAG_PATH_WARMED = Threads.Atomic{Bool}(false)
const QUEUE_DRAG_PATH_WARMED = Threads.Atomic{Bool}(false)

"""
    warm_drag_path!(target=:cpu)

Compile the desktop's window-drag path before the first drag. The first moved frame otherwise
compiles the pointer router, the changed-slot re-recording and the replacement of retained
layers, and with `target=:vulkan_queue` also the queue's move mirror for the desktop's own node
types, which stalls the first drag for several hundred milliseconds. This drags a window of a
private desktop with a text field, slider and label body through a few steps. With the queue
target it also draws those frames on a private offscreen queue surface. Every mounted desktop is
left untouched and each part runs once per process. Failures are ignored: a skipped warm-up
only costs the first drag its compile time.
"""
function warm_drag_path!(target=:cpu)
    queue = target === :vulkan_queue || target isa Vellum.VulkanBackend.QueueBackend
    first_ui = !Threads.atomic_cas!(DRAG_PATH_WARMED,false,true)
    first_queue = queue && !Threads.atomic_cas!(QUEUE_DRAG_PATH_WARMED,false,true)
    (first_ui || first_queue) || return nothing
    try
        code_body = mount(TextField(:warm_text;text="warm"),Slider(:warm_level,0:10;value=5),
                          Label(:warm_label,(:warm_text,:warm_level),(text,level)->"$text $level"))
        p1 = Page(:warm_p1,"Editor",TextField(:name;text="warm"),Slider(:level,0:10;value=5),
                  Label(:summary,(:name,:level),(n,l)->"$n $l"))
        p2 = Page(:warm_p2,"Gallery",Choice(:shape,("Round","Bevel")),Slider(:w,1:8;value=4),
                  Label(:st,(:name,:shape),(n,sh)->"$n $sh"),CheckBox(:snap,"Snap";checked=true),
                  ColorPicker(:ink;value=(32,128,160,192),alpha=:blend),Button(:go,"Go"),
                  Label(:hist,(:go,:shape),(c,sh)->"$c $sh";on=:go))
        studio = mount(p1,p2;title="Warm",size=(280,220))
        selectpage!(studio,:warm_p2)
        desktop = mount_desktop(
            floating_window(:warm_a,"A",(20,40,180,120);body=code_body),
            floating_window(:warm_b,"B",(120,60,280,248);body=studio);size=(460,340))
        backend = surface = nothing
        try
            if first_queue
                backend = target isa Vellum.VulkanBackend.QueueBackend ? target : Vellum.VulkanBackend.QueueBackend()
                surface = Vellum.make_surface(backend,(460,340))
            end
            function draw(frame)
                isnothing(surface) && return nothing
                shown,move = Vellum.unwrap_move(frame)
                plan = Vellum.prepare(backend,shown)
                try
                    wait(Vellum.submit!(backend,surface,plan;move);timeout=30)
                finally
                    close(plan)
                end
            end
            draw(native_presentation(desktop,Vellum.snapshot(desktop),:vulkan_queue))
            pointer!(desktop,:down,200,70)
            for step in 1:4
                pointer!(desktop,:move,200-4step,70+step)
                draw(native_presentation(desktop,Vellum.snapshot(desktop),:vulkan_queue))
            end
            pointer!(desktop,:up,184,74)
            # Also warm widget interactions (slider, choice, checkbox, button, text, resize)
            pointer!(desktop,:down,110,125)
            pointer!(desktop,:move,135,125)
            draw(native_presentation(desktop,Vellum.snapshot(desktop),:vulkan_queue))
            pointer!(desktop,:up,135,125)
            key!(desktop,:tab); key!(desktop,:enter)
            pos = Ref((184.0,74.0))
            desktop.pixel_scale = (2.0,2.0)
            apply_native_batch!(desktop,nothing,Pair{Symbol,Tuple}[
                :glfwSetCursorPosCallback => (184.0,74.0),
                :glfwSetMouseButtonCallback => (0,1,0),
                :glfwSetCursorPosCallback => (180.0,74.0),
                :glfwSetMouseButtonCallback => (0,0,0),
            ],pos,(460,340))
            desktop.pixel_scale = nothing
            draw(native_presentation(desktop,Vellum.snapshot(desktop),:vulkan_queue))
            # Clean up the temporary compilation and warm-up garbage before interaction starts.
            GC.gc(true)
            # The desktop's own node types are now compiled; the generic queue warm-up is redundant.
            isnothing(surface) || (Vellum.VulkanBackend.MOVE_PATH_WARMED[] = true)
        finally
            isnothing(surface) || close(surface)
            close(desktop)
            close(studio)
            close(code_body)
        end
    catch err
        @debug "desktop drag-path warm-up skipped" exception=err
    end
    return nothing
end

function _rects_disjoint(a::NTuple{4,Float64}, statics)
    ax1, ay1, aw, ah = a
    ax2, ay2 = ax1 + aw, ay1 + ah
    for (sx1, sy1, sw, sh) in statics
        (ax1 < sx1 + sw && sx1 < ax2 && ay1 < sy1 + sh && sy1 < ay2) && return false
    end
    return true
end

function _opaque_drag_bounds(d::Desktop, w::NativeWindow)
    vh = visible_height(w)
    rect = (w.x, w.y, w.w, vh)
    statics = desktop_statics(d, w)
    if d.design isa ClassicDesign
        return rect, statics
    elseif d.design isa LiquidGlassDesign
        # Glass surfaces only depend on the solid desktop background when disjoint from static chrome/windows.
        _rects_disjoint(rect, statics) && return rect, statics
    end
    return nothing, statics
end

"""A native presentation records which opaque foreground pixels can follow a title-bar drag."""
function native_presentation(d::Desktop,frame,target)
    idx = findlast(w -> w.open && !w.minimized,d.windows)
    if !isnothing(idx)
        w = d.windows[idx]
        if w.y >= picker_height(d)
            bounds, statics = _opaque_drag_bounds(d, w)
            if !isnothing(bounds)
                body = w.spec.body
                revision = body isa Panel && !w.collapsed ? Vellum.snapshot(body).revision : UInt64(0)
                content = (w,w.w,visible_height(w),w.collapsed,w.maximized,d.focus === w,revision)
                return Vellum.MoveFrame(frame,Vellum.FrameMove(content,bounds,statics))
            end
        end
    end
    Vellum.MoveFrame(frame,nothing)
end

"""Rectangles of desktop content that never moves with the dragged window, in logical
units. The shadow feather is padded generously so shift-reuse stays conservative.
Strip reuse additionally assumes the desktop background remains a flat fill and the
window set stays stable during a capture: record_desktop! re-lowers the picker
whenever a window opens or closes, which inflates damage past the surface edge and
disables reuse. A gradient or image wallpaper would need every painted pixel in the
static set."""
function desktop_statics(d::Desktop,moving::NativeWindow)
    statics = NTuple{4,Float64}[(0.0,0.0,d.size[1],picker_height(d))]
    feather = 48.0
    for w in d.windows
        (w === moving || !w.open || w.minimized) && continue
        push!(statics,(w.x-feather,w.y-feather,w.w+2feather,visible_height(w)+2feather))
    end
    return statics
end

"""Reuse fully covered pixels when the foreground content has moved by whole device pixels."""
function opaque_window_move(previous::Vellum.FrameMove,current::Vellum.FrameMove,extent,size)
    return Vellum.translation_hint(previous,current,extent,size)
end

function Vellum.CPUBackend.update_surface!(renderer::Vellum.CPUBackend.Renderer,
        surface::Vellum.CPUBackend.CPUSurface,current::Vellum.MoveFrame,previous=nothing)
    old = isnothing(previous) ? nothing : previous.frame
    extent = (Int(surface.image.width),Int(surface.image.height))
    move = isnothing(previous) || isnothing(previous.move) || isnothing(current.move) ||
           previous.frame.size != current.frame.size ?
        nothing : opaque_window_move(previous.move,current.move,extent,current.frame.size)
    if !isnothing(move)
        scale = extent ./ current.frame.size
        # Grow static rectangles outward so borderline overlaps stay conservative.
        statics = [(floor(Int,r[1]*scale[1]),floor(Int,r[2]*scale[2]),
                    ceil(Int,(r[1]+r[3])*scale[1])-floor(Int,r[1]*scale[1]),
                    ceil(Int,(r[2]+r[4])*scale[2])-floor(Int,r[2]*scale[2]))
                   for r in current.move.statics]
        move = (move...,statics)
    end
    Vellum.CPUBackend.update_surface!(renderer,surface,current.frame,old;opaque_move=move)
end

"""
    sync_present!(d::Desktop)

Publish pending child changes before the host requests a desktop frame.
"""
sync_present!(d::Desktop) = d.dirty[] && publish_desktop!(d)

"""Share a desktop repaint across the callbacks delivered in one GLFW poll."""
function with_native_input_batch(f,d::Desktop)
    outer_batch = d.batch_input
    d.batch_input = true
    try
        f()
    finally
        d.batch_input = outer_batch
        outer_batch || sync_present!(d)
    end
    return nothing
end

"""
    Vellum.snapshot(d::Desktop)

Return the immutable desktop frame, incorporating pending panel changes
while mounted. A closed desktop retains its last published frame.
"""
function Vellum.snapshot(d::Desktop)
    d.closed || sync_present!(d)
    Vellum.snapshot(d.canvas)
end

"""
    with_standalone_panel(f, panel::Panel)

Reserve the panel for a standalone native host until `f()` returns or throws.
This shares the desktop attachment lock so concurrent hosts cannot install
wake callbacks in the gap between checking and acquiring ownership.
"""
function with_standalone_panel(f,panel::Panel)
    lock(desktop_attachments_lock) do
        haskey(desktop_attachments,panel) && throw(ArgumentError("the panel already has a window or belongs to a desktop"))
        desktop_attachments[panel] = true
    end
    try
        return f()
    finally
        lock(desktop_attachments_lock) do
            delete!(desktop_attachments,panel)
        end
    end
end

"""Pass GLFW mouse modifiers into desktop pointer routing."""
native_pointer!(d::Desktop,phase,x,y,mods) = pointer!(d,phase,x,y;modifiers=mods)

"""Record the active physical-to-logical pixel ratio when running on a desktop host window."""
function set_pixel_scale!(d::Desktop,window,logical)
    isnothing(window) && return nothing
    pixels = Vellum.GLHost.framebuffer_size(window)
    d.pixel_scale = minimum(logical) > 0 && minimum(pixels) > 0 ?
        (pixels[1]/logical[1],pixels[2]/logical[2]) : nothing
    return nothing
end

"""Switch desktop chrome and bodies to a surface design without changing their state."""
function design!(d::Desktop, design::AbstractDesign)
    d.closed && throw(ArgumentError("the desktop is closed"))
    d.design == design && return false
    design_recipe_values(design)
    previous = d.design
    d.design = design
    empty!(d.body_cache)
    try
        publish_desktop!(d)
    catch
        d.design = previous
        rethrow()
    end
end
