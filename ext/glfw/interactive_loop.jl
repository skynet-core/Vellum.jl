"""
    run_interactive(provider::H.Provider, app; platform=nothing, target=:cpu, reduced_motion=false, before_swap)

Open a desktop window for an interactive Vellum drawing. The GLFW host
selects the window system. Pointer, keyboard and clock actions use the same
transition table as browser Wasm.
`before_swap(window, state, image)` receives each completed presentation.
"""
function run_interactive(provider::H.Provider, app;platform=nothing,target=:cpu,reduced_motion=false,before_swap=nothing)
    width,height = Int.(first(app.frames).size)
    return H.with_frame_window(provider,width,height,app.title;platform,target) do window,present
        drive_interactive_window(window,present,app;reduced_motion,before_swap)
    end
end

"""
    settled_feedback_state(app, state)

Follow timed feedback transitions to a state without a timer. A cycle holds
the first state reached twice.
"""
function settled_feedback_state(app,state)
    iszero(app.timers[state][1]) && return state
    seen = BitSet()
    while app.timers[state][1] > 0 && !(state in seen)
        push!(seen,state)
        state = app.transitions[state,app.timers[state][2]]
    end
    return state
end

"""
    drive_interactive_window(window, present, app; reduced_motion=false, before_swap=nothing, clock=time_ns)

Dispatch input and timers on the owning thread. Draw again after a suspended
framebuffer becomes usable. `clock` supplies monotonic nanoseconds.
"""
function drive_interactive_window(window,present,app;reduced_motion=false,before_swap=nothing,
                                  clock=time_ns,on_poll=nothing,event_source=with_workshop_events)
    width,height = first(app.frames).size
    settle = reduced_motion && app.feedback
    state = settle ? settled_feedback_state(app,1) : 1
    input = InputState()
    function deadline(state,now)
        delay = app.timers[state][1]
        return settle || iszero(delay) ? nothing : now+UInt64(delay)*1_000_000
    end
    due = nothing
    previous = nothing
    return drive_window_events(window;on_poll,event_source) do samples,refresh,extent,logical,suspended
        now = clock()
        changed = false
        for sample in samples
            256 in sample.keys && return :close
            active = !suspended && minimum(sample.size) > 0
            x,y = active ? (sample.position[1]*width/sample.size[1],sample.position[2]*height/sample.size[2]) : (0.0,0.0)
            actions = input_actions!(input,app,state,x,y,sample.mouse,sample.keys;focused=active && sample.focused)
            last_state = state
            for action in actions
                state = app.transitions[state,action]
            end
            settle && (state = settled_feedback_state(app,state))
            changed |= last_state != state
        end
        if suspended
            previous = nothing
        else
            isnothing(previous) && (due = deadline(state,now))
            if !changed && !isnothing(due) && now >= due
                state = app.transitions[state,app.timers[state][2]]
                changed = true
            end
            changed && (due = deadline(state,now))
            if refresh || (state,extent) != previous
                inspect = isnothing(before_swap) ? nothing : image->before_swap(window,state,image)
                present(app.frames[state];before_swap=inspect)
                previous = (state,extent)
            else
                # A pipelined presenter may hold an undisplayed frame while idle.
                present(nothing;settle=true)
            end
        end
        if suspended || isnothing(due)
            return nothing
        end
        now = clock()
        return now >= due ? 0.0 : (due-now)*1e-9
    end
end
