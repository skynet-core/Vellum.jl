export floating_window, window_desktop

"""
    WindowSpec

Concrete specification of a floating window, as returned by `floating_window`.
The desktop recorder reads these fields hot per frame; the concrete type keeps
those reads static. Serialization boundaries convert to a named tuple with
`window_named_tuple`, and `merge` accepts named-tuple patches.
"""
struct WindowSpec
    key::String
    title::String
    x::Float64; y::Float64; w::Float64; h::Float64
    open::Bool; collapsed::Bool; closable::Bool; collapsible::Bool
    resizable::Bool; movable::Bool; minimizable::Bool; maximizable::Bool
    titleHeight::Float64; resizeSize::Float64; minWidth::Float64; minHeight::Float64
    body::Union{Panel,AbstractString}
end

"""Portable named-tuple view of a window spec for serialization boundaries."""
function window_named_tuple(spec::WindowSpec)
    fields = fieldnames(WindowSpec)
    return NamedTuple{fields}(map(f -> getfield(spec,f), fields))
end

"""Merge named-tuple patches into a window spec; unknown patch keys are dropped."""
function Base.merge(spec::WindowSpec, patch::NamedTuple)
    fields = fieldnames(WindowSpec)
    values = map(fields) do f
        hasproperty(patch,f) ? getproperty(patch,f) : getfield(spec,f)
    end
    return WindowSpec(values...)
end

"""Construct a WindowSpec from a raw named-tuple window specification."""
function window_spec(spec::NamedTuple)
    return WindowSpec(String(spec.key),single_line(spec.title),
        Float64(spec.x),Float64(spec.y),Float64(spec.w),Float64(spec.h),
        Bool(spec.open),Bool(spec.collapsed),Bool(spec.closable),Bool(spec.collapsible),
        Bool(spec.resizable),Bool(spec.movable),Bool(spec.minimizable),Bool(spec.maximizable),
        Float64(spec.titleHeight),Float64(spec.resizeSize),Float64(spec.minWidth),Float64(spec.minHeight),
        spec.body isa AbstractString ? single_line(spec.body) : spec.body isa Panel ? spec.body :
            throw(ArgumentError("window body must be text or a mounted Panel")))
end

"""
    floating_window(key, title, (x,y,width,height); open=true, collapsed=false,
                    closable=true, collapsible=true, resizable=true, movable=true,
                    title_height=28, resize_size=14, min_width=96, min_height=48)

Describe a floating window in logical stage coordinates. Supply these specs
to a host using `window_desktop`. Their order determines initial stacking
order, with the last on top. Reopening preserves the same model and geometry. `body` supplies a single-line
plain-text body when this specification is passed to `save_desktop`. Returns a
concrete `WindowSpec`.
"""
function floating_window(key::Union{Symbol,AbstractString}, title::AbstractString, rect::NTuple{4,Real};
                         open::Bool=true, collapsed::Bool=false, closable::Bool=true,
                         collapsible::Bool=true, resizable::Bool=true, movable::Bool=true,
                         title_height::Real=28, resize_size::Real=14,
                         min_width::Real=96, min_height::Real=48, minimizable::Bool=false,
                         maximizable::Bool=false, body="")
    x,y,w,h = Float64.(rect)
    all(isfinite,(x,y,w,h,title_height,resize_size,min_width,min_height)) &&
        w > 0 && h > 0 && 0 <= title_height <= h && resize_size >= 0 &&
        min_width > 0 && min_height > 0 || throw(ArgumentError("invalid floating window geometry"))
    isempty(String(key)) && throw(ArgumentError("a floating window requires a key"))
    return WindowSpec(String(key),single_line(title),x,y,w,h,open,collapsed,closable,
            collapsible,resizable,movable,minimizable,maximizable,
            Float64(title_height),Float64(resize_size),
            Float64(min(w,min_width)),Float64(min(h,max(title_height,min_height))),
            body isa AbstractString ? single_line(body) : body isa Panel ? body :
                throw(ArgumentError("window body must be text or a mounted Panel")))
end

"""
Browser factory `(specs, onChange) => desktop` for managing floating windows.
Draw open records from `desktop.windows` in order, using `visibleHeight(win)`
for their displayed height. `parts(win)` gives absolute title, close, collapse
and resize bounds. `hit(x,y)` returns the topmost window and part at a point.

Pass the primary pointer's `down`, `move`, `up` and `cancel` phases to
`pointer(phase,x,y,id)`. A true result reserves that gesture for the window
manager. A false result on press leaves content handling to the application.
Notify the manager of stage size using `resize(width,height)`. The methods
`open(key)`, `close(key)`, `raise(key)` and `collapse(key,flag)` support
keyboard activation and launchers. Omitting the flag toggles collapse.
`onChange()` fires on a visible change. Idle windows do no scheduled work.
"""
const window_desktop_factory = Vellum.@browser (axis)->(specs,onChange) -> begin
    @var byKey = @new Map()
    @var windows = specs.map(spec -> begin
        @var w = Object.assign(d(open=true,collapsed=false,closable=true,collapsible=true,
                                 resizable=true,movable=true,titleHeight=28,resizeSize=14,
                                 minWidth=96,minHeight=48),spec)
        if typeof(w.key)!=="string" || !w.key || byKey.has(w.key)
            throw(@new Error("Floating window keys must be unique nonempty strings"))
        end
        if ![w.x,w.y,w.w,w.h,w.titleHeight,w.resizeSize,w.minWidth,w.minHeight].every(Number.isFinite) ||
           w.w<=0 || w.h<=0 || w.titleHeight<0 || w.titleHeight>w.h || w.resizeSize<0 ||
           w.minWidth<=0 || w.minHeight<=0
            throw(@new Error("Invalid floating window geometry for "+w.key))
        end
        w.minWidth = Math.min(w.minWidth,w.w)
        w.minHeight = Math.min(w.h,Math.max(w.minHeight,w.titleHeight))
        byKey.set(w.key,w)
        return w
    end)
    @var pickerOrder = specs.map(spec->spec.key)
    @var width = Infinity
    @var height = Infinity
    @var topInset = 0
    @var capture = nothing
    @var visibleHeight = w->w.collapsed ? Math.min(w.h,w.titleHeight) : w.h
    @var clamp = (v,lo,hi)->Math.max(lo,Math.min(hi,v))
    @var fit = w->begin
        w.w = Math.min(width,w.w)
        w.h = Math.min(height-topInset,w.h)
        w.x = clamp(w.x,0,width-w.w)
        w.y = clamp(w.y,topInset,height-visibleHeight(w))
    end
    @var notify = changed->begin
        if changed && onChange
            onChange()
        end
        return changed
    end
    @var top = ()->begin
        @var i = windows.length-1
        while i>=0
            if windows[i].open
                return windows[i]
            end
            i = i-1
        end
        return nothing
    end
    @var bringForward = w->begin
        if !w || !w.open || top()===w
            return false
        end
        windows.splice(windows.indexOf(w),1)
        windows.push(w)
        return true
    end
    @var openWindow = key->begin
        @var w = byKey.get(key)
        if !w
            return false
        end
        @var newlyOpened = !w.open
        w.open = true
        return notify(bringForward(w) || newlyOpened)
    end
    @var closeWindow = key->begin
        @var w = byKey.get(key)
        if !w || !w.open || !w.closable
            return false
        end
        w.open = false
        if capture && capture.win===w
            capture = nothing
        end
        return notify(true)
    end
    @var collapse = (key,flag)->begin
        @var w = byKey.get(key)
        if !w || !w.open || !w.collapsible
            return false
        end
        @var next = typeof(flag)==="undefined" ? !w.collapsed : Boolean(flag)
        if next===w.collapsed
            return false
        end
        w.collapsed = next
        fit(w)
        if capture && capture.win===w
            capture = nothing
        end
        return notify(true)
    end
    @var parts = w->begin
        @var h = Math.min(w.titleHeight,w.h)
        @var cap = Math.min(h,w.w/(w.closable && w.collapsible ? 2 : 1))
        @var left = w.collapsible ? cap : 0
        @var right = w.closable ? cap : 0
        @var size = Math.min(w.resizeSize,w.w/2,w.h/2)
        @var edge = w.resizable && !w.collapsed ? Math.min(6,size) : 0
        @var result = d(title=d(x=w.x+left,y=w.y+edge,w=w.w-left-right,h=Math.max(0,h-edge)),
            close=w.closable ? d(x=w.x+w.w-right,y=w.y+edge,w=right,h=Math.max(0,h-edge)) : nothing,
            collapse=w.collapsible ? d(x=w.x,y=w.y+edge,w=left,h=Math.max(0,h-edge)) : nothing,resize=nothing)
        if edge>0
            result["resize-nw"] = d(x=w.x,y=w.y,w=size,h=edge)
            result["resize-n"] = d(x=w.x+size,y=w.y,w=Math.max(0,w.w-2*size),h=edge)
            result["resize-ne"] = d(x=w.x+w.w-size,y=w.y,w=size,h=edge)
            result["resize-w"] = d(x=w.x,y=w.y+h,w=edge,h=Math.max(0,w.h-h-size))
            result["resize-e"] = d(x=w.x+w.w-edge,y=w.y+h,w=edge,h=Math.max(0,w.h-h-size))
            result["resize-sw"] = d(x=w.x,y=w.y+w.h-size,w=size,h=size)
            result["resize-s"] = d(x=w.x+size,y=w.y+w.h-edge,w=Math.max(0,w.w-2*size),h=edge)
            result.resize = d(x=w.x+w.w-size,y=w.y+w.h-size,w=size,h=size)
        end
        return result
    end
    @var inside = (rect,x,y)->rect && x>=rect.x && y>=rect.y && x<rect.x+rect.w && y<rect.y+rect.h
    @var hit = (x,y)->begin
        @var i = windows.length-1
        while i>=0
            @var w = windows[i]
            if w.open && x>=w.x && y>=w.y && x<w.x+w.w && y<w.y+visibleHeight(w)
                @var regions = parts(w)
                @var part = "content"
                @var edges = ["resize-nw","resize-n","resize-ne","resize-w","resize-e","resize-sw","resize-s","resize"]
                edges.forEach(edge->begin
                    if part==="content" && inside(regions[edge],x,y)
                        part=edge
                    end
                end)
                if part==="content" && inside(regions.close,x,y)
                    part = "close"
                elseif part==="content" && inside(regions.collapse,x,y)
                    part = "collapse"
                elseif part==="content" && inside(regions.title,x,y)
                    part = "title"
                end
                return d(window=w,part=part)
            end
            i = i-1
        end
        return nothing
    end
    @var resize = (newWidth,newHeight,inset)->begin
        @var nextInset = Number.isFinite(inset) ? clamp(inset,0,Math.max(0,newHeight-1)) : 0
        if !Number.isFinite(newWidth) || !Number.isFinite(newHeight) || newWidth<=0 || newHeight<=0 ||
            (newWidth===width && newHeight===height && nextInset===topInset)
            return false
        end
        width = newWidth
        height = newHeight
        topInset = nextInset
        windows.forEach(fit)
        capture = nothing
        return notify(true)
    end
    @var pointer = (phase,x,y,id)->begin
        if phase==="down"
            if capture
                return capture.id===id
            end
            @var target = hit(x,y)
            if !target
                return false
            end
            @var w = target.window
            notify(bringForward(w))
            if target.part==="content"
                return false
            end
            capture = d(id=id,win=w,part=target.part,x=x,y=y,originalX=w.x,originalY=w.y,
                        originalWidth=w.w,originalHeight=w.h)
            return true
        end
        if !capture || capture.id!==id
            return false
        end
        @var gesture = capture
        @var w = gesture.win
        if phase==="cancel"
            capture = nothing
            return true
        end
        if phase!=="up" && phase!=="move" || !Number.isFinite(x) || !Number.isFinite(y)
            return false
        end
        if gesture.part==="title" && w.movable
            @var nx = clamp(gesture.originalX+x-gesture.x,0,width-w.w)
            @var ny = clamp(gesture.originalY+y-gesture.y,topInset,height-visibleHeight(w))
            @var changed = nx!==w.x || ny!==w.y
            w.x = nx
            w.y = ny
            notify(changed)
        elseif gesture.part.startsWith("resize")
            @var edge = gesture.part==="resize" ? "se" : gesture.part.slice(7)
            @var horizontal = axis(gesture.originalX,gesture.originalX+gesture.originalWidth,x-gesture.x,w.minWidth,0,width,edge.includes("w") ? 1 : 0,edge.includes("e") ? 1 : 0)
            @var vertical = axis(gesture.originalY,gesture.originalY+gesture.originalHeight,y-gesture.y,w.minHeight,topInset,height,edge.includes("n") ? 1 : 0,edge.includes("s") ? 1 : 0)
            @var changed = w.x!==horizontal[0] || w.y!==vertical[0] || w.w!==horizontal[1]-horizontal[0] || w.h!==vertical[1]-vertical[0]
            w.x=horizontal[0]
            w.y=vertical[0]
            w.w=horizontal[1]-horizontal[0]
            w.h=vertical[1]-vertical[0]
            notify(changed)
        end
        if phase==="up"
            capture = nothing
            @var released = hit(x,y)
            if released && released.window===w && released.part===gesture.part
                if gesture.part==="close"
                    closeWindow(w.key)
                elseif gesture.part==="collapse"
                    collapse(w.key)
                end
            end
        end
        return true
    end
    return d(windows=windows,pickerOrder=pickerOrder,get=key->byKey.get(key),top=top,parts=parts,hit=hit,visibleHeight=visibleHeight,
             open=openWindow,close=closeWindow,raise=key->notify(bringForward(byKey.get(key))),
             collapse=collapse,pointer=pointer,resize=resize)
end

const window_desktop = "(" * window_desktop_factory * ")(" * RESIZE_AXIS_JS * ")"
