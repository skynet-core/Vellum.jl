"""
    PortableGeometry

Prepare drawing geometry with renderer-independent vertex and precision limits.
"""
module PortableGeometry
using ..Vellum: PathData, Transform2D, StrokeStyle, PaintDescriptor, Solid,
    LinearGradient, Color, FillPath, StrokePath, logical, option, model_error,
    Point, PathCommand, path_command

export flatten, lower_fill, lower_stroke, lower_geometry, contains, paint_color,
    geometry_bounds, rebase, inverse_transform, PreparedGeometry, Contour

"""
    add(a, b)

Add two points componentwise and require finite result coordinates.
"""
add(a,b) = (logical(a[1]+b[1]),logical(a[2]+b[2]))
"""
    sub(a, b)

Return the finite displacement from `b` to `a`.
"""
sub(a,b) = (logical(a[1]-b[1]),logical(a[2]-b[2]))
"""
    mul(a, s)

Scale each component of a point by `s`, checking the resulting range.
"""
mul(a,s) = (logical(a[1]*s),logical(a[2]*s))
"""
    divide(a, s)

Divide a point by `s` and reject nonfinite results.
"""
divide(a,s) = (logical(a[1]/s),logical(a[2]/s))
"""
    cross(a, b)

Return the finite signed determinant of two planar vectors.
"""
cross(a,b) = logical(a[1]*b[2]-a[2]*b[1])
"""
    distance(a, b)

Return the Euclidean distance in the points' coordinate units.
"""
distance(a,b) = logical(hypot(sub(a,b)...))
"""
    mid(a, b)

Return the coordinate midpoint by halving each operand before addition.
"""
mid(a,b) = (a[1]/2+b[1]/2,a[2]/2+b[2]/2)

"""
    Contour

Immutable points with their closure flag and exact axis-aligned bounds.
An empty contour uses infinite sentinels for its extrema.
"""
struct Contour
    points::Tuple{Vararg{Point}}
    closed::Bool
    bounds::NTuple{4,Float64}
    """
        Contour(points::Tuple{Vararg{Point}}, closed::Bool)

    Construct a contour and compute its bounds in the same coordinate units.
    """
    function Contour(points::Tuple{Vararg{Point}},closed::Bool)
        @nospecialize points
        xmin,ymin,xmax,ymax = Inf,Inf,-Inf,-Inf
        for (x,y) in points
            xmin,ymin = min(xmin,x),min(ymin,y)
            xmax,ymax = max(xmax,x),max(ymax,y)
        end
        new(points,closed,(xmin,ymin,xmax,ymax))
    end
end

"""
    Contour(points, closed)

Convert compatible coordinates and flag values to the contour storage types.
"""
Contour(points,closed) = Contour(convert(Tuple{Vararg{Point}},points),convert(Bool,closed))

"""
    Budget

Remaining vertex count shared by flattening and stroke expansion.
"""
mutable struct Budget
    remaining::Int
end
"""
    budget(limit::Integer)

Create a counter from a positive limit that fits in `Int`.
"""
function budget(limit::Integer)
    0 < limit <= typemax(Int) || model_error(:invalid_input,"invalid vertex budget")
    return Budget(Int(limit))
end
"""
    emit!(points, p, work)

Charge one vertex and append it to the destination buffer. Exhaustion
raises before changing the buffer.
"""
function emit!(points, p, work)
    work.remaining > 0 || model_error(:resource_limit,"geometry vertex budget exhausted")
    work.remaining -= 1
    push!(points,p)
end
"""
    tolerance_value(value::Real)

Convert a positive finite geometry tolerance to Float64.
"""
function tolerance_value(value::Real)
    result = logical(value)
    result > 0 || model_error(:invalid_input,"tolerance must be positive")
    return result
end
"""
    mapped(t::Transform2D, p)

Transform a point by `t` and check the range of both coordinates.
"""
function mapped(t::Transform2D,p)
    a,b,c,d,e,f = t.coefficients
    return (logical(a*p[1]+c*p[2]+e),logical(b*p[1]+d*p[2]+f))
end
"""
    inverse_transform(t::Transform2D)

Invert the affine transform. A singular or nonfinite inverse raises
`ModelError`.
"""
function inverse_transform(t::Transform2D)
    a,b,c,d,e,f = t.coefficients
    det = logical(a*d-b*c)
    det != 0 || model_error(:invalid_input,"singular inverse")
    return Transform2D(d/det,-b/det,-c/det,a/det,
        (c*f-d*e)/det,(b*e-a*f)/det)
end

include("portable_geometry/paths.jl")
include("portable_geometry/strokes.jl")
include("portable_geometry/preparation.jl")
end
