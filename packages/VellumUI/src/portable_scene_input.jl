# Stage-space input for the Scene viewport. Zoom, translation and wheel policy
# use the same Wasm property slots as the Settings window and the painter.
const SCENE_VIEW = Int32(20)
const DESKTOP_LINK = Int32(21)
const PASSIVE_OUTPUT = Int32(22)
const SCENE_COMMAND = Int32(23)
const LINK_KEYS = (:github,:link,:docs,Symbol("about-docs"),Symbol("about-source"),
    Symbol("about-julia"),Symbol("about-font"),Symbol("scene-source"),Symbol("code-source"),
    Symbol("app-clock-inspiration"),Symbol("app-clock-source"),Symbol("welcome-docs"),
    Symbol("welcome-source"),Symbol("welcome-julia"),Symbol("welcome-font"))

@inline @generated function desktop_link_id(hit::Int32)
    checks=[:(keyeq(hit,:key,Val($(QuoteNode(key)))) && return Int32($i)) for (i,key) in enumerate(LINK_KEYS)]
    return Expr(:block,checks...,:(return Int32(0)))
end

# link destinations are immutable browser strings; the table belongs to this
# Wasm instance. A link's keyboard focus and pressed state use raw hit IDs.
@inline function link_slot(id::Int32)
    return Ptr{Int32}(UInt(reinterpret(UInt32,BrowserWire.foreign(Val(:wire_scene_ui),Int32)))) + 4*(id-Int32(1))
end
@inline function remember_link!(hit::Int32,id::Int32)
    url=handle(hit,Val(:value)); slot=link_slot(id); old=unsafe_load(slot)
    if old==0 || (BrowserWire.foreign(Val(:_emval_strictly_equals),Int32,url,old)&1)==0
        old!=0 && release(old)
        unsafe_store!(slot,keep(url))
    end
    release(url)
end
@inline function open_link!(id::Int32)
    1<=id<=length(LINK_KEYS) || return false
    url=unsafe_load(link_slot(id)); url==0 && return false
    win=global_handle(Val(:window)); target=str(Val(:_blank)); flags=str(Val(Symbol("noopener,noreferrer")))
    release(call_handle(win,Val(:open),url,target,flags))
    release(flags);release(target);release(win)
    return true
end
@inline function scene_command!(id::Int32)
    if id==1
        P.set_bool!(P.settings_id(Int32(13)),!P.bool_at(P.settings_id(Int32(13))))
    else
        P.set_number!(P.settings_id(Int32(14)),0.7)
        P.set_number!(P.settings_id(Int32(15)),0.0)
        P.set_number!(P.settings_id(Int32(16)),0.0)
    end
    return true
end

@inline scene_number(i::Int32)=P.number_at(P.settings_id(i))
@inline function scene_pan(dx::Float64,dy::Float64)
    P.set_number!(P.settings_id(Int32(15)),scene_number(Int32(15))+dx)
    P.set_number!(P.settings_id(Int32(16)),scene_number(Int32(16))+dy)
end
@inline function scene_zoom!(p::Ptr{UInt8},o::Int32,oldx::Float64,oldy::Float64,newx::Float64,newy::Float64,factor::Float64)
    mgr=K.i32(p,NAV_MANAGER); name=str(Val(:scene)); win=call_handle(mgr,Val(:get),name)
    inset=8num(win,:titleHeight)/34; release(name);release(win)
    left=K.f64(p,o)+inset; top=K.f64(p,o+Int32(8))+inset
    current=scene_number(Int32(14)); scale=clamp(current*factor,0.1,2.0)
    ratio=scale/current
    P.set_number!(P.settings_id(Int32(15)),newx-left-(oldx-left-scene_number(Int32(15)))*ratio)
    P.set_number!(P.settings_id(Int32(16)),newy-top-(oldy-top-scene_number(Int32(16)))*ratio)
    P.set_number!(P.settings_id(Int32(14)),scale)
end
@inline function scene_at(p::Ptr{UInt8},x::Float64,y::Float64)
    i=K.i32(p,COUNT)-Int32(1)
    while i>=0
        o=RECORDS+i*STRIDE
        if ((K.i32(p,o+Int32(32))>>16)&Int32(255))==SCENE_VIEW
            l=K.f64(p,o); t=K.f64(p,o+Int32(8))
            if l<=x<l+K.f64(p,o+Int32(16)) && t<=y<t+K.f64(p,o+Int32(24)) && allowed_window(p,i,x,y)
                return o
            end
        end
        i-=Int32(1)
    end
    return Int32(-1)
end
@inline scene_memory()=Ptr{UInt8}(UInt(reinterpret(UInt32,BrowserWire.foreign(Val(:wire_scene_ui),Int32))))+64
const TOUCH1=Int32(0)
const TOUCH2=Int32(4)
const POINT1=Int32(8)
const POINT2=Int32(24)
const SCENE_ORIGIN=Int32(40)
@inline function scene_point!(q,o,x,y)
    K.f64!(q,o,x);K.f64!(q,o+Int32(8),y)
end
@inline function scene_capture!(stage,id)
    value=number(Float64(id)); release(call_handle(stage,Val(:setPointerCapture),value));release(value)
end
@inline function scene_release!(stage,id)
    id==0 && return
    value=number(Float64(id)); captured=call_handle(stage,Val(:hasPointerCapture),value)
    captured==6 && release(call_handle(stage,Val(:releasePointerCapture),value))
    release(captured);release(value)
end
@inline function scene_background_event!(p::Ptr{UInt8},ev::Int32)
    stage=handle(ev,Val(:currentTarget)); x,y=point(ev,stage); release(stage)
    o=scene_at(p,x,y); o<0 && return false
    if keyeq(ev,:type,Val(:dblclick))
        index=top_hit(p,x,y)
        index>=0 && RECORDS+index*STRIDE==o || return false
        scene_command!(Int32(2))
    else
        dx=num(ev,:deltaX); dy=num(ev,:deltaY)
        if P.bool_at(P.settings_id(Int32(13))) || num(ev,:ctrlKey)==1 || num(ev,:metaKey)==1
            factor=Base.llvmcall(("declare double @llvm.exp.f64(double)\ndefine double @entry(double %v) { %r = call double @llvm.exp.f64(double %v)\n ret double %r }","entry"),Float64,Tuple{Float64},clamp(-dy*0.002,-20.0,20.0))
            scene_zoom!(p,o,x,y,x,y,factor)
        else
            scene_pan(-dx,-dy)
        end
    end
    halt(ev);invalidate(p)
    return true
end

# Remember a touch on a child control so a second contact can convert a tap
# into a pinch without firing the pending child action. The browser supplies
# contact IDs and capture; all gesture tracking is in the module.
@inline function scene_contacts!(p,ev,id,down,move,up,cancel)
    q=scene_memory(); first=K.i32(q,TOUCH1); second=K.i32(q,TOUCH2)
    first==0 && !(down && keyeq(ev,:pointerType,Val(:touch))) && return false
    capture=K.i32(p,CAPTURE);stage=handle(ev,Val(:currentTarget));x,y=point(ev,stage)
    handled=false
    if down
        o=scene_at(p,x,y);touch=keyeq(ev,:pointerType,Val(:touch))
        if o>=0 && first==0 && touch
            K.i32!(q,TOUCH1,id);scene_point!(q,POINT1,x,y);K.i32!(q,SCENE_ORIGIN,o)
        elseif o>=0 && touch && first!=0 && second==0 && id!=first && capture!=4
            K.i32!(q,TOUCH2,id);scene_point!(q,POINT2,x,y);K.i32!(q,SCENE_ORIGIN,o)
            K.i32!(p,CAPTURE,SCENE_VIEW); K.i32!(p,POINTER,first)
            scene_capture!(stage,id); handled=true
        end
    elseif second!=0 && (id==first || id==second)
        if move
            ax=K.f64(q,POINT1);ay=K.f64(q,POINT1+Int32(8));bx=K.f64(q,POINT2);by=K.f64(q,POINT2+Int32(8))
            a,b=id==first ? (x,y) : (ax,ay); c,d=id==second ? (x,y) : (bx,by)
            old2=(ax-bx)^2+(ay-by)^2; new2=(a-c)^2+(b-d)^2
            if old2>=1 && new2>=1
                scene_zoom!(p,K.i32(q,SCENE_ORIGIN),(ax+bx)/2,(ay+by)/2,(a+c)/2,(b+d)/2,Base.sqrt_llvm(new2/old2))
            end
            scene_point!(q,POINT1,a,b);scene_point!(q,POINT2,c,d)
        elseif up || cancel
            K.i32!(q,TOUCH1,Int32(0));K.i32!(q,TOUCH2,Int32(0));K.i32!(p,CAPTURE,Int32(0))
            scene_release!(stage,first);scene_release!(stage,second)
        end
        handled=true
    elseif id==first && (up || cancel)
        K.i32!(q,TOUCH1,Int32(0))
    elseif move && first==id && capture!=SCENE_VIEW
        scene_point!(q,POINT1,x,y)
    end
    release(stage)
    if handled;halt(ev);invalidate(p);end
    return handled
end
