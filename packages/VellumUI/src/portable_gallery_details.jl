"""Gallery icon and date popup in portable Julia."""
module PortableGalleryDetails
using ..BrowserWire
using ..PortableProperties
using ..PortableSettingsTypography
using ..PortableGalleryDate
const P=PortableProperties
const TY=PortableSettingsTypography
const D=PortableGalleryDate
# Raster of the egui gallery SVG; license: assets/egui-gallery-icon-MIT.txt.
@inline function icon_run(p, x, y, z, back, v::Int64)
    a=v÷68719476736
    rgb=(v÷4096)%16777216
    len=(v÷256)%16+1
    py=(v÷16)%16
    px=v%16
    r=((rgb÷65536%256)*a+(back÷65536%256)*(255-a)+127)÷255
    g=((rgb÷256%256)*a+(back÷256%256)*(255-a)+127)÷255
    b=((rgb%256)*a+(back%256)*(255-a)+127)÷255
    call_method(p, :rect, x+px*z, y+py*z, len*z, z, Float64(r*65536+g*256+b))
    nothing
end
@inline icon_run_value(i::Int32)::Int64 = i==0 ? Int64(1081186430976) :
                                          i==1 ? Int64(10609209253889) :
                                          i==2 ? Int64(14997284704258) :
                                          i==3 ? Int64(15683401521411) :
                                          i==4 ? Int64(14997284704269) :
                                          i==5 ? Int64(10609209253902) :
                                          i==6 ? Int64(1081186430991) :
                                          i==7 ? Int64(10609209253904) :
                                          i==8 ? Int64(17523466571025) :
                                          i==9 ? Int64(10540489777183) :
                                          i==10 ? Int64(15134454169632) :
                                          i==11 ? Int64(17523466568225) :
                                          i==12 ? Int64(17529664794660) :
                                          i==13 ? Int64(17554457702437) :
                                          i==14 ? Int64(17555535655718) :
                                          i==15 ? Int64(17553918726186) :
                                          i==16 ? Int64(17527508889643) :
                                          i==17 ? Int64(17523466568236) :
                                          i==18 ? Int64(15066004181039) :
                                          i==19 ? Int64(16095718379568) :
                                          i==20 ? Int64(17523466568241) :
                                          i==21 ? Int64(17570626990132) :
                                          i==22 ? Int64(17592186040629) :
                                          i==23 ? Int64(17585179349047) :
                                          i==24 ? Int64(17586257301560) :
                                          i==25 ? Int64(17592186040633) :
                                          i==26 ? Int64(17564698251323) :
                                          i==27 ? Int64(17523466568252) :
                                          i==28 ? Int64(16095718379583) :
                                          i==29 ? Int64(16095718379584) :
                                          i==30 ? Int64(17523466568001) :
                                          i==31 ? Int64(17541252784195) :
                                          i==32 ? Int64(17592186040900) :
                                          i==33 ? Int64(17532898652231) :
                                          i==34 ? Int64(17538827391048) :
                                          i==35 ? Int64(17592186040649) :
                                          i==36 ? Int64(17591377576011) :
                                          i==37 ? Int64(17536132509772) :
                                          i==38 ? Int64(17523466568013) :
                                          i==39 ? Int64(16095718379599) :
                                          i==40 ? Int64(16095718379600) :
                                          i==41 ? Int64(17523466567761) :
                                          i==42 ? Int64(17524275032146) :
                                          i==43 ? Int64(17579789586515) :
                                          i==44 ? Int64(17592186040916) :
                                          i==45 ? Int64(17534515581015) :
                                          i==46 ? Int64(17538827391064) :
                                          i==47 ? Int64(17592186040921) :
                                          i==48 ? Int64(17574399823964) :
                                          i==49 ? Int64(17523466568029) :
                                          i==50 ? Int64(16095718379615) :
                                          i==51 ? Int64(16095718379616) :
                                          i==52 ? Int64(17523466567777) :
                                          i==53 ? Int64(17550954356834) :
                                          i==54 ? Int64(17592186041187) :
                                          i==55 ? Int64(17561733881959) :
                                          i==56 ? Int64(17539096879208) :
                                          i==57 ? Int64(17592186041193) :
                                          i==58 ? Int64(17545025618029) :
                                          i==59 ? Int64(17523466567790) :
                                          i==60 ? Int64(16095718379631) :
                                          i==61 ? Int64(16095718379632) :
                                          i==62 ? Int64(17525622472817) :
                                          i==63 ? Int64(17586257301618) :
                                          i==64 ? Int64(17584640372851) :
                                          i==65 ? Int64(17532629164148) :
                                          i==66 ? Int64(17534515581045) :
                                          i==67 ? Int64(17562272858230) :
                                          i==68 ? Int64(17592186040439) :
                                          i==69 ? Int64(17581406515320) :
                                          i==70 ? Int64(17532898652281) :
                                          i==71 ? Int64(17532629164154) :
                                          i==72 ? Int64(17533437628539) :
                                          i==73 ? Int64(17589491159164) :
                                          i==74 ? Int64(17582214979709) :
                                          i==75 ? Int64(17523736055934) :
                                          i==76 ? Int64(16095718379647) :
                                          i==77 ? Int64(16095718379648) :
                                          i==78 ? Int64(17525083496577) :
                                          i==79 ? Int64(17584640372866) :
                                          i==80 ? Int64(17585448837251) :
                                          i==81 ? Int64(17537479950468) :
                                          i==82 ? Int64(17537210462341) :
                                          i==83 ? Int64(17537749438598) :
                                          i==84 ? Int64(17581676003463) :
                                          i==85 ? Int64(17592186040456) :
                                          i==86 ? Int64(17562811834505) :
                                          i==87 ? Int64(17538827391114) :
                                          i==88 ? Int64(17538018926731) :
                                          i==89 ? Int64(17589760647308) :
                                          i==90 ? Int64(17580059074701) :
                                          i==91 ? Int64(17523466567822) :
                                          i==92 ? Int64(16095718379663) :
                                          i==93 ? Int64(16095718379664) :
                                          i==94 ? Int64(17523466567825) :
                                          i==95 ? Int64(17547989987474) :
                                          i==96 ? Int64(17592186041235) :
                                          i==97 ? Int64(17533168140439) :
                                          i==98 ? Int64(17563350810776) :
                                          i==99 ? Int64(17592186041241) :
                                          i==100 ? Int64(17542061248669) :
                                          i==101 ? Int64(17523466567838) :
                                          i==102 ? Int64(16095718379679) :
                                          i==103 ? Int64(16095718379680) :
                                          i==104 ? Int64(17523466567841) :
                                          i==105 ? Int64(17523736055970) :
                                          i==106 ? Int64(17577094705315) :
                                          i==107 ? Int64(17592186040996) :
                                          i==108 ? Int64(17532898652327) :
                                          i==109 ? Int64(17539905343656) :
                                          i==110 ? Int64(17592186041001) :
                                          i==111 ? Int64(17571435454636) :
                                          i==112 ? Int64(17523466568109) :
                                          i==113 ? Int64(16095718379695) :
                                          i==114 ? Int64(16095718379696) :
                                          i==115 ? Int64(17523466568113) :
                                          i==116 ? Int64(17538288414899) :
                                          i==117 ? Int64(17591916552372) :
                                          i==118 ? Int64(17592186040757) :
                                          i==119 ? Int64(17533437628599) :
                                          i==120 ? Int64(17539366367416) :
                                          i==121 ? Int64(17592186040761) :
                                          i==122 ? Int64(17590569111739) :
                                          i==123 ? Int64(17533707116732) :
                                          i==124 ? Int64(17523466568125) :
                                          i==125 ? Int64(16095718379711) :
                                          i==126 ? Int64(16095718379712) :
                                          i==127 ? Int64(17523466568385) :
                                          i==128 ? Int64(17567393132740) :
                                          i==129 ? Int64(17592186040773) :
                                          i==130 ? Int64(17588952182983) :
                                          i==131 ? Int64(17589221671112) :
                                          i==132 ? Int64(17592186040777) :
                                          i==133 ? Int64(17561733882059) :
                                          i==134 ? Int64(17523466568396) :
                                          i==135 ? Int64(16095718379727) :
                                          i==136 ? Int64(15134454169808) :
                                          i==137 ? Int64(17523466568401) :
                                          i==138 ? Int64(17527508889812) :
                                          i==139 ? Int64(17549606916309) :
                                          i==140 ? Int64(17550954357718) :
                                          i==141 ? Int64(17548798451930) :
                                          i==142 ? Int64(17525891961051) :
                                          i==143 ? Int64(17523466568412) :
                                          i==144 ? Int64(15066004181215) :
                                          i==145 ? Int64(10609209254112) :
                                          i==146 ? Int64(17523466571233) :
                                          i==147 ? Int64(10472039788783) :
                                          i==148 ? Int64(1081186431216) :
                                          i==149 ? Int64(10540489777393) :
                                          i==150 ? Int64(14997284704498) :
                                          i==151 ? Int64(15683401521651) :
                                          i==152 ? Int64(14997284704509) :
                                          i==153 ? Int64(10472039788798) :
                                          i==154 ? Int64(1015970300159) : Int64(0)
@inline function icon(p::Int32, x::Float64, y::Float64, z::Float64, bg::Float64)
    back=Base.unsafe_trunc(Int64, bg)
    for i in Int32(0):Int32(154)
        icon_run(p, x, y, z, back, icon_run_value(i))
    end
    nothing
end
@inline function dynamic_text(p, h, x, y, z, ink, w)
    a=number(x)
    b=number(TY.baseline(TY.BODY, y, 13z))
    c=number(TY.size(TY.BODY, 13z))
    d=number(ink)
    e=number(w)
    release(call_handle(p, TY.mono(TY.BODY) ? Val(:code) : Val(:text), h, a, b, c, d, e))
    release(e)
    release(d)
    release(c)
    release(b)
    release(a)
    nothing
end
@inline function keynum(prefix::Val, n::Int32)
    a=str(prefix)
    v=number(Float64(n))
    b=call_handle(v, Val(:toString))
    key=call_handle(a, Val(:concat), b)
    release(b)
    release(v)
    release(a)
    key
end
@inline function hit(p, key, label, value, x, y, w, h)
    kind=str(Val(:button))
    v=number(value)
    a=number(x)
    b=number(y)
    c=number(w)
    d=number(h)
    result=call_handle(p, Val(:hit), key, kind, v, label, a, b, c, d)
    release(d)
    release(c)
    release(b)
    release(a)
    release(v)
    release(kind)
    result
end
@inline function button(p, key::Val, label::Val, x, y, w, q, z, ink, control)
    call_method(p, :round, x, y, w, 20q, 5q, control)
    TY.text(p, TY.BODY, label, x+6q, y+14q, 13z, ink, w-12q)
    k=str(key)
    l=str(label)
    h=hit(p, k, l, 0.0, x, y, w, 20q)
    release(l)
    release(k)
    h
end
@inline function button_number(p, key::Val, n::Int32, x, y, w, q, z, ink, control)
    call_method(p, :round, x, y, w, 20q, 5q, control)
    v=number(Float64(n))
    label=call_handle(v, Val(:toString))
    dynamic_text(p, label, x+6q, y+14q, z, ink, w-12q)
    k=str(key)
    h=hit(p, k, label, Float64(n), x, y, w, 20q)
    release(k)
    release(label)
    release(v)
    h
end
@inline function flag(h, key::Val, b::Bool)
    v=number(b ? 1.0 : 0.0)
    setprop(h, key, v)
    release(v)
    nothing
end
@inline function label!(h, label::Val)
    v=str(label)
    setprop(h, Val(:label), v)
    release(v)
    nothing
end
# Sakamoto's Gregorian weekday formula, with Monday numbered zero.
@inline function first_weekday(year::Int32, month::Int32)
    yy=year-(month<3 ? Int32(1) : Int32(0))
    adjust=month==1 ? 0 :
           month==2 ? 3 :
           month==3 ? 2 :
           month==4 ? 5 :
           month==5 ? 0 :
           month==6 ? 3 : month==7 ? 5 : month==8 ? 1 :
                                         month==9 ? 4 : month==10 ? 6 : month==11 ? 2 : 4
    return (yy+yy÷4-yy÷100+yy÷400+adjust+7)%7
end
@inline function date_popup(p::Int32, g::Int32, state::Int32, which::Int32, split::Float64, right::Float64,
                            y::Float64, row::Float64, z::Float64)
    P.bool_at(P.gallery_id(which, Int32(18))) || return nothing
    year, month, day=D.read_date(P.gallery_id(which, Int32(17)))
    mode=(@inline P.readProperty(P.gallery_id(which, Int32(19))))
    m=str(Val(:month))
    yr=str(Val(:year))
    monthmode=BrowserWire.foreign(Val(:_emval_strictly_equals), Int32, mode, m)!=0
    yearmode=BrowserWire.foreign(Val(:_emval_strictly_equals), Int32, mode, yr)!=0
    release(yr)
    release(m)
    release(mode)
    colors=child(p, :c)
    ink=num(colors, :text)
    control=num(colors, :control)
    panel=num(colors, :panel)
    border=num(colors, :border)
    selection=num(colors, :selection)
    muted=num(colors, :muted)
    family=TY.mono(TY.BODY) ? num(state, :settingsMonospaceScale) : num(state, :settingsProportionalScale)
    isfinite(family) && family>0 || (family=1.0)
    scale=num(state, :fontScale)
    isfinite(scale) && scale>0 || (scale=100.0)
    desired=max(z, TY.size(TY.BODY, 13z)*scale*family/1300.0)
    # The split is at least 40z from the content edge. Reserve 6z on each
    # side and fit the complete popup within that guaranteed horizontal span.
    available=max(0.0, right-split+28z)
    q=min(desired, available/210.0)
    q>0.0 || (release(colors); return nothing)
    textz=z*min(1.0, q/desired)
    px=right-210q
    py=y+7row
    call_method(p, :round, px, py, 204q, 211q, 5q, border)
    call_method(p, :round, px+q, py+q, 202q, 209q, 4q, panel)
    h=button(p, Val(Symbol("date-prev-year")), Val(Symbol("«")), px+4q, py+4q, 23q, q, textz, ink, control)
    label!(h, Val(Symbol("Previous year")))
    release(h)
    h=button(p, Val(Symbol("date-prev-month")), Val(Symbol("‹")), px+29q, py+4q, 23q, q, textz, ink, control)
    label!(h, Val(Symbol("Previous month")))
    release(h)
    h=button_number(p, Val(Symbol("date-select-month")), month, px+54q, py+4q, 36q, q, textz, ink, control)
    label!(h, Val(Symbol("Select month")))
    flag(h, Val(:expanded), monthmode)
    release(h)
    h=button_number(p, Val(Symbol("date-select-year")), year, px+94q, py+4q, 54q, q, textz, ink, control)
    label!(h, Val(Symbol("Select year")))
    flag(h, Val(:expanded), yearmode)
    release(h)
    h=button(p, Val(Symbol("date-next-month")), Val(Symbol("›")), px+152q, py+4q, 23q, q, textz, ink, control)
    label!(h, Val(Symbol("Next month")))
    release(h)
    h=button(p, Val(Symbol("date-next-year")), Val(Symbol("»")), px+177q, py+4q, 23q, q, textz, ink, control)
    label!(h, Val(Symbol("Next year")))
    release(h)
    if !monthmode && !yearmode
        for i in Int32(0):Int32(6)
            label=i==0 ? str(Val(:M)) :
                  i==1 || i==3 ? str(Val(:T)) : i==2 ? str(Val(:W)) : i==4 ? str(Val(:F)) : str(Val(:S))
            dynamic_text(p, label, px+(9+28i)*q, py+40q, textz, muted, 22q)
            release(label)
        end
        offset=first_weekday(year, month)
        for n in Int32(1):D.monthdays(year, month)
            index=offset+n-1
            dx=px+(4+(index%7)*28)*q
            dy=py+(46+(index÷7)*21)*q
            n==day && call_method(p, :round, dx, dy, 25q, 20q, 4q, selection)
            v=number(Float64(n))
            label=call_handle(v, Val(:toString))
            dynamic_text(p, label, dx+5q, dy+14q, textz, ink, 21q)
            key=keynum(Val(Symbol("date-day-")), n)
            prefix=str(Val(Symbol("Day ")))
            accessible=call_handle(prefix, Val(:concat), label)
            h=hit(p, key, accessible, Float64(n), dx, dy, 25q, 20q)
            release(accessible)
            release(prefix)
            flag(h, Val(:pressed), n==day)
            release(h)
            release(key)
            release(label)
            release(v)
        end
    else
        call_method(p, :rect, px+3q, py+27q, 198q, 155q, panel)
        for j in Int32(0):Int32(11)
            n=monthmode ? j+Int32(1) : clamp(year-Int32(5), Int32(1000), Int32(9988))+j
            cx=px+(5+(j%3)*65)*q
            cy=py+(30+(j÷3)*36)*q
            call_method(p, :round, cx, cy, 60q, 20q, 5q, control)
            v=number(Float64(n))
            label=monthmode ?
                  (j==0 ? str(Val(:Jan)) :
                   j==1 ? str(Val(:Feb)) :
                   j==2 ? str(Val(:Mar)) :
                   j==3 ? str(Val(:Apr)) :
                   j==4 ? str(Val(:May)) :
                   j==5 ? str(Val(:Jun)) :
                   j==6 ? str(Val(:Jul)) :
                   j==7 ? str(Val(:Aug)) :
                   j==8 ? str(Val(:Sep)) : j==9 ? str(Val(:Oct)) : j==10 ? str(Val(:Nov)) : str(Val(:Dec))) :
                  call_handle(v, Val(:toString))
            dynamic_text(p, label, cx+6q, cy+14q, textz, ink, 48q)
            key=keynum(monthmode ? Val(Symbol("date-month-")) : Val(Symbol("date-year-")), n)
            h=hit(p, key, label, Float64(n), cx, cy, 60q, 20q)
            release(h)
            release(key)
            release(label)
            release(v)
        end
    end
    h=button(p, Val(Symbol("date-cancel")), Val(:Cancel), px+52q, py+186q, 67q, q, textz, ink, control)
    release(h)
    h=button(p, Val(Symbol("date-save")), Val(:Save), px+124q, py+186q, 67q, q, textz, ink, control)
    release(h)
    release(colors)
    nothing
end
end
