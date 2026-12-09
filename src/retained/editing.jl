function put_operation!(edit::CanvasEdit, old::SemanticNode, operation::SemanticOperation)
    active_edit(edit)
    node = SemanticNode(old.id,next_revision(old.revision),operation)
    push!(edit.nodes,node)
    push!(edit.changed,node.id)
    delete!(edit.child_changes,node.id)
    return node.id
end

"""Change one retained object's state, or a layer's opacity/blend/effect, preserving its ID."""
function update_node!(edit::CanvasEdit, id::Integer; kwargs...)
    active_edit(edit)
    old = find_node(edit.nodes.root,id)
    operation = old.operation
    updated = if operation isa CompositeGroup
        values = merge((opacity=operation.opacity,blend=operation.blend,effect=operation.effect,
                        offset=operation.offset,clips=operation.clips),(;kwargs...))
        CompositeGroup(operation.nodes;values...)
    else
        state = DrawingState(;merge(state_values(operation.state),(;kwargs...))...)
        values = map(name -> name === :state ? state : getfield(operation,name),fieldnames(typeof(operation)))
        typeof(operation)(values...)
    end
    return put_operation!(edit,old,updated)
end
CompositeGroup(nodes; opacity=1, blend=:source_over, effect=nothing, offset=(0.0,0.0), clips=()) =
    CompositeGroup(nodes,opacity,blend,effect,offset,clips)

"""Edit a persistent ordered layer and return the callback result. Child changes publish on success; callback errors propagate, invalid IDs or non-layers raise `ModelError`, and unbalanced or inactive edits raise `ModelError(:invalid_state)`."""
function edit_layer!(callback, edit::CanvasEdit, id::Integer)
    active_edit(edit)
    old = find_node(edit.nodes.root,id)
    group = old.operation
    group isa CompositeGroup || model_error(:invalid_input,"node is not a layer")
    child = child_edit(edit,group.nodes,old.id)
    try
        result = with_child_edit(callback,child)
        isempty(child.stack) || model_error(:invalid_state,"unbalanced layer state")
        operation = CompositeGroup(SceneNodes(child.nodes.root),group.opacity,group.blend,group.effect,group.offset,group.clips)
        previous = get(edit.child_changes,old.id,())
        narrowed = !(old.id in edit.changed) || haskey(edit.child_changes,old.id)
        delta = node_changes(child,node_buffer(group.nodes).root)
        put_operation!(edit,old,operation)
        narrowed && (edit.child_changes[old.id] = (previous...,delta...))
        edit.next_node,edit.next_resource = child.next_node,child.next_resource
        edit.resources,edit.resource_revisions = child.resources,child.resource_revisions
        return result
    finally
        child.active = false
    end
end

"""Lower `callback(child)` into an isolated group in local `(0, 0)` coordinates and return it
without attaching a node to `edit`. Any resources or revisions registered by `callback` are
committed back onto `edit`."""
function capture_group(callback, edit::CanvasEdit)
    active_edit(edit)
    child = child_edit(edit,SemanticNode[])
    child.state = DrawingState()
    try
        with_child_edit(callback,child)
        isempty(child.stack) || model_error(:invalid_state,"unbalanced layer state")
        length(child.nodes) == 1 || model_error(:invalid_input,"group capture must lower to one node")
        group = only(child.nodes).operation
        group isa CompositeGroup || model_error(:invalid_input,"group capture must lower to a composite group")
        edit.next_node,edit.next_resource = child.next_node,child.next_resource
        edit.resources,edit.resource_revisions = child.resources,child.resource_revisions
        return group
    finally
        child.active = false
    end
end

@inline function translate_transform(t::Transform2D, dx::Float64, dy::Float64)
    a,b,c,d,e,f = t.coefficients
    return Transform2D(a,b,c,d,e+dx,f+dy)
end

function translate_clips(clips::Tuple, dx::Float64, dy::Float64, outer_clip::Union{Nothing,CapturedClip})
    isempty(clips) && return outer_clip === nothing ? () : (outer_clip,)
    inner = map(c -> CapturedClip(c.path,translate_transform(c.transform,dx,dy),c.winding),clips)
    return outer_clip === nothing ? inner : (outer_clip,inner...)
end

function translate_state(s::DrawingState, dx::Float64, dy::Float64, outer_clip::Union{Nothing,CapturedClip})
    return _translated_state(s,translate_transform(s.transform,dx,dy),
                             translate_clips(s.clips,dx,dy,outer_clip))
end

@inline shift_bounds(b, dx::Float64, dy::Float64) =
    b === nothing ? nothing : (b[1]+dx,b[2]+dy,b[3]+dx,b[4]+dy)

function translate_tree(tree::Union{Nothing,SceneTree}, dx::Float64, dy::Float64, outer_clip::Union{Nothing,CapturedClip})
    tree === nothing && return nothing
    node = tree.node
    translated = SemanticNode(node.id,node.revision,translate_operation(node.operation,dx,dy,outer_clip))
    return scene_tree(translated,
        translate_tree(tree.left,dx,dy,outer_clip),
        translate_tree(tree.right,dx,dy,outer_clip),
        shift_bounds(tree.own_bounds,dx,dy),
        tree.own_support)
end

function translate_operation(op::SemanticOperation, dx::Float64, dy::Float64, outer_clip::Union{Nothing,CapturedClip})
    if op isa CompositeGroup
        nodes = op.nodes isa SceneNodes ?
            SceneNodes(translate_tree(op.nodes.root,dx,dy,outer_clip)) :
            Tuple(SemanticNode(n.id,n.revision,translate_operation(n.operation,dx,dy,outer_clip)) for n in op.nodes)
        clips = translate_clips(op.clips,dx,dy,outer_clip)
        return CompositeGroup(nodes,op.opacity,op.blend,op.effect,op.offset,clips)
    elseif op isa FillPath
        return FillPath(op.path,translate_state(op.state,dx,dy,outer_clip),op.winding)
    elseif op isa StrokePath
        return StrokePath(op.path,translate_state(op.state,dx,dy,outer_clip))
    elseif op isa ImageRegion
        return ImageRegion(op.image,op.source,op.destination,translate_state(op.state,dx,dy,outer_clip))
    elseif op isa TextRun
        return TextRun(op.text,op.position,translate_state(op.state,dx,dy,outer_clip),
                       op.glyphs,op.language,op.script,op.features,op.fallback_fonts)
    elseif op isa ClearRegion
        return ClearRegion(op.rectangle,translate_state(op.state,dx,dy,outer_clip))
    elseif op isa SurfaceRegion
        return SurfaceRegion(op.surface,op.destination,translate_state(op.state,dx,dy,outer_clip))
    end
    model_error(:unsupported,"unsupported operation in translated group")
end

"""Emit a cached local `CompositeGroup` translated by `(dx, dy)` and optionally clipped by
`clip_path` in canvas coordinates, avoiding re-lowering widget geometry and text."""
function emit_translated_group!(edit::CanvasEdit, group::CompositeGroup, dx::Real, dy::Real,
                                clip_path::Union{Nothing,PathData}=nothing)
    active_edit(edit)
    fx,fy = logical(dx),logical(dy)
    next_offset = (logical(group.offset[1]+fx), logical(group.offset[2]+fy))
    inner_clips = translate_clips(group.clips, fx, fy, nothing)
    state_clips = edit.state.clips
    extra = clip_path === nothing ? () : (CapturedClip(clip_path,Transform2D(),:nonzero),)
    next_clips = (state_clips..., extra..., inner_clips...)
    return append_operation!(edit, CompositeGroup(group.nodes, group.opacity, group.blend,
                                                   group.effect, next_offset, next_clips))
end
