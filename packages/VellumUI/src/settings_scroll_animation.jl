# Included in PortableSettings. Direct manipulation always takes control back
# from an animated keyboard scroll, including when the scrollbar changes size.
const SCROLL_GROUP = Int32(173)
const SCROLL_SPEED = Int32(174)
const SCROLL_MIN_TIME = Int32(175)
const SCROLL_MAX_TIME = Int32(176)
const SCROLL_DURATION = Int32(177)
const SCROLL_START = Int32(178)
const SCROLL_FROM = Int32(179)
const SCROLL_TO = Int32(180)

@inline function scroll_rows(p,x,y,w,z,ink,control)
    x+=29z; w=max(0.0,w-44z)
    open=P.bool_at(SCROLL_GROUP)
    y=SS.group(p,Val(:scroll_animation),Val(Symbol("Scroll animation")),Val(Symbol("🔄")),open,x,y,w,z,ink)
    open || return y
    y=SE.adjust(p,Val(:scroll_slower),Val(:scroll_faster),Val(Symbol("Points per second")),SCROLL_SPEED,x+10z,y,w-10z,z,ink,control)
    y=SE.adjust(p,Val(:scroll_min_down),Val(:scroll_min_up),Val(Symbol("Min duration (s)")),SCROLL_MIN_TIME,x+10z,y,w-10z,z,ink,control)
    return SE.adjust(p,Val(:scroll_max_down),Val(:scroll_max_up),Val(Symbol("Max duration (s)")),SCROLL_MAX_TIME,x+10z,y,w-10z,z,ink,control)
end
@inline function scroll_action(hit::Int32)
    keyeq(hit,:key,Val(:scroll_animation)) && return Int32(175)
    keyeq(hit,:key,Val(:scroll_slower)) && return Int32(176)
    keyeq(hit,:key,Val(:scroll_faster)) && return Int32(177)
    keyeq(hit,:key,Val(:scroll_min_down)) && return Int32(178)
    keyeq(hit,:key,Val(:scroll_min_up)) && return Int32(179)
    keyeq(hit,:key,Val(:scroll_max_down)) && return Int32(180)
    keyeq(hit,:key,Val(:scroll_max_up)) && return Int32(181)
    return Int32(0)
end
@inline function change_scroll!(id)
    id==175 && return P.set_bool!(SCROLL_GROUP,!P.bool_at(SCROLL_GROUP))
    if id<=177
        return P.set_number!(SCROLL_SPEED,clamp(P.number_at(SCROLL_SPEED)+(id==176 ? -100.0 : 100.0),100.0,5000.0))
    end
    slot=id<=179 ? SCROLL_MIN_TIME : SCROLL_MAX_TIME
    lo=slot==SCROLL_MIN_TIME ? 0.0 : P.number_at(SCROLL_MIN_TIME)
    hi=slot==SCROLL_MIN_TIME ? P.number_at(SCROLL_MAX_TIME) : 1.0
    ticks=floor(P.number_at(slot)*20+0.5)+(iseven(id) ? -1.0 : 1.0)
    return P.set_number!(slot,clamp(ticks/20.0,lo,hi))
end
@inline function stop_scroll!()
    P.number_at(SCROLL_DURATION)>0 && P.set_number!(SCROLL_DURATION,0.0)
    return nothing
end
@inline function scroll_to!(target::Float64)
    current=scalar(17)
    window=global_handle(Val(:window))
    query=str(Val(Symbol("(prefers-reduced-motion: reduce)")))
    matches=call_handle(window,Val(:matchMedia),query)
    reduced=num(matches,:matches)==1.0
    release(matches);release(query);release(window)
    duration=reduced ? 0.0 : clamp(abs(target-current)/P.number_at(SCROLL_SPEED),P.number_at(SCROLL_MIN_TIME),P.number_at(SCROLL_MAX_TIME))
    if duration<=0 || target==current
        stop_scroll!()
        return P.set_number!(P.settings_id(Int32(17)),target)
    end
    P.set_number!(SCROLL_START,now_ms());P.set_number!(SCROLL_DURATION,duration*1000)
    P.set_number!(SCROLL_FROM,current);P.set_number!(SCROLL_TO,target)
    return Int32(1)
end
@inline function scroll_frame!(state::Int32)
    duration=P.number_at(SCROLL_DURATION)
    duration>0 || return nothing
    progress=clamp((now_ms()-P.number_at(SCROLL_START))/duration,0.0,1.0)
    start=P.number_at(SCROLL_FROM);target=P.number_at(SCROLL_TO)
    eased=progress^2*(3.0-2.0*progress)
    P.set_number!(P.settings_id(Int32(17)),start+eased*(target-start))
    if progress<1
        scheduler=handle(state,Val(:diagnosticInvalidate));N.notify(scheduler);release(scheduler)
    else
        stop_scroll!()
    end
    return nothing
end
