"""Settings hover appearance and explanatory tooltip preferences."""
module PortableSettingsHover
using ..BrowserWire
using ..PortableProperties
using ..PortableSettingsStyle
const P=PortableProperties;const SS=PortableSettingsStyle
const DURATION=Int32(243);const DELAY=Int32(244);const TOOLTIPS=Int32(245);const EASING=Int32(246)
@inline height()=96.0
@inline easing(t::Float64,mode::Float64)=mode==1.0 ? 1.0-(1.0-t)*(1.0-t) : mode==2.0 ? t*t : t
@inline function draw(p,x,y,w,z,ink,control)
 y=SS.adjust_row(p,Val(:hover_duration_down),Val(:hover_duration_up),Val(Symbol("Animation duration (ms)")),P.number_at(DURATION),x,y,w,z,ink,control)
 y=SS.adjust_row(p,Val(:hover_delay_down),Val(:hover_delay_up),Val(Symbol("Hover delay (ms)")),P.number_at(DELAY),x,y,w,z,ink,control)
 if P.bool_at(TOOLTIPS)
  y=SS.row(p,Val(:hover_tooltips),Val(Symbol("Explanation tooltips")),Val(:On),x,y,w,z,ink,control)
 else
  y=SS.row(p,Val(:hover_tooltips),Val(Symbol("Explanation tooltips")),Val(:Off),x,y,w,z,ink,control)
 end
 if P.number_at(EASING)==0.0
  SS.row(p,Val(:hover_easing),Val(Symbol("Hover easing")),Val(:Linear),x,y,w,z,ink,control)
 elseif P.number_at(EASING)==1.0
  SS.row(p,Val(:hover_easing),Val(Symbol("Hover easing")),Val(Symbol("Ease out")),x,y,w,z,ink,control)
 else
  SS.row(p,Val(:hover_easing),Val(Symbol("Hover easing")),Val(:QuadraticIn),x,y,w,z,ink,control)
 end
end
@inline function classify(hit::Int32)::Int32
 keyeq(hit,:key,Val(:hover_duration_down)) && return Int32(234)
 keyeq(hit,:key,Val(:hover_duration_up)) && return Int32(235)
 keyeq(hit,:key,Val(:hover_delay_down)) && return Int32(236)
 keyeq(hit,:key,Val(:hover_delay_up)) && return Int32(237)
 keyeq(hit,:key,Val(:hover_tooltips)) && return Int32(238)
 keyeq(hit,:key,Val(:hover_easing)) && return Int32(239)
 Int32(0)
end
@inline function activate(id::Int32)::Int32
 if 234<=id<=237
  slot=id<=235 ? DURATION : DELAY;delta=(id==234 || id==236) ? -50.0 : 50.0
  return P.set_number!(slot,clamp(P.number_at(slot)+delta,0.0,2000.0))
 elseif id==238
  return P.set_bool!(TOOLTIPS,!P.bool_at(TOOLTIPS))
 elseif id==239
  value=P.number_at(EASING)
  return P.set_number!(EASING,value==0.0 ? 1.0 : value==1.0 ? 2.0 : 0.0)
 end
 Int32(0)
end
end
