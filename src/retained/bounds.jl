"""
    SceneBounds

Logical bounds in `(xmin,ymin,xmax,ymax)` order.
"""
const SceneBounds = NTuple{4,Float64}

"""
    ALL_BOUNDS

An unbounded logical extent used when coverage depends on a renderer.
"""
const ALL_BOUNDS = (-Inf,-Inf,Inf,Inf)

"""
    union_bounds(a, b)

Return the smallest extent containing two logical bounds. `nothing` is empty.
"""
function union_bounds(a, b)
    a === nothing && return b
    b === nothing && return a
    return (min(a[1],b[1]),min(a[2],b[2]),max(a[3],b[3]),max(a[4],b[4]))
end
"""
    expand_bounds(box, x, y=x)

Expand both sides of each axis by `x` and `y` logical units. An empty extent
returns `nothing`.
"""
function expand_bounds(box, x, y=x)
    box === nothing && return nothing
    return (box[1]-x,box[2]-y,box[3]+x,box[4]+y)
end
"""
    shift_bounds(box, ox, oy)

Translate finite bounds edges by `(ox, oy)` while preserving unbounded (`±Inf`)
sentinels used when geometry depends on a renderer.
"""
function shift_bounds(box, ox, oy)
    box === nothing && return nothing
    (ox == 0.0 && oy == 0.0) && return box
    logical(ox); logical(oy)
    return (isfinite(box[1]) ? logical(box[1]+ox) : box[1],
            isfinite(box[2]) ? logical(box[2]+oy) : box[2],
            isfinite(box[3]) ? logical(box[3]+ox) : box[3],
            isfinite(box[4]) ? logical(box[4]+oy) : box[4])
end
"""
    intersects_bounds(a, b)

Test two logical extents for overlap, including shared edges and vertices.
Empty extents never overlap.
"""
function intersects_bounds(a, b)
    return a !== nothing && b !== nothing &&
        a[1] <= b[3] && b[1] <= a[3] && a[2] <= b[4] && b[2] <= a[4]
end

"""
    path_bounds(path::PathData, transform::Transform2D)

Bound the transformed path endpoints and control points in logical units.
Return `nothing` for an empty path. Transformed coordinates outside finite
range raise `ModelError(:size_overflow)`.
"""
function path_bounds(path::PathData, transform::Transform2D)
    local_bounds = path.bounds
    local_bounds === nothing && return nothing
    a,b,c,d,e,f = transform.coefficients
    if b == 0.0 && c == 0.0
        xmin,ymin,xmax,ymax = local_bounds
        x0,x1 = a*xmin+e,a*xmax+e
        y0,y1 = d*ymin+f,d*ymax+f
        isfinite(x0) && isfinite(x1) && isfinite(y0) && isfinite(y1) ||
            model_error(:size_overflow,"transformed bounds overflow")
        return (min(x0,x1),min(y0,y1),max(x0,x1),max(y0,y1))
    end
    acc = BoundsAccumulator()
    for cmd in path._commands
        accumulate_bounds!(acc,a,b,c,d,e,f,cmd)
    end
    return acc.xmin == Inf ? nothing : (acc.xmin,acc.ymin,acc.xmax,acc.ymax)
end

"""Running extent of transformed points. Mutable so the per-command loop allocates nothing."""
mutable struct BoundsAccumulator
    xmin::Float64
    ymin::Float64
    xmax::Float64
    ymax::Float64
end
BoundsAccumulator() = BoundsAccumulator(Inf,Inf,-Inf,-Inf)

@inline function accumulate_point!(acc::BoundsAccumulator,a,b,c,d,e,f,pt::Point)
    x,y = pt[1],pt[2]
    px = a*x+c*y+e
    py = b*x+d*y+f
    isfinite(px) && isfinite(py) || model_error(:size_overflow,"transformed bounds overflow")
    acc.xmin = min(acc.xmin,px); acc.ymin = min(acc.ymin,py)
    acc.xmax = max(acc.xmax,px); acc.ymax = max(acc.ymax,py)
    return nothing
end

@inline function accumulate_bounds!(acc::BoundsAccumulator,a,b,c,d,e,f,cmd::PathCommand)
    opcode = cmd.opcode
    opcode == Int32(5) && return nothing
    accumulate_point!(acc,a,b,c,d,e,f,cmd.a)
    if opcode >= Int32(3)
        accumulate_point!(acc,a,b,c,d,e,f,cmd.b)
        opcode == Int32(4) && accumulate_point!(acc,a,b,c,d,e,f,cmd.c)
    end
    return nothing
end

@inline function rect_bounds(rect::NTuple{4,Float64}, transform::Transform2D)
    x,y,w,h = rect
    x2,y2 = logical(x+w),logical(y+h)
    a,b,c,d,e,f = transform.coefficients
    if b == 0.0 && c == 0.0
        px0,py0 = a*x+e, d*y+f
        px1,py1 = a*x2+e, d*y2+f
        isfinite(px0) && isfinite(py0) && isfinite(px1) && isfinite(py1) ||
            model_error(:size_overflow,"transformed bounds overflow")
        return (min(px0,px1),min(py0,py1),max(px0,px1),max(py0,py1))
    end
    acc = BoundsAccumulator()
    accumulate_point!(acc,a,b,c,d,e,f,(x,y))
    accumulate_point!(acc,a,b,c,d,e,f,(x2,y))
    accumulate_point!(acc,a,b,c,d,e,f,(x2,y2))
    accumulate_point!(acc,a,b,c,d,e,f,(x,y2))
    return (acc.xmin,acc.ymin,acc.xmax,acc.ymax)
end

"""
    accumulate_bounds!(acc, a, b, c, d, e, f, coordinates)

Fold each transformed `(x, y)` pair of one command's coordinates into `acc`. Records
hold finite `Float64` values, so this specializes on the tuple and indexes it
without boxing. Other element types take the generic method, which converts and
validates through `logical` like `map_point`.
"""
function accumulate_bounds!(acc::BoundsAccumulator,a,b,c,d,e,f,coordinates::NTuple{N,Float64}) where N
    for i in 1:2:N-1
        x = coordinates[i]
        y = coordinates[i+1]
        px = a*x+c*y+e
        py = b*x+d*y+f
        isfinite(px) && isfinite(py) || model_error(:size_overflow,"transformed bounds overflow")
        acc.xmin = min(acc.xmin,px); acc.ymin = min(acc.ymin,py)
        acc.xmax = max(acc.xmax,px); acc.ymax = max(acc.ymax,py)
    end
    return nothing
end
function accumulate_bounds!(acc::BoundsAccumulator,a,b,c,d,e,f,coordinates::Tuple)
    for i in 1:2:length(coordinates)-1
        x,y = logical(coordinates[i]),logical(coordinates[i+1])
        px = a*x+c*y+e
        py = b*x+d*y+f
        isfinite(px) && isfinite(py) || model_error(:size_overflow,"transformed bounds overflow")
        acc.xmin = min(acc.xmin,px); acc.ymin = min(acc.ymin,py)
        acc.xmax = max(acc.xmax,px); acc.ymax = max(acc.ymax,py)
    end
    return nothing
end

"""
    operation_bounds(operation::SemanticOperation)

Return conservative logical coverage, including the stroke reach and filter
radii where applicable. Use `ALL_BOUNDS` for operations that require provider
geometry. Invalid transformed bounds propagate as `ModelError`.
"""
function operation_bounds(operation::SemanticOperation)
    if operation isa CompositeGroup
        box = nothing
        if operation.nodes isa SceneNodes
            box = tree_bounds(operation.nodes.root)
        else
            for child in operation.nodes
                box = union_bounds(box,operation_bounds(child.operation))
            end
        end
        box = shift_bounds(box,operation.offset[1],operation.offset[2])
        for clip in operation.clips
            clipbox = path_bounds(clip.path,clip.transform)
            if clipbox === nothing
                box = nothing
                break
            elseif box !== nothing
                box = (max(box[1],clipbox[1]),max(box[2],clipbox[2]),
                       min(box[3],clipbox[3]),min(box[4],clipbox[4]))
                (box[1] <= box[3] && box[2] <= box[4]) || (box = nothing; break)
            end
        end
        effect = operation.effect
        return effect === nothing ? box : expand_bounds(box,effect.radius_x,effect.radius_y)
    elseif operation isa Union{FillPath,StrokePath}
        box = path_bounds(operation.path,operation.state.transform)
        if operation isa StrokePath
            style = operation.state.stroke_style
            reach = logical(style.width/2*max(1,sqrt(2),style.miter_limit))
            a,b,c,d,_,_ = operation.state.transform.coefficients
            box = expand_bounds(box,logical((abs(a)+abs(c))*reach),logical((abs(b)+abs(d))*reach))
        end
        return box
    elseif operation isa Union{ImageRegion,SurfaceRegion,ClearRegion}
        rect = operation isa ClearRegion ? operation.rectangle : operation.destination
        return rect_bounds(rect,operation.state.transform)
    end
    # Text and extension operations need provider bounds before they can narrow damage.
    return ALL_BOUNDS
end

"""
    support_depth(operation::SemanticOperation)

Count the maximum physical pixel pads along a path through the operation,
including the pad for a primitive and each enclosing filter.
"""
function support_depth(operation::SemanticOperation)
    operation isa CompositeGroup || return 1
    depth = operation.nodes isa SceneNodes ? tree_support(operation.nodes.root) :
        maximum((support_depth(n.operation) for n in operation.nodes);init=0)
    isempty(operation.clips) || (depth = max(1,depth))
    return depth + (operation.effect === nothing ? 0 : 1)
end

"""
    physical_padding(scale)

Convert two positive physical pixels per logical unit scales to the logical
width and height of one physical pixel. Invalid scales raise `ModelError`.
"""
function physical_padding(scale)
    x,y = map(logical,scale)
    x > 0 && y > 0 || model_error(:invalid_input,"pixel scale must be positive")
    return (logical(1/x),logical(1/y))
end
"""
    raster_bounds(node::SemanticNode, scale=(1,1))

Compute a node's logical coverage with the pixel padding required at `scale`.
Return `nothing` for empty coverage. Invalid geometry or scale propagates as
`ModelError`.
"""
function raster_bounds(node::SemanticNode, scale=(1,1))
    x,y = physical_padding(scale)
    depth = support_depth(node.operation)
    return expand_bounds(operation_bounds(node.operation),x*depth,y*depth)
end
