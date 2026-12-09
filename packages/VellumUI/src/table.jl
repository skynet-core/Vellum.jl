export Table, TableSource, IndexedRows, table_state, visible_rows, select_row!, scroll_rows!, reveal_row!, reverse_rows!, resize_column!, set_row_count!

"""
    IndexedRows

A browser-portable source of numbered rows. `count` is the number of records
and `prefix` supplies the label in the second column. The first column shows
the record's one-based integer ID.
"""
struct IndexedRows
    count::Int
    prefix::String
    """
        IndexedRows(count::Integer; prefix="Row")

    Construct an indexed source with a positive, browser-representable record count.
    The constructor stores a single-line prefix and generates row values on demand.
    """
    function IndexedRows(count::Integer;prefix="Row")
        !(count isa Bool) && 1 <= count <= min(9_007_199_254_740_991,typemax(Int)) || throw(ArgumentError("row count must be a positive browser-safe integer"))
        new(Int(count),single_line(prefix))
    end
end

"""
    TableSource{I,C}

A lazy Julia data source. `id_at(index)` returns a stable unique integer or
string ID and `cell_at(index, column)` returns display text; indices and column
numbers are one-based. Callbacks run only for visible rows. Offline exports
require `IndexedRows`, because arbitrary Julia callbacks cannot run there.
"""
struct TableSource{I,C}
    count::Int
    id_at::I
    cell_at::C
    """
        TableSource(count::Integer, id_at, cell_at)

    Store the callbacks for a fixed number of records. The source retains the
    callables, so edits to data captured by them must preserve stable row IDs.
    """
    function TableSource(count::Integer,id_at,cell_at)
        !(count isa Bool) && 1 <= count <= min(9_007_199_254_740_991,typemax(Int)) || throw(ArgumentError("row count must be a positive browser-safe integer"))
        new{typeof(id_at),typeof(cell_at)}(Int(count),id_at,cell_at)
    end
end
source_id(::IndexedRows,i) = i
source_cell(s::IndexedRows,i,column) = column==1 ? string(i) : string(s.prefix," ",i)
source_id(s::TableSource,i) = s.id_at(i)
source_cell(s::TableSource,i,column) = string(s.cell_at(i,column))

"""
    Table{S} <: Widget

A two-column virtualized input with stable record IDs, selection, reverse order,
scrolling and column resizing. Its panel retains one table widget; visible rows
are generated on demand. Optional `row_counts` for an `IndexedRows` source add
size choices without constructing rows. A callback source has a fixed count.
"""
struct Table{S} <: Widget
    key::Symbol
    source::S
    counts::Tuple{Vararg{Int}}
    columns::NTuple{2,String}
    row_height::Float64
    """
        Table(key::Symbol, source::Union{IndexedRows,TableSource}; columns=("ID","Record"), row_height::Real=24, row_counts=(source.count,))

    Declare a keyed table with two column headings and rows at least 12 logical
    pixels tall. Supply up to eight distinct positive counts including the initial
    count. A callback source accepts only its own count.
    """
    function Table(key::Symbol,source::Union{IndexedRows,TableSource};columns=("ID","Record"),row_height::Real=24,row_counts=(source.count,))
        raw = collect(row_counts)
        1<=length(raw)<=8 && all(n -> n isa Integer && !(n isa Bool) && 1<=n<=min(9_007_199_254_740_991,typemax(Int)),raw) ||
            throw(ArgumentError("row counts must be positive browser-safe integers"))
        counts = Tuple(Int(n) for n in raw)
        !isempty(counts) && allunique(counts) && source.count in counts ||
            throw(ArgumentError("row counts must be unique positive browser-safe integers and include the source count"))
        source isa TableSource && length(counts)!=1 && throw(ArgumentError("callback sources have a fixed row count"))
        length(columns)==2 || throw(ArgumentError("a table requires two column names"))
        isfinite(row_height) && row_height>=12 || throw(ArgumentError("row height must be finite and at least 12"))
        counts = (source.count,filter(!=(source.count),counts)...)
        new{typeof(source)}(key,source,counts,(single_line(columns[1]),single_line(columns[2])),Float64(row_height))
    end
end
"""
    Table(key::Symbol, count::Integer; prefix="Row", kwargs...)

Build a portable table of numbered records. Additional keywords configure the
column headings, row height and offered row counts.
"""
Table(key::Symbol,count::Integer;prefix="Row",kwargs...) = Table(key,IndexedRows(count;prefix);kwargs...)

initial_table_state(t::Table) = TableState(first(t.counts),1,nothing,false,0.35)
Base.:(==)(a::TableState,b::TableState) = a.count==b.count && a.first_row==b.first_row &&
    a.selected==b.selected && a.reversed==b.reversed && a.width==b.width
"""
    table_state(panel::Panel, key::Symbol)

Return the mounted table's current state. `selected` is a stable record ID or
`nothing`. `first_row` counts visible positions in the current ordering. The
panel must be open and the key must identify a table.
"""
function table_state(panel::Panel,key::Symbol)
    require_open(panel)
    row = panel.rows[key]
    panel.widgets[row] isa Table || throw(ArgumentError("not a table: $key"))
    return panel.values[row]::TableState
end

"""
    visible_rows(t::Table, s::TableState, height::Real)

Return the one-based range of display positions intersecting the table at
`height` logical pixels, including a partially visible last row. The first
48 pixels are reserved for the controls and headings.
"""
function visible_rows(t::Table,s::TableState,height::Real)
    body = max(0.0,Float64(height)-48.0)
    count = min(s.count-s.first_row+1,ceil(Int,body/t.row_height))
    return s.first_row:(s.first_row+max(0,count)-1)
end
source_index(s::TableState,index::Integer) = s.reversed ? s.count-Int(index)+1 : Int(index)
function checked_table_id(id)
    (id isa AbstractString || id isa Integer && !(id isa Bool) && max(-9_007_199_254_740_991,typemin(Int))<=id<=min(9_007_199_254_740_991,typemax(Int))) ||
        throw(ArgumentError("table row IDs must be strings or browser-safe integers"))
    return id isa AbstractString ? String(id) : Int(id)
end
checked_row_id(source,index) = checked_table_id(source_id(source,index))

table_change!(panel,key,state::TableState) = set_input!(panel,key,state)
"""
    select_row!(panel::Panel, key::Symbol, id::Union{Nothing,Integer,AbstractString})

Select a stable record ID or clear the selection with `nothing`. Indexed
sources check the ID against the active row count. Callback sources accept
a string or browser-representable integer without traversing the data.
Return whether the mounted table changed.
"""
function select_row!(panel::Panel,key::Symbol,id::Union{Nothing,Integer,AbstractString})
    s = table_state(panel,key)
    t = panel.widgets[panel.rows[key]]::Table
    t.source isa IndexedRows && !isnothing(id) && !(id isa Integer && !(id isa Bool) && 1<=id<=s.count) &&
        throw(ArgumentError("unknown indexed table row ID"))
    selected = isnothing(id) ? nothing : checked_table_id(id)
    return table_change!(panel,key,TableState(s.count,s.first_row,selected,s.reversed,s.width))
end
"""
    scroll_rows!(panel::Panel, key::Symbol, first_row::Integer)

Set the first displayed row, counting from one in the current ordering.
Clamp to the valid scroll range for the viewport. Return whether it moved.
"""
function scroll_rows!(panel::Panel,key::Symbol,first_row::Integer)
    s = table_state(panel,key)
    t = panel.widgets[panel.rows[key]]::Table
    _,_,_,h = bounds(panel,key)
    visible = length(visible_rows(t,TableState(s.count,1,s.selected,s.reversed,s.width),h))
    last = max(1,s.count-max(1,visible)+1)
    next = Int(clamp(first_row,1,last))
    return table_change!(panel,key,TableState(s.count,next,s.selected,s.reversed,s.width))
end
"""
    reveal_row!(panel::Panel, key::Symbol, source_position::Integer)

Scroll to a one-based source position in forward or reverse order. Positions
outside the active count raise `ArgumentError`. The selection is preserved.
Return whether the viewport moved.
"""
function reveal_row!(panel::Panel,key::Symbol,source_position::Integer)
    s = table_state(panel,key)
    1<=source_position<=s.count || throw(ArgumentError("source position is outside the table"))
    position = s.reversed ? s.count-Int(source_position)+1 : Int(source_position)
    return scroll_rows!(panel,key,position)
end
"""
    reverse_rows!(panel::Panel, key::Symbol)

Toggle the display order, keeping the selected record ID and the first display
position. Use `reveal_row!` to move to a known source position afterwards.
"""
function reverse_rows!(panel::Panel,key::Symbol)
    s = table_state(panel,key)
    return table_change!(panel,key,TableState(s.count,s.first_row,s.selected,!s.reversed,s.width))
end
"""
    resize_column!(panel::Panel, key::Symbol, fraction::Real)

Set the first column’s fraction of the available column width. Finite values
are clamped to 0.15–0.85. Return whether the divider moved.
"""
function resize_column!(panel::Panel,key::Symbol,fraction::Real)
    isfinite(fraction) || throw(ArgumentError("column fraction must be finite"))
    s = table_state(panel,key)
    return table_change!(panel,key,TableState(s.count,s.first_row,s.selected,s.reversed,clamp(Float64(fraction),0.15,0.85)))
end
"""
    set_row_count!(panel::Panel, key::Symbol, count::Integer)

Switch to a configured row count. The viewport scrolls back into range
after a reduction, and a selected indexed record outside the new count is
cleared. Return whether the mounted state changed.
"""
function set_row_count!(panel::Panel,key::Symbol,count::Integer)
    s = table_state(panel,key)
    t = panel.widgets[panel.rows[key]]::Table
    !(count isa Bool) && count in t.counts || throw(ArgumentError("row count is not in this table's options"))
    n = Int(count)
    selected = s.selected isa Int && s.selected>n ? nothing : s.selected
    _,_,_,h = bounds(panel,key)
    visible = length(visible_rows(t,TableState(n,1,selected,s.reversed,s.width),h))
    return table_change!(panel,key,TableState(n,min(s.first_row,max(1,n-max(1,visible)+1)),selected,s.reversed,s.width))
end

mutable struct _TableRowCache
    signature::Tuple{Float64,Float64,Float64,Vellum.ResourceRef,PanelFont}
    groups::Dict{Tuple{Int,String,String},Vellum.CompositeGroup}
end

const _TABLE_CACHE_LOCK = ReentrantLock()
const _TABLE_CACHE = Dict{Tuple{UInt64,Symbol},_TableRowCache}()
const _TABLE_ROW_LIMIT = 512
const _TABLE_WIDGET_LIMIT = 64

function _table_row_cache(canvas::UInt64, key::Symbol, signature)
    return lock(_TABLE_CACHE_LOCK) do
        entry = get(_TABLE_CACHE, (canvas, key), nothing)
        if entry === nothing
            length(_TABLE_CACHE) >= _TABLE_WIDGET_LIMIT && empty!(_TABLE_CACHE)
            entry = _TableRowCache(signature, Dict{Tuple{Int,String,String},Vellum.CompositeGroup}())
            _TABLE_CACHE[(canvas, key)] = entry
        elseif entry.signature != signature
            empty!(entry.groups)
            entry.signature = signature
        end
        return entry
    end
end

"""Draw only the rows intersecting the table viewport into one retained widget."""
function paint_row!(edit,t::Table,paint)
    s = paint.value::TableState
    x,y,w,h = paint.rect
    design_surface!(edit,paint.design,(x,y,w,h),Vellum.Solid(0.97,0.98,0.99);role=:panel)
    header = min(24.0,h/2)
    Vellum.rectangle!(edit,x,y,w,header;fill=Vellum.Solid(0.84,0.88,0.91))
    label(text,xx,yy,width) = workspace_text!(edit,text,paint.font,paint.text_font,xx,yy,12.0,
        Vellum.Solid(0.1,0.16,0.2),max(0.0,width))
    for (j,n) in pairs(t.counts)
        left = x+(j-1)*70
        left>=x+w && break
        n==s.count && Vellum.rectangle!(edit,left,y,min(68,w-(left-x)),header;fill=Vellum.Solid(0.65,0.81,0.91))
        label(string(n),left+4,y+header*0.7,64)
    end
    rx = x+70length(t.counts)
    label(s.reversed ? "Reverse ↑" : "Reverse ↓",rx+4,y+header*0.7,max(0,w-(rx-x)-4))
    h<=header && return
    hh = min(24.0,h-header)
    Vellum.rectangle!(edit,x,y+header,w,hh;fill=Vellum.Solid(0.88,0.91,0.93))
    content_width = max(0.0,w-18)
    rel_split = content_width*s.width
    split = x+rel_split
    label(t.columns[1],x+5,y+header+hh*0.7,max(0,split-x-10))
    label(t.columns[2],split+5,y+header+hh*0.7,max(0,x+content_width-split-10))
    Vellum.rectangle!(edit,split-1,y+header,2,max(0,h-header);fill=Vellum.Solid(0.65,0.70,0.73))
    sig = (Float64(content_width), Float64(rel_split), t.row_height, paint.font, paint.text_font)
    cache = _table_row_cache(edit.canvas, t.key, sig)
    text_y = min(t.row_height*0.7, 17.0)
    text_px = min(13.0, t.row_height*0.55)
    text_fill = Vellum.Solid(0.1, 0.16, 0.2)
    w1 = max(0.0, rel_split - 10.0)
    w2 = max(0.0, content_width - rel_split - 10.0)
    Vellum.with_state(edit) do body
        Vellum.clip(body,Vellum.rectangle_path(x,y+header+hh,content_width,max(0,h-header-hh)))
        for position in visible_rows(t,s,h)
            index = source_index(s,position)
            id = checked_row_id(t.source,index)
            yy = y+48+(position-s.first_row)*t.row_height
            if id == s.selected
                Vellum.rectangle!(body,x,yy,content_width,t.row_height;fill=Vellum.Solid(0.70,0.85,0.94))
            elseif iseven(position)
                Vellum.rectangle!(body,x,yy,content_width,t.row_height;fill=Vellum.Solid(0.93,0.95,0.97))
            end
            c1 = single_line(source_cell(t.source,index,1))
            c2 = single_line(source_cell(t.source,index,2))
            row_key = (index, c1, c2)
            row_group = lock(_TABLE_CACHE_LOCK) do
                cache.signature == sig ? get(cache.groups, row_key, nothing) : nothing
            end
            if row_group === nothing
                row_group = Vellum.capture_group(body) do row_edit
                    Vellum.with_group(row_edit) do g
                        workspace_text!(g,c1,paint.font,paint.text_font,5.0,text_y,text_px,text_fill,w1)
                        workspace_text!(g,c2,paint.font,paint.text_font,rel_split+5.0,text_y,text_px,text_fill,w2)
                    end
                end
                lock(_TABLE_CACHE_LOCK) do
                    if cache.signature == sig
                        length(cache.groups) >= _TABLE_ROW_LIMIT && empty!(cache.groups)
                        cache.groups[row_key] = row_group
                    end
                end
            end
            Vellum.emit_translated_group!(body, row_group, x, yy)
        end
    end
    track = max(0.0,h-48)
    if track>0
        Vellum.rectangle!(edit,x+content_width,y+48,18,track;fill=Vellum.Solid(0.83,0.87,0.89))
        visible = length(visible_rows(t,s,h))
        thumb = min(track,max(14.0,track*visible/s.count))
        maxfirst = max(1,s.count-max(1,visible)+1)
        pos = maxfirst==1 ? 0.0 : (s.first_row-1)/(maxfirst-1)
        Vellum.rectangle!(edit,x+content_width+3,y+48+pos*(track-thumb),12,thumb;fill=Vellum.Solid(0.40,0.52,0.60))
    end
end

"""Map table pointer coordinates to a toolbar, separator or one-based display row."""
function table_part(panel,t::Table,x,y)
    left,top,w,h = bounds(panel,t.key)
    s = table_state(panel,t.key)
    if y<top+24
        column = floor(Int,(x-left)/70)+1
        return column<=length(t.counts) ? -2-column : -100
    elseif y<top+48
        return abs(x-(left+max(0,w-18)*s.width))<=8 ? -1 : 0
    end
    x>=left+w-18 && return -101
    position = s.first_row+floor(Int,(y-top-48)/t.row_height)
    return position<=s.count && y<top+h ? position : 0
end

function table_pointer!(panel,t::Table,part,phase,x,y)
    left,top,w,h = bounds(panel,t.key)
    if part == -1 && phase in (:move,:up)
        return resize_column!(panel,t.key,(x-left)/max(1,w-18))
    elseif part == -101 && phase in (:move,:up)
        s = table_state(panel,t.key)
        count = length(visible_rows(t,TableState(s.count,1,s.selected,s.reversed,s.width),h))
        last = max(1,s.count-max(1,count)+1)
        fraction = clamp((y-top-48)/max(1,h-48),0,1)
        return scroll_rows!(panel,t.key,1+round(Int,fraction*(last-1)))
    end
    phase === :up && hit_input(panel,x,y) === t && table_part(panel,t,x,y)==part || return false
    if part == -100
        return reverse_rows!(panel,t.key)
    elseif part <= -3
        return set_row_count!(panel,t.key,t.counts[-part-2])
    elseif part > 0
        s = table_state(panel,t.key)
        return select_row!(panel,t.key,checked_row_id(t.source,source_index(s,part)))
    end
    return false
end

function table_key!(panel,t::Table,key::Symbol)
    s = table_state(panel,t.key)
    _,_,_,h = bounds(panel,t.key)
    positions = visible_rows(t,s,h)
    isempty(positions) && return false
    selected = findfirst(pos->checked_row_id(t.source,source_index(s,pos))==s.selected,positions)
    current = isnothing(selected) ? first(positions) : positions[selected]
    position = key === :home ? 1 : key === :end ? s.count : isnothing(selected) ? current :
               key === :up ? max(1,current-1) : key === :down ? min(s.count,current+1) : current
    key in (:home,:end,:up,:down) || return false
    changed = scroll_rows!(panel,t.key,position<first(positions) ? position : position>last(positions) ? position-length(positions)+1 : s.first_row)
    state = table_state(panel,t.key)
    return select_row!(panel,t.key,checked_row_id(t.source,source_index(state,position))) || changed
end

"""
    scroll_rows!(panel::Panel, x::Real, y::Real, delta::Integer)

Hit-test panel coordinates in logical pixels and scroll that table by
`delta` display rows. A positive delta moves toward the end. Return `false`
when no table was hit or its viewport stayed in place.
"""
function scroll_rows!(panel::Panel,x::Real,y::Real,delta::Integer)
    require_open(panel)
    widget = hit_input(panel,x,y)
    widget isa Table || return false
    state = table_state(panel,widget.key)
    start = state.first_row
    # Compare before converting or adding so arbitrarily large signed and
    # unsigned deltas saturate without overflowing machine integers.
    target = if delta >= 0
        delta >= state.count-start ? state.count : start+Int(delta)
    else
        delta <= 1-start ? 1 : start+Int(delta)
    end
    return scroll_rows!(panel,widget.key,target)
end


"""Route vertical GLFW wheel units to the hovered table, retaining sub-row motion."""
function scroll_wheel!(panel::Panel,x::Real,y::Real,delta::Real)
    require_open(panel)
    all(isfinite,(x,y,delta)) || throw(ArgumentError("wheel coordinates and delta must be finite"))
    iszero(delta) && return false
    widget = hit_input(panel,x,y)
    widget isa Table || return false
    key = widget.key
    state = table_state(panel,key)
    # Positive GLFW motion is upward; bound before integer conversion and
    # addition so even extreme finite deltas cannot overflow a row index.
    total = clamp(get(panel.wheel_carry,key,0.0)-Float64(delta),-Float64(state.count),Float64(state.count))
    _,_,_,height = bounds(panel,key)
    visible = length(visible_rows(widget,TableState(state.count,1,state.selected,state.reversed,state.width),height))
    last = max(1,state.count-max(1,visible)+1)
    if (state.first_row == 1 && total < 0) || (state.first_row == last && total > 0)
        delete!(panel.wheel_carry,key)
        return false
    end
    rows = trunc(Int,total)
    if iszero(rows)
        panel.wheel_carry[key] = total
        return false
    end
    # Publish the carry only after the retained update succeeds. A failing
    # row source leaves the previous fraction available for a retry.
    changed = scroll_rows!(panel,x,y,rows)
    current = table_state(panel,key).first_row
    remainder = total-rows
    if (current == 1 && remainder < 0) || (current == last && remainder > 0)
        delete!(panel.wheel_carry,key)
    else
        panel.wheel_carry[key] = remainder
    end
    return changed
end
