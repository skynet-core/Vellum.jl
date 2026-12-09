"""Layout of grapheme insertion stops in UTF-8 bytes and in units of a 16 px font."""
struct FieldLayout
    bytes::Vector{Int}
    edges::Vector{Tuple{Float64,Float64}}
end

"""One immutable undo entry. Anchor and caret count complete extended graphemes from zero."""
struct FieldMark
    text::String
    anchor::Int
    caret::Int
end

"""A field's current selection, reusable geometry and bounded editing history."""
struct FieldEditor
    mark::FieldMark
    layout::FieldLayout
    undo::Vector{FieldMark}
    redo::Vector{FieldMark}
end

"""Use the same single-line HarfBuzz placement and FriBidi paragraph direction as captured text."""
function field_layout(text,font; shaped_text=text)
    bytes = Int[0]
    isempty(text) && return FieldLayout(bytes,Tuple{Float64,Float64}[])
    ncodeunits(text) <= 1_000_000 || throw(ArgumentError("field exceeds the captured text limit"))
    return Vellum._withTextPreparation(Vellum._TextPreparation(128*1024*1024)) do
        Vellum._fontWork!(Int128(ncodeunits(text))*8192 + 4096)
        clusters = collect(graphemes(text))
        for cluster in clusters
            push!(bytes,last(bytes)+ncodeunits(cluster))
        end
        layout = Vellum._shapeTextLines(Vellum.new_paragraph(shaped_text,font),Vellum._TextRunLines())
        line = only(layout.shapedPos)
        entries = [(cps=UInt32.(collect(cluster)),) for cluster in clusters]
        bidi = Vellum._bidiLayout(entries,UInt32(4))
        edges = Vector{Tuple{Float64,Float64}}(undef,length(clusters))
        for (i,pos) in zip(line.order,line.pos)
            left,right = minmax(pos.rectX0,pos.rectX1)
            edges[i] = isodd(bidi.levels[bidi.starts[i]]) ? (right,left) : (left,right)
        end
        # HarfBuzz can assign an entire ligature to its first grapheme. Share its
        # advance across the consumed graphemes to give each one an insertion stop.
        i = 1
        while i <= length(edges)
            start,stop = edges[i]
            j = i
            while j < length(edges) && start != stop && edges[j+1][1] == edges[j+1][2] &&
                  !all(c -> Vellum._bidiControl(UInt32(c)),clusters[j+1])
                j += 1
            end
            for k in i+1:j
                a = start+(stop-start)*(k-i)/(j-i+1)
                edges[k-1] = (edges[k-1][1],a)
                edges[k] = (a,stop)
            end
            i = j+1
        end
        return FieldLayout(bytes,edges)
    end
end

"""Start a mounted field at the end of its initial value."""
function FieldEditor(text::String,font)
    layout = field_layout(text,font)
    stop = length(layout.edges)
    return FieldEditor(FieldMark(text,stop,stop),layout,FieldMark[],FieldMark[])
end

"""Return the visual insertion position of a logical grapheme offset."""
function caret_position(layout,offset)
    isempty(layout.edges) && return 0.0
    return iszero(offset) ? first(layout.edges)[1] : layout.edges[offset][2]
end

"""Return the field's anchor and caret as zero-based logical grapheme offsets."""
function selection(panel,key::Symbol)
    mark = panel.editors[key].mark
    return (;anchor=mark.anchor,caret=mark.caret)
end

"""Read the selected Unicode text, in logical order, independently of the selection direction."""
function selected_text(panel,key::Symbol)
    editor = panel.editors[key]
    lo,hi = minmax(editor.mark.anchor,editor.mark.caret)
    bytes = editor.layout.bytes
    return String(SubString(editor.mark.text,bytes[lo+1]+1,prevind(editor.mark.text,bytes[hi+1]+1)))
end

"""Keep at most 64 checkpoints and 4 MiB of source text per field history stack."""
function checkpoint(stack,mark)
    count = ncodeunits(mark.text)
    i = length(stack)
    while i > 0 && length(stack)-i < 63 && count+ncodeunits(stack[i].text) <= 4*1024^2
        count += ncodeunits(stack[i].text)
        i -= 1
    end
    return [stack[i+1:end];mark]
end

"""Splice a string at UTF-8 byte offsets on existing grapheme boundaries."""
function field_replacement(source::String,left::Int,right::Int,inserted::AbstractString)
    return string(SubString(source,1,prevind(source,left+1)),inserted,SubString(source,right+1))
end

"""Replace a half-open grapheme range and move the cursor to the end of the inserted text."""
function replace_text!(panel,key,lo,hi,inserted)
    editor = panel.editors[key]
    source = editor.mark.text
    bytes = editor.layout.bytes
    left,right = bytes[lo+1],bytes[hi+1]
    text = field_replacement(source,left,right,inserted)
    widget = panel.widgets[panel.rows[key]]
    widget isa NumberField && !all(c -> '0' <= c <= '9',text) && return false
    layout = text == source ? editor.layout : field_layout(text,panel.text_font)
    # An inserted mark or joiner may merge with a neighboring grapheme.
    caret = searchsortedfirst(layout.bytes,left+ncodeunits(inserted))-1
    text == source && return select_field!(panel,key,caret,caret)
    next = FieldEditor(FieldMark(text,caret,caret),layout,checkpoint(editor.undo,editor.mark),FieldMark[])
    widget = panel.widgets[panel.rows[key]]
    if widget isa NumberField
        all(c -> '0' <= c <= '9',text) || return false
        isempty(text) && return commit!(panel,(panel.rows[key],);editor=key=>next)
        number = clamp(parse(BigInt,text),first(widget.range),last(widget.range))
        if string(number) != text && number == last(widget.range)
            clipped = string(number)
            clipped_layout = field_layout(clipped,panel.text_font)
            stop = length(clipped_layout.edges)
            next = FieldEditor(FieldMark(clipped,stop,stop),clipped_layout,next.undo,next.redo)
        end
        return set_input!(panel,key,Int(number);editor=next)
    end
    return set_input!(panel,key,text;editor=next)
end

"""Select a range while sharing geometry and history. Only the field's canvas node changes."""
function select_field!(panel,key,anchor,caret)
    editor = panel.editors[key]
    (anchor,caret) == (editor.mark.anchor,editor.mark.caret) && return false
    next = FieldEditor(FieldMark(editor.mark.text,anchor,caret),editor.layout,editor.undo,editor.redo)
    return commit!(panel,(panel.rows[key],);editor=key=>next)
end

"""Restore both text and selection. A formatter failure leaves both history stacks intact."""
function restore_field!(panel,key,undo)
    current = panel.editors[key]
    history = undo ? current.undo : current.redo
    isempty(history) && return false
    mark = last(history)
    remaining = history[1:end-1]
    saved = checkpoint(undo ? current.redo : current.undo,current.mark)
    layout = field_layout(mark.text,panel.text_font)
    editor = FieldEditor(mark,layout,undo ? remaining : saved,undo ? saved : remaining)
    widget = panel.widgets[panel.rows[key]]
    if widget isa NumberField
        isempty(mark.text) && return commit!(panel,(panel.rows[key],);editor=key=>editor)
        return set_input!(panel,key,Int(clamp(parse(BigInt,mark.text),first(widget.range),last(widget.range)));editor)
    end
    return set_input!(panel,key,mark.text;editor)
end

"""Move or extend a logical selection, delete a whole grapheme, or traverse field-local history."""
function field_key!(panel,key,command)
    editor = panel.editors[key]
    mark = editor.mark
    lo,hi = minmax(mark.anchor,mark.caret)
    n = length(editor.layout.edges)
    command === :select_all && return select_field!(panel,key,0,n)
    command in (:undo,:redo) && return restore_field!(panel,key,command === :undo)
    if command in (:backspace,:delete)
        if lo == hi
            lo = command === :backspace ? max(0,lo-1) : lo
            hi = command === :delete ? min(n,hi+1) : hi
        end
        return lo != hi && replace_text!(panel,key,lo,hi,"")
    end
    caret = if command in (:home,:shift_home)
        0
    elseif command in (:end,:shift_end)
        n
    elseif command in (:left,:shift_left)
        command === :left && lo != hi ? lo : max(0,mark.caret-1)
    elseif command in (:right,:shift_right)
        command === :right && lo != hi ? hi : min(n,mark.caret+1)
    else
        return false
    end
    extend = command in (:shift_left,:shift_right,:shift_home,:shift_end)
    return select_field!(panel,key,extend ? mark.anchor : caret,caret)
end
