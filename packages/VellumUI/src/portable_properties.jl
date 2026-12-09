"""Wasm-backed primitive properties shared by retained desktop state projections.

A record owns a number, a boolean, or length-prefixed UTF-16 in linear memory.
Immutable browser strings are cached for repeated reads by the legacy painter.
Each standalone viewer instance has its own table and string allocations.
"""
module PortableProperties
using ..BrowserWire
const TABLE = Int32(13_740_000)
const MAX_SLOTS = Int32(4095)
const STRIDE = Int32(24)
const NUM = Int32(1)
const BOOL = Int32(2)
const TEXT = Int32(3)
const EXTERNAL = Int32(4)
# IDs 1–78 are stable across serialization order and desktop instances.
const ROOT_SYNC = Int32(1)
const ROOT_THEME = Int32(2)
const GALLERY_FIELDS = (:text,:check,:selected,:angle,:low,:high,:count,:toggle,
    :visible,:interactive,:opacity,:combo,:expanded,:color,:colorOpen,:date,
    :dateDraft,:dateOpen,:dateSelect)
const ROOT_NAV_FIELDS = (:app,:backend,:picker,:file,:continuous,:renderer,
    :pickerScroll,:pickerMax,:compactPickerScroll,:compactPickerMax)
const ROOT_SETTINGS_FIELDS = (:font,:options,:style,:settingsScene,:settingsRenderer,
    :fontScale,:scaleMin,:scaleMax,:scaleStep,:scaleDefault,:textAlign,:alignDefault,
    :scrollZoom,:zoom,:panX,:panY,:settingsScroll,:settingsMax)
const DIAGNOSTIC_FIELDS = (:gridColumns,:spacing,:manualX,:manualY,:svgZoom,:tess,
    :clipStatus,:svgLoading,:svgError,:clipText)
const DESIGN_SELECTED = Int32(249)
const DESIGN_WINDOW = Int32(250)
const DESIGN_PANEL = Int32(254)
const DESIGN_CONTROL = Int32(258)
const DESIGN_CONFIGURED = Int32(262)
const DESIGN_CUSTOM = Int32(263)
const HTTP_URL = Int32(264)
const HTTP_STATUS = Int32(265)
const HTTP_RESULT = Int32(266)
const HTTP_PENDING = Int32(267)
const FIXED_SLOTS = HTTP_PENDING
const GALLERY_SCROLL = Int32(247)
const GALLERY_SCROLL_MAX = Int32(248)
@inline settings_id(field::Int32)=Int32(50)+field
@inline diagnostic_id(field::Int32)=Int32(68)+field
@inline root_nav_id(field::Int32) = Int32(40)+field
@inline gallery_id(which::Int32,field::Int32) = Int32(3)+which*Int32(19)+field-Int32(1)
@inline base() = Ptr{UInt8}(UInt(reinterpret(UInt32,workspace()))) + TABLE
@inline total() = unsafe_load(Ptr{Int32}(base()))
@inline word(p,offset) = unsafe_load(Ptr{Int32}(p+offset))
@inline store!(p,offset,v::Int32) = unsafe_store!(Ptr{Int32}(p+offset),v)
@inline address(p::Int32) = Ptr{UInt8}(UInt(reinterpret(UInt32,p)))
@inline record(id::Int32) = id <= MAX_SLOTS ? base()+id*STRIDE :
    address(word(base(),4))+(id-MAX_SLOTS-Int32(1))*STRIDE
@inline function reserve!(id::Int32)
    extra=id-MAX_SLOTS
    capacity=word(base(),8)
    extra<=capacity && return
    capacity=max(Int32(256),Int32(2)*capacity)
    buffer=BrowserWire.foreign(Val(:wire_resize_slots),Int32,word(base(),4),capacity*STRIDE)
    store!(base(),4,buffer)
    store!(base(),8,capacity)
end
@inline wire(kind::Val,h::Int32) = (BrowserWire.foreign(kind,Int32,h) & 1) != 0
@inline function kindof(h::Int32)
    (h==6 || h==8) && return BOOL
    wire(Val(:_emval_is_number),h) && return NUM
    return wire(Val(:_emval_is_string),h) ? TEXT : Int32(0)
end
@inline function setslot!(id::Int32,kind::Int32,h::Int32)
    p=record(id)
    oldkind=word(p,0)
    previous=word(p,4)
    allocation=word(p,8)
    if kind==TEXT
        oldkind==TEXT && previous==h && return
        owned=BrowserWire.foreign(Val(:wire_pack_text),Int32,h)
        store!(p,8,owned)
        store!(p,4,keep(h))
    else
        store!(p,4,kind==EXTERNAL ? keep(h) : Int32(0))
        store!(p,8,Int32(0))
        if kind==NUM
            unsafe_store!(Ptr{Float64}(p+16),valueof(h))
        elseif kind==BOOL
            store!(p,12,h==6 ? Int32(1) : Int32(0))
        end
    end
    store!(p,0,kind)
    allocation!=0 && BrowserWire.foreign(Val(:wire_free),Nothing,allocation)
    previous!=0 && release(previous)
    return nothing
end
function writeProperty(id::Int32,h::Int32)::Int32
    1<=id<=total() || return Int32(0)
    kind=kindof(h)
    setslot!(id,kind==0 ? EXTERNAL : kind,h)
    return Int32(1)
end
function readProperty(id::Int32)::Int32
    1<=id<=total() || return Int32(2)
    p=record(id)
    kind=word(p,0)
    kind==NUM && return number(unsafe_load(Ptr{Float64}(p+16)))
    kind==BOOL && return word(p,12)==1 ? Int32(6) : Int32(8)
    return kind==TEXT || kind==EXTERNAL ? keep(word(p,4)) : Int32(2)
end
# Numeric reducers operate directly on the same slot backing host projections.
# Switching primitive types releases any retained external/text resources.
@inline function clear_owned!(p)
    old=word(p,4); allocation=word(p,8)
    store!(p,4,Int32(0));store!(p,8,Int32(0))
    allocation!=0 && BrowserWire.foreign(Val(:wire_free),Nothing,allocation)
    old!=0 && release(old)
    return nothing
end
@inline function number_at(id::Int32)::Float64
    1<=id<=total() || return NaN
    p=record(id); kind=word(p,0)
    kind==NUM && return unsafe_load(Ptr{Float64}(p+16))
    kind==BOOL && return Float64(word(p,12))
    return NaN
end
@inline bool_at(id::Int32)::Bool = number_at(id)!=0.0 && !isnan(number_at(id))
@inline function set_number!(id::Int32,v::Float64)::Int32
    1<=id<=total() || return Int32(0)
    p=record(id);clear_owned!(p);unsafe_store!(Ptr{Float64}(p+16),v);store!(p,0,NUM);Int32(1)
end
@inline function set_bool!(id::Int32,v::Bool)::Int32
    1<=id<=total() || return Int32(0)
    p=record(id);clear_owned!(p);store!(p,12,v ? Int32(1) : Int32(0));store!(p,0,BOOL);Int32(1)
end
# Independently decode retained bytes for inspection or serialization.
function retainedText(id::Int32)::Int32
    1<=id<=total() || return Int32(2)
    p=record(id)
    word(p,0)==TEXT || return Int32(2)
    return BrowserWire.foreign(Val(:wire_copy_text),Int32,word(p,8))
end
@inline function bindid(name::Val,arg::Int32)
    fn=module_handle(name)
    result=call_handle(fn,Val(:bind),Int32(2),arg)
    release(fn)
    return result
end
@inline function adopt!(owner::Int32,key::Int32,value::Int32,kind::Int32,object::Int32,id::Int32)
    reserve!(id)
    p=record(id)
    store!(p,0,Int32(0))
    store!(p,4,Int32(0))
    store!(p,8,Int32(0))
    setslot!(id,kind,value)
    index=number(Float64(id))
    descriptor=BrowserWire.invoke(object)
    getter=bindid(Val(:readProperty),index)
    setter=bindid(Val(:writeProperty),index)
    setprop(descriptor,Val(:get),getter)
    setprop(descriptor,Val(:set),setter)
    setprop(descriptor,Val(:enumerable),Int32(6))
    setprop(descriptor,Val(:configurable),Int32(6))
    release(call_handle(object,Val(:defineProperty),owner,key,descriptor))
    release(getter)
    release(setter)
    release(descriptor)
    release(index)
    return nothing
end
@inline function adopt!(owner::Int32,key::Int32,value::Int32,kind::Int32,object::Int32)
    id=max(total(),FIXED_SLOTS)+Int32(1)
    unsafe_store!(Ptr{Int32}(base()),id)
    adopt!(owner,key,value,kind,object,id)
    return nothing
end
@inline function fields!(owner::Int32,object::Int32)
    keys=call_handle(object,Val(:keys),owner)
    n=Base.unsafe_trunc(Int32,num(keys,:length))
    for i in Int32(0):n-Int32(1)
        idx=number(Float64(i))
        k=BrowserWire.foreign(Val(:_emval_get_property),Int32,keys,idx)
        v=BrowserWire.foreign(Val(:_emval_get_property),Int32,owner,k)
        kind=kindof(v)
        # Fixed fields already have accessor descriptors; adopt all remaining
        # primitive fields into dynamically assigned slots.
        desc=call_handle(object,Val(:getOwnPropertyDescriptor),owner,k)
        getter=handle(desc,Val(:get))
        projected=getter!=Int32(2)
        release(getter);release(desc)
        if kind!=0 && !projected
            adopt!(owner,k,v,kind,object)
        end
        release(v)
        release(k)
        release(idx)
    end
    release(keys)
end
@inline function fixed_field!(owner::Int32,key::Val,id::Int32,object::Int32)
    k=str(key);v=handle(owner,key);kind=kindof(v)
    kind!=0 && adopt!(owner,k,v,kind,object,id)
    release(k);release(v);return nothing
end
@inline @generated function fixed_gallery!(owner::Int32,which::Int32,object::Int32)
    Expr(:block, (:(fixed_field!(owner,Val($(QuoteNode(key))),gallery_id(which,Int32($i)),object)) for (i,key) in enumerate(GALLERY_FIELDS))..., :(nothing))
end
@inline @generated function fixed_navigation!(owner::Int32,object::Int32)
    Expr(:block, (:(fixed_field!(owner,Val($(QuoteNode(key))),root_nav_id(Int32($i)),object)) for (i,key) in enumerate(ROOT_NAV_FIELDS))..., :(nothing))
end
@inline @generated function fixed_settings!(owner::Int32,object::Int32)
    Expr(:block, (:(fixed_field!(owner,Val($(QuoteNode(key))),settings_id(Int32($i)),object)) for (i,key) in enumerate(ROOT_SETTINGS_FIELDS))..., :(nothing))
end
@inline @generated function fixed_diagnostic!(owner::Int32,object::Int32)
    Expr(:block, (:(fixed_field!(owner,Val($(QuoteNode(key))),diagnostic_id(Int32($i)),object)) for (i,key) in enumerate(DIAGNOSTIC_FIELDS))..., :(nothing))
end
@inline function group!(state::Int32,k::Val,object::Int32)
    owner=handle(state,k)
    fields!(owner,object)
    release(owner)
end
@inline function local_date_part(date::Int32,method::Val,offset::Float64,width::Float64)
    scalar=call_handle(date,method)
    value=number(valueof(scalar)+offset)
    digits=call_handle(value,Val(:toString))
    length=number(width)
    zero=str(Val(Symbol("0")))
    padded=call_handle(digits,Val(:padStart),length,zero)
    release(scalar); release(value); release(digits); release(length); release(zero)
    return padded
end

@inline function today()
    reflect=global_handle(Val(:Reflect)); constructor=global_handle(Val(:Date))
    array=global_handle(Val(:Array)); args=BrowserWire.invoke(array)
    date=call_handle(reflect,Val(:construct),constructor,args)
    year=local_date_part(date,Val(:getFullYear),0.0,4.0)
    month=local_date_part(date,Val(:getMonth),1.0,2.0)
    day=local_date_part(date,Val(:getDate),0.0,2.0)
    dash=str(Val(Symbol("-")))
    result=call_handle(year,Val(:concat),dash,month,dash,day)
    release(year); release(month); release(day); release(dash)
    release(date); release(args); release(array); release(reflect); release(constructor)
    return result
end

"""Mount the serialized Julia defaults and install the retained property projections."""
function initDesktop(renderer::Int32,name::Int32,settings::Int32)::Int32
    state=handle(settings,Val(:initialState))
    setprop(state,Val(:renderer),renderer)
    g=handle(state,Val(:gallery))
    setprop(g,Val(:text),name)
    if keyeq(g,:date,Val(Symbol("")))
        date=today()
        s=handle(state,Val(:scene))
        for group in (s,g)
            setprop(group,Val(:date),date)
            setprop(group,Val(:dateDraft),date)
        end
        release(s); release(date)
    end
    release(g)
    object=global_handle(Val(:Object))
    unsafe_store!(Ptr{Int32}(base()),max(total(),FIXED_SLOTS))
    set_bool!(DESIGN_SELECTED,false)
    recipes=handle(state,Val(:browserDesign))
    enabled=false
    if recipes>4
        for i in Int32(0):Int32(11)
            index=number(Float64(i));value=BrowserWire.foreign(Val(:_emval_get_property),Int32,recipes,index);release(index)
            v=valueof(value);release(value)
            v=isfinite(v) ? v : (i%Int32(4)==Int32(3) ? 1.0 : 0.0)
            set_number!(DESIGN_WINDOW+i,v)
            enabled |= i%Int32(4)==Int32(3) ? v!=1.0 : v!=0.0
        end
    end
    release(recipes);set_bool!(DESIGN_CONFIGURED,enabled);set_bool!(DESIGN_SELECTED,enabled)
    set_bool!(DESIGN_CUSTOM,keyeq(state,:browserDesignLabel,Val(:custom)))
    set_number!(GALLERY_SCROLL,0.0)
    set_number!(GALLERY_SCROLL_MAX,0.0)
    set_number!(Int32(243),200.0);set_number!(Int32(244),100.0);set_bool!(Int32(245),false);set_number!(Int32(246),2.0)
    set_number!(Int32(199),1.0);set_number!(Int32(200),0.0);set_number!(Int32(201),0.0)
    set_number!(Int32(202),0.5);set_number!(Int32(203),4.0);set_number!(Int32(204),0.5);set_number!(Int32(205),4.0)
    set_bool!(Int32(185),false);set_number!(Int32(186),1.5);set_number!(Int32(187),5000268.0)
    set_bool!(Int32(188),true);set_number!(Int32(189),500.0);set_number!(Int32(190),500.0)
    set_bool!(Int32(173),false);set_number!(Int32(174),1000.0)
    set_number!(Int32(175),0.1);set_number!(Int32(176),0.3);set_number!(Int32(177),0.0)
    set_number!(Int32(241),0.0);set_number!(Int32(242),0.0)
    for slot in Int32(215):Int32(217);set_number!(slot,0.0);end
    for slot in Int32(228):Int32(233);set_number!(slot,-1.0);end
    set_bool!(Int32(160),false)
    set_number!(Int32(161),9.0);set_number!(Int32(162),13.0);set_number!(Int32(163),13.0)
    set_number!(Int32(164),13.0);set_number!(Int32(165),18.0)
    for id in Int32(166):Int32(170);set_number!(id,0.0);end
    set_number!(Int32(90),0.0) # selection color
    set_number!(Int32(91),0.0) # extra choice spacing
    set_bool!(Int32(92),true) # keyboard focus outline
    set_bool!(Int32(93),false);set_bool!(Int32(94),false);set_bool!(Int32(95),false)
    set_number!(Int32(96),0.0);set_number!(Int32(97),0.0)
    set_number!(Int32(234),10.0);set_number!(Int32(235),10.0);set_number!(Int32(236),10.0);set_number!(Int32(237),0.0)
    set_number!(Int32(238),0.0);set_number!(Int32(239),5.0);set_number!(Int32(240),6.0)
    for id in Int32(113):Int32(118);set_number!(id,-1.0);end
    set_number!(Int32(119),0.0);set_bool!(Int32(120),true);set_number!(Int32(121),0.0)
    set_bool!(Int32(108),false);set_bool!(Int32(109),false);set_bool!(Int32(110),false);set_bool!(Int32(172),false)
    fixed_field!(state,Val(:sync),ROOT_SYNC,object)
    fixed_field!(state,Val(:theme),ROOT_THEME,object)
    fixed_navigation!(state,object)
    fixed_settings!(state,object)
    fixed_field!(state,Val(:settingsMaxPasses),Int32(98),object)
    fixed_field!(state,Val(:settingsRepaintOnChange),Int32(99),object)
    fixed_field!(state,Val(:settingsZoomFactor),Int32(100),object)
    fixed_field!(state,Val(:settingsKeyboardZoom),Int32(101),object)
    fixed_field!(state,Val(:settingsWarnDuplicateIds),Int32(102),object)
    fixed_field!(state,Val(:settingsReduceTextureMemory),Int32(103),object)
    fixed_field!(state,Val(:settingsProportionalScale),Int32(104),object)
    fixed_field!(state,Val(:settingsMonospaceScale),Int32(105),object)
    fixed_field!(state,Val(:settingsProportionalOffset),Int32(106),object)
    fixed_field!(state,Val(:settingsMonospaceOffset),Int32(107),object)
    fixed_field!(state,Val(:settingsProportionalOffsetPoints),Int32(111),object)
    fixed_field!(state,Val(:settingsMonospaceOffsetPoints),Int32(112),object)
    diagnostic=handle(state,Val(:diagnostic));fixed_diagnostic!(diagnostic,object);release(diagnostic)
    gallery=handle(state,Val(:gallery));fixed_gallery!(gallery,Int32(0),object);release(gallery)
    scene=handle(state,Val(:scene));fixed_gallery!(scene,Int32(1),object);release(scene)
    fixed_field!(state,Val(:httpUrl),HTTP_URL,object)
    fixed_field!(state,Val(:httpStatus),HTTP_STATUS,object)
    fixed_field!(state,Val(:httpResult),HTTP_RESULT,object)
    fixed_field!(state,Val(:httpPending),HTTP_PENDING,object)
    fields!(state,object)
    group!(state,Val(:gallery),object)
    group!(state,Val(:scene),object)
    group!(state,Val(:demos),object)
    group!(state,Val(:canvasDemos),object)
    release(object)
    return state
end
end
