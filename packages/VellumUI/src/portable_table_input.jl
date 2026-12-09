"""Julia/Wasm input transitions for consumer table controls."""
module PortableTableInput
using ..BrowserWire
using ..PortableProperties
using ..PortableWidgetRegistry
const P=PortableProperties
const R=PortableWidgetRegistry
const KIND=Int32(31)
const STRIDE=Int32(64)
@inline header()=Ptr{Int32}(UInt(reinterpret(UInt32,BrowserWire.foreign(Val(:wire_table_input),Int32))))
@inline geth(i::Int32)=unsafe_load(header(),i)
@inline puth!(i::Int32,v::Int32)=unsafe_store!(header(),v,i)
@inline function matches(data::Int32,mode::Int32,row::Int32,id::Int32)::Bool
 p=entry(hitindex(data))
 return geti(p,Int32(1))==row && geti(p,Int32(2))==mode && (mode!=3 || geti(p,Int32(3))==id)
end
@inline function prepare!(n::Int32)::Bool
 h=header();cap=unsafe_load(h,2)
 if n>cap
  n>Int32(30_000_000) && return false
  next=min(Int32(33_000_000),max(n,max(Int32(64),cap*Int32(2))))
  p=BrowserWire.foreign(Val(:wire_resize_slots),Int32,unsafe_load(h,1),next*STRIDE);p==0 && return false
  unsafe_store!(h,p,1);unsafe_store!(h,next,2)
 end
 return true
end
@inline entry(i::Int32)=Ptr{UInt8}(UInt(reinterpret(UInt32,unsafe_load(header(),1)))+UInt(reinterpret(UInt32,i))*UInt(64))
@inline geti(p::Ptr{UInt8},i::Int32)=unsafe_load(Ptr{Int32}(p),i)
@inline puti!(p::Ptr{UInt8},i::Int32,v::Int32)=unsafe_store!(Ptr{Int32}(p),v,i)
@inline getf(p::Ptr{UInt8},i::Int32)=unsafe_load(Ptr{Float64}(p+16),i)
@inline putf!(p::Ptr{UInt8},i::Int32,v::Float64)=unsafe_store!(Ptr{Float64}(p+16),v,i)
@inline function classify(hit::Int32,i::Int32)::Int32
 mode=keyeq(hit,:table,Val(:count)) ? Int32(1) : keyeq(hit,:table,Val(:reverse)) ? Int32(2) : keyeq(hit,:table,Val(:row)) ? Int32(3) : keyeq(hit,:table,Val(:resize)) ? Int32(4) : keyeq(hit,:table,Val(:scroll)) ? Int32(5) : Int32(0)
 mode==0 && return Int32(0)
 index=num(hit,:bodyIndex);isfinite(index) && index>=0 || return Int32(0)
 win=handle(hit,Val(:win));row=R.find(win,Base.unsafe_trunc(Int32,index));release(win);row>=0 || return Int32(0)
 R.slot(row,Int32(14))!=0 || return Int32(0)
 value=mode==1 ? num(hit,:value) : mode==3 ? num(hit,:rowId) : 0.0
 visible=num(hit,:visibleRows);p=entry(i)
 puti!(p,Int32(1),row);puti!(p,Int32(2),mode);puti!(p,Int32(3),isfinite(value) ? Base.unsafe_trunc(Int32,value) : Int32(0));puti!(p,Int32(4),isfinite(visible) ? Base.unsafe_trunc(Int32,visible) : Int32(1))
 putf!(p,Int32(1),mode==4 ? num(hit,:tableLeft) : num(hit,:sourceX));putf!(p,Int32(2),mode==4 ? num(hit,:tableWidth) : num(hit,:sourceW))
 putf!(p,Int32(3),num(hit,:sourceY));putf!(p,Int32(4),num(hit,:sourceH));putf!(p,Int32(5),num(hit,:min));putf!(p,Int32(6),num(hit,:max))
 return ((i>>16)<<24)|(KIND<<16)|(i & Int32(65535))
end
@inline hitindex(data::Int32)=((data>>>24)<<16)|(data&Int32(65535))
@inline mode(data::Int32)=geti(entry(hitindex(data)),Int32(2))
@inline function current(data::Int32)::Float64
 p=entry(hitindex(data));row=geti(p,Int32(1));P.number_at(R.slot(row,geti(p,Int32(2))==4 ? Int32(18) : Int32(15)))
end
@inline function pointer(data::Int32,x::Float64,y::Float64)::Int32
 p=entry(hitindex(data));row=geti(p,Int32(1));m=geti(p,Int32(2))
 if m==4
  left=getf(p,Int32(1));width=getf(p,Int32(2));width>0 || return Int32(0)
  return P.set_number!(R.slot(row,Int32(18)),0.15+0.7*clamp((x-left)/width,0.0,1.0))
 elseif m==5
  top=getf(p,Int32(3));height=getf(p,Int32(4));lo=getf(p,Int32(5));hi=getf(p,Int32(6));height>0 || return Int32(0)
  return P.set_number!(R.slot(row,Int32(15)),round(lo+clamp((y-top)/height,0.0,1.0)*(hi-lo)))
 end
 return Int32(0)
end
@inline function restore(data::Int32,value::Float64)::Int32
 p=entry(hitindex(data));row=geti(p,Int32(1));P.set_number!(R.slot(row,geti(p,Int32(2))==4 ? Int32(18) : Int32(15)),value)
end
@inline function touch_scroll(data::Int32,start_row::Float64,dy::Float64)::Int32
 p=entry(hitindex(data));row=geti(p,Int32(1));row_h=max(1.0,getf(p,Int32(4)))
 count=P.number_at(R.slot(row,Int32(14)));visible=max(1.0,Float64(geti(p,Int32(4))))
 last_start=max(1.0,count-visible+1.0)
 return P.set_number!(R.slot(row,Int32(15)),clamp(start_row+round(dy/row_h),1.0,last_start))
end
@inline function activate(data::Int32)::Int32
 p=entry(hitindex(data));row=geti(p,Int32(1));m=geti(p,Int32(2));value=geti(p,Int32(3))
 if m==1
  P.set_number!(R.slot(row,Int32(14)),Float64(value));selected=P.number_at(R.slot(row,Int32(16)))
  isfinite(selected) && selected>value && (@inline P.writeProperty(R.slot(row,Int32(16)),Int32(4)))
  first=P.number_at(R.slot(row,Int32(15)));P.set_number!(R.slot(row,Int32(15)),min(first,Float64(value)))
 elseif m==2
  slot=R.slot(row,Int32(17));P.set_bool!(slot,!P.bool_at(slot))
 elseif m==3
  P.set_number!(R.slot(row,Int32(16)),Float64(value))
 else
  return Int32(0)
 end
 return Int32(1)
end
@inline function keyboard(data::Int32,code::Int32)::Int32
 p=entry(hitindex(data));row=geti(p,Int32(1));m=geti(p,Int32(2))
 (code==13 || code==32) && return activate(data)
 if m==3 && (code==35 || code==36 || code==38 || code==40)
  count=P.number_at(R.slot(row,Int32(14)));reverse=P.bool_at(R.slot(row,Int32(17)))
  id=P.number_at(R.slot(row,Int32(16)));isfinite(id) || (id=Float64(geti(p,Int32(3))))
  pos=reverse ? count-id+1.0 : id
  pos=code==36 ? 1.0 : code==35 ? count : clamp(pos+(code==38 ? -1.0 : 1.0),1.0,count)
  target=reverse ? count-pos+1.0 : pos
  P.set_number!(R.slot(row,Int32(16)),target)
  first=P.number_at(R.slot(row,Int32(15)));visible=max(1.0,Float64(geti(p,Int32(4))))
  pos<first && P.set_number!(R.slot(row,Int32(15)),pos)
  pos>=first+visible && P.set_number!(R.slot(row,Int32(15)),pos-visible+1.0)
  puth!(Int32(3),Int32(3));puth!(Int32(4),row);puth!(Int32(5),Base.unsafe_trunc(Int32,round(target)))
  return Int32(1)
 elseif m==5 && (code==33 || code==34 || 35<=code<=40)
  count=P.number_at(R.slot(row,Int32(14)));visible=max(1.0,Float64(geti(p,Int32(4))))
  last_start=max(1.0,count-visible+1.0);first=P.number_at(R.slot(row,Int32(15)))
  step=code==33 ? -visible : code==34 ? visible : (code==37 || code==38) ? -1.0 : 1.0
  next=code==36 ? 1.0 : code==35 ? last_start : clamp(first+step,1.0,last_start)
  P.set_number!(R.slot(row,Int32(15)),next)
  puth!(Int32(3),Int32(5));puth!(Int32(4),row);puth!(Int32(5),Int32(0))
  return Int32(1)
 end
 return Int32(0)
end
@inline function wheel(data::Int32,delta::Float64)::Int32
 p=entry(hitindex(data));row=geti(p,Int32(1));slot=R.slot(row,Int32(15));count=P.number_at(R.slot(row,Int32(14)))
 P.set_number!(slot,clamp(P.number_at(slot)+sign(delta)*max(1.0,round(abs(delta)/24.0)),1.0,max(1.0,count)))
end
end
