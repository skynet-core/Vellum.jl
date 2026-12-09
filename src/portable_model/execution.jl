"""A drawing provider that declares capabilities, allocates surfaces and executes prepared frames."""
abstract type Backend end
"""A render destination owned by the caller of `make_surface` or `render`. Release it with `close`."""
abstract type Surface end
"""Pending work submitted to a backend. Use `wait` to observe completion."""
abstract type Submission end
"""A platform adapter that presents a completed submission to a display surface."""
abstract type Presenter end

"""
    CapabilityError

Identify a retained node and the capability required to execute it.
"""
struct CapabilityError <: Exception
    node::UInt64
    requirement::Symbol
end
"""
    Base.showerror(io::IO, error::CapabilityError)

Write the node identity and missing requirement to `io`.
"""
function Base.showerror(io::IO, error::CapabilityError)
    print(io,"unsupported: node ",error.node," requires ",error.requirement)
    if error.requirement === :document_captured_text
        print(io,"; use Vellum.capture_text! while editing to capture glyphs for portable HTML. ",
              "Use draw_text! for deferred shaping when the rendering backend can shape text.")
    end
end

"""
    Capabilities

Immutable features, profiles, formats and limits advertised by a provider.
Image dimensions are physical pixels. Rasterizable operation kinds list
eligible fallbacks. Those fallbacks have separate capabilities, transfer
labels and a scratch reservation in bytes per fallback operation.
"""
struct Capabilities
    version::UInt16
    features::Tuple
    profiles::Tuple
    formats::Tuple
    max_image_size::NTuple{2,Int64}
    rasterizable::Tuple
    fallback_features::Tuple
    fallback_scratch_bytes::Int64
    fallback_transfers::Tuple
    """
        Capabilities(; features=(), profiles=(:portable2d,), formats=(:rgba8,),
                       max_image_size=(typemax(Int32),typemax(Int32)), rasterizable=(), fallback_features=(),
                       fallback_scratch_bytes::Integer=0, fallback_transfers=())

    Freeze a provider's declared capability lists. Positive image limits
    must fit in `Int64`. Invalid symbols or limits raise `ModelError`.
    """
    function Capabilities(; features=(), profiles=(:portable2d,), formats=(:rgba8,),
                          max_image_size=(typemax(Int32),typemax(Int32)), rasterizable=(), fallback_features=(),
                          fallback_scratch_bytes::Integer=0, fallback_transfers=())
        dimensions = map(Tuple(max_image_size)) do value
            value isa Integer && 0 < value <= typemax(Int64) ||
                model_error(:invalid_input,"invalid maximum image dimension")
            return Int64(value)
        end
        length(dimensions) == 2 || model_error(:invalid_input,"image limit must have two dimensions")
        fallback_scratch_bytes >= 0 && fallback_scratch_bytes <= typemax(Int64) ||
            model_error(:invalid_input,"invalid fallback scratch reservation")
        lists = map(Tuple,(features,profiles,formats,rasterizable,fallback_features,fallback_transfers))
        all(list -> all(x -> x isa Symbol,list),lists) || model_error(:invalid_input,"invalid capability identifiers")
        return new(1,lists[1],lists[2],lists[3],dimensions,lists[4],lists[5],fallback_scratch_bytes,lists[6])
    end
end
"""
    capabilities(::Backend)

Return the backend's declared `Capabilities`. The default raises `ModelError`
and requires providers to specialize this method.
"""
capabilities(::Backend) = model_error(:unsupported,"backend must declare capabilities")

"""
    RenderPolicy

An admission mode and an optional raster fallback size and byte budget.
Fallback resolution is given in physical pixels. The budget covers all
admitted fallback pixel payloads and scratch reservations in the frame.
"""
struct RenderPolicy
    mode::Symbol
    raster_size::Union{Nothing,NTuple{2,Int64}}
    byte_budget::Int64
    """
        RenderPolicy(mode::Symbol=:strict; raster_size=nothing, byte_budget::Integer=0)

    Choose how the provider admits drawing operations. Rasterization requires
    `:allow_rasterization` and an explicit extent and budget for the operation.
    Invalid modes, dimensions or budgets raise `ModelError`.
    """
    function RenderPolicy(mode::Symbol=:strict; raster_size=nothing, byte_budget::Integer=0)
        option(mode,(:strict,:portable,:allow_rasterization))
        byte_budget >= 0 && byte_budget <= typemax(Int64) || model_error(:invalid_input,"invalid raster byte budget")
        dimensions = raster_size === nothing ? nothing : checked_dimensions(raster_size...)
        return new(mode,dimensions,byte_budget)
    end
end

"""
    PlanDiagnostic

Describe how a plan handles a missing capability for a specific node.
Record the raster extent in physical pixels, payload and scratch bytes,
and planned transfer labels.
"""
struct PlanDiagnostic
    node::UInt64
    requirement::Symbol
    action::Symbol
    resolution::NTuple{2,Int64}
    payload_bytes::Int64
    scratch_bytes::Int64
    transfers::Tuple
end
"""
    PreparedNode

Pair a semantic node with its admitted execution action and prepared children.
Rasterized groups carry their source operation and an empty child-plan tuple.
"""
struct PreparedNode
    node::SemanticNode
    action::Symbol
    children::Tuple
end
"""
    PreparedFrame

A preflighted semantic frame owned by its backend. `nodes` preserves paint
order, `report` records fallbacks, and `policy` holds the admission rules.
`retention` pins provider resources until the caller closes the plan.
"""
struct PreparedFrame{B<:Backend}
    backend::B
    frame::Frame
    nodes::Tuple
    report::Tuple
    retention::Any
    policy::RenderPolicy
end
PreparedFrame(backend::Backend,frame::Frame,nodes::Tuple,report::Tuple,retention) =
    PreparedFrame(backend,frame,nodes,report,retention,RenderPolicy())
PreparedFrame(backend::Backend,frame::Frame,nodes::Tuple,report::Tuple) =
    PreparedFrame(backend,frame,nodes,report,nothing)
PreparedFrame{B}(backend::B,frame::Frame,nodes::Tuple,report::Tuple) where {B<:Backend} =
    PreparedFrame{B}(backend,frame,nodes,report,nothing,RenderPolicy())
PreparedFrame{B}(backend::B,frame::Frame,nodes::Tuple,report::Tuple,retention) where {B<:Backend} =
    PreparedFrame{B}(backend,frame,nodes,report,retention,RenderPolicy())

"""Adapters acquire only after semantic preflight; a failing hook rolls back its own acquisitions."""
prepare_retention(::Backend, ::Frame) = nothing
retain_execution(::Nothing) = nothing
close_retention(::Nothing) = nothing
close_retention(retention) = close(retention)
Base.close(plan::PreparedFrame) = close_retention(plan.retention)
"""Obtain independent execution/submission pins before closing a resource-bearing plan."""
execution_retention(plan::PreparedFrame) = retain_execution(plan.retention)

operation_kind(::FillPath) = :fill_path
operation_kind(::StrokePath) = :stroke_path
operation_kind(::ImageRegion) = :image
operation_kind(::TextRun) = :text
operation_kind(::ClearRegion) = :clear
operation_kind(::SurfaceRegion) = :surface
operation_kind(::CompositeGroup) = :group
operation_kind(::SemanticOperation) = model_error(:unsupported,"unknown semantic operation")

"""
    requirements(operation::SemanticOperation)

List the rendering capabilities needed by a frame operation. A backend offering
`:path_precision_1_256px` must preserve transformed fill and stroke coordinates
to within 1/256 physical pixel per axis when narrowing geometry. It must reject
out-of-range geometry before publishing the result. `:device_precision_1_256px`
covers geometric placement of images, glyphs, clears and surface regions.
Float64 providers also qualify for both requirements.
"""
function requirements(operation::SemanticOperation)
    kind = operation_kind(operation)
    if operation isa CompositeGroup
        required = operation.blend === :source_over ? (kind,) : (kind,operation.blend)
        operation.effect === nothing || (required = (required...,:effect_box_blur_v1))
        if !isempty(operation.clips)
            required = (required...,:clip)
            any(c -> c.path.has_curves,operation.clips) && (required = (required...,:curve_paths))
        end
        return required
    end
    state = operation.state
    precision = operation isa Union{FillPath,StrokePath} ? :path_precision_1_256px : :device_precision_1_256px
    result = (kind,precision)
    isempty(state.clips) || (result = (result...,:clip))
    if (operation isa Union{FillPath,StrokePath} && operation.path.has_curves) ||
       any(clip -> clip.path.has_curves,state.clips)
        result = (result...,:curve_paths)
    end
    state.blend === :source_over || operation isa ClearRegion || (result = (result...,state.blend))
    paint = operation isa StrokePath ? state.stroke : state.fill
    if operation isa Union{FillPath,StrokePath,TextRun} && paint isa LinearGradient
        result = (result...,:gradient)
    end
    if operation isa Union{FillPath,StrokePath,TextRun}
        colors = paint isa Solid ? (paint.color,) : map(stop -> stop.color,paint.stops)
        any(color -> color.space === :linear_srgb,colors) && (result = (result...,:linear_srgb_color))
    end
    operation isa ImageRegion && state.sampling === :linear && (result = (result...,:linear_sampling))
    if operation isa TextRun
        if isempty(operation.glyphs)
            isempty(operation.fallback_fonts) || (result = (result...,:text_ordered_fallback_v1))
            isempty(operation.features) || (result = (result...,:text_features_v1))
        else
            result = (result...,:text_captured_glyphs_v1)
        end
    end
    return result
end

"""
    prepare_node(node::SemanticNode, frame::Frame, caps::Capabilities, policy::RenderPolicy, report)

Check a node for the provider and append any fallback diagnostics to `report`.
Capability and model errors propagate.
"""
const _UNCOMPUTED_BOUNDS = :uncomputed
const _SCENE_SUMMARY_SLOTS = 2048
const _SCENE_SUMMARY_LOCK = ReentrantLock()

struct _SceneSummary
    key_id::UInt
    ref::WeakRef
    has_effect::Bool
    group_depth::Int
    damage_bounds::Union{Symbol,Nothing,SceneBounds}
    painted_bounds::Union{Symbol,Nothing,SceneBounds}
end

const _SCENE_SUMMARY_CACHE = Vector{Union{Nothing,_SceneSummary}}(nothing, _SCENE_SUMMARY_SLOTS)

@inline _summary_slot(x) = Int((objectid(x) >>> 4) & UInt(_SCENE_SUMMARY_SLOTS - 1)) + 1

function _lookup_summary_locked(x)
    isbits(x) && return nothing
    kid = objectid(x)
    entry = _SCENE_SUMMARY_CACHE[_summary_slot(x)]
    if entry !== nothing && entry.key_id == kid && entry.ref.value === x
        return entry
    end
    return nothing
end

_summary_structural_locked(::Nothing) = (false, 0)
_summary_structural_locked(nodes::SceneNodes) = _summary_structural_locked(nodes.root)

function _summary_structural_locked(nodes::Tuple)
    has_eff = false
    dep = 0
    for node in nodes
        op = node.operation
        if op isa CompositeGroup
            ceff, cdep = _summary_structural_locked(op)
            has_eff |= ceff
            dep = max(dep, cdep)
        end
    end
    return has_eff, dep
end

function _summary_structural_locked(nodes)
    Base.@nospecialize nodes
    has_eff = false
    dep = 0
    for node in nodes
        op = node.operation
        if op isa CompositeGroup
            ceff, cdep = _summary_structural_locked(op)
            has_eff |= ceff
            dep = max(dep, cdep)
        end
    end
    return has_eff, dep
end

function _summary_structural_locked(group::CompositeGroup)
    entry = _lookup_summary_locked(group)
    entry !== nothing && return entry.has_effect, entry.group_depth
    ceff, cdep = _summary_structural_locked(group.nodes)
    has_eff = (group.effect !== nothing) || ceff
    dep = 1 + cdep
    if !isbits(group)
        slot = _summary_slot(group)
        _SCENE_SUMMARY_CACHE[slot] = _SceneSummary(objectid(group), WeakRef(group), has_eff, dep,
                                                   _UNCOMPUTED_BOUNDS, _UNCOMPUTED_BOUNDS)
    end
    return has_eff, dep
end

function _summary_structural_locked(tree::SceneTree)
    entry = _lookup_summary_locked(tree)
    entry !== nothing && return entry.has_effect, entry.group_depth
    leff, ldep = _summary_structural_locked(tree.left)
    op = tree.node.operation
    meff, mdep = op isa CompositeGroup ? _summary_structural_locked(op) : (false, 0)
    reff, rdep = _summary_structural_locked(tree.right)
    has_eff = leff || meff || reff
    dep = max(ldep, mdep, rdep)
    slot = _summary_slot(tree)
    _SCENE_SUMMARY_CACHE[slot] = _SceneSummary(objectid(tree), WeakRef(tree), has_eff, dep,
                                               _UNCOMPUTED_BOUNDS, _UNCOMPUTED_BOUNDS)
    return has_eff, dep
end

_nodes_has_effect(::Nothing) = false
function _nodes_has_effect(nodes)
    Base.@nospecialize nodes
    return lock(_SCENE_SUMMARY_LOCK) do
        first(_summary_structural_locked(nodes))
    end
end

_nodes_group_depth(::Nothing) = 0
function _nodes_group_depth(nodes)
    Base.@nospecialize nodes
    return lock(_SCENE_SUMMARY_LOCK) do
        last(_summary_structural_locked(nodes))
    end
end

function _cached_tree_damage_locked(op_bounds_fn::F, tree::Nothing)::Union{Nothing,SceneBounds} where {F}
    return nothing
end

function _cached_tree_damage_locked(op_bounds_fn::F, tree::SceneTree)::Union{Nothing,SceneBounds} where {F}
    entry = _lookup_summary_locked(tree)
    if entry !== nothing && entry.damage_bounds !== _UNCOMPUTED_BOUNDS
        return entry.damage_bounds::Union{Nothing,SceneBounds}
    end
    box = _cached_tree_damage_locked(op_bounds_fn, tree.left)
    box = union_bounds(box, op_bounds_fn(tree.node.operation))
    box = union_bounds(box, _cached_tree_damage_locked(op_bounds_fn, tree.right))
    has_eff, dep = entry !== nothing ? (entry.has_effect, entry.group_depth) : _summary_structural_locked(tree)
    pbounds = entry !== nothing ? entry.painted_bounds : _UNCOMPUTED_BOUNDS
    _SCENE_SUMMARY_CACHE[_summary_slot(tree)] = _SceneSummary(objectid(tree), WeakRef(tree), has_eff, dep, box, pbounds)
    return box
end

@inline function _apply_group_bounds(box::Union{Nothing,SceneBounds},
                                     offset::NTuple{2,Float64}, clips::Tuple)::Union{Nothing,SceneBounds}
    isnothing(box) && return nothing
    box = shift_bounds(box, offset[1], offset[2])
    for i in 1:length(clips)
        clip = clips[i]::CapturedClip
        clipbox = path_bounds(clip.path, clip.transform)
        isnothing(clipbox) && return nothing
        box = (max(box[1], clipbox[1]), max(box[2], clipbox[2]),
               min(box[3], clipbox[3]), min(box[4], clipbox[4]))
        (box[1] <= box[3] && box[2] <= box[4]) || return nothing
    end
    return box
end

function _cached_group_damage_bounds(op_bounds_fn::F, group::CompositeGroup)::Union{Nothing,SceneBounds} where {F}
    return lock(_SCENE_SUMMARY_LOCK) do
        entry = _lookup_summary_locked(group)
        if entry !== nothing && entry.damage_bounds !== _UNCOMPUTED_BOUNDS
            return entry.damage_bounds::Union{Nothing,SceneBounds}
        end
        box::Union{Nothing,SceneBounds} = if group.nodes isa SceneNodes
            _cached_tree_damage_locked(op_bounds_fn, group.nodes.root)
        else
            acc::Union{Nothing,SceneBounds} = nothing
            for child in group.nodes
                acc = union_bounds(acc, op_bounds_fn(child.operation))
            end
            acc
        end
        box = _apply_group_bounds(box, group.offset, group.clips)
        effect = group.effect
        box = isnothing(effect) ? box : expand_bounds(box, effect.radius_x, effect.radius_y)
        if !isbits(group)
            has_eff, dep = entry !== nothing ? (entry.has_effect, entry.group_depth) : _summary_structural_locked(group)
            pbounds = entry !== nothing ? entry.painted_bounds : _UNCOMPUTED_BOUNDS
            _SCENE_SUMMARY_CACHE[_summary_slot(group)] = _SceneSummary(objectid(group), WeakRef(group), has_eff, dep, box, pbounds)
        end
        return box
    end
end

function _cached_tree_damage_bounds(op_bounds_fn::F, tree::SceneTree)::Union{Nothing,SceneBounds} where {F}
    return lock(_SCENE_SUMMARY_LOCK) do
        _cached_tree_damage_locked(op_bounds_fn, tree)
    end
end

function _cached_tree_painted_locked(op_bounds_fn::F, tree::Nothing)::Union{Nothing,SceneBounds} where {F}
    return nothing
end

function _cached_tree_painted_locked(op_bounds_fn::F, tree::SceneTree)::Union{Nothing,SceneBounds} where {F}
    entry = _lookup_summary_locked(tree)
    if entry !== nothing && entry.painted_bounds !== _UNCOMPUTED_BOUNDS
        return entry.painted_bounds::Union{Nothing,SceneBounds}
    end
    box = _cached_tree_painted_locked(op_bounds_fn, tree.left)
    box = union_bounds(box, op_bounds_fn(tree.node.operation))
    box = union_bounds(box, _cached_tree_painted_locked(op_bounds_fn, tree.right))
    has_eff, dep = entry !== nothing ? (entry.has_effect, entry.group_depth) : _summary_structural_locked(tree)
    dbounds = entry !== nothing ? entry.damage_bounds : _UNCOMPUTED_BOUNDS
    _SCENE_SUMMARY_CACHE[_summary_slot(tree)] = _SceneSummary(objectid(tree), WeakRef(tree), has_eff, dep, dbounds, box)
    return box
end

function _cached_group_painted_bounds(op_bounds_fn::F, group::CompositeGroup)::Union{Nothing,SceneBounds} where {F}
    group.effect === nothing || return nothing
    return lock(_SCENE_SUMMARY_LOCK) do
        entry = _lookup_summary_locked(group)
        if entry !== nothing && entry.painted_bounds !== _UNCOMPUTED_BOUNDS
            return entry.painted_bounds::Union{Nothing,SceneBounds}
        end
        box::Union{Nothing,SceneBounds} = if group.nodes isa SceneNodes
            _cached_tree_painted_locked(op_bounds_fn, group.nodes.root)
        else
            acc::Union{Nothing,SceneBounds} = nothing
            for child in group.nodes
                acc = union_bounds(acc, op_bounds_fn(child.operation))
            end
            acc
        end
        box = _apply_group_bounds(box, group.offset, group.clips)
        if !isbits(group)
            has_eff, dep = entry !== nothing ? (entry.has_effect, entry.group_depth) : _summary_structural_locked(group)
            dbounds = entry !== nothing ? entry.damage_bounds : _UNCOMPUTED_BOUNDS
            _SCENE_SUMMARY_CACHE[_summary_slot(group)] = _SceneSummary(objectid(group), WeakRef(group), has_eff, dep, dbounds, box)
        end
        return box
    end
end

function _cached_tree_painted_bounds(op_bounds_fn::F, tree::SceneTree)::Union{Nothing,SceneBounds} where {F}
    return lock(_SCENE_SUMMARY_LOCK) do
        _cached_tree_painted_locked(op_bounds_fn, tree)
    end
end

const _PREPARE_SLOTS = 2048
const _FRAME_PREPARE_SLOTS = 256
const _PREPARE_LOCK = ReentrantLock()

struct _PreparedEntry
    node_id::UInt
    node_ref::WeakRef
    caps::Capabilities
    policy::RenderPolicy
    uses_resources::Bool
    empty_resources::Bool
    resources_ref::Union{Nothing,WeakRef}
    prepared::PreparedNode
end

struct _PreparedFrameEntry
    frame_id::UInt
    frame_ref::WeakRef
    caps::Capabilities
    policy::RenderPolicy
    nodes::Tuple
    report::Tuple
end

const _PREPARE_CACHE = Vector{Union{Nothing,_PreparedEntry}}(nothing, _PREPARE_SLOTS)
const _FRAME_PREPARE_CACHE = Vector{Union{Nothing,_PreparedFrameEntry}}(nothing, _FRAME_PREPARE_SLOTS)

function prepare_node(node::SemanticNode, frame::Frame, caps::Capabilities, policy::RenderPolicy, report)
    return lock(_PREPARE_LOCK) do
        first(_prepare_node_tracked(node, frame, caps, policy, report))
    end
end

function _prepare_node_tracked(node::SemanticNode, frame::Frame, caps::Capabilities, policy::RenderPolicy, report)::Tuple{PreparedNode,Bool}
    if !isbits(node)
        kid = objectid(node)
        slot = Int((kid >>> 4) & UInt(_PREPARE_SLOTS - 1)) + 1
        entry = _PREPARE_CACHE[slot]
        if entry !== nothing && entry.node_id == kid && entry.node_ref.value === node &&
           entry.policy == policy && (entry.caps === caps || entry.caps == caps) &&
           (!entry.uses_resources || (entry.empty_resources ? isempty(frame.resources) :
            (entry.resources_ref !== nothing && entry.resources_ref.value === frame.resources)))
            return entry.prepared, entry.uses_resources
        end
        before = length(report)
        prepared, uses_res = _prepare_operation_tracked(node.operation, node, frame, caps, policy, report)
        if length(report) == before
            res_ref = (!uses_res || isbits(frame.resources)) ? nothing : WeakRef(frame.resources)
            _PREPARE_CACHE[slot] = _PreparedEntry(kid, WeakRef(node), caps, policy, uses_res,
                isempty(frame.resources), res_ref, prepared)
        end
        return prepared, uses_res
    end
    return _prepare_operation_tracked(node.operation, node, frame, caps, policy, report)
end

"""
    prepare_operation(operation::SemanticOperation, node::SemanticNode, frame::Frame,
                      caps::Capabilities, policy::RenderPolicy, report)

Validate typed resources and requirements, then prepare the native children or
reserve the explicitly permitted raster fallback. Cumulative fallback bytes
are checked before appending to `report`. Unsupported capabilities and model
errors propagate before a surface is allocated.
"""
function has_missing_requirement(operation::SemanticOperation, caps::Capabilities)::Bool
    has_feature(f::Symbol) = f in caps.features
    kind = operation_kind(operation)
    has_feature(kind) || return true
    if operation isa CompositeGroup
        operation.blend === :source_over || has_feature(operation.blend) || return true
        operation.effect === nothing || has_feature(:effect_box_blur_v1) || return true
        if !isempty(operation.clips)
            has_feature(:clip) || return true
            for i in 1:length(operation.clips)
                c = operation.clips[i]::CapturedClip
                if c.path.has_curves
                    has_feature(:curve_paths) || return true
                    break
                end
            end
        end
        return false
    end
    precision = operation isa Union{FillPath,StrokePath} ? :path_precision_1_256px : :device_precision_1_256px
    has_feature(precision) || has_feature(:float64) || return true
    state = operation.state
    clips = state.clips
    if !isempty(clips)
        has_feature(:clip) || return true
        for i in 1:length(clips)
            clip = clips[i]::CapturedClip
            if clip.path.has_curves
                has_feature(:curve_paths) || return true
                break
            end
        end
    end
    if operation isa Union{FillPath,StrokePath} && operation.path.has_curves
        has_feature(:curve_paths) || return true
    end
    if !(operation isa ClearRegion) && state.blend !== :source_over
        has_feature(state.blend) || return true
    end
    if operation isa Union{FillPath,StrokePath,TextRun}
        paint = operation isa StrokePath ? state.stroke : state.fill
        if paint isa LinearGradient
            has_feature(:gradient) || return true
            for stop in paint.stops
                stop.color.space === :linear_srgb && (has_feature(:linear_srgb_color) || return true)
            end
        elseif paint.color.space === :linear_srgb
            has_feature(:linear_srgb_color) || return true
        end
    end
    operation isa ImageRegion && state.sampling === :linear && (has_feature(:linear_sampling) || return true)
    if operation isa TextRun
        if isempty(operation.glyphs)
            isempty(operation.fallback_fonts) || has_feature(:text_ordered_fallback_v1) || return true
            isempty(operation.features) || has_feature(:text_features_v1) || return true
        else
            has_feature(:text_captured_glyphs_v1) || return true
        end
    end
    return false
end

function _prepare_operation_tracked(operation::SemanticOperation, node::SemanticNode, frame::Frame,
                                    caps::Capabilities, policy::RenderPolicy, report)::Tuple{PreparedNode,Bool}
    missing_req = has_missing_requirement(operation, caps)
    uses_res = operation isa Union{ImageRegion,TextRun,SurfaceRegion}
    if !(operation isa CompositeGroup)
        operation.state.profile in caps.profiles || throw(CapabilityError(node.id,operation.state.profile))
        if operation isa ImageRegion
            image = resource(frame,operation.image)
            image isa RasterPayload || model_error(:invalid_input,"invalid image payload")
            metadata = image_metadata(image)
            requirement = raster_requirement(image)
            requirement in caps.features || throw(CapabilityError(node.id,requirement))
            metadata.format in caps.formats || throw(CapabilityError(node.id,metadata.format))
            metadata.storage === :dense || Symbol("image_storage.",metadata.storage) in caps.features ||
                throw(CapabilityError(node.id,Symbol("image_storage.",metadata.storage)))
            metadata.color_space === :srgb || :linear_srgb_image in caps.features ||
                throw(CapabilityError(node.id,:linear_srgb_image))
            metadata.width <= caps.max_image_size[1] && metadata.height <= caps.max_image_size[2] ||
                throw(CapabilityError(node.id,:image_size))
        elseif operation isa TextRun
            validate_text_fonts(operation.state.font,operation.fallback_fonts,frame.resources,frame.canvas)
            validate_text_glyphs(operation.text,operation.glyphs)
            logical(operation.position[1]); logical(operation.position[2])
            text_features(operation.features)
            if isempty(operation.glyphs) &&
               any(feature -> feature isa Symbol && !text_feature_tag(feature),operation.features)
                throw(CapabilityError(node.id,:text_features_v1))
            end
        elseif operation isa SurfaceRegion
            surface = resource(frame,operation.surface)
            surface isa SurfaceData || model_error(:invalid_input,"invalid surface payload")
            surface.format in caps.formats || throw(CapabilityError(node.id,surface.format))
        end
    end
    if missing_req
        required = requirements(operation)
        missing = findfirst(required) do feature
            feature in caps.features && return false
            return !(feature in (:path_precision_1_256px,:device_precision_1_256px) && :float64 in caps.features)
        end
        requirement = required[missing]
        if policy.mode === :allow_rasterization && operation_kind(operation) in caps.rasterizable
            fallback = Capabilities(features=caps.fallback_features,profiles=caps.profiles,formats=caps.formats,
                                    max_image_size=caps.max_image_size)
            _prepare_node_tracked(node,frame,fallback,RenderPolicy(),PlanDiagnostic[])
            policy.raster_size === nothing && model_error(:invalid_input,"raster fallback needs an explicit resolution")
            width,height = policy.raster_size
            bytes = 4*width*height
            used = sum(d -> Int128(d.payload_bytes)+d.scratch_bytes,report;init=Int128(0))
            used+bytes+caps.fallback_scratch_bytes <= policy.byte_budget ||
                model_error(:resource_limit,"raster fallback exceeds payload and scratch budget")
            push!(report,PlanDiagnostic(node.id,requirement,:rasterize,policy.raster_size,
                                       bytes,caps.fallback_scratch_bytes,caps.fallback_transfers))
            return PreparedNode(node,:rasterize,()), uses_res
        end
        throw(CapabilityError(node.id,requirement))
    end
    if operation isa CompositeGroup
        children, child_res = _prepare_nodes_tuple(operation.nodes, frame, caps, policy, report)
        return PreparedNode(node,:native,children), (uses_res || child_res)
    end
    return PreparedNode(node,:native,()), uses_res
end

function _prepare_tree_fill!(buf::Vector{PreparedNode}, idx::Int, tree::Nothing,
                            frame::Frame, caps::Capabilities, policy::RenderPolicy, report)::Tuple{Int,Bool}
    return idx, false
end

function _prepare_tree_fill!(buf::Vector{PreparedNode}, idx::Int, tree::SceneTree,
                            frame::Frame, caps::Capabilities, policy::RenderPolicy, report)::Tuple{Int,Bool}
    idx, lres = _prepare_tree_fill!(buf, idx, tree.left, frame, caps, policy, report)
    pnode, mres = _prepare_node_tracked(tree.node, frame, caps, policy, report)
    buf[idx] = pnode
    idx += 1
    idx, rres = _prepare_tree_fill!(buf, idx, tree.right, frame, caps, policy, report)
    return idx, (lres || mres || rres)
end

function _prepare_nodes_tuple(nodes::SceneNodes, frame::Frame, caps::Capabilities, policy::RenderPolicy, report)::Tuple{Tuple,Bool}
    nodes.root === nothing && return (), false
    n = nodes.root.count
    buf = Vector{PreparedNode}(undef, n)
    _, uses_res = _prepare_tree_fill!(buf, 1, nodes.root, frame, caps, policy, report)
    return Tuple(buf), uses_res
end

function _prepare_nodes_tuple(nodes::Tuple, frame::Frame, caps::Capabilities, policy::RenderPolicy, report)::Tuple{Tuple,Bool}
    isempty(nodes) && return (), false
    buf = Vector{PreparedNode}(undef, length(nodes))
    uses_res = false
    for i in eachindex(nodes)
        pnode, r = _prepare_node_tracked(nodes[i], frame, caps, policy, report)
        buf[i] = pnode
        uses_res |= r
    end
    return Tuple(buf), uses_res
end

function prepare_operation(operation::SemanticOperation, node::SemanticNode, frame::Frame,
                           caps::Capabilities, policy::RenderPolicy, report)
    return lock(_PREPARE_LOCK) do
        first(_prepare_operation_tracked(operation, node, frame, caps, policy, report))
    end
end

"""
    FrameMove

Opaque-move hint for a drag frame: the content identity that must match between
two presentations, the moved window's logical bounds and the physical-pixel
static rectangles whose content never travels with the window.
"""
struct FrameMove
    content::Tuple
    bounds::NTuple{4,Float64}
    statics::Vector{NTuple{4,Float64}}
end

"""
    MoveFrame{F}

A frame plus an optional [`FrameMove`](@ref) hint. Providers that translate
lowered geometry instead of re-recording it consume the hint; every other
consumer sees the bare frame through [`unwrap_move`](@ref).
"""
struct MoveFrame{F}
    frame::F
    move::Union{Nothing,FrameMove}
end

unwrap_move(frame) = (frame,nothing)
unwrap_move(hinted::MoveFrame) = (hinted.frame,hinted.move)

"""
    translation_hint(previous, current, extent, size)

Physical-pixel move tuple `(sx,sy,sw,sh,dx,dy)` for a rigid opaque window move,
or `nothing` when the content, device scale or displacement is not a whole-pixel
translation of the same window.
"""
function translation_hint(previous::FrameMove,current::FrameMove,extent,size)
    previous.content === current.content || return nothing
    x,y,w,h = previous.bounds
    scale = extent ./ size
    # Bilinear shadow sampling shifts rigidly only at integer device scales;
    # fractional scales resample the feather, so every strip must repaint.
    all(isinteger,scale) || return nothing
    dx = current.bounds[1]*scale[1]-x*scale[1]
    dy = current.bounds[2]*scale[2]-y*scale[2]
    isinteger(dx) && isinteger(dy) && !(iszero(dx) && iszero(dy)) || return nothing
    left,top = ceil(Int,x*scale[1]),ceil(Int,y*scale[2])
    right,bottom = floor(Int,(x+w)*scale[1]),floor(Int,(y+h)*scale[2])
    return (left,top,right-left,bottom-top,Int(dx),Int(dy))
end

function prepare(backend::Backend,hinted::MoveFrame;policy::RenderPolicy=RenderPolicy())
    return prepare(backend,hinted.frame;policy)
end

"""
    prepare(backend::Backend, frame::Frame; policy::RenderPolicy=RenderPolicy())

Preflight the complete frame before acquiring provider retention and return
the owned plan. Invalid or unsupported operations raise an error before
opening a surface. The caller releases the plan with `close`.
"""
function prepare(backend::Backend, frame::Frame; policy::RenderPolicy=RenderPolicy())
    frame.schema_version == 1 || model_error(:unsupported,"unsupported frame schema")
    caps = capabilities(backend)
    nodes, diagnostics = lock(_PREPARE_LOCK) do
        if !isbits(frame)
            fid = objectid(frame)
            fslot = Int((fid >>> 4) & UInt(_FRAME_PREPARE_SLOTS - 1)) + 1
            fentry = _FRAME_PREPARE_CACHE[fslot]
            if fentry !== nothing && fentry.frame_id == fid && fentry.frame_ref.value === frame &&
               fentry.policy == policy && (fentry.caps === caps || fentry.caps == caps)
                return fentry.nodes, fentry.report
            end
        end
        report = PlanDiagnostic[]
        pnodes, _ = _prepare_nodes_tuple(frame.nodes, frame, caps, policy, report)
        diags = isempty(report) ? () : Tuple(report)
        if !isbits(frame)
            fid = objectid(frame)
            fslot = Int((fid >>> 4) & UInt(_FRAME_PREPARE_SLOTS - 1)) + 1
            _FRAME_PREPARE_CACHE[fslot] = _PreparedFrameEntry(fid, WeakRef(frame), caps, policy, pnodes, diags)
        end
        return pnodes, diags
    end
    retention = prepare_retention(backend,frame)
    try
        return PreparedFrame(backend,frame,nodes,diagnostics,retention,policy)
    catch
        close_retention(retention)
        rethrow()
    end
end

"""Allocate a render target of the requested physical pixel size on a backend."""
make_surface(::Backend, size) = model_error(:unsupported,"backend must create or receive a surface")
"""Execute a prepared frame synchronously and return its destination surface."""
execute!(::Backend, ::Surface, ::PreparedFrame) = model_error(:unsupported,"backend must implement execution")

"""
    readback(::Surface) -> Image

Copy the completed surface into an independently owned, top-left, premultiplied RGBA8 image.
Providers implement this operation for readable surfaces. GPU surfaces may need a device transfer.
"""
readback(::Surface) = model_error(:unsupported,"surface does not support pixel readback")

"""
    readback!(surface::Surface, image::Image) -> Image

Copy the completed surface into `image`, reusing its storage instead of allocating
a new frame-sized buffer. Providers implement this operation for readable
surfaces whose extent matches `image`.
"""
readback!(surface::Surface, image::Image) = model_error(:unsupported,"surface does not support in-place readback")

"""Release resources belonging to a surface. Providers holding native handles implement this method."""
Base.close(::Surface) = nothing

"""Take the image from a private one-shot surface. Providers with transferable storage can avoid a copy."""
_take_raster_image(surface::Surface) = readback(surface)

"""
    render(frame::Frame; backend::Backend, size=frame.size, policy::RenderPolicy=RenderPolicy()) -> Surface

Render synchronously into a new surface at the requested physical pixel size.
The caller owns the result and can present it, call `readback` to copy pixels, or close it.
"""
function render(frame::Frame; backend::Backend, size=frame.size, policy::RenderPolicy=RenderPolicy())
    plan = prepare(backend,frame;policy)
    surface = nothing
    try
        try
            surface = make_surface(backend,checked_dimensions(size...))
            return execute!(backend,surface,plan)
        finally
            close(plan)
        end
    catch
        isnothing(surface) || close(surface)
        rethrow()
    end
end

"""
    submit!(backend::Backend, surface::Surface, frame::Frame; policy::RenderPolicy=RenderPolicy())

Prepare and submit a frame, releasing the temporary plan pin before returning
the adapter's token. An adapter that is busy may return `nothing`. If plan
release fails after submission, request cancellation before propagating the
error. If cancellation also fails, report both errors in a `CompositeException`.
"""
function submit!(backend::Backend, surface::Surface, frame::Frame; policy::RenderPolicy=RenderPolicy())
    plan = prepare(backend,frame;policy)
    item = nothing
    try
        try
            item = submit!(backend,surface,plan)
        finally
            close(plan)
        end
    catch failure
        if item !== nothing
            try
                cancel!(item)
            catch cancellation
                throw(CompositeException(Any[failure,cancellation]))
            end
        end
        rethrow()
    end
    return item
end
submit!(::Backend, ::Surface, ::PreparedFrame) = model_error(:unsupported,"backend must implement submission and retention")
Base.wait(::Submission) = model_error(:unsupported,"adapter must implement completion")
cancel!(::Submission) = model_error(:unsupported,"adapter must implement cancellation")
completed(::Submission) = model_error(:unsupported,"adapter must report completion")
present!(::Presenter, ::Submission) = model_error(:unsupported,"presenter must validate completion before acceptance")

"""
    portable_descriptor(value)

Describe retained data as portable scalars, tuples and typed field records
for debugging. Preserve sibling order and named tuple keys. Native handles,
non-finite numbers and mutable descriptors raise `ModelError`.
"""
function portable_descriptor(value)
    if portable_scalar(value)
        return value
    elseif portable_float(value)
        isfinite(value) || model_error(:invalid_input,"non-finite portable value")
        return value
    elseif value isa SceneNodes
        return Tuple(portable_descriptor(node) for node in value)
    elseif value isa Union{Tuple,NamedTuple}
        return map(portable_descriptor,value)
    elseif value isa PathData
        return (type=:PathData,fields=(Tuple(value._commands),value.has_curves,value.bounds))
    elseif value isa Union{Frame,SemanticNode,ResourceRecord,ResourceRef,ResourcePayload,
                           Transform2D,Color,PaintDescriptor,GradientStop,StrokeStyle,BoxBlur,
                          CapturedClip,DrawingState,SemanticOperation,PathCommand}
        value isa SemanticOperation && operation_kind(value)
        ismutabletype(typeof(value)) && model_error(:invalid_input,"mutable portable descriptor")
        fields = map(i -> portable_descriptor(getfield(value,i)),1:fieldcount(typeof(value)))
        return (type=Symbol(nameof(typeof(value))),fields=Tuple(fields))
    end
    model_error(:invalid_input,"native handle, closure or unsupported portable value")
end
