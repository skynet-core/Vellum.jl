"""
    SceneTree

An immutable AVL subtree keyed by node ID. Edits share untouched subtrees and
payloads. `height` and `count` summarize this subtree. `bounds` and `support`
cover all its nodes, while `own_bounds` and `own_support` cover its root node.
Bounds use logical min/max coordinates. Support counts physical pixel pads.
"""
struct SceneTree
    node::SemanticNode
    left::Union{Nothing,SceneTree}
    right::Union{Nothing,SceneTree}
    height::Int
    count::Int
    bounds::Union{Nothing,SceneBounds}
    support::Int
    own_bounds::Union{Nothing,SceneBounds}
    own_support::Int
end
"""
    tree_height(tree)

Return the subtree height, with zero for an empty tree.
"""
tree_height(tree) = tree === nothing ? 0 : tree.height

"""
    tree_count(tree)

Count the retained siblings in this subtree, with zero for an empty tree.
"""
tree_count(tree) = tree === nothing ? 0 : tree.count

"""
    tree_bounds(tree)

Return the cached logical coordinate bounds, or `nothing` for empty coverage.
"""
tree_bounds(tree) = tree === nothing ? nothing : tree.bounds

"""
    tree_support(tree)

Return the largest physical padding in pixels among these siblings.
"""
tree_support(tree) = tree === nothing ? 0 : tree.support

"""
    scene_tree(node, left, right, bounds, support)

Build a subtree from a node's cached logical bounds and pixel support. Share
its children and refresh the combined height, count, bounds, and support.
"""
function scene_tree(node, left, right, bounds, support)
    return SceneTree(node,left,right,1+max(tree_height(left),tree_height(right)),
        1+tree_count(left)+tree_count(right),
        union_bounds(bounds,union_bounds(tree_bounds(left),tree_bounds(right))),
        max(support,tree_support(left),tree_support(right)),bounds,support)
end
"""
    scene_tree(node, left=nothing, right=nothing)

Compute a node's spatial bounds and pixel support before attaching its children.
Invalid transformed coordinates propagate as `ModelError`.
"""
scene_tree(node, left=nothing, right=nothing) =
    scene_tree(node,left,right,operation_bounds(node.operation),support_depth(node.operation))
"""
    rebuild_tree(tree, left, right)

Replace a subtree's children while reusing the root node and its own bounds.
"""
rebuild_tree(tree, left, right) =
    scene_tree(tree.node,left,right,tree.own_bounds,tree.own_support)
"""
    rotate_left(tree)

Promote the existing right child and rebuild the affected immutable nodes.
"""
function rotate_left(tree)
    right = tree.right
    return rebuild_tree(right,rebuild_tree(tree,tree.left,right.left),right.right)
end
"""
    rotate_right(tree)

Promote the existing left child and rebuild the affected immutable nodes.
"""
function rotate_right(tree)
    left = tree.left
    return rebuild_tree(left,left.left,rebuild_tree(tree,left.right,tree.right))
end
"""
    balance_tree(tree)

Repair a subtree whose balanced children differ in height by up to two.
Return the original tree if its height difference is already at most one.
"""
function balance_tree(tree)
    delta = tree_height(tree.left)-tree_height(tree.right)
    if delta > 1
        left = tree.left
        tree_height(left.left) < tree_height(left.right) &&
            (tree = rebuild_tree(tree,rotate_left(left),tree.right))
        return rotate_right(tree)
    elseif delta < -1
        right = tree.right
        tree_height(right.right) < tree_height(right.left) &&
            (tree = rebuild_tree(tree,tree.left,rotate_right(right)))
        return rotate_left(tree)
    end
    return tree
end
"""
    put_node(tree, node)

Insert or replace a node by ID, returning a balanced root. Share other
subtrees with the input. Bounds validation errors propagate.
"""
function put_node(tree, node)
    tree === nothing && return scene_tree(node)
    node.id == tree.node.id && return scene_tree(node,tree.left,tree.right)
    return balance_tree(node.id < tree.node.id ?
        rebuild_tree(tree,put_node(tree.left,node),tree.right) :
        rebuild_tree(tree,tree.left,put_node(tree.right,node)))
end
"""
    find_node(tree, id)

Return the sibling with `id`, or raise `ModelError(:invalid_input)`.
"""
function find_node(tree, id)
    while tree !== nothing
        id == tree.node.id && return tree.node
        tree = id < tree.node.id ? tree.left : tree.right
    end
    model_error(:invalid_input,"unknown top-level node")
end
"""
    try_node(tree, id)

Return the sibling with `id`, or `nothing` if it is absent.
"""
function try_node(tree, id)
    while tree !== nothing
        id == tree.node.id && return tree.node
        tree = id < tree.node.id ? tree.left : tree.right
    end
    return nothing
end
"""
    delete_node(tree, id)

Return a balanced root with the identified sibling removed. Earlier roots
remain valid. An absent ID raises `ModelError(:invalid_input)`.
"""
function delete_node(tree, id)
    tree === nothing && model_error(:invalid_input,"unknown top-level node")
    if id < tree.node.id
        return balance_tree(rebuild_tree(tree,delete_node(tree.left,id),tree.right))
    elseif id > tree.node.id
        return balance_tree(rebuild_tree(tree,tree.left,delete_node(tree.right,id)))
    end
    tree.left === nothing && return tree.right
    tree.right === nothing && return tree.left
    successor = tree.right
    while successor.left !== nothing
        successor = successor.left
    end
    return balance_tree(rebuild_tree(successor,tree.left,delete_node(tree.right,successor.node.id)))
end
"""
    node_at(tree, index::Int)

Return the sibling at the one-based position in ID order. Raise `BoundsError`
outside the cached subtree count.
"""
function node_at(tree, index::Int)
    1 <= index <= tree_count(tree) || throw(BoundsError())
    left = tree_count(tree.left)
    index == left+1 && return tree.node
    return index <= left ? node_at(tree.left,index) : node_at(tree.right,index-left-1)
end

"""
    SceneNodes

An immutable vector view of a canvas subtree in paint order. The view shares
the root and can outlive later edits to the canvas.
"""
struct SceneNodes <: AbstractVector{SemanticNode}
    root::Union{Nothing,SceneTree}
end

"""
    Base.size(nodes::SceneNodes)

Return the one-dimensional extent from the root's cached node count.
"""
Base.size(nodes::SceneNodes) = (tree_count(nodes.root),)

"""
    Base.getindex(nodes::SceneNodes, index::Int)

Look up one sibling by one-based paint position. Indices outside the view
raise `BoundsError`.
"""
Base.getindex(nodes::SceneNodes, index::Int) = node_at(nodes.root,index)

"""
    Base.IndexStyle(::Type{SceneNodes})

Use linear integer indexing for the retained sibling vector.
"""
Base.IndexStyle(::Type{SceneNodes}) = IndexLinear()
"""
    tree_stack!(stack, tree)

Append the subtree's left spine to the private in-order traversal stack.
"""
function tree_stack!(stack, tree)
    while tree !== nothing
        push!(stack,tree)
        tree = tree.left
    end
    return stack
end
"""
    iterate_tree!(stack)

Consume the next node from an in-order traversal stack and return the node
and the same stack as iteration state. An exhausted stack returns `nothing`.
"""
function iterate_tree!(stack)
    isempty(stack) && return nothing
    tree = pop!(stack)
    tree_stack!(stack,tree.right)
    return (tree.node,stack)
end
"""
    Base.iterate(nodes::SceneNodes)

Begin traversal in paint order, allocating a stack private to this traversal.
"""
Base.iterate(nodes::SceneNodes) = iterate_tree!(tree_stack!(SceneTree[],nodes.root))

"""
    Base.iterate(::SceneNodes, stack::Vector{SceneTree})

Advance the supplied traversal stack in place. Return `nothing` at the end.
"""
Base.iterate(::SceneNodes, stack::Vector{SceneTree}) = iterate_tree!(stack)

"""
    foreach_node(f, nodes)

Visit every sibling node in paint order without allocating a traversal stack.
"""
function foreach_tree(f::F, tree::Union{Nothing,SceneTree}) where {F}
    tree === nothing && return nothing
    foreach_tree(f, tree.left)
    f(tree.node)
    foreach_tree(f, tree.right)
    return nothing
end
@inline foreach_node(f::F, nodes::SceneNodes) where {F} = foreach_tree(f, nodes.root)
@inline function foreach_node(f::F, nodes) where {F}
    for node in nodes
        f(node)
    end
    return nothing
end
"""
    NodeBuffer

The edit-owned holder of a persistent root. Mutation replaces the root.
"""
mutable struct NodeBuffer
    root::Union{Nothing,SceneTree}
end

"""
    Base.length(nodes::NodeBuffer)

Return the number of siblings currently staged in the edit.
"""
Base.length(nodes::NodeBuffer) = tree_count(nodes.root)

"""
    Base.isempty(nodes::NodeBuffer)

Return whether the edit has an empty sibling tree.
"""
Base.isempty(nodes::NodeBuffer) = nodes.root === nothing

"""
    Base.iterate(nodes::NodeBuffer)

Start traversal over the root currently staged in the edit.
"""
Base.iterate(nodes::NodeBuffer) = iterate(SceneNodes(nodes.root))

"""
    Base.iterate(::NodeBuffer, stack::Vector{SceneTree})

Resume traversal of the captured root by consuming the private stack.
"""
Base.iterate(::NodeBuffer, stack::Vector{SceneTree}) = iterate_tree!(stack)

"""
    Base.push!(nodes::NodeBuffer, node::SemanticNode)

Stage the node by ID, replacing the buffer's root, and return the buffer.
Existing snapshots keep their earlier roots. Bounds validation errors propagate.
"""
function Base.push!(nodes::NodeBuffer, node::SemanticNode)
    nodes.root = put_node(nodes.root,node)
    return nodes
end
"""
    node_buffer(nodes)

Create an edit buffer ordered by node ID. Share an existing `SceneNodes`
root, or insert the supplied nodes into a new tree.
"""
function node_buffer(nodes)
    nodes isa SceneNodes && return NodeBuffer(nodes.root)
    result = NodeBuffer(nothing)
    for node in nodes
        push!(result,node)
    end
    return result
end

"""
    query_nodes(frame, rectangle::Tuple{Real,Real,Real,Real}; scale=(1,1)) -> Vector{SemanticNode}

Return candidate top-level nodes in frame paint order. `rectangle` is
`(x,y,width,height)` in logical units. The positive `scale` gives physical
pixels per logical unit for conservative antialiasing and effect padding.
Invalid dimensions or coordinates raise `ModelError`.
"""
function query_nodes(frame, rectangle::Tuple{Real,Real,Real,Real}; scale=(1,1))
    x,y,w,h = region(rectangle)
    target = (x,y,logical(x+w),logical(y+h))
    padding = physical_padding(scale)
    result = SemanticNode[]
    query_candidates!(result,frame.nodes,target,padding)
    return result
end

"""
    query_candidates!(result, nodes::SceneNodes, target, padding)

Append overlapping siblings using the bounds cached by canvas editing.
"""
query_candidates!(result,nodes::SceneNodes,target,padding) =
    query_tree!(result,nodes.root,target,padding)

"""
    query_candidates!(result, nodes, target, padding)

Append overlapping siblings in the supplied sequence order. Replayed frames
carry paint order independently of the node IDs.
"""
function query_candidates!(result, nodes, target, padding)
    for node in nodes
        depth = support_depth(node.operation)
        box = expand_bounds(operation_bounds(node.operation),padding[1]*depth,padding[2]*depth)
        intersects_bounds(box,target) && push!(result,node)
    end
    return nothing
end

"""
    query_tree!(result, tree, target, padding)

Append candidates in tree order. `target` contains logical min/max
coordinates and `padding` gives the logical size of one physical pixel.
"""
function query_tree!(result, tree, target, padding)
    tree === nothing && return nothing
    box = expand_bounds(tree.bounds,padding[1]*tree.support,padding[2]*tree.support)
    intersects_bounds(box,target) || return nothing
    query_tree!(result,tree.left,target,padding)
    node = tree.node
    box = expand_bounds(tree.own_bounds,
        padding[1]*tree.own_support,padding[2]*tree.own_support)
    intersects_bounds(box,target) && push!(result,node)
    query_tree!(result,tree.right,target,padding)
    return nothing
end

"""
    region_snapshot(frame, rectangle::Tuple{Real,Real,Real,Real}; scale=(1,1)) -> Frame

Prune nodes for an output crop `(x,y,width,height)` in logical coordinates at
the specified physical pixels per logical unit. Preserve paint order, canvas
and revision IDs, and shared resources. Effects retain their input neighborhood
outside the crop. Render the requested rectangle from the resulting frame.
Invalid dimensions or coordinates raise `ModelError`.
"""
function region_snapshot(frame, rectangle::Tuple{Real,Real,Real,Real}; scale=(1,1))
    x,y,w,h = region(rectangle)
    target = (x,y,logical(x+w),logical(y+h))
    padding = physical_padding(scale)
    nodes = region_nodes(frame.nodes,target,padding)
    return Frame(frame.schema_version,frame.canvas,frame.revision,frame.size,nodes,frame.resources)
end
"""
    region_nodes(nodes, target, padding)

Return candidate siblings and recursively narrow their layers. Each effect
expands the target passed to its children by its logical radius and pixel pad.
"""
function region_nodes(nodes, target, padding)
    candidates = SemanticNode[]
    query_candidates!(candidates,nodes,target,padding)
    return Tuple(map(candidates) do node
        group = node.operation
        group isa CompositeGroup || return node
        effect = group.effect
        input = effect === nothing ? target :
            expand_bounds(target,logical(effect.radius_x+padding[1]),logical(effect.radius_y+padding[2]))
        input = shift_bounds(input,-group.offset[1],-group.offset[2])
        children = region_nodes(group.nodes,input,padding)
        SemanticNode(node.id,node.revision,CompositeGroup(children,group.opacity,group.blend,effect,group.offset,group.clips))
    end)
end

"""
    NodeChange

The old and new node for one edited ID. `nothing` denotes absence. When only
layer children changed, `children` carries those edits for local damage.
"""
struct NodeChange
    id::UInt64
    before::Union{Nothing,SemanticNode}
    after::Union{Nothing,SemanticNode}
    children::Tuple
end
"""
    CanvasChanges

An immutable change set for a canvas from revision `before` to `revision`.
The `nodes` tuple holds changed top-level nodes in ID order. A resize
also records the combined bounds of the old and new canvas.
"""
struct CanvasChanges
    canvas::UInt64
    before::UInt64
    revision::UInt64
    nodes::Tuple
    resize_bounds::Union{Nothing,SceneBounds}
end
"""Construct the change set for a revision with unchanged canvas dimensions."""
CanvasChanges(canvas,before,revision,nodes) = CanvasChanges(canvas,before,revision,nodes,nothing)
"""
    damage(changes::CanvasChanges; scale=(1,1))

Return conservative logical `(xmin,ymin,xmax,ymax)` damage, or `nothing` for
empty coverage. Union old and new bounds and expand them for affected effects
and sampling at `scale` physical pixels per logical unit. Invalid scale values
raise `ModelError`.
"""
function damage(changes::CanvasChanges; scale=(1,1))
    physical_padding(scale)
    box = changes.resize_bounds
    for change in changes.nodes
        box = union_bounds(box,change_damage(change,scale))
    end
    return box
end
"""
    change_damage(change::NodeChange, scale)

Bound the changed children and their layer's filter support when the layer
state is stable. Otherwise include the full old and new node coverage.
"""
function change_damage(change::NodeChange, scale)
    if !isempty(change.children)
        box = nothing
        for child in change.children
            box = union_bounds(box,change_damage(child,scale))
        end
        group = change.after.operation
        effect = group.effect
        if effect !== nothing
            x,y = physical_padding(scale)
            box = expand_bounds(box,logical(effect.radius_x+x),logical(effect.radius_y+y))
        end
        return box
    end
    box = nothing
    for node in (change.before,change.after)
        node === nothing || (box = union_bounds(box,raster_bounds(node,scale)))
    end
    return box
end
