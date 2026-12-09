# ---------- geometry ----------
# This toolchain shadows Base arithmetic instead of extending it when an
# operator is defined locally (the reason `*` is imported at the top of the
# module), so import the Base generics whose methods are added here.
# `|`, `&` and `transpose` are Base globals in this build (bitwise ops and
# linear algebra); importing extends their shared generic instead of creating
# an ambiguous same-named local one. `&` needs the qualified form in a
# `function` definition because infix `&(...)` parses as address-of.
import Base: +, -, /, transpose, length, ==, |
import StaticArrays

# ---- Vec2 (vmath GVec2[float32]) ----

"""
    Vec2

Store a two-dimensional vector as two `Float32` coordinates, `x` and `y`.
Real arguments are converted to `Float32`. `Vec2()` creates the zero vector.
"""
struct Vec2
    x::Float32
    y::Float32
end

"""
    Vec2()

Construct a vector whose two components are zero.
"""
Vec2() = Vec2(Float32(0), Float32(0))

"""
    Vec2(x::Real, y::Real)

Construct a two-dimensional vector, converting both coordinates to `Float32`.
Conversion errors propagate.
"""
Vec2(x::Real, y::Real) = Vec2(Float32(x), Float32(y))

"""
    +(a::Vec2, b::Vec2)

Add the corresponding vector components.
"""
function +(a::Vec2, b::Vec2)
    return Vec2(a.x + b.x, a.y + b.y)
end

"""
    +(a::Vec2, s::Float32)

Add the scalar to both vector components.
"""
function +(a::Vec2, s::Float32)
    return Vec2(a.x + s, a.y + s)
end

"""
    +(s::Float32, a::Vec2)

Add the scalar to both vector components.
"""
function +(s::Float32, a::Vec2)
    return Vec2(s + a.x, s + a.y)
end

"""
    -(a::Vec2, b::Vec2)

Subtract the corresponding components of `b` from `a`.
"""
function -(a::Vec2, b::Vec2)
    return Vec2(a.x - b.x, a.y - b.y)
end

"""
    -(a::Vec2, s::Float32)

Subtract the scalar from both vector components.
"""
function -(a::Vec2, s::Float32)
    return Vec2(a.x - s, a.y - s)
end

"""
    -(s::Float32, a::Vec2)

Subtract each vector component from the scalar.
"""
function -(s::Float32, a::Vec2)
    return Vec2(s - a.x, s - a.y)
end

"""
    -(a::Vec2)

Negate both vector components.
"""
function -(a::Vec2)
    return Vec2(-a.x, -a.y)
end

"""
    *(a::Vec2, s::Float32)

Scale both vector components by `s`.
"""
function *(a::Vec2, s::Float32)
    return Vec2(a.x * s, a.y * s)
end

"""
    *(s::Float32, a::Vec2)

Scale both vector components by `s`.
"""
function *(s::Float32, a::Vec2)
    return Vec2(s * a.x, s * a.y)
end

"""
    /(a::Vec2, s::Float32)

Divide both vector components by `s` using Float32 division.
"""
function /(a::Vec2, s::Float32)
    return Vec2(a.x / s, a.y / s)
end

"""
    /(s::Float32, a::Vec2)

Divide `s` by each vector component using Float32 division.
"""
function /(s::Float32, a::Vec2)
    return Vec2(s / a.x, s / a.y)
end

"""
    ==(a::Vec2, b::Vec2)

Return whether both corresponding components are equal.
"""
function ==(a::Vec2, b::Vec2)
    return a.x == b.x && a.y == b.y
end

"""
    dot(a::Vec2, b::Vec2)

Return the Float32 sum of the two component products.
"""
function dot(a::Vec2, b::Vec2)
    return a.x * b.x + a.y * b.y
end

"""
    length(v::Vec2)

Return the Euclidean magnitude as `Float32`. Widen the calculation when the
squared length overflows or falls below the normal `Float32` range.
`LinearAlgebra.norm` uses the same magnitude.
"""
function length(v::Vec2)
    squared = lengthSq(v)
    if isinf(squared) || squared < floatmin(Float32)
        return Float32(_wide_vec2_length(v))
    end
    return sqrt(squared)
end

"""
    lengthSq(v::Vec2)

Return the sum of the two squared components using Float32 arithmetic.
Extreme components can overflow or underflow the squared result.
"""
function lengthSq(v::Vec2)
    return v.x * v.x + v.y * v.y
end

"""
    _wide_vec2_length(v::Vec2)

Compute the magnitude in Float64, whose exponent range accommodates the
squared components of any finite Float32 vector.
"""
function _wide_vec2_length(v::Vec2)
    x,y = Float64(v.x),Float64(v.y)
    return sqrt(x*x+y*y)
end

"""
    normalize(v::Vec2)

Return the unit direction of a nonzero finite vector. Use Float64 arithmetic
for extreme values to preserve direction across Float32 range.
A zero vector yields two `NaN` components.
"""
function normalize(v::Vec2)
    squared = lengthSq(v)
    if isinf(squared) || squared < floatmin(Float32)
        magnitude = _wide_vec2_length(v)
        return Vec2(Float64(v.x)/magnitude,Float64(v.y)/magnitude)
    end
    return v / sqrt(squared)
end

"""
    LinearAlgebra.norm(v::Vec2)

Return the Euclidean magnitude through the standard-library norm API.
"""
LinearAlgebra.norm(v::Vec2) = length(v)

"""
    perpendicular(v::Vec2)

Return `(-y,x)`, the vector rotated 90 degrees counterclockwise.
"""
perpendicular(v::Vec2) = Vec2(-v.y, v.x)

# ---- Rect and friends (bumpy) ----

"""
    Rect

An origin `(x,y)` and signed size `(w,h)` stored as Float32 coordinates.
"""
struct Rect
    x::Float32
    y::Float32
    w::Float32
    h::Float32
end

"""
    rect(x::Float32, y::Float32, w::Float32, h::Float32)

Construct a rectangle with the supplied origin and signed size.
"""
rect(x::Float32, y::Float32, w::Float32, h::Float32) = Rect(x, y, w, h)

"""
    rect(pos::Vec2, size::Vec2)

Construct a rectangle from its origin and size vectors.
"""
rect(pos::Vec2, size::Vec2) = Rect(pos.x, pos.y, size.x, size.y)

"""
    rect(x::Real, y::Real, w::Real, h::Real)

Construct a rectangle after conversion of all four coordinates to `Float32`.
"""
rect(x::Real, y::Real, w::Real, h::Real) =
    Rect(Float32(x), Float32(y), Float32(w), Float32(h))

"""
    xy(r::Rect)

Return the rectangle's origin as a vector.
"""
xy(r::Rect) = Vec2(r.x, r.y)

"""
    wh(r::Rect)

Return the rectangle's signed width and height as a vector.
"""
wh(r::Rect) = Vec2(r.w, r.h)

"""
    left(r::Rect)

Return the x coordinate of the origin.
"""
left(r::Rect) = r.x

"""
    top(r::Rect)

Return the y coordinate of the origin.
"""
top(r::Rect) = r.y

"""
    right(r::Rect)

Return the x coordinate of the origin plus the signed width.
"""
right(r::Rect) = r.x + r.w

"""
    bottom(r::Rect)

Return the y coordinate of the origin plus the signed height.
"""
bottom(r::Rect) = r.y + r.h

"""
    *(r::Rect, s::Float32)

Multiply both the origin and the signed size by `s`.
"""
*(r::Rect, s::Float32) = Rect(r.x * s, r.y * s, r.w * s, r.h * s)

"""
    /(r::Rect, s::Float32)

Divide both the origin and the signed size by `s`.
"""
/(r::Rect, s::Float32) = Rect(r.x / s, r.y / s, r.w / s, r.h / s)

"""
    +(a::Rect, b::Rect)

Translate `a` by the origin of `b` and preserve the size of `a`.
"""
+(a::Rect, b::Rect) = Rect(a.x + b.x, a.y + b.y, a.w, a.h)

"""
    |(a::Rect, b::Rect)

Return the axis-aligned bounds that enclose two nonnegative rectangles.
"""
function |(a::Rect, b::Rect)
    x = min(a.x, b.x)
    y = min(a.y, b.y)
    return Rect(x, y, max(a.x + a.w, b.x + b.w) - x,
        max(a.y + a.h, b.y + b.h) - y)
end

"""
    Base.:&(a::Rect, b::Rect)

Intersect the rectangles using their stored edges. Touching or disjoint
rectangles produce a zero or negative dimension on the separated axis.
"""
function Base.:&(a::Rect, b::Rect)
    x = max(a.x, b.x)
    y = max(a.y, b.y)
    return Rect(x, y, min(a.x + a.w, b.x + b.w) - x,
        min(a.y + a.h, b.y + b.h) - y)
end

"""
    Circle

Store a center point and a radius in the same drawing units.
"""
struct Circle
    pos::Vec2
    radius::Float32
end

"""
    circle(pos::Vec2, radius::Float32)

Construct a circle with the given center and radius.
"""
circle(pos::Vec2, radius::Float32) = Circle(pos, radius)

"""
    circle(pos::Vec2, radius::Real)

Construct a circle after converting the radius to `Float32`.
"""
circle(pos::Vec2, radius::Real) = Circle(pos, Float32(radius))

"""
    Segment

Store the start and end points of a finite line segment.
"""
struct Segment
    at::Vec2
    to::Vec2
end

"""
    segment(at::Vec2, to::Vec2)

Construct a finite segment in start-to-end order.
"""
segment(at::Vec2, to::Vec2) = Segment(at, to)

"""
    Line

Store two points defining a line for clipping and intersection operations.
"""
struct Line
    a::Vec2
    b::Vec2
end

"""
    line(a::Vec2, b::Vec2)

Construct a line from the supplied point pair.
"""
line(a::Vec2, b::Vec2) = Line(a, b)

"""
    Polygon

A mutable vector of polygon vertices in traversal order.
"""
const Polygon = Vector{Vec2}

# ---- Mat3 (vmath GMat3[float32]) ----

"""
    Mat3

Store an affine 3 × 3 matrix. The `data` tuple contains its columns in
order. Read an element as `m[column, row]` with indices from 1 through 3.
The constructor stores the supplied coefficients, including nonfinite
values. Use `mat3()`, `translate`, `scale`, or `rotate` to build a transform.
"""
struct Mat3
    data::NTuple{9,Float32}
end

"""
    Base.getindex(m::Mat3, i::Int, j::Int)

Return the element at column `i` and row `j`, with indices from 1 to 3.
The x translation is at `m[3,1]`. Invalid indices raise `BoundsError`.
"""
function Base.getindex(m::Mat3, i::Int, j::Int)
    (1 <= i <= 3 && 1 <= j <= 3) ||
        throw(BoundsError("Mat3 index ($i, $j) outside 1..3"))
    return m.data[(i - 1) * 3 + j]
end

"""
    ==(a::Mat3, b::Mat3)

Test the corresponding matrix coefficients for equality.
"""
function ==(a::Mat3, b::Mat3)
    return a.data == b.data
end

"""
    mat3()

Return the identity transform.
"""
mat3() = Mat3(
    (Float32(1), Float32(0), Float32(0),
     Float32(0), Float32(1), Float32(0),
     Float32(0), Float32(0), Float32(1)))

"""
    translate(v::Vec2)

Build a transform that offsets points by `v` in drawing units.
"""
function translate(v::Vec2)
    z = Float32(0)
    return Mat3((Float32(1), z, z, z, Float32(1), z, v.x, v.y, Float32(1)))
end

"""
    scale(v::Vec2)

Build a transform that scales the x and y axes by the two components of `v`.
"""
function scale(v::Vec2)
    z = Float32(0)
    return Mat3((v.x, z, z, z, v.y, z, z, z, Float32(1)))
end

"""
    rotate(angle::Float32)

Build a Float32 rotation around the origin. The angle is in radians.
"""
function rotate(angle::Float32)
    c = cos(angle)
    s = sin(angle)
    z = Float32(0)
    return Mat3((c, s, z, -s, c, z, z, z, Float32(1)))
end

"""
    rotate(angle::Real)

Build a rotation after converting the angle in radians to `Float32`.
"""
rotate(angle::Real) = rotate(Float32(angle))

"""
    *(a::Mat3, b::Mat3) -> Mat3

Compose two matrices. The transform applies `b` first and then `a`.
The fixed-size `SMatrix` operands permit unchecked indexing of the nine
known coefficients. The result uses the same Float32 operation order and
IEEE floating-point behavior, including nonfinite results.
"""
function *(a::Mat3, b::Mat3)
    left = StaticArrays.SMatrix{3,3}(a.data)
    right = StaticArrays.SMatrix{3,3}(b.data)
    data = ntuple(Val(9)) do index
        column = (index - 1) ÷ 3 + 1
        row = (index - 1) % 3 + 1
        @inbounds return right[1, column] * left[row, 1] +
                         right[2, column] * left[row, 2] +
                         right[3, column] * left[row, 3]
    end
    return Mat3(data)
end

"""
    *(m::Mat3, v::Vec2)

Apply the affine transform to a point, including its translation.
"""
function *(m::Mat3, v::Vec2)
    return Vec2(m[1, 1] * v.x + m[2, 1] * v.y + m[3, 1],
        m[1, 2] * v.x + m[2, 2] * v.y + m[3, 2])
end

"""
    determinant(m::Mat3)

Return the determinant of the three stored columns using Float32 arithmetic.
"""
function determinant(m::Mat3)
    return m[1, 1] * (m[2, 2] * m[3, 3] - m[3, 2] * m[2, 3]) -
        m[1, 2] * (m[2, 1] * m[3, 3] - m[2, 3] * m[3, 1]) +
        m[1, 3] * (m[2, 1] * m[3, 2] - m[2, 2] * m[3, 1])
end

"""
    inverse(m::Mat3)

Invert the matrix in Float32. A zero determinant yields non-finite elements.
"""
function inverse(m::Mat3)
    invdet = 1 / determinant(m)
    return Mat3((
        +(m[2, 2] * m[3, 3] - m[3, 2] * m[2, 3]) * invdet,
        -(m[1, 2] * m[3, 3] - m[1, 3] * m[3, 2]) * invdet,
        +(m[1, 2] * m[2, 3] - m[1, 3] * m[2, 2]) * invdet,
        -(m[2, 1] * m[3, 3] - m[2, 3] * m[3, 1]) * invdet,
        +(m[1, 1] * m[3, 3] - m[1, 3] * m[3, 1]) * invdet,
        -(m[1, 1] * m[2, 3] - m[2, 1] * m[1, 3]) * invdet,
        +(m[2, 1] * m[3, 2] - m[3, 1] * m[2, 2]) * invdet,
        -(m[1, 1] * m[3, 2] - m[3, 1] * m[1, 2]) * invdet,
        +(m[1, 1] * m[2, 2] - m[2, 1] * m[1, 2]) * invdet))
end

"""
    LinearAlgebra.det(m::Mat3)

Compute the determinant through the standard-library interface.
"""
LinearAlgebra.det(m::Mat3) = determinant(m)

"""
    Base.inv(m::Mat3)

Compute the inverse through the standard-library interface. A singular
matrix yields non-finite elements.
"""
Base.inv(m::Mat3) = inverse(m)

"""
    transpose(m::Mat3) -> Mat3

Return the matrix with its rows and columns exchanged. The transpose
preserves each coefficient, including signed zeros and nonfinite values.
"""
function transpose(m::Mat3)
    a, b, c, d, e, f, g, h, i = m.data
    return Mat3((a, d, g, b, e, h, c, f, i))
end

"""
    transform(m::Mat3, v::Vec2)

Apply the affine transform to a point.
"""
function transform(m::Mat3, v::Vec2)
    return m * v
end

"""
    transform(m::Mat3, r::Rect)

Transform all four corners and return their axis-aligned bounds.
"""
function transform(m::Mat3, r::Rect)
    p1 = m * Vec2(r.x, r.y)
    p2 = m * Vec2(r.x + r.w, r.y)
    p3 = m * Vec2(r.x, r.y + r.h)
    p4 = m * Vec2(r.x + r.w, r.y + r.h)
    xmin = min(p1.x, min(p2.x, min(p3.x, p4.x)))
    xmax = max(p1.x, max(p2.x, max(p3.x, p4.x)))
    ymin = min(p1.y, min(p2.y, min(p3.y, p4.y)))
    ymax = max(p1.y, max(p2.y, max(p3.y, p4.y)))
    return Rect(xmin, ymin, xmax - xmin, ymax - ymin)
end

"""
    angle(v::Vec2)

Return the direction from the positive x axis in radians using `atan(y,x)`.
"""
angle(v::Vec2) = atan(v.y, v.x)


"""
    snapToPixels(r::Rect)

Round nonnegative rectangle bounds outward to integer pixel edges in Float32.
"""
function snapToPixels(r::Rect)
    x = floor(r.x)
    w = ceil(r.x + r.w) - x
    y = floor(r.y)
    h = ceil(r.y + r.h) - y
    return Rect(x, y, w, h)
end
