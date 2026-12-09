"""
    DateField(key; value=Dates.today())

A retained Gregorian date selector. Each mount owns its own draft; canceling
an edit leaves the committed `Dates.Date` unchanged.
"""
struct DateField <: Widget
    key::Symbol
    initial::Dates.Date
    function DateField(key::Symbol; value::Dates.Date=Dates.today())
        1000 <= Dates.year(value) <= 9999 || throw(ArgumentError("date year must be in 1000:9999"))
        new(key,value)
    end
end

"""Immutable date editing state, suitable for transactional retained updates."""
struct DateState
    value::Dates.Date
    draft::Dates.Date
    open::Bool
    select::Symbol
end
DateState(value::Dates.Date) = DateState(value,value,false,:none)
DateState(value::Dates.Date,draft::Dates.Date,open::Bool) = DateState(value,draft,open,:none)

"""Apply a calendar command without mutating its previous state."""
function date_transition(s::DateState, command::Symbol, argument::Int=0)
    command === :open && return DateState(s.value,s.value,true)
    !s.open && return s
    command === :cancel && return DateState(s.value,s.value,false)
    command === :save && return DateState(s.draft,s.draft,false)
    command === :select_month && return DateState(s.value,s.draft,true,s.select === :month ? :none : :month)
    command === :select_year && return DateState(s.value,s.draft,true,s.select === :year ? :none : :year)
    date = s.draft
    if command === :shift_day
        next = date + Dates.Day(argument)
        1000 <= Dates.year(next) <= 9999 || return s
        date = next
    elseif command === :day
        1 <= argument <= Dates.daysinmonth(date) || return s
        date = Dates.Date(Dates.year(date),Dates.month(date),argument)
    elseif command === :month || command === :year || command === :prev_month || command === :next_month || command === :prev_year || command === :next_year
        y,m = Dates.year(date),Dates.month(date)
        command === :month && (m = argument)
        command === :year && (y = argument)
        command === :prev_month && (m -= 1)
        command === :next_month && (m += 1)
        command === :prev_year && (y -= 1)
        command === :next_year && (y += 1)
        if m == 0
            y -= 1; m = 12
        elseif m == 13
            y += 1; m = 1
        end
        1000 <= y <= 9999 && 1 <= m <= 12 || return s
        date = Dates.Date(y,m,min(Dates.day(date),Dates.daysinmonth(Dates.Date(y,m,1))))
    else
        return s
    end
    return DateState(s.value,date,true)
end

"""Calendar popup geometry in panel coordinates."""
function date_geometry(rect,size)
    x,y,w,h = rect
    width = min(210.0,w)
    cell = width/7
    x = max(0,min(x,size[1]-width))
    below = max(0,size[2]-(y+h))
    above = max(0,y)
    down = below >= above
    scale = min(1.0,max(below,above)/178)
    top = down ? y+h : y-178*scale
    return (;x,y=top,width,cell,scale,header=25*scale,row=21*scale)
end
