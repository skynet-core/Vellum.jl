module PortableSettingsExtra
using ..BrowserWire
using ..PortableProperties
const P=PortableProperties
@inline function hit(p,k::Val,label::Val,x,y,w,h)
 a=str(k);b=str(Val(:button));v=str(Val(Symbol("")));l=str(label);xx=number(x);yy=number(y);ww=number(w);hh=number(h)
 r=call_handle(p,Val(:hit),a,b,v,l,xx,yy,ww,hh)
 release(r);release(a);release(b);release(v);release(l);release(xx);release(yy);release(ww);release(hh);nothing
end
@inline function checkbox(p,k::Val,label::Val,slot::Int32,x,y,w,z,ink,control)
 call_method(p,:round,x,y+3z,13z,13z,3z,control);P.bool_at(slot) && call_method(p,:check,x,y+3z,13z,ink)
 gap=P.number_at(Int32(240));isfinite(gap) || (gap=6.0)
 call_method(p,:text,label,x+(13+gap)*z,y+14z,12z,ink,max(0.0,w-(13+gap)*z));hit(p,k,label,x,y,w,21z);y+22z
end
@inline function adjust(p,down::Val,up::Val,label::Val,slot::Int32,x,y,w,z,ink,control)
 call_method(p,:text,label,x,y+14z,12z,ink,max(20.0,w-140z));bx=x+w-132z
 call_method(p,:round,bx,y+z,20z,19z,3z,control);call_method(p,:text,Val(Symbol("−")),bx+5z,y+14z,12z,ink,14z);hit(p,down,label,bx,y,20z,21z)
 # Keep fractional Wasm values legible, including after repeated 0.05 steps.
 digits=slot==98 ? 0 : (slot==106 || slot==107 || slot==200) ? 3 : (slot==203 || slot==205) ? 1 : 2
 value=number(P.number_at(slot));precision=number(Float64(digits));text=call_handle(value,Val(:toFixed),precision);release(precision);a=number(bx+25z);b=number(y+14z);c=number(12z);d=number(ink);e=number(77z)
 release(call_handle(p,Val(:text),text,a,b,c,d,e));release(value);release(text);release(a);release(b);release(c);release(d);release(e)
 call_method(p,:round,bx+108z,y+z,20z,19z,3z,control);call_method(p,:text,Val(Symbol("+")),bx+113z,y+14z,12z,ink,14z);hit(p,up,label,bx+108z,y,20z,21z);y+22z
end
@inline function options(p,x,y,w,z,ink,control)
 x+=29z;w-=40z
 y=adjust(p,Val(:opt_passes_down),Val(:opt_passes_up),Val(Symbol("Max passes")),Int32(98),x,y,w,z,ink,control)
 y=checkbox(p,Val(:opt_repaint),Val(Symbol("Repaint on widget rect or ID changes")),Int32(99),x,y,w,z,ink,control)
 y=adjust(p,Val(:opt_zoom_down),Val(:opt_zoom_up),Val(Symbol("Zoom factor")),Int32(100),x,y,w,z,ink,control)
 y=checkbox(p,Val(:opt_keyboard),Val(Symbol("Keyboard zoom")),Int32(101),x,y,w,z,ink,control)
 y=checkbox(p,Val(:opt_warn),Val(Symbol("Warn on duplicate IDs")),Int32(102),x,y,w,z,ink,control)
 y=checkbox(p,Val(:opt_texture),Val(Symbol("Reduce texture memory")),Int32(103),x,y,w,z,ink,control)
 call_method(p,:text,Val(Symbol("Reset options")),x,y+14z,12z,ink,w);hit(p,Val(:opt_reset),Val(Symbol("Reset options")),x,y,w,22z);y+=22z
 y
end
@inline font_height() = 72.0+(P.bool_at(Int32(108)) ? 154.0 : 0.0)+(P.bool_at(Int32(109)) ? 154.0 : 0.0)+(P.bool_at(Int32(110)) ? 88.0 : 0.0)
@inline function font_group(p,key::Val,label::Val,slot::Int32,x,y,w,z,ink)
 call_method(p,:text,P.bool_at(slot) ? Val(Symbol("▾")) : Val(Symbol("▸")),x,y+14z,12z,ink,14z)
 call_method(p,:text,label,x+16z,y+14z,12z,ink,w-16z);hit(p,key,label,x,y,w,22z);y+24z
end
@inline function fonts(p,x,y,w,z,ink,control)
 x+=29z;w-=40z
 y=font_group(p,Val(:font_hack),Val(:Hack),Int32(108),x,y,w,z,ink)
 if P.bool_at(Int32(108))
  y=adjust(p,Val(:font_mono_down),Val(:font_mono_up),Val(Symbol("Scale")),Int32(105),x+10z,y,w-10z,z,ink,control)
  y=adjust(p,Val(:font_mono_offset_down),Val(:font_mono_offset_up),Val(Symbol("Offset (em)")),Int32(107),x+10z,y,w-10z,z,ink,control)
  y=adjust(p,Val(:font_mono_points_down),Val(:font_mono_points_up),Val(Symbol("Offset (points)")),Int32(112),x+10z,y,w-10z,z,ink,control)
  y=adjust(p,Val(:mono_thin_down),Val(:mono_thin_up),Val(Symbol("Thin space (spaces)")),Int32(204),x+10z,y,w-10z,z,ink,control)
  y=adjust(p,Val(:mono_tab_down),Val(:mono_tab_up),Val(Symbol("Tab (spaces)")),Int32(205),x+10z,y,w-10z,z,ink,control)
  call_method(p,:code,Val(Symbol("1 234 567\tABC")),x+10z,y+14z,12z,ink,w-10z);y+=22z
  call_method(p,:text,Val(Symbol("Reset Hack")),x+10z,y+14z,12z,ink,w-10z);hit(p,Val(:font_hack_reset),Val(Symbol("Reset Hack")),x+10z,y,w-10z,22z);y+=22z
 end
 y=font_group(p,Val(:font_ubuntu),Val(Symbol("Ubuntu-Light")),Int32(109),x,y,w,z,ink)
 if P.bool_at(Int32(109))
  y=adjust(p,Val(:font_prop_down),Val(:font_prop_up),Val(Symbol("Scale")),Int32(104),x+10z,y,w-10z,z,ink,control)
  y=adjust(p,Val(:font_prop_offset_down),Val(:font_prop_offset_up),Val(Symbol("Offset (em)")),Int32(106),x+10z,y,w-10z,z,ink,control)
  y=adjust(p,Val(:font_prop_points_down),Val(:font_prop_points_up),Val(Symbol("Offset (points)")),Int32(111),x+10z,y,w-10z,z,ink,control)
  y=adjust(p,Val(:prop_thin_down),Val(:prop_thin_up),Val(Symbol("Thin space (spaces)")),Int32(202),x+10z,y,w-10z,z,ink,control)
  y=adjust(p,Val(:prop_tab_down),Val(:prop_tab_up),Val(Symbol("Tab (spaces)")),Int32(203),x+10z,y,w-10z,z,ink,control)
  call_method(p,:text,Val(Symbol("1 234 567\tABC")),x+10z,y+14z,12z,ink,w-10z);y+=22z
  call_method(p,:text,Val(Symbol("Reset Ubuntu-Light")),x+10z,y+14z,12z,ink,w-10z);hit(p,Val(:font_ubuntu_reset),Val(Symbol("Reset Ubuntu-Light")),x+10z,y,w-10z,22z);y+=22z
 end
 y=font_group(p,Val(:font_icons),Val(Symbol("egui-icons")),Int32(110),x,y,w,z,ink)
 if P.bool_at(Int32(110))
  y=adjust(p,Val(:icon_scale_down),Val(:icon_scale_up),Val(:Scale),Int32(199),x+10z,y,w-10z,z,ink,control)
  y=adjust(p,Val(:icon_em_down),Val(:icon_em_up),Val(Symbol("Offset (em)")),Int32(200),x+10z,y,w-10z,z,ink,control)
  y=adjust(p,Val(:icon_points_down),Val(:icon_points_up),Val(Symbol("Offset (points)")),Int32(201),x+10z,y,w-10z,z,ink,control)
  call_method(p,:text,Val(Symbol("Reset egui-icons")),x+10z,y+14z,12z,ink,w-10z);hit(p,Val(:icon_reset),Val(Symbol("Reset egui-icons")),x+10z,y,w-10z,22z);y+=22z
 end
 y
end
@inline function classify(hit::Int32)::Int32
 keyeq(hit,:key,Val(:prop_thin_down)) && return Int32(182)
 keyeq(hit,:key,Val(:prop_thin_up)) && return Int32(183)
 keyeq(hit,:key,Val(:prop_tab_down)) && return Int32(184)
 keyeq(hit,:key,Val(:prop_tab_up)) && return Int32(185)
 keyeq(hit,:key,Val(:mono_thin_down)) && return Int32(186)
 keyeq(hit,:key,Val(:mono_thin_up)) && return Int32(187)
 keyeq(hit,:key,Val(:mono_tab_down)) && return Int32(188)
 keyeq(hit,:key,Val(:mono_tab_up)) && return Int32(189)
 keyeq(hit,:key,Val(:icon_scale_down)) && return Int32(124)
 keyeq(hit,:key,Val(:icon_scale_up)) && return Int32(125)
 keyeq(hit,:key,Val(:icon_em_down)) && return Int32(126)
 keyeq(hit,:key,Val(:icon_em_up)) && return Int32(127)
 keyeq(hit,:key,Val(:icon_points_down)) && return Int32(128)
 keyeq(hit,:key,Val(:icon_points_up)) && return Int32(129)
 keyeq(hit,:key,Val(:icon_reset)) && return Int32(130)
 keyeq(hit,:key,Val(:opt_passes_down)) && return Int32(200)
 keyeq(hit,:key,Val(:opt_passes_up)) && return Int32(201)
 keyeq(hit,:key,Val(:opt_repaint)) && return Int32(202)
 keyeq(hit,:key,Val(:opt_zoom_down)) && return Int32(203)
 keyeq(hit,:key,Val(:opt_zoom_up)) && return Int32(204)
 keyeq(hit,:key,Val(:opt_keyboard)) && return Int32(205)
 keyeq(hit,:key,Val(:opt_warn)) && return Int32(206)
 keyeq(hit,:key,Val(:opt_texture)) && return Int32(207)
 keyeq(hit,:key,Val(:font_prop_down)) && return Int32(208)
 keyeq(hit,:key,Val(:font_prop_up)) && return Int32(209)
 keyeq(hit,:key,Val(:font_mono_down)) && return Int32(210)
 keyeq(hit,:key,Val(:font_mono_up)) && return Int32(211)
 keyeq(hit,:key,Val(:font_prop_offset_down)) && return Int32(212)
 keyeq(hit,:key,Val(:font_prop_offset_up)) && return Int32(213)
 keyeq(hit,:key,Val(:font_mono_offset_down)) && return Int32(214)
 keyeq(hit,:key,Val(:font_mono_offset_up)) && return Int32(215)
 keyeq(hit,:key,Val(:font_prop_points_down)) && return Int32(223)
 keyeq(hit,:key,Val(:font_prop_points_up)) && return Int32(224)
 keyeq(hit,:key,Val(:font_mono_points_down)) && return Int32(225)
 keyeq(hit,:key,Val(:font_mono_points_up)) && return Int32(226)
 keyeq(hit,:key,Val(:opt_reset)) && return Int32(221)
 keyeq(hit,:key,Val(:font_hack)) && return Int32(216)
 keyeq(hit,:key,Val(:font_ubuntu)) && return Int32(217)
 keyeq(hit,:key,Val(:font_icons)) && return Int32(218)
 keyeq(hit,:key,Val(:font_hack_reset)) && return Int32(219)
 keyeq(hit,:key,Val(:font_ubuntu_reset)) && return Int32(220)
 return Int32(0)
end
@inline function step_value(slot::Int32, increase::Bool, step::Float64, lo::Float64, hi::Float64)
 ticks = round(P.number_at(slot) / step) + (increase ? 1.0 : -1.0)
 return P.set_number!(slot, clamp(ticks * step, lo, hi))
end
@inline function activate(id::Int32)::Int32
 if 182<=id<=189
  slot=Int32(202)+(id-Int32(182))÷Int32(2);old=P.number_at(slot);step=(id==182 || id==183 || id==186 || id==187) ? 0.1 : 1.0
  return P.set_number!(slot,clamp(round((old+(isodd(id) ? step : -step))/step)*step,step,step==0.1 ? 4.0 : 16.0))
 elseif 124<=id<=129
  slot=id<=125 ? Int32(199) : id<=127 ? Int32(200) : Int32(201)
  delta=(id==124 || id==126 || id==128) ? -1.0 : 1.0
  step=id<=127 ? 0.05 : 0.5;lower=id<=125 ? 0.5 : id<=127 ? -1.0 : -20.0;upper=id<=125 ? 2.0 : id<=127 ? 1.0 : 20.0
  return P.set_number!(slot,clamp(round((P.number_at(slot)+delta*step)/step)*step,lower,upper))
 elseif id==130
  P.set_number!(Int32(199),1.0);P.set_number!(Int32(200),0.0);return P.set_number!(Int32(201),0.0)
 elseif 223<=id<=226
  slot=id<=224 ? Int32(111) : Int32(112);delta=(id==223 || id==225) ? -0.5 : 0.5
  return P.set_number!(slot,clamp(P.number_at(slot)+delta,-20.0,20.0))
 elseif id==221
  P.set_number!(Int32(98),2.0);P.set_bool!(Int32(99),false);P.set_number!(Int32(100),1.0);P.set_bool!(Int32(101),true);P.set_bool!(Int32(102),false);return P.set_bool!(Int32(103),false)
 elseif 216<=id<=218
  slot=Int32(108)+id-Int32(216);return P.set_bool!(slot,!P.bool_at(slot))
 elseif id==219
  P.set_number!(Int32(105),1.0);P.set_number!(Int32(112),0.0);P.set_number!(Int32(204),0.5);P.set_number!(Int32(205),4.0);return P.set_number!(Int32(107),0.0)
 elseif id==220
  P.set_number!(Int32(104),1.0);P.set_number!(Int32(111),0.0);P.set_number!(Int32(202),0.5);P.set_number!(Int32(203),4.0);return P.set_number!(Int32(106),0.0)
 end
 if id==200 || id==201
  return step_value(Int32(98), id==201, 1.0, 1.0, 10.0)
 elseif id==202
  return P.set_bool!(Int32(99),!P.bool_at(Int32(99)))
 elseif id==203 || id==204
  return step_value(Int32(100), id==204, 0.05, 0.1, 10.0)
 elseif 205<=id<=207
  slot = Int32(101) + id - Int32(205)
  return P.set_bool!(slot,!P.bool_at(slot))
 elseif 208<=id<=215
  slot = Int32(104) + (id-Int32(208))÷Int32(2)
  scale = id<=211
  return step_value(slot, isodd(id), 0.05, scale ? 0.5 : -1.0, scale ? 2.0 : 1.0)
 end
 return Int32(0)
end
end
