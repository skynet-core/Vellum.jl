"""Twice the signed area of a triangle in projected coordinates."""
orient2(a, b, c) = (b[1]-a[1])*(c[2]-a[2]) - (b[2]-a[2])*(c[1]-a[1])

"""Test whether two closed projected edges meet, including collinear overlap."""
function edges_meet(a, b, c, d)
    for axis in 1:2
        max(a[axis], b[axis]) < min(c[axis], d[axis]) && return false
        max(c[axis], d[axis]) < min(a[axis], b[axis]) && return false
    end
    s1, s2 = sign(orient2(a,b,c)), sign(orient2(a,b,d))
    s3, s4 = sign(orient2(c,d,a)), sign(orient2(c,d,b))
    return s1*s2 <= 0 && s3*s4 <= 0
end

"""Translate and scale a polygon, check planarity, and project onto its largest area plane."""
function project_polygon(asset, corners)
    vertices = [asset.positions[c.position] for c in corners]
    length(Set(vertices)) == length(vertices) || throw(ArgumentError("polygon repeats a vertex"))
    origin = first(vertices)
    relative = [p .- origin for p in vertices]
    # Halving before subtraction also admits coordinates spanning both Float64 extrema.
    if any(p -> !all(isfinite, p), relative)
        relative = [p ./ 2 .- origin ./ 2 for p in vertices]
    end
    span = maximum(p -> maximum(abs,p), relative)
    span > 0 || throw(ArgumentError("polygon has zero extent"))
    points = [p ./ span for p in relative]
    nx = ny = nz = 0.0
    for i in eachindex(points)
        a, b = points[i], points[mod1(i+1,length(points))]
        nx += a[2]*b[3] - a[3]*b[2]
        ny += a[3]*b[1] - a[1]*b[3]
        nz += a[1]*b[2] - a[2]*b[1]
    end
    normal = (nx,ny,nz)
    magnitude = hypot(nx,ny,nz)
    magnitude > 0 || throw(ArgumentError("polygon has zero oriented area"))
    for p in points
        abs(nx*p[1] + ny*p[2] + nz*p[3]) <= sqrt(eps(Float64))*magnitude ||
            throw(ArgumentError("cannot triangulate a nonplanar polygon"))
    end
    axis = argmax(abs.(normal))
    j, k = mod1(axis+1,3), mod1(axis+2,3)
    return [(p[j],p[k]) for p in points], sign(normal[axis])
end

"""
    triangulate(asset, face) -> Vector{NTuple{3,Int}}

Triangulate a simple planar polygon, preserving winding and each corner's
independent attribute indices. Returned indices refer to `face.corners`.
Reject crossing or folded edges, repeated vertices and degenerate polygons.
The planarity tolerance is relative to the polygon's extent.
"""
function triangulate(asset::MeshAsset, face::MeshFace)
    n = length(face.corners)
    n >= 3 || throw(ArgumentError("polygon needs at least three corners"))
    points, direction = project_polygon(asset,face.corners)
    n == 3 && return [(1,2,3)]
    for i in 1:n
        before, a, b = points[mod1(i-1,n)], points[i], points[mod1(i+1,n)]
        if iszero(orient2(before,a,b)) && sum((before .- a) .* (b .- a)) >= 0
            throw(ArgumentError("adjacent polygon edges overlap"))
        end
        for j in (i+2):n
            i == 1 && j == n && continue
            edges_meet(a,b,points[j],points[mod1(j+1,n)]) &&
                throw(ArgumentError("polygon edges cross"))
        end
    end
    remaining = collect(1:n)
    triangles = NTuple{3,Int}[]
    while length(remaining) > 3
        clipped = false
        for i in eachindex(remaining)
            a = remaining[mod1(i-1,length(remaining))]
            b = remaining[i]
            c = remaining[mod1(i+1,length(remaining))]
            p, q, r = points[a], points[b], points[c]
            direction*orient2(p,q,r) > 0 || continue
            blocked = any(remaining) do j
                j in (a,b,c) && return false
                v = points[j]
                return direction*orient2(p,q,v) >= 0 &&
                       direction*orient2(q,r,v) >= 0 &&
                       direction*orient2(r,p,v) >= 0
            end
            blocked && continue
            push!(triangles,(a,b,c))
            deleteat!(remaining,i)
            clipped = true
            break
        end
        clipped || throw(ArgumentError("polygon has no nondegenerate ear"))
    end
    a,b,c = remaining
    direction*orient2(points[a],points[b],points[c]) > 0 ||
        throw(ArgumentError("degenerate final triangle"))
    push!(triangles,(a,b,c))
    return triangles
end
