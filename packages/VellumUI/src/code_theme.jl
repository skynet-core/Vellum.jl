export CodeTheme, code_theme_color, code_theme_palette, code_theme_token, set_code_color!, select_code_palette!, select_code_token!, reset_code_theme!

const CODE_KINDS = (:comment,:call,:keyword,:number,:string,:punctuation)
const CODE_LIGHT = (0x63766a,0x2359ad,0x7737a8,0xa34a17,0x28732f,0x4e5962)
const CODE_DARK = (0x87929e,0x82aaff,0xc792ea,0xf78c6c,0xc3e88d,0xc6cbd1)
"""Immutable mounted palette state; each panel owns independent values."""
struct CodeThemeState
    dark::Bool
    selected::Int
    cursor::Int
    light::NTuple{6,UInt32}
    dark_colors::NTuple{6,UInt32}
end
const CODE_DEFAULT = CodeThemeState(false,1,0,UInt32.(CODE_LIGHT),UInt32.(CODE_DARK))

"""`CodeTheme(key; visible=nothing)` is a retained, independently editable light/dark syntax palette.

A named checkbox may hide the editor without discarding its state. Bind a `CodeLine`
to this key. Colors are RGB integers; the public palette, token, color and reset
operations also work on mounted panels. Reset affects only the active palette.
"""
struct CodeTheme <: Widget
    key::Symbol
    visible::Union{Nothing,Symbol}
    CodeTheme(key::Symbol;visible::Union{Nothing,Symbol}=nothing) = new(key,visible)
end

code_dark(s::CodeThemeState) = s.dark
code_token(s::CodeThemeState) = s.selected
code_cursor(s::CodeThemeState) = s.cursor
function code_rgb(s::CodeThemeState,kind::Symbol)
    i = findfirst(==(kind),CODE_KINDS)
    isnothing(i) && return s.dark ? 0xe5e9ef : 0x202a33
    return (s.dark ? s.dark_colors : s.light)[i]
end
function code_edit(s::CodeThemeState;palette=nothing,token=nothing,cursor=nothing,kind=nothing,rgb=nothing,reset=false)
    dark = isnothing(palette) ? s.dark : palette === :dark
    light, dark_colors = s.light, s.dark_colors
    if reset
        dark ? (dark_colors = UInt32.(CODE_DARK)) : (light = UInt32.(CODE_LIGHT))
    elseif !isnothing(kind)
        i = findfirst(==(kind),CODE_KINDS)
        isnothing(i) && throw(ArgumentError("unknown syntax token class"))
        rgb isa Integer && 0 <= rgb <= 0xffffff || throw(ArgumentError("RGB must be an integer in 0:0xffffff"))
        if dark
            dark_colors = Base.setindex(dark_colors,UInt32(rgb),i)
        else
            light = Base.setindex(light,UInt32(rgb),i)
        end
    end
    return CodeThemeState(dark,isnothing(token) ? s.selected : token,isnothing(cursor) ? s.cursor : cursor,light,dark_colors)
end
function theme_input(panel,key)
    require_open(panel)
    i = get(panel.rows,key,0)
    i > 0 && panel.widgets[i] isa CodeTheme || throw(ArgumentError("expected a mounted CodeTheme"))
    return panel.values[i]::CodeThemeState
end
"""Return the active syntax palette (`:light` or `:dark`) of a mounted theme."""
code_theme_palette(panel,key::Symbol) = code_dark(theme_input(panel,key)) ? :dark : :light
"""Return the selected syntax token class of a mounted theme."""
code_theme_token(panel,key::Symbol) = CODE_KINDS[code_token(theme_input(panel,key))]
"""Return the active palette's RGB integer for a syntax token class."""
function code_theme_color(panel,key::Symbol,kind::Symbol)
    kind in CODE_KINDS || throw(ArgumentError("unknown syntax token class"))
    return code_rgb(theme_input(panel,key),kind)
end

"""Select `:light` or `:dark`, retaining both palettes and the selected token."""
function select_code_palette!(panel,key::Symbol,palette::Symbol)
    palette in (:light,:dark) || throw(ArgumentError("palette must be :light or :dark"))
    set_input!(panel,key,code_edit(theme_input(panel,key);palette))
end
"""Select one of `:comment`, `:call`, `:keyword`, `:number`, `:string` or `:punctuation`."""
function select_code_token!(panel,key::Symbol,kind::Symbol)
    i = findfirst(==(kind),CODE_KINDS)
    isnothing(i) && throw(ArgumentError("unknown syntax token class"))
    set_input!(panel,key,code_edit(theme_input(panel,key);token=i))
end
"""Set one token color in the active palette to an RGB integer from `0` to `0xffffff`."""
function set_code_color!(panel,key::Symbol,kind::Symbol,rgb::Integer)
    set_input!(panel,key,code_edit(theme_input(panel,key);kind,rgb))
end
"""Restore the default colors of the active palette without changing the other palette."""
reset_code_theme!(panel,key::Symbol) = set_input!(panel,key,code_edit(theme_input(panel,key);reset=true))

function theme_pointer!(panel,widget,x,y;fixed_row=nothing)
    left,top,w,h = bounds(panel,widget.key)
    u,v = clamp((x-left)/w,0,1),clamp((y-top)/h,0,0.999999)
    state = theme_input(panel,widget.key)
    row = isnothing(fixed_row) ? floor(Int,5v) : fixed_row
    if row == 0
        next = code_edit(state;palette=u < 0.5 ? :light : :dark,cursor=0)
    elseif row == 1
        next = code_edit(state;token=min(6,1+floor(Int,6u)),cursor=1)
    elseif isnothing(fixed_row) && u >= 0.86
        row == 3 || return false
        next = code_edit(state;reset=true,cursor=5)
    else
        channel = row-1
        kind = CODE_KINDS[code_token(state)]
        rgb = code_rgb(state,kind)
        shift = 8*(3-channel)
        channel_value = round(Int,255clamp((u-0.2)/0.65,0,1))
        rgb = (rgb & ~(255 << shift)) | (channel_value << shift)
        next = code_edit(state;kind,rgb,cursor=channel+1)
    end
    return set_input!(panel,widget.key,next)
end
function theme_key!(panel,widget,key)
    state = theme_input(panel,widget.key)
    cursor = code_cursor(state)
    if key in (:up,:down)
        return set_input!(panel,widget.key,code_edit(state;cursor=mod(cursor+(key === :down ? 1 : -1),6)))
    elseif cursor == 5 && key in (:space,:enter)
        return reset_code_theme!(panel,widget.key)
    elseif key in (:left,:right,:home,:end)
        delta = key === :left ? -1 : 1
        if cursor == 0
            return select_code_palette!(panel,widget.key,key === :home || key === :left ? :light : :dark)
        elseif cursor == 1
            token = key === :home ? 1 : key === :end ? 6 : mod1(code_token(state)+delta,6)
            return set_input!(panel,widget.key,code_edit(state;token))
        elseif cursor in 2:4
            kind = CODE_KINDS[code_token(state)]
            rgb = code_rgb(state,kind)
            shift = 8*(4-cursor)
            old = (rgb >> shift) & 255
            v = key === :home ? 0 : key === :end ? 255 : clamp(old+delta,0,255)
            return set_code_color!(panel,widget.key,kind,(rgb & ~(255 << shift)) | (v << shift))
        end
    end
    return false
end
