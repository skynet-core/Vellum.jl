"""Lower captured glyphs to private outline fills for the native GPU adapters."""
module GLText

import ...Vellum
using ...Vellum: Frame, TextRun, SemanticNode, FillPath, StrokePath, ClearRegion, CompositeGroup, ImageRegion
using ..FrameCurves: BRIDGE_LIMITS

"""Per-run limit on outline commands before the donor's separate geometry limits."""
const OUTLINE_COMMANDS = BRIDGE_LIMITS.outline

"""
    neutral_text_child(operation) -> Union{Nothing,SemanticNode}

Return the only child of an effect-free, unit-opacity source-over group when
that child is a source-over text run. Drawing one such run into transparent
storage and composing the result at unit opacity leaves its source pixels
unchanged. Return `nothing` for all other operations.
"""
function neutral_text_child(operation)
    operation isa CompositeGroup && operation.effect === nothing &&
        operation.opacity == 1 && operation.blend === :source_over &&
        operation.offset == (0.0, 0.0) && isempty(operation.clips) &&
        length(operation.nodes) == 1 || return nothing
    child = only(operation.nodes)
    child.operation isa TextRun && child.operation.state.blend === :source_over || return nothing
    return child
end

"""Subtree outline cache keys live above captured node ids (2^48) and below CONTENT_KEY_BASE (2^56)."""
const _GROUP_KEY_BASE = UInt64(1) << 55
const _GROUP_CACHE_LIMIT = 256

"""Content-keyed outline paths live above every captured node id (ids are below 2^48)."""
const CONTENT_KEY_BASE = Vellum._CONTENT_KEY_BASE
"""Most content-keyed outlines kept per renderer before the generation is dropped."""
const CONTENT_PATH_LIMIT = Vellum._CONTENT_PATH_LIMIT

"""
    content_text_path(run, source, node, limits, cache, node_cache) -> PathData

Outline a captured run, reusing the previous path when an identical run is outlined
again. The outline depends on the text, glyphs, position, font and size but not on
the drawing transform, so a window that is dragged and re-recorded at a new offset
still finds its text paths here, while identity-keyed reuse misses because every
re-recorded node is a new object.
"""
function content_text_path(run::TextRun, source::Frame, node::UInt64, limits, cache, node_cache)
    return Vellum._content_text_path(run, source, node, limits.outline, cache, node_cache;
                                     key_base=CONTENT_KEY_BASE, path_limit=CONTENT_PATH_LIMIT)
end

text_content_hash(run::TextRun, outline_limit::Integer) = Vellum._text_content_hash(run, outline_limit)
same_text_content(a::TextRun, b::TextRun) = Vellum._same_text_content(a, b)

"""
    outline_nodes(nodes, source::Frame, slots, depth) -> Tuple

Derive nonzero outline fills for captured `TextRun` operations while
preserving their node IDs, revisions and drawing state. Drop neutral
single-run text groups and retain all other groups and their effects.
Track the native command budget in `slots` and the remaining group depth.
An optional `cache` memoizes parsed faces, shaping and glyph outlines across
calls; the cache is content-addressed and renderer-owned.
Throw `ArgumentError` for unsupported operations or exhausted limits.
Invalid font references, glyph IDs and outline geometry are rejected by Vellum.
"""
function outline_nodes(nodes, source::Frame, slots, depth, limits=BRIDGE_LIMITS; cache=nothing, node_cache=nothing)
    # Children arrive as tuples of every length; specializing on each length recompiles this
    # walk for the first window with a new child count, which stalls a drag for 70 ms.
    Base.@nospecialize nodes
    length(nodes) <= slots[] || throw(ArgumentError("command budget exceeded"))
    results = Vector{SemanticNode}(undef,length(nodes))
    i = 0
    for original in nodes
        i += 1
        child = neutral_text_child(original.operation)
        node = child === nothing ? original : child
        op = node.operation
        slots[] -= op isa CompositeGroup ? 2 : 1
        slots[] >= 0 || throw(ArgumentError("command budget exceeded"))
        # Only computed outlines (text and groups) benefit from the node cache:
        # plain nodes lower to themselves, and caching them would only pay
        # dictionary churn per frame.
        cacheable = op isa Union{TextRun,CompositeGroup}
        reused = false
        if cacheable && node_cache !== nothing
            entry = get(node_cache,original.id,nothing)
            # An identical source node under identical limits outlines to the
            # same immutable result; reuse it instead of re-walking the subtree.
            # Identity is the only sound test: window layers bake their offset
            # into every lowered op, so a re-recorded op is never equal while
            # the window moves, and a deep compare would only add cost.
            if !isnothing(entry) && entry[1] === original && entry[3] === limits
                results[i] = entry[2]
                reused = true
            end
        end
        if !reused
            if op isa TextRun
                0 < length(op.glyphs) <= limits.glyphs || throw(ArgumentError("captured glyph count outside packet profile"))
                # Each captured run identifies the face that owns its glyph IDs.
                # The fallback list preserves the shaping input for that run.
                path = content_text_path(op, source, node.id, limits, cache, node_cache)
                results[i] = SemanticNode(node.id, node.revision, FillPath(path, op.state, :nonzero))
            elseif op isa CompositeGroup
                depth < limits.depth || throw(ArgumentError("unsupported group depth"))
                children = nothing
                gslot = UInt64(0)
                root = op.nodes isa Vellum.SceneNodes ? op.nodes.root : nothing
                if node_cache !== nothing && root !== nothing
                    gslot = (UInt64(objectid(root)) & (_GROUP_KEY_BASE - UInt64(1))) | _GROUP_KEY_BASE
                    gslot == _GROUP_KEY_BASE && (gslot |= UInt64(1))
                    gentry = get(node_cache, gslot, nothing)
                    if gentry !== nothing && gentry[1] === root && gentry[6] === limits &&
                       depth + gentry[4] < limits.depth && slots[] >= gentry[3] &&
                       (gentry[5] === source.resources || Vellum._same_font_resources(gentry[5], source.resources))
                        slots[] -= gentry[3]
                        children = gentry[2]
                    end
                end
                if children === nothing
                    slots_before = slots[]
                    children = outline_nodes(op.nodes, source, slots, depth + 1, limits; cache, node_cache)
                    if node_cache !== nothing && root !== nothing
                        used_slots = slots_before - slots[]
                        rel_depth = Vellum._nodes_group_depth(op.nodes)
                        count = get!(() -> Ref(0), node_cache, _GROUP_KEY_BASE)::Base.RefValue{Int}
                        if count[] >= _GROUP_CACHE_LIMIT
                            for k in collect(keys(node_cache))
                                _GROUP_KEY_BASE < k < CONTENT_KEY_BASE && delete!(node_cache, k)
                            end
                            count[] = 0
                        end
                        haskey(node_cache, gslot) || (count[] += 1)
                        node_cache[gslot] = (root, children, used_slots, rel_depth, source.resources, limits)
                    end
                end
                results[i] = SemanticNode(node.id, node.revision,
                    CompositeGroup(children, op.opacity, op.blend, op.effect, op.offset, op.clips))
            else
                op isa Union{FillPath,StrokePath,ClearRegion,ImageRegion} ||
                    throw(ArgumentError("unsupported operation"))
                results[i] = node
            end
            cacheable && node_cache !== nothing && (node_cache[original.id] = (original,results[i],limits))
        end
    end
    return Tuple(results)
end

"""
    unchanged_nodes(nodes, slots, depth) -> Bool

Validate the same command, operation and group-depth limits as outlining.
Return `false` when text needs rewriting so the outliner can validate
and lower the entire graph. Update the caller's command counter for nodes
visited during the scan.
"""
function unchanged_nodes(tree::Vellum.SceneTree,slots,depth,limits=BRIDGE_LIMITS)
    unchanged_nodes(tree.left,slots,depth,limits) || return false
    node = tree.node
    op = node.operation
    op isa TextRun && return false
    neutral_text_child(op) === nothing || return false
    slots[] -= op isa CompositeGroup ? 2 : 1
    slots[] >= 0 || throw(ArgumentError("command budget exceeded"))
    if op isa CompositeGroup
        depth < limits.depth || throw(ArgumentError("unsupported group depth"))
        unchanged_nodes(op.nodes,slots,depth+1,limits) || return false
    else
        op isa Union{FillPath,StrokePath,ClearRegion,ImageRegion} ||
            throw(ArgumentError("unsupported operation"))
    end
    return unchanged_nodes(tree.right,slots,depth,limits)
end
unchanged_nodes(::Nothing,slots,depth,limits=BRIDGE_LIMITS) = true
function unchanged_nodes(nodes::Vellum.SceneNodes,slots,depth,limits=BRIDGE_LIMITS)
    Vellum.tree_count(nodes.root) <= slots[] || throw(ArgumentError("command budget exceeded"))
    return unchanged_nodes(nodes.root,slots,depth,limits)
end
function unchanged_nodes(nodes,slots,depth,limits=BRIDGE_LIMITS)
    Base.@nospecialize nodes
    length(nodes) <= slots[] || throw(ArgumentError("command budget exceeded"))
    for node in nodes
        op = node.operation
        op isa TextRun && return false
        neutral_text_child(op) === nothing || return false
        slots[] -= op isa CompositeGroup ? 2 : 1
        slots[] >= 0 || throw(ArgumentError("command budget exceeded"))
        if op isa CompositeGroup
            depth < limits.depth || throw(ArgumentError("unsupported group depth"))
            unchanged_nodes(op.nodes,slots,depth+1,limits) || return false
        else
            op isa Union{FillPath,StrokePath,ClearRegion,ImageRegion} ||
                throw(ArgumentError("unsupported operation"))
        end
    end
    return true
end

"""
    outline_frame(source::Frame) -> Frame

Validate the source and return an outline-only execution snapshot for the
GPU adapter. A scene without text can reuse its immutable frame. Outlining
preserves source identity, resources and logical size. Propagate unsupported
or invalid outline errors before packing. An optional `cache` memoizes parsed
faces, shaping and glyph outlines; identical runs reuse the cached values. An
optional `node_cache` reuses the complete outline of an identical source node
(by object identity) under identical limits instead of re-walking its subtree.
"""
function outline_frame(source::Frame,limits=BRIDGE_LIMITS;cache=nothing,node_cache=nothing)
    unchanged_nodes(source.nodes,Ref(limits.commands),0,limits) && return source
    return Frame(source.schema_version, source.canvas, source.revision, source.size,
        outline_nodes(source.nodes, source, Ref(limits.commands), 0, limits; cache, node_cache), source.resources)
end

end
