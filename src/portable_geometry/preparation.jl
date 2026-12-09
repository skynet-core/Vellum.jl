"""
    PreparedGeometry

Contours and conservative bounds in canvas units, together with the fill
rule and paint mapping. Stroke pieces use the union of all contours.
A geometry without points has no bounds.
"""
struct PreparedGeometry
    contours::Tuple{Vararg{Contour}}
    winding::Symbol
    union_pieces::Bool
    paint::PaintDescriptor
    canvas_to_paint::Transform2D
    bounds::Union{Nothing,NTuple{4,Float64}}
end

"""
    paint_mapping(paint::PaintDescriptor, transform)

Map canvas points to paint space. Reject a degenerate gradient axis,
mixed stop spaces or an unsupported paint.
"""
function paint_mapping(paint::PaintDescriptor,transform)
    paint isa Solid && return Transform2D()
    paint isa LinearGradient || model_error(:unsupported,"unsupported geometry paint")
    all(s -> s.color.space==first(paint.stops).color.space,paint.stops) ||
        model_error(:unsupported,"mixed gradient color spaces")
    distance(paint.start,paint.stop)>0 || model_error(:invalid_input,"invalid gradient axis")
    return inverse_transform(paint.space === :local ? transform*paint.transform : paint.transform)
end

"""
    MappedContours

Collect final contours in canvas units. Fills and expanded stroke polygons
share a reusable object-space point buffer for the duration of one lowering.
"""
struct MappedContours
    transform::Transform2D
    points::Vector{Point}
    contours::Vector{Contour}
end

"""
    finish_contour!(out::MappedContours, points, first_point, closed)

Map the completed contour in place before publishing its immutable points.
The native collector resets the buffer and starts each contour at index one.
"""
function finish_contour!(out::MappedContours, points::Vector{Point}, first_point::Int, closed::Bool)
    for i in eachindex(points)
        points[i] = mapped(out.transform, points[i])
    end
    return finish_contour!(out.contours, points, first_point, closed)
end

"""
    begin_polygon!(out::MappedContours)

Reuse the collector's empty point buffer for the next stroke polygon.
"""
begin_polygon!(out::MappedContours) = out.points

"""
    polygon_vertex!(out::MappedContours, piece, point, work)

Charge one stroke vertex and append its object-space coordinates.
"""
polygon_vertex!(::MappedContours, piece::Vector{Point}, point, work) = emit!(piece, point, work)

"""
    finish_polygon!(out::MappedContours, piece)

Publish a completed stroke polygon and reset its scratch buffer.
"""
finish_polygon!(out::MappedContours, piece::Vector{Point}) = finish_contour!(out, piece, 1, true)

"""
    prepared(out::MappedContours, paint, winding, union_pieces, padding, mapping)

Combine the bounds of the published contours and expand them by the mapped
object-space padding.
"""
function prepared(out::MappedContours,paint,winding,union_pieces,padding,mapping)
    xmin,ymin,xmax,ymax = Inf,Inf,-Inf,-Inf
    for contour in out.contours
        left,top,right,bottom = contour.bounds
        xmin,ymin = min(xmin,left),min(ymin,top)
        xmax,ymax = max(xmax,right),max(ymax,bottom)
    end
    bounds = if xmin==Inf
        nothing
    else
        a,b,c,d,_,_ = out.transform.coefficients
        px,py = logical((abs(a)+abs(c))*padding),logical((abs(b)+abs(d))*padding)
        (logical(xmin-px),logical(ymin-py),logical(xmax+px),logical(ymax+py))
    end
    return PreparedGeometry(Tuple(out.contours),winding,union_pieces,paint,mapping,bounds)
end

"""
    lower_fill(path::PathData, paint::PaintDescriptor; transform=Transform2D(), winding=:nonzero, tolerance=1/256, max_vertices=1_000_000)

Flatten and transform a filled path, keeping its winding rule. Tolerance
is in object units. Invalid geometry or exhausted work raises `ModelError`.
"""
function lower_fill(path::PathData,paint::PaintDescriptor; transform::Transform2D=Transform2D(),
                    winding::Symbol=:nonzero,tolerance::Real=1/256,max_vertices::Integer=1_000_000)
    option(winding,(:nonzero,:evenodd))
    tol = tolerance_value(tolerance)
    mapping = paint_mapping(paint,transform)
    out = MappedContours(transform,Point[],Contour[])
    walk_path!(out,out.points,path,tol,budget(max_vertices))
    return prepared(out,paint,winding,false,path.has_curves ? tol : 0.0,mapping)
end

"""
    lower_stroke(path::PathData, paint::PaintDescriptor, style::StrokeStyle=StrokeStyle(); transform=Transform2D(), tolerance=1/256, max_vertices=1_000_000)

Flatten, dash and expand the object-space stroke before transforming it.
The result contains filled pieces and conservative canvas bounds. Invalid
geometry or exhausted work raises `ModelError`.
"""
function lower_stroke(path::PathData,paint::PaintDescriptor,style::StrokeStyle=StrokeStyle();
                      transform::Transform2D=Transform2D(),tolerance::Real=1/256,
                      max_vertices::Integer=1_000_000)
    tol = tolerance_value(tolerance)
    mapping = paint_mapping(paint,transform)
    isempty(style.dashes) || logical(sum(style.dashes)) > 0 ||
        model_error(:invalid_input,"invalid dash period")
    style.width==0 || style.width/2>0 ||
        model_error(:resource_limit,"stroke half-width below representable precision")
    work = budget(max_vertices)
    contours = flatten_path(path,tol,work)
    pieces = MappedContours(transform,Point[],Contour[])
    if style.width > 0
        for contour in contours
            fragments = isempty(style.dashes) ? (contour,) : dashed(contour,style,work)
            for fragment in fragments
                expand!(pieces,fragment,style,tol,work)
            end
        end
    end
    padding = path.has_curves || style.cap===:round || style.join===:round ? tol : 0.0
    result = prepared(pieces,paint,:nonzero,true,padding,mapping)
    if path.has_curves && result.bounds !== nothing
        # Control hull plus maximum cap/miter reach also bounds the unflattened stroke.
        reach = logical(style.width/2*max(1,style.miter_limit,sqrt(2)))
        a,b,c,d,_,_ = transform.coefficients
        px,py = logical((abs(a)+abs(c))*reach),logical((abs(b)+abs(d))*reach)
        xmin,ymin,xmax,ymax = result.bounds
        for cmd in path._commands
            op = cmd.opcode
            op == Int32(5) && continue
            p = mapped(transform, cmd.a)
            xmin,ymin = min(xmin,logical(p[1]-px)),min(ymin,logical(p[2]-py))
            xmax,ymax = max(xmax,logical(p[1]+px)),max(ymax,logical(p[2]+py))
            if op >= Int32(3)
                p = mapped(transform, cmd.b)
                xmin,ymin = min(xmin,logical(p[1]-px)),min(ymin,logical(p[2]-py))
                xmax,ymax = max(xmax,logical(p[1]+px)),max(ymax,logical(p[2]+py))
                if op == Int32(4)
                    p = mapped(transform, cmd.c)
                    xmin,ymin = min(xmin,logical(p[1]-px)),min(ymin,logical(p[2]-py))
                    xmax,ymax = max(xmax,logical(p[1]+px)),max(ymax,logical(p[2]+py))
                end
            end
        end
        result = PreparedGeometry(result.contours,result.winding,true,paint,mapping,(xmin,ymin,xmax,ymax))
    end
    return result
end

"""
    lower_geometry(op::FillPath; kwargs...)

Prepare a fill using its captured paint, winding and transform.
"""
lower_geometry(op::FillPath; kwargs...) = lower_fill(op.path,op.state.fill;
    transform=op.state.transform,winding=op.winding,kwargs...)
"""
    lower_geometry(op::StrokePath; kwargs...)

Prepare a stroke using its captured paint, style and transform.
"""
lower_geometry(op::StrokePath; kwargs...) = lower_stroke(op.path,op.state.stroke,
    op.state.stroke_style;transform=op.state.transform,kwargs...)
"""
    geometry_bounds(geometry::PreparedGeometry)

Return conservative canvas bounds as `(xmin, ymin, xmax, ymax)` or
`nothing` when the geometry is empty.
"""
geometry_bounds(geometry::PreparedGeometry) = geometry.bounds

"""
    ORIENTATION_WORDS

Number of 64-bit words in the exact signed orientation accumulator.
"""
const ORIENTATION_WORDS=67 # 4288 two's-complement bits; |determinant| < 2^4199.
# Includes conservative scalar/call-state storage; see the liveness table in the geometry reference.
"""
    ORIENTATION_STATE_BYTES

Reserved bytes for the exact predicate's scalar and call state.
"""
const ORIENTATION_STATE_BYTES=1024
"""
    ORIENTATION_BYTES

Total reserved byte cost of one exact orientation workspace.
"""
const ORIENTATION_BYTES=ORIENTATION_WORDS*sizeof(UInt64)+ORIENTATION_STATE_BYTES
"""
    ORIENTATION_PRIMITIVE_BOUND

Conservative primitive work charge for one exact orientation predicate.
"""
const ORIENTATION_PRIMITIVE_BOUND=32768
"""
    orientation_workspace()

Allocate a reusable zeroed accumulator for exact orientation.
"""
orientation_workspace()=zeros(UInt64,ORIENTATION_WORDS)
"""
    RenderCancelled

Signal a cancellation observed during geometry evaluation.
"""
struct RenderCancelled <: Exception end
"""
    orientation_cancel(token)

Raise `RenderCancelled` when the caller's optional cancellation flag is set.
"""
orientation_cancel(token)=token!==nothing && token.requested[] ? throw(RenderCancelled()) : nothing

"""
    orientation_parts(x::Float64)

Split a finite coordinate into its binary significand, exponent offset
and sign for integer accumulation.
"""
@inline function orientation_parts(x::Float64)
    bits=reinterpret(UInt64,x)
    exponent=Int((bits>>52)&0x7ff)
    fraction=bits&0x000fffffffffffff
    (exponent==0 ? fraction : fraction|0x0010000000000000,
     exponent==0 ? 0 : exponent-1,bits>>63!=0)
end

"""
    orientation_product!(words, a, b, subtract)

Accumulate the exact signed product of two binary64 coordinates into
the word buffer. The caller chooses whether to subtract the product.
"""
function orientation_product!(words,a,b,subtract)
    am,ae,an=orientation_parts(a)
    bm,be,bn=orientation_parts(b)
    product=UInt128(am)*bm
    product==0 && return nothing
    word,offset=divrem(ae+be,64)
    lo,hi=UInt64(product&typemax(UInt64)),UInt64(product>>64)
    p0=lo<<offset
    p1=offset==0 ? hi : (hi<<offset)|(lo>>(64-offset))
    p2=offset==0 ? UInt64(0) : hi>>(64-offset)
    negative=xor(xor(an,bn),subtract)
    carry=UInt64(0)
    for i in word+1:ORIENTATION_WORDS
        part=i==word+1 ? p0 : i==word+2 ? p1 : i==word+3 ? p2 : UInt64(0)
        current=UInt128(words[i])
        if negative
            amount=UInt128(part)+carry
            words[i]=UInt64((current-amount)&typemax(UInt64))
            carry=UInt64(current<amount)
        else
            total=current+part+carry
            words[i]=UInt64(total&typemax(UInt64))
            carry=UInt64(total>>64)
        end
        i>=word+3 && carry==0 && break
    end
    nothing
end

"""
    orientation_exact(a, b, p, words=orientation_workspace())

Reset the integer workspace and evaluate the determinant sign of
`a → b` and `a → p` exactly for finite Float64 points.
"""
function orientation_exact(a,b,p,words=orientation_workspace())
    length(words)==ORIENTATION_WORDS || model_error(:invalid_state,"invalid orientation workspace")
    fill!(words,0)
    # Expanded determinant cancels ax*ay; every remaining product has <=106 bits.
    orientation_product!(words,b[1],p[2],false)
    orientation_product!(words,b[1],a[2],true)
    orientation_product!(words,a[1],p[2],true)
    orientation_product!(words,b[2],p[1],true)
    orientation_product!(words,b[2],a[1],false)
    orientation_product!(words,a[2],p[1],false)
    words[end]>>63!=0 && return -1
    any(!iszero,words) ? 1 : 0
end

# `nothing` means the floating-point sign is uncertified, never "on the edge".
"""
    orientation_filter(a, b, p)

Certify the orientation sign with range and rounding-error bounds.
Return `nothing` when the exact fallback is needed.
"""
@inline function orientation_filter(a,b,p)
    Base.JLOptions().fast_math==1 && return nothing
    if a[1]==b[1]
        return -((b[2]>a[2])-(b[2]<a[2]))*((p[1]>a[1])-(p[1]<a[1]))
    elseif a[2]==b[2]
        return ((b[1]>a[1])-(b[1]<a[1]))*((p[2]>a[2])-(p[2]<a[2]))
    end
    dx,dy=b[1]-a[1],b[2]-a[2]
    px,py=p[1]-a[1],p[2]-a[2]
    # Guard normal products, error bound and all intermediates against range loss.
    all(v->v==0 || 0x1p-450<=abs(v)<=0x1p450,(dx,dy,px,py)) || return nothing
    left,right=dx*py,dy*px
    determinant=left-right
    # Each product has three roundings; 32u dominates their propagated error
    # and the final subtraction (u=2^-53), with normal, non-overflowing arithmetic.
    bound=0x1p-48*(abs(left)+abs(right))
    abs(determinant)>bound ? (determinant>0 ? 1 : -1) : nothing
end

"""
    orientation_sign(a, b, p, workspace=nothing, token=nothing)

Return the exact sign of the oriented triangle. Reuse the supplied
workspace on fallback and check the optional cancellation flag.
"""
@inline function orientation_sign(a,b,p,workspace=nothing,token=nothing)
    orientation_cancel(token)
    result=orientation_filter(a,b,p)
    result===nothing || return result
    orientation_cancel(token)
    workspace===nothing && (workspace=orientation_workspace())
    result=orientation_exact(a,b,p,workspace)
    orientation_cancel(token)
    result
end

"""
    winding_workspace(contour, point, workspace, token)

Count signed ray crossings at a canvas point. Return the count and the
workspace allocated or reused by exact predicates.
"""
function winding_workspace(contour,point,workspace,token)
    orientation_cancel(token)
    result = 0
    points = contour.points
    for i in eachindex(points)
        (i-1)%256==0 && orientation_cancel(token)
        a,b = points[i],points[mod1(i+1,length(points))]
        direction=a[2]<=point[2]<b[2] ? 1 : b[2]<=point[2]<a[2] ? -1 : 0
        direction==0 && continue
        side=orientation_filter(a,b,point)
        if side===nothing
            orientation_cancel(token)
            workspace===nothing && (workspace=orientation_workspace())
            side=orientation_exact(a,b,point,workspace)
            orientation_cancel(token)
        end
        side*direction>0 && (result+=direction)
    end
    return result,workspace
end
"""
    winding_at(contour, point)

Return the signed ray-crossing count for one contour at a canvas point.
"""
winding_at(contour,point)=first(winding_workspace(contour,point,nothing,nothing))

"""
    contains(geometry::PreparedGeometry, point::Tuple{Real,Real}, workspace=nothing, token=nothing)

Test a canvas point with the geometry's winding rule or union of pieces.
The caller may supply a reusable accumulator and cancellation token.
"""
function contains(geometry::PreparedGeometry,point::Tuple{Real,Real},workspace=nothing,token=nothing)
    p = map(logical,point)
    winding=0
    orientation_cancel(token)
    for contour in geometry.contours
        orientation_cancel(token)
        contribution,workspace=winding_workspace(contour,p,workspace,token)
        geometry.union_pieces && contribution!=0 && return true
        winding+=contribution
    end
    geometry.union_pieces && return false
    return geometry.winding === :nonzero ? winding!=0 : isodd(winding)
end

"""
    premultiplied(color)

Return the color's premultiplied red, green, blue and alpha channels.
"""
premultiplied(color) = (color.channels[1]*color.channels[4],
    color.channels[2]*color.channels[4],color.channels[3]*color.channels[4],color.channels[4])

"""
    paint_color(geometry::PreparedGeometry, point::Tuple{Real,Real})

Evaluate the solid color or interpolate the gradient at a canvas point.
Return premultiplied channels and clamp the gradient to its endpoint stops.
"""
function paint_color(geometry::PreparedGeometry,point::Tuple{Real,Real})
    p = map(logical,point)
    paint = geometry.paint
    paint isa Solid && return premultiplied(paint.color)
    q = mapped(geometry.canvas_to_paint,p)
    axis = sub(paint.stop,paint.start)
    length = logical(hypot(axis...))
    length > 0 || model_error(:invalid_input,"invalid gradient axis")
    unit = divide(axis,length)
    delta = sub(q,paint.start)
    t = clamp(logical((delta[1]*unit[1]+delta[2]*unit[2])/length),0,1)
    stops = paint.stops
    right = findfirst(s -> s.position>t,stops)
    right === nothing && return premultiplied(last(stops).color)
    right == 1 && return premultiplied(first(stops).color)
    left = stops[right-1]
    next = stops[right]
    weight = (t-left.position)/(next.position-left.position)
    a,b = premultiplied(left.color),premultiplied(next.color)
    return ntuple(i -> a[i]*(1-weight)+b[i]*weight,4)
end

"""
    rebase(geometry::PreparedGeometry, origin::Tuple{Real,Real}; max_error=1/256)

Subtract a canvas origin before narrowing vertices to Float32. Check
finite output and the maximum absolute coordinate error in canvas units.
"""
function rebase(geometry::PreparedGeometry,origin::Tuple{Real,Real};max_error::Real=1/256)
    offset = map(logical,origin)
    limit = tolerance_value(max_error)
    contours = Tuple[]
    for contour in geometry.contours
        points = NTuple{2,Float32}[]
        for p in contour.points
            rebased = sub(p,offset)
            values = map(Float32,rebased)
            all(isfinite,values) || model_error(:invalid_input,"rebased coordinates exceed Float32")
            all(i -> abs(Float64(values[i])-rebased[i])<=limit,1:2) ||
                model_error(:unsupported,"Float32 rebasing exceeds precision policy")
            push!(points,values)
        end
        push!(contours,Tuple(points))
    end
    return Tuple(contours)
end
