"""
    MAX_EDGE_ROW_BYTES

Maximum scratch packet bytes available for Vulkan's optional row index.
"""
const MAX_EDGE_ROW_BYTES = 2*1024*1024

"""
    crossing_rows(low, high, top, bottom)

Return physical pixel rows in `[top, bottom)` with sample rays that could
cross an edge or contour whose vertical extent is `[low, high)`.
"""
function crossing_rows(low,high,top,bottom)
    low == high && return top:top-1
    return max(top,floor(Int,low)):min(bottom,ceil(Int,high))-1
end

"""
    append_row_records!(words, records, top, bottom, record_width, word_limit)

Append a row directory and the ordered records for each row. Each input record
has a physical row range and `record_width` words. Return the directory's
zero-based offset or zero when the index exceeds the limit or saves little work.
"""
function append_row_records!(words,records,top,bottom,record_width,word_limit)
    rows = bottom-top
    rows > 0 && length(words)+3+rows <= word_limit || return 0
    differences = zeros(Int,rows+1)
    entries = 0
    for (span,_) in records
        isempty(span) && continue
        entries += length(span)
        length(words)+3+rows+record_width*entries <= word_limit || return 0
        differences[first(span)-top+1] += 1
        differences[last(span)-top+2] -= 1
    end
    4entries <= rows*length(records) || return 0

    start = length(words)
    directory = start+3
    offset = directory+rows+1
    resize!(words,offset-1+record_width*entries)
    words[start+1] = top
    words[start+2] = rows
    cursor = Vector{Int}(undef,rows)
    count = 0
    for i in 1:rows
        count += differences[i]
        cursor[i] = offset
        words[directory+i-1] = offset-1
        offset += record_width*count
    end
    words[directory+rows] = offset-1

    for (span,payload) in records
        for row in span
            i = row-top+1
            j = cursor[i]
            for value in payload
                words[j] = value
                j += 1
            end
            cursor[i] = j
        end
    end
    return start
end

"""
    append_queue_edge_rows!(words, passes, storage_bytes)

Index long single contours by edge and groups of contours by bounds. Include
physical rows in filter halos. A positive shape index refers to endpoint pairs
and a negative one to contour offsets. Both directories use absolute word
offsets, and their storage is bounded by the native packet and device limits.
"""
function append_queue_edge_rows!(words,passes,storage_bytes)
    limits = OpenGLBackend.FrameCurves.QUEUE_LIMITS
    word_limit = min(length(words)+MAX_EDGE_ROW_BYTES÷8,Int(min(limits.bytes,storage_bytes)÷8))
    geometry = filter(p -> p.mode <= 1,passes)
    # A fully translated frame dispatches no geometry passes: every pixel comes
    # from copied output regions and no row directory is needed.
    isempty(geometry) && return words
    top = minimum(p -> Int(p.y),geometry)
    bottom = maximum(p -> Int(p.y)+Int(p.height),geometry)
    shape_table = 11+14Int(words[5])
    contour_table = shape_table+8Int(words[6])
    point_table = contour_table+6Int(words[7])
    for shape in shape_table:8:contour_table-1
        contours = Int(words[shape+1])
        contour = contour_table+6Int(words[shape])
        first_row = max(top,floor(Int,words[shape+4]))
        stop_row = min(bottom,ceil(Int,words[shape+6]))
        if contours == 1 && words[contour+1] >= 32
            first_point = point_table+2Int(words[contour])
            last_point = first_point+2(Int(words[contour+1])-1)
            edges = (begin
                previous = point == first_point ? last_point : point-2
                low,high = minmax(words[previous+1],words[point+1])
                (crossing_rows(low,high,first_row,stop_row),(previous-1,point-1))
            end for point in first_point:2:last_point)
            words[shape+7] = append_row_records!(words,edges,first_row,stop_row,2,word_limit)
        elseif contours >= 16
            positions = contour:6:contour+6(contours-1)
            records = ((crossing_rows(words[c+3],words[c+5],first_row,stop_row),(c-1,)) for c in positions)
            words[shape+7] = -append_row_records!(words,records,first_row,stop_row,1,word_limit)
        end
    end
    return words
end
