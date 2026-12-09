enabled(panel::Panel,key::Symbol) = get(panel.enabled,key,true)

"""Update a mounted button caption while preserving its key, state and command."""
function set_caption!(panel::Panel,key::Symbol,caption::AbstractString)
    require_open(panel)
    row = panel.rows[key]
    widget = panel.widgets[row]
    widget isa Button || throw(ArgumentError("caption updates require a button"))
    next = Button(key,caption;enabled=widget.enabled,command=widget.command)
    next.caption == widget.caption && return false
    return commit!(panel,(row,);widget_update=row=>next)
end

"""Enable or disable a mounted button; disabling cancels its pending pointer gesture."""
function set_enabled!(panel::Panel,key::Symbol,flag::Bool)
    require_open(panel)
    row = panel.rows[key]
    panel.widgets[row] isa Button || throw(ArgumentError("enabled state applies to a button"))
    panel.enabled[key] == flag && return false
    next_focus = !flag && panel.focus === key ? nothing : panel.focus
    next_capture = !flag && panel.capture === key ? nothing : panel.capture
    return commit!(panel,(row,);focus=next_focus,capture=next_capture,enabled_update=key=>flag)
end


"""Reject new input after a host closes the panel."""
require_open(panel) = panel.closed && throw(ArgumentError("the panel is closed"))

"""Commit affected widget rows and model values together, then wake the view once."""
function commit!(panel, rows, updates=Pair{Int,WidgetValue}[]; focus=panel.focus, size=panel.size, active=panel.active, editor=nothing, capture=panel.capture, enabled_update=nothing, widget_update=nothing, design=panel.design)
    replacements = Dict(updates)
    picker_refs = Pair{NativePickerState,Dict{Symbol,Vellum.ResourceRef}}[]
    resize = size == panel.size ? (;) : (;size)
    Vellum.transaction!(panel.canvas; resize...) do edit
        if !isnothing(panel.pages) && (panel.size != size || active != panel.active || panel.design != design)
            chrome = WorkspacePaint(panel.pages,active,size,panel.font,panel.text_font,design)
            Vellum.replace_node!(edit,panel.chrome,chrome)
        end
        for i in rows
            if !isnothing(panel.pages) && !(panel.pages.owner[i] in (0,panel.active,active))
                continue
            end
            widget = !isnothing(widget_update) && first(widget_update) == i ? last(widget_update) : panel.widgets[i]
            new_value = get(replacements,i,panel.values[i])
            rect = panel_bounds(panel,widget.key,size,active)
            field = !isnothing(editor) && first(editor) === widget.key ? last(editor) : get(panel.editors,widget.key,nothing)
            is_enabled = !isnothing(enabled_update) && first(enabled_update) === widget.key ? last(enabled_update) : enabled(panel,widget.key)
            style = widget isa CodeLine ? get(replacements,panel.rows[last(widget.dependencies)],panel.values[panel.rows[last(widget.dependencies)]]) :
                widget isa Union{Choice,CodeTheme} && !isnothing(widget.visible) && !get(replacements,panel.rows[widget.visible],panel.values[panel.rows[widget.visible]]) ? "hidden" : ""
            paint = WidgetPaint(widget,new_value,rect,widget.key === focus,panel.font,panel.text_font,field,is_enabled,capture === widget.key,style,design)
            Vellum.replace_node!(edit,panel.ids[i],page_paint(paint,panel.pages,i,active))
            if widget isa DateField
                state = isnothing(panel.pages) || panel.pages.owner[i] in (0,active) ? new_value : DateState(new_value.value)
                Vellum.replace_node!(edit,panel.date_overlays[widget.key],DateOverlay(state,rect,size,panel.font,panel.text_font))
            end
            if is_native_picker(widget)
                state = panel.picker_states[widget.key]
                policy = widget isa ColorPicker ? widget.policy : 0
                refs = replace_picker_overlay!(edit,panel.picker_overlays[widget.key],state,rect,size,panel.font,panel.text_font,policy)
                push!(picker_refs,state=>refs)
            end
            if widget isa Button
                Vellum.replace_node!(edit,panel.button_overlays[widget.key],ButtonOverlay(rect,is_enabled && capture === widget.key))
            end
        end
    end
    for (state,refs) in picker_refs
        state.image_refs = refs
    end
    for (i,new_value) in updates
        panel.values[i] = new_value
    end
    isnothing(editor) || (panel.editors[first(editor)] = last(editor))
    isnothing(enabled_update) || (panel.enabled[first(enabled_update)] = last(enabled_update))
    isnothing(widget_update) || (panel.widgets[first(widget_update)] = last(widget_update))
    panel.design = design
    panel.focus,panel.size,panel.active,panel.capture = focus,size,active,capture
    VellumCanvasViews.invalidate!(panel.view)
    return true
end

"""Update only a button's pressed marker, preserving its shaped caption node."""
function commit_pressed!(panel,key)
    rect = bounds(panel,key)
    Vellum.transaction!(panel.canvas) do edit
        Vellum.replace_node!(edit,panel.button_overlays[key],ButtonOverlay(rect,enabled(panel,key) && panel.capture === key))
    end
    VellumCanvasViews.invalidate!(panel.view)
    return true
end

"""Evaluate subscribers of one source, retaining any label whose displayed value is identical."""
function set_input!(panel,key,new_value;editor=nothing)
    i = panel.rows[key]
    panel.values[i] == new_value && isnothing(editor) && return false
    updates = Pair{Int,WidgetValue}[i=>new_value]
    for j in panel.subscribers[i]
        label = panel.widgets[j]
        if label isa Union{Choice,CodeTheme}
            push!(updates,j=>panel.values[j])
        else
            if label isa CodeLine && new_value isa CodeThemeState && panel.values[i] isa CodeThemeState
                before = panel.values[i]::CodeThemeState
                after = new_value::CodeThemeState
                if before.dark == after.dark && all(t -> code_rgb(before,t.second) == code_rgb(after,t.second),label.tokens)
                    continue
                end
            end
            args = map(k -> k === key ? new_value : value(panel,k),label.dependencies)
            text = output_value(label,args)
            (text != panel.values[j] || label isa CodeLine) && push!(updates,j=>text)
        end
    end
    next_focus = panel.focus
    next_capture = panel.capture
    if new_value === false
        if !isnothing(next_focus)
            focused = panel.widgets[panel.rows[next_focus]]
            focused isa Union{Choice,CodeTheme} && focused.visible === key && (next_focus = nothing)
        end
        captured = next_capture isa Pair ? first(next_capture) : next_capture
        if !isnothing(captured)
            target = panel.widgets[panel.rows[captured]]
            target isa Union{Choice,CodeTheme} && target.visible === key && (next_capture = nothing)
        end
    end
    result = commit!(panel,first.(updates),updates;focus=next_focus,capture=next_capture,
                     editor=isnothing(editor) ? nothing : key=>editor)
    for j in panel.subscribers[i]
        swatch = panel.widgets[j]
        swatch isa ColorSwatch && swatch.picker || continue
        capturing = panel.capture isa Pair && first(panel.capture) === swatch.key
        capturing && continue
        state = panel.picker_states[swatch.key]
        rgb = map(k -> value(panel,k),swatch.dependencies)
        state.color = picker_reconcile_rgb(state.color,rgb)
        state.open && picker_redraw!(panel,swatch.key)
    end
    return result
end

"""Atomically update multiple RGB dependency channels and subscribers in one canvas commit."""
function set_rgb_inputs!(panel::Panel, deps::NTuple{3,Symbol}, rgb)
    changed_rows = Dict{Int,WidgetValue}()
    for i in 1:3
        r = panel.rows[deps[i]]
        panel.values[r] == rgb[i] || (changed_rows[r] = rgb[i])
    end
    isempty(changed_rows) && return false
    affected = collect(keys(changed_rows))
    seen_subs = Set{Int}()
    for r in keys(changed_rows)
        for j in panel.subscribers[r]
            j in seen_subs && continue
            push!(seen_subs, j)
            label = panel.widgets[j]
            args = map(k -> get(changed_rows, panel.rows[k], value(panel, k)), label.dependencies)
            text = output_value(label, args)
            if text != panel.values[j] || label isa CodeLine
                changed_rows[j] = text
                push!(affected, j)
            end
        end
    end
    return commit!(panel, affected, collect(changed_rows))
end

"""Commit a portable increment and its dependent labels as one canvas transaction."""
function activate_increment!(panel,button::Button)
    key = button.command.target
    target = panel.widgets[panel.rows[key]]
    current = value(panel,key)
    next = if target isa NumberField
        current < last(target.range) ? current+1 : current
    else
        index = searchsortedfirst(target.range,current)
        target.range[min(index+1,length(target.range))]
    end
    changed = Dict{Int,WidgetValue}(panel.rows[button.key]=>Base.checked_add(value(panel,button.key),1),panel.rows[key]=>next)
    for i in union(panel.subscribers[panel.rows[button.key]],panel.subscribers[panel.rows[key]])
        label = panel.widgets[i]
        args = map(k -> get(changed,panel.rows[k],value(panel,k)),label.dependencies)
        changed[i] = output_value(label,args)
    end
    editor = target isa NumberField ? key=>FieldEditor(string(next),panel.text_font) : nothing
    updates = collect(changed)
    return commit!(panel,first.(updates),updates;editor)
end

"""Set a number and synchronize its editable display."""
function set_number!(panel,widget::NumberField,number)
    next = clamp(number,first(widget.range),last(widget.range))
    next == value(panel,widget.key) && panel.editors[widget.key].mark.text == string(next) && return false
    editor = FieldEditor(string(next),panel.text_font)
    return set_input!(panel,widget.key,next;editor)
end

"""Give a mounted input keyboard focus, or pass nothing to blur the panel."""
function focus!(panel::Panel,key::Union{Nothing,Symbol})
    require_open(panel)
    key === panel.focus && return false
    rows = Int[]
    if key !== nothing
        row = panel.rows[key]
        panel.widgets[row] isa Button && !enabled(panel,key) && throw(ArgumentError("a disabled button cannot receive focus"))
        is_output(panel.widgets[row]) && !is_native_picker(panel.widgets[row]) && throw(ArgumentError("an output cannot receive keyboard focus"))
        !visible_input(panel,panel.widgets[row]) && throw(ArgumentError("a hidden control cannot receive focus"))
        onpage(panel,row) || throw(ArgumentError("select the control's page before focusing it"))
        panel.widgets[row] isa PageTab && row != panel.active && return selectpage!(panel,key)
        push!(rows,row)
    end
    if !isnothing(panel.focus)
        prior = panel.widgets[panel.rows[panel.focus]]
        if prior isa DateField && (panel.values[panel.rows[prior.key]]::DateState).open
            date_command!(panel,prior,:cancel)
        end
        if is_native_picker(prior) && panel.picker_states[prior.key].open
            panel.picker_states[prior.key].open = false
            picker_redraw!(panel,prior.key)
        end
    end
    normalization = nothing
    if !isnothing(panel.focus)
        old = panel.widgets[panel.rows[panel.focus]]
        if old isa NumberField
            current = panel.editors[old.key]
            text = current.mark.text
            if isempty(text) || parse(BigInt,text) != value(panel,old.key)
                formatted = FieldEditor(string(value(panel,old.key)),panel.text_font)
                normalization = old.key=>FieldEditor(formatted.mark,formatted.layout,current.undo,current.redo)
            end
        end
    end
    isnothing(panel.focus) || push!(rows,panel.rows[panel.focus])
    changed = commit!(panel,rows;focus=key,editor=normalization)
    if !isnothing(panel.link_return) && key !== panel.link_return
        panel.link_return = nothing
        panel.link_awaiting = false
    end
    return changed
end

"""Replace the focused field’s selection with committed Unicode text. Return whether the panel was redrawn."""
function input_text!(panel::Panel,text::AbstractString)
    require_open(panel)
    key = panel.focus
    isnothing(key) && return false
    widget = panel.widgets[panel.rows[key]]
    if is_native_picker(widget) && panel.picker_states[key].open
        return picker_number!(panel,widget,single_line(text))
    end
    panel.widgets[panel.rows[key]] isa Union{TextField,NumberField} || return false
    isempty(text) && return false
    mark = panel.editors[key].mark
    lo,hi = minmax(mark.anchor,mark.caret)
    return replace_text!(panel,key,lo,hi,single_line(text))
end

"""
    key!(panel, key) -> Bool

Tab and shift-tab traverse inputs. On a text field `:left`, `:right`, `:home`
and `:end` move the logical caret. Their `:shift_` variants extend selection.
`:select_all`, `:backspace`, `:delete`, `:undo` and `:redo` edit the field.
A slider responds to `:left`, `:right`, `:home` and `:end`.
A choice accepts the arrow keys to cycle options, and `:home` or `:end` to jump.
Space toggles a checkbox. Space or Enter activates a push button.
"""
function key!(panel::Panel,key::Symbol)
    require_open(panel)
    focus = panel.focus
    if !isnothing(focus) && key in (:tab,:shift_tab)
        widget = panel.widgets[panel.rows[focus]]
        if is_native_picker(widget) && panel.picker_states[focus].open
            state = panel.picker_states[focus]
            policy = widget isa ColorPicker ? widget.policy : 0
            parts = [i for i in 1:12 if i != 7 && picker_part_rect((0.0,0.0,240.0,370.0),i,policy,state.color.a < 0)[3] > 0]
            index = findfirst(==(state.part),parts)
            index = isnothing(index) ? 1 : mod1(index + (key === :tab ? 1 : -1),length(parts))
            state.part = parts[index]
            state.buffer = ""
            return picker_redraw!(panel,focus)
        end
    end
    if key in (:tab,:shift_tab)
        n = length(panel.widgets)
        direction = key === :tab ? 1 : -1
        start = isnothing(focus) ? (direction > 0 ? 0 : 1) : panel.rows[focus]
        for j in 1:n
            i = mod1(start+j*direction,n)
            widget = panel.widgets[i]
            onpage(panel,i) || continue
            is_output(widget) && !is_native_picker(widget) && continue
            visible_input(panel,widget) || continue
            widget isa Button && !enabled(panel,widget.key) && continue
            widget isa PageTab && i != panel.active && continue
            return focus!(panel,widget.key)
        end
        return false
    end
    isnothing(focus) && return false
    widget = panel.widgets[panel.rows[focus]]
    previous = value(panel,focus)
    if is_native_picker(widget)
        state = panel.picker_states[focus]
        if key in (:enter,:space) && !state.open
            return picker_apply!(panel,widget,100,0,0)
        elseif key === :escape && state.open
            state.open = false
            return picker_redraw!(panel,focus)
        elseif state.open && key === :backspace && 3 <= state.part <= 6
            text = isempty(state.buffer) ? "" : chop(state.buffer)
            state.buffer = ""
            return isempty(text) ? picker_redraw!(panel,focus) : picker_number!(panel,widget,text)
        elseif state.open && key === :enter && 3 <= state.part <= 6
            state.buffer = ""
            state.part = 10
            return picker_redraw!(panel,focus)
        elseif state.open && key in (:enter,:space) && state.part in (1,2,8,9)
            return picker_apply!(panel,widget,state.part,0,0)
        elseif state.open && key in (:left,:right,:up,:down)
            c = state.color
            dx = key === :right ? 0.01 : key === :left ? -0.01 : 0.0
            dy = key === :up ? 0.01 : key === :down ? -0.01 : 0.0
            delta = dx == 0 ? dy : dx
            if 3 <= state.part <= 6
                index = state.part-2
                current = state.linear ? picker_to_linear(c)[index] : picker_to_srgba(c)[index]
                state.buffer = ""
                return picker_number_value!(panel,widget,current+sign(delta)*(state.linear ? 0.003 : 1))
            end
            state.color = state.part == 11 ? PickerColor(clamp(c.h+delta,0,1),c.s,c.v,c.a) :
                state.part == 12 ? PickerColor(c.h,c.s,c.v,clamp(c.a+delta,0,1)) :
                state.part == 10 ? PickerColor(c.h,clamp(c.s+dx,0,1),clamp(c.v+dy,0,1),c.a) : c
            if widget isa ColorSwatch
                rgb = picker_to_srgba(state.color)
                set_rgb_inputs!(panel,widget.dependencies,rgb)
            else
                set_input!(panel,focus,state.color)
            end
            return picker_redraw!(panel,focus)
        end
        return false
    elseif widget isa PageTab && key in (:left,:right,:up,:down,:home,:end)
        n = length(panel.pages.pages)
        next = key === :home ? 1 : key === :end ? n : mod1(panel.active + (key in (:right,:down) ? 1 : -1),n)
        return selectpage!(panel,panel.pages.pages[next].key)
    elseif widget isa CodeTheme
        return theme_key!(panel,widget,key)
    elseif widget isa DateField
        state = panel.values[panel.rows[widget.key]]::DateState
        if !state.open
            return key in (:enter,:space) ? date_command!(panel,widget,:open) : false
        end
        if key in (:left,:right,:up,:down)
            offset = key === :left ? -1 : key === :right ? 1 : key === :up ? -7 : 7
            return date_command!(panel,widget,:shift_day,offset)
        end
        command = key === :escape ? :cancel : key === :enter ? :save : key === :page_up ? :prev_month : key === :page_down ? :next_month : :none
        return date_command!(panel,widget,command)
    elseif widget isa Table
        return table_key!(panel,widget,key)
    elseif widget isa Union{TextField,NumberField}
        return field_key!(panel,focus,key)
    elseif widget isa Slider && key in (:left,:right,:home,:end)
        n = length(widget.range)
        index = searchsortedfirst(widget.range,previous)
        next = key === :home ? 1 : key === :end ? n : clamp(index + (key === :right ? 1 : -1),1,n)
        return set_input!(panel,focus,widget.range[next])
    elseif (widget isa CheckBox && key === :space) || (widget isa Button && key in (:space,:enter)) || (widget isa Link && key === :enter)
        return activate!(panel,widget)
    elseif widget isa Choice && key in (:left,:right,:up,:down,:home,:end)
        index = findfirst(==(previous),widget.options)
        n = length(widget.options)
        step = key in (:left,:up) ? -1 : 1
        next = key === :home ? 1 : key === :end ? n : mod1(index + step,n)
        return set_input!(panel,focus,widget.options[next])
    end
    return false
end

"""Check a conditional input without modifying its retained value."""
visible_input(panel,widget) = !(widget isa Union{Choice,CodeTheme}) || isnothing(widget.visible) || value(panel,widget.visible)

"""Return the input under a logical point; gaps and labels have no pointer actions."""
function hit_input(panel,x,y)
    for (i,widget) in pairs(panel.widgets)
        is_native_picker(widget) && onpage(panel,i) && picker_hit(panel,widget,x,y) != 0 && return widget
    end
    for (i,widget) in pairs(panel.widgets)
        widget isa DateField && onpage(panel,i) && date_part(panel,widget,x,y) != 0 && return widget
    end
    for (i,widget) in pairs(panel.widgets)
        onpage(panel,i) && !is_output(widget) && visible_input(panel,widget) && (!(widget isa Button) || enabled(panel,widget.key)) || continue
        left,top,w,h = bounds(panel,widget.key)
        left <= x < left+w && top <= y < top+h && return widget
    end
    return nothing
end

"""Map the pointer to the closest member of a slider's range, clamping at either endpoint."""
function drag!(panel,widget,x)
    left,span = track(bounds(panel,widget.key))
    fraction = clamp((x-left)/span,0,1)
    index = 1+round(Int,fraction*(length(widget.range)-1))
    return set_input!(panel,widget.key,widget.range[index])
end

"""Return the option index under a pointer already inside this choice's row."""
function choice_at(panel,widget,x)
    left,_,width,_ = bounds(panel,widget.key)
    count = length(widget.options)
    return clamp(floor(Int,(x-left)/width*count)+1,1,count)
end

"""Find the closest visual insertion point, including RTL runs and horizontal scrolling."""
function field_hit(panel,key,x)
    editor = panel.editors[key]
    rect = bounds(panel,key)
    if panel.widgets[panel.rows[key]] isa NumberField
        left,y,w,h = rect
        handle = min(20,w/4)
        rect = (left+handle,y,w-handle,h)
    end
    view = field_view(rect,editor,panel.focus === key,panel.text_font.text_size)
    local_x = (x-view.origin)/view.scale
    return argmin(i -> abs(caret_position(editor.layout,i)-local_x),0:length(editor.layout.edges))
end

"""
    pointer!(panel, phase, x, y) -> Bool

Deliver logical coordinates and a primary-pointer `:down`, `:move`, `:up`,
or `:cancel`. A pressed slider captures the pointer through release while
preserving keyboard focus. Hover alone schedules no draw. Returns whether
the visual state changed.
"""
function pointer!(panel::Panel,phase::Symbol,x::Real,y::Real)
    require_open(panel)
    phase in (:down,:move,:up,:cancel) || throw(ArgumentError("unknown pointer phase"))
    isfinite(x) && isfinite(y) || throw(ArgumentError("pointer coordinates must be finite"))
    if phase === :down
        widget = hit_input(panel,x,y)
        closed_picker = false
        for (key,state) in panel.picker_states
            if state.open && (isnothing(widget) || widget.key !== key)
                state.open = false
                picker_redraw!(panel,key)
                closed_picker = true
            end
        end
        previous = panel.capture
        panel.capture = nothing
        canceled = (previous isa Symbol && panel.widgets[panel.rows[previous]] isa Button && commit_pressed!(panel,previous)) || closed_picker
        if is_native_picker(widget)
            part = picker_hit(panel,widget,x,y)
            panel.capture = widget.key => (-400-part)
            changed = focus!(panel,widget.key)
            return picker_apply!(panel,widget,part,x,y) || changed || canceled
        end
        if widget isa CodeTheme
            left,top,width,height = bounds(panel,widget.key)
            row = clamp(floor(Int,5*(y-top)/height),0,4)
            panel.capture = widget.key => (row >= 2 && x < left+0.86width ? -300-row : -300)
            changed = focus!(panel,widget.key)
            return theme_pointer!(panel,widget,x,y) || changed || canceled
        end
        if widget isa DateField
            panel.capture = widget.key => date_part(panel,widget,x,y)
            return focus!(panel,widget.key) || canceled
        end
        if widget isa Table
            part = table_part(panel,widget,x,y)
            panel.capture = widget.key => part
            return focus!(panel,widget.key) || canceled
        end
        if widget isa PageTab
            panel.capture = widget.key
            return canceled
        end
        if widget isa Slider
            changed = drag!(panel,widget,x)
            panel.capture = widget.key
            return changed || canceled
        end
        if widget isa NumberField && x < bounds(panel,widget.key)[1]+min(20,bounds(panel,widget.key)[3]/4)
            panel.capture = widget.key => -200
            changed = focus!(panel,widget.key)
            left,_,width,_ = bounds(panel,widget.key)
            fraction = clamp((x-left)/max(1,min(20,width/4)),0,1)
            dragged = set_number!(panel,widget,first(widget.range)+round(Int,fraction*(last(widget.range)-first(widget.range))))
            return changed || dragged || canceled
        end
        if widget isa Union{TextField,NumberField}
            caret = field_hit(panel,widget.key,x)
            changed = focus!(panel,widget.key)
            selected = select_field!(panel,widget.key,caret,caret)
            panel.capture = widget.key
            return changed || selected || canceled
        end
        if widget isa Choice
            panel.capture = widget.key => choice_at(panel,widget,x)
            return focus!(panel,widget.key) || canceled
        end
        if widget isa Union{CheckBox,Button,Link}
            panel.capture = widget.key
            changed = focus!(panel,widget.key)
            return (widget isa Button && !changed ? commit_pressed!(panel,widget.key) : changed) || canceled
        end
        return canceled
    end
    isnothing(panel.capture) && return false
    capture = panel.capture
    phase === :move || (panel.capture = nothing)
    if phase === :cancel
        if capture isa Symbol && panel.widgets[panel.rows[capture]] isa Button
            return commit_pressed!(panel,capture)
        end
        return false
    end
    if capture isa Pair
        key,index = capture
        widget = panel.widgets[panel.rows[key]]
        if is_native_picker(widget)
            -412 <= index <= -401 || return false
            part = -400-index
            if phase === :move && 3 <= part <= 6
                state = panel.picker_states[key]
                state.buffer = ""
                return picker_number_value!(panel,widget,state.drag_value+(x-state.drag_x)*(state.linear ? 0.003 : 0.5))
            end
            phase === :move && part in (10,11,12) || return false
            return picker_apply!(panel,widget,part,x,y)
        end
        if widget isa CodeTheme
            -304 <= index <= -300 || return false
            phase === :move && index <= -302 || return false
            return theme_pointer!(panel,widget,x,y;fixed_row=-300-index)
        end
        if widget isa DateField
            phase === :up && date_part(panel,widget,x,y) == index || return false
            command = index == 1 ? :open : index == 2 ? :prev_month : index == 3 ? :next_month : index == 4 ? :cancel : index == 5 ? :save : index == 6 ? :select_month : index == 7 ? :select_year : index >= 10000 ? :year : index >= 100 ? :month : :day
            arg = index >= 10000 ? index-10000 : index >= 100 ? index-100 : index-10
            return date_command!(panel,widget,command,arg)
        end
        widget isa Table && return table_pointer!(panel,widget,index,phase,x,y)
        if widget isa NumberField
            index == -200 || return false
            phase === :up && return false
            left,_,width,_ = bounds(panel,key)
            fraction = clamp((x-left)/max(1,min(20,width/4)),0,1)
            return set_number!(panel,widget,first(widget.range)+round(Int,fraction*(last(widget.range)-first(widget.range))))
        end
        choice = widget::Choice
        phase === :up && hit_input(panel,x,y) === choice && choice_at(panel,choice,x) == index || return false
        return set_input!(panel,key,choice.options[index])
    end
    key = capture::Symbol
    captured = panel.widgets[panel.rows[key]]
    if captured isa Union{PageTab,Button,CheckBox,Link}
        phase === :up || return false
        if hit_input(panel,x,y) !== captured
            return captured isa Button ? commit_pressed!(panel,key) : false
        end
        if captured isa Button
            before = Vellum.snapshot(panel.canvas)
            try
                return activate!(panel,captured)
            catch
                if Vellum.snapshot(panel.canvas) === before
                    try
                        commit_pressed!(panel,key)
                    catch
                        # Preserve the original command/formatter error.
                    end
                end
                rethrow()
            end
        end
        return captured isa PageTab ? focus!(panel,key) : activate!(panel,captured)
    end
    captured isa Slider && return drag!(panel,captured,x)
    return select_field!(panel,key,panel.editors[key].mark.anchor,field_hit(panel,key,x))
end

"""Reflow mounted rows at the new logical size while preserving keys, values, and keyboard focus."""
function Base.resize!(panel::Panel,size::Tuple{Real,Real})
    require_open(panel)
    dimensions = panel_size(size)
    dimensions == panel.size && return false
    updates = Pair{Int,WidgetValue}[]
    for (i,widget) in pairs(panel.widgets)
        widget isa Table || continue
        s = panel.values[i]::TableState
        rect = panel_bounds(panel,widget.key,dimensions,panel.active)
        rows = length(visible_rows(widget,TableState(s.count,1,s.selected,s.reversed,s.width),rect[4]))
        first = min(s.first_row,max(1,s.count-max(1,rows)+1))
        first == s.first_row || push!(updates,i=>TableState(s.count,first,s.selected,s.reversed,s.width))
    end
    return commit!(panel,eachindex(panel.widgets),updates;size=dimensions)
end

function date_command!(panel,widget::DateField,command::Symbol,argument::Int=0)
    i = panel.rows[widget.key]
    old = panel.values[i]::DateState
    next = date_transition(old,command,argument)
    next == old && return false
    updates = Pair{Int,WidgetValue}[i=>next]
    if next.value != old.value
        for j in panel.subscribers[i]
            label = panel.widgets[j]
            args = map(k -> k === widget.key ? next.value : value(panel,k),label.dependencies)
            text = output_value(label,args)
            text != panel.values[j] && push!(updates,j=>text)
        end
    end
    return commit!(panel,first.(updates),updates)
end

function date_part(panel,widget,x,y)
    0 <= x < panel.size[1] && 0 <= y < panel.size[2] || return 0
    rect = bounds(panel,widget.key)
    left,top,w,h = rect
    left <= x < left+w && top <= y < top+h && return 1
    s = panel.values[panel.rows[widget.key]]::DateState
    s.open || return 0
    g = date_geometry(rect,panel.size)
    g.scale > 0 || return 0
    g.x <= x < g.x+g.width && g.y <= y < g.y+176*g.scale || return 0
    if y < g.y+g.header
        f = (x-g.x)/g.width
        return f < 0.2 ? 2 : f < 0.45 ? 6 : f < 0.8 ? 7 : 3
    elseif y >= g.y+151*g.scale
        return x < g.x+g.width/2 ? 4 : 5
    end
    if s.select !== :none
        row = floor(Int,(y-g.y-27*g.scale)/(30*g.scale))
        col = floor(Int,(x-g.x)/(g.width/3))
        0 <= row < 4 && 0 <= col < 3 || return 0
        index = row*3+col
        return s.select === :month ? 101+index : 10000+clamp(Dates.year(s.draft)-5,1000,9988)+index
    end
    row = floor(Int,(y-g.y-g.header)/g.row)
    col = clamp(floor(Int,(x-g.x)/g.cell),0,6)
    firstday = Dates.Date(Dates.year(s.draft),Dates.month(s.draft),1)
    day = row*7+col-Dates.dayofweek(firstday)+2
    return 1 <= day <= Dates.daysinmonth(firstday) ? 10+day : 0
end

"""Switch surface design while retaining widget state and node IDs."""
function design!(panel::Panel, design::AbstractDesign)
    require_open(panel)
    panel.design == design && return false
    design_recipe_values(design)
    commit!(panel,eachindex(panel.widgets);design)
end
