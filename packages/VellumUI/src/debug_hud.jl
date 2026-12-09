const _HUD_NODE_BASE = UInt64(0x0000_8000_4855_4400)
const _HUD_NODE_ID = _HUD_NODE_BASE + UInt64(1)
const _HUD_FONT_ID = _HUD_NODE_BASE + UInt64(2)
const _HUD_WIDTH = 372
const _HUD_HEIGHT = 24

"""Ring-buffered main-thread timing and a pixel overlay for native debug readouts."""
mutable struct DebugHUD
    enabled::Bool
    stamps::Vector{Float64}
    step_ms::Vector{Float64}
    present_ms::Vector{Float64}
    n::Int
    text::String
    image::Union{Nothing,Vellum.Image}
    tag::String
    group::Union{Nothing,Vellum.CompositeGroup}
    group_font::Any
    revision::UInt64
end

DebugHUD(enabled::Bool,stamps::Vector{Float64},step_ms::Vector{Float64},present_ms::Vector{Float64},
         n::Int,text::String,image::Union{Nothing,Vellum.Image}) =
    DebugHUD(enabled,stamps,step_ms,present_ms,n,text,image,"",nothing,nothing,UInt64(0))

"""A debug HUD records when `VELLUM_DEBUG_HUD=1` is set before the host starts."""
DebugHUD(enabled::Bool=get(ENV,"VELLUM_DEBUG_HUD","0") == "1"; tag::AbstractString="") =
    DebugHUD(enabled,fill(NaN,60),fill(NaN,60),fill(NaN,60),0,"",nothing,String(tag),nothing,nothing,UInt64(0))

"""Record one completed present from the host thread. `stamp` is the host clock in seconds."""
function record_hud!(h::DebugHUD,stamp::Real,step_ms::Real,present_ms::Real)
    h.enabled || return nothing
    i = mod1(h.n+1,60)
    h.stamps[i],h.step_ms[i],h.present_ms[i] = Float64(stamp),Float64(step_ms),Float64(present_ms)
    h.n += 1
    return nothing
end

"""FPS and mean step/present times over the recorded window, or nothing before two frames."""
function hud_stats(h::DebugHUD)
    n = min(h.n,60)
    n < 2 && return nothing
    span = h.stamps[mod1(h.n,60)] - h.stamps[mod1(h.n-n+1,60)]
    span > 0 || return nothing
    step_sum = present_sum = 0.0
    for i in h.n-n+1:h.n
        j = mod1(i,60)
        step_sum += h.step_ms[j]
        present_sum += h.present_ms[j]
    end
    return (;fps=(n-1)/span,step_ms=step_sum/n,present_ms=present_sum/n,n)
end

"""One-line HUD readout."""
function hud_text(h::DebugHUD)
    stats = hud_stats(h)
    if isnothing(stats)
        return "HUD: awaiting frames (n=$(h.n))"
    end
    return "FPS $(round(stats.fps;digits=1)) · step $(round(stats.step_ms;digits=1)) ms · present $(round(stats.present_ms;digits=1)) ms · n=$(stats.n)"
end

hud_display_text(h::DebugHUD) = isempty(h.tag) ? hud_text(h) : string(hud_text(h)," · ",h.tag)

function hud_frame(text::AbstractString)
    w,h = _HUD_WIDTH,_HUD_HEIGHT
    return Vellum.drawing(size=(w,h)) do e
        font = Vellum.resource!(e,:font,default_font())
        Vellum.rectangle!(e,0,0,w,h;fill=Vellum.Solid(0.07,0.09,0.11,0.82))
        Vellum.with_state(e;font=font,font_size=11,fill=Vellum.Solid(0.85,0.92,1)) do t
            Vellum.clip(t,Vellum.rectangle_path(7,4,w-14,16))
            Vellum.capture_text!(t,text,(7,16.5))
        end
    end
end

"""Rasterize the HUD readout into a small premultiplied RGBA overlay."""
hud_patch(text::AbstractString) = Vellum.rasterize(hud_frame(text);target=:cpu,size=(_HUD_WIDTH,_HUD_HEIGHT))

function _rebind_hud_tree(tree::Nothing,font_ref::Vellum.ResourceRef,revision::UInt64)
    return nothing
end
function _rebind_hud_tree(tree::Vellum.SceneTree,font_ref::Vellum.ResourceRef,revision::UInt64)
    node = tree.node
    op = _rebind_hud_op(node.operation,font_ref,revision)
    rebound = Vellum.SemanticNode(_HUD_NODE_BASE + UInt64(2) + node.id,revision,op)
    return Vellum.scene_tree(rebound,_rebind_hud_tree(tree.left,font_ref,revision),
                             _rebind_hud_tree(tree.right,font_ref,revision))
end
function _rebind_hud_op(op::Vellum.SemanticOperation,font_ref::Vellum.ResourceRef,revision::UInt64)
    if op isa Vellum.CompositeGroup
        nodes = op.nodes isa Vellum.SceneNodes ? Vellum.SceneNodes(_rebind_hud_tree(op.nodes.root,font_ref,revision)) :
            Tuple(Vellum.SemanticNode(_HUD_NODE_BASE + UInt64(2) + n.id,revision,_rebind_hud_op(n.operation,font_ref,revision)) for n in op.nodes)
        return Vellum.CompositeGroup(nodes,op.opacity,op.blend,op.effect,op.offset,op.clips)
    elseif op isa Vellum.TextRun
        s = op.state
        state = Vellum.DrawingState(;merge(Vellum.state_values(s),(;font=font_ref))...)
        return Vellum.TextRun(op.text,op.position,state,op.glyphs,op.language,op.script,op.features,op.fallback_fonts)
    end
    return op
end

"""Composite the HUD onto a `Frame` or `MoveFrame` for GPU queue presentation without touching model canvases."""
function hud_frame_overlay(pres,h::DebugHUD)
    h.enabled || return pres
    frame,move = Vellum.unwrap_move(pres)
    w,dh = frame.size
    (_HUD_WIDTH + 16 > w || _HUD_HEIGHT + 16 > dh) && return pres
    text = hud_display_text(h)
    font_data = default_font()
    font_bytes = font_data.data.bytes
    existing_idx = findfirst(r -> r.reference.kind === :font && r.payload isa Vellum.FontData && r.payload.data.bytes == font_bytes,
                             frame.resources)
    target_ref = existing_idx !== nothing ? frame.resources[existing_idx].reference :
                 Vellum.ResourceRef(frame.canvas,_HUD_FONT_ID,UInt64(1),:font)
    x0,y0 = 8.0,Float64(dh - _HUD_HEIGHT - 8)
    if h.group === nothing || h.text != text || h.group_font != target_ref || h.group.offset != (x0,y0)
        h.revision += UInt64(1)
        src = hud_frame(text)
        rebound = _rebind_hud_tree(src.nodes.root,target_ref,h.revision)
        h.group = Vellum.CompositeGroup(Vellum.SceneNodes(rebound),1.0,:source_over,nothing,(x0,y0),())
        h.text = text
        h.group_font = target_ref
    end
    hud_node = Vellum.SemanticNode(_HUD_NODE_ID,h.revision,h.group)
    nodes = frame.nodes isa Vellum.SceneNodes ?
        Vellum.SceneNodes(Vellum.put_node(frame.nodes.root,hud_node)) :
        (frame.nodes...,hud_node)
    resources = existing_idx !== nothing ? frame.resources :
        (frame.resources...,Vellum.ResourceRecord(target_ref,font_data))
    next_frame = Vellum.Frame(frame.schema_version,frame.canvas,frame.revision,frame.size,nodes,resources)
    next_move = if move === nothing
        nothing
    else
        statics = NTuple{4,Float64}[move.statics...,(x0,y0,Float64(_HUD_WIDTH),Float64(_HUD_HEIGHT))]
        Vellum.FrameMove(move.content,move.bounds,statics)
    end
    return pres isa Vellum.MoveFrame ? Vellum.MoveFrame(next_frame,next_move) : next_frame
end

"""Alpha-blend the overlay into the bottom-left of a presented image in place."""
function composite_hud!(dst::Vellum.Image,src::Vellum.Image)
    sw,sh,dw,dh = src.width,src.height,dst.width,dst.height
    (sw+16 > dw || sh+16 > dh) && return nothing
    x0,y0 = 8,dh-sh-8
    for row in 0:sh-1
        d = 4*((y0+row)*dw+x0)+1
        s = 4*(row*sw)+1
        for col in 0:sw-1
            # Premultiplied source-over in exact integer arithmetic.
            keep = 255-Int(src.data[s+3])
            for c in 0:3
                dst.data[d+c] = UInt8((Int(src.data[s+c])*255+Int(dst.data[d+c])*keep)÷255)
            end
            d += 4; s += 4
        end
    end
    return nothing
end

"""Refresh the overlay image when the readout text changed. Cheap no-op while stable."""
function update_hud!(h::DebugHUD)
    h.enabled || return nothing
    text = hud_display_text(h)
    text == h.text && return nothing
    h.text = text
    h.image = hud_patch(text)
    return nothing
end