"""
    chord_distance(p, a, b)

Measure the distance to the finite segment from `a` to `b`. A zero-length
segment is a point.
"""
function chord_distance(p,a,b)
    length = distance(a,b)
    length == 0 && return distance(p,a)
    direction = divide(sub(b,a),length)
    delta = sub(p,a)
    projection = logical(delta[1]*direction[1]+delta[2]*direction[2])
    return distance(p,add(a,mul(direction,clamp(projection,0,length))))
end

"""
    curve!(out, controls, tolerance, work, depth=0)

Subdivide a quadratic or cubic until every control lies within the chord
tolerance. Emit accepted endpoints, charging their vertices. The depth and
work limits bound the recursion.
"""
function curve!(out, controls, tolerance, work, depth=0)
    a,b = first(controls),last(controls)
    if all(p -> chord_distance(p,a,b) <= tolerance,controls)
        emit!(out,b,work)
        return
    end
    depth < 64 || model_error(:resource_limit,"curve subdivision precision exhausted")
    if length(controls)==3
        ab,bc = mid(controls[1],controls[2]),mid(controls[2],controls[3])
        center = mid(ab,bc)
        left,right = (a,ab,center),(center,bc,b)
    else
        ab,bc,cd = mid(controls[1],controls[2]),mid(controls[2],controls[3]),mid(controls[3],controls[4])
        abc,bcd = mid(ab,bc),mid(bc,cd)
        center = mid(abc,bcd)
        left,right = (a,ab,abc,center),(center,bcd,cd,b)
    end
    curve!(out,left,tolerance,work,depth+1)
    curve!(out,right,tolerance,work,depth+1)
end

"""
    path_commands(path::PathData)

Borrow the immutable command sequence from the portable path. The
`path_command` decoders live with `PathCommand` in the portable model.
"""
path_commands(path::PathData) = path._commands
"""
    path_commands(commands::Vector{PathCommand})

Borrow the typed command vector for bounded target compilation.
"""
path_commands(commands::Vector{PathCommand}) = commands

"""
    finish_contour!(contours::Vector{Contour}, points::Vector{Point}, first_point::Int, closed::Bool)::Int

Publish the current nonempty contour as an immutable native value and reuse its
scratch vector. The native collector always starts its next contour at one.
An alternate collector can retain the contiguous points and return the next
unused vertex index.
"""
function finish_contour!(contours::Vector{Contour}, points::Vector{Point},
                         first_point::Int, closed::Bool)::Int
    push!(contours, Contour(Tuple(points), closed))
    empty!(points)
    return 1
end

"""
    walk_path!(contours, points::Vector{Point}, source, tolerance::Float64, work::Budget)

Traverse a validated command source and append contours by calling
`finish_contour!`. The caller supplies empty scratch points and a positive
tolerance. Vertex and subdivision limits raise `ModelError`. An error can
leave partial output in the caller-owned scratch buffers.
"""
function walk_path!(contours, points::Vector{Point}, source, tolerance::Float64, work::Budget)
    current = (0.0, 0.0)
    start = current
    first_point = 1
    for input in path_commands(source)
        command = path_command(input)::PathCommand
        opcode = command.opcode
        if opcode == 1 || opcode == 5
            if first_point <= length(points)
                first_point = finish_contour!(contours, points, first_point, opcode == 5)
            end
            if opcode == 1
                start = command.a
                emit!(points, start, work)
            end
            current = start
        else
            first_point > length(points) && emit!(points, current, work)
            if opcode == 2
                current = command.a
                emit!(points, current, work)
            elseif opcode == 3
                curve!(points, (current, command.a, command.b), tolerance, work)
                current = command.b
            else
                curve!(points, (current, command.a, command.b, command.c), tolerance, work)
                current = command.c
            end
        end
    end
    first_point <= length(points) && finish_contour!(contours, points, first_point, false)
    return contours
end

"""
    flatten_path(path::PathData, tolerance::Float64, work::Budget) -> Vector{Contour}

Flatten the validated native path and return immutable contours in traversal
order. Subdivision and vertex-budget failures propagate as `ModelError`.
"""
function flatten_path(path::PathData, tolerance::Float64, work::Budget)
    return walk_path!(Contour[], Point[], path, tolerance, work)
end

"""
    flatten(path::PathData; tolerance=1/256, max_vertices=1_000_000) -> Tuple

Flatten curves with a control-hull/chord distance bound in object units.
Return immutable contours in path order. Invalid tolerances or budgets and
subdivision failures raise `ModelError`.
"""
function flatten(path::PathData; tolerance::Real=1/256, max_vertices::Integer=1_000_000)
    return Tuple(flatten_path(path,tolerance_value(tolerance),budget(max_vertices)))
end
