"""Route portable top-level applications to their Julia/Wasm painter."""
module PortableAppDriver
using ..BrowserWire
using ..PortableCanvasDemo
using ..PortableHTTP

function demoChromeFrame(original::Int32,painter::Int32,manager::Int32,state::Int32,width::Float64,height::Float64,scale::Float64)::Int32
    if num(state,:demo)!=0 && num(state,:panelOnly)==0 && width>=840 && keyeq(state,:app,Val(:demos))
        w=number(width);h=number(height);s=number(scale)
        release(BrowserWire.invoke(original,painter,manager,state,w,h,s))
        release(w);release(h);release(s)
    end
    return Int32(1)
end

function bindDemoChrome(original::Int32)::Int32
    callback=module_handle(Val(:demoChromeFrame))
    bound=call_handle(callback,Val(:bind),Int32(2),original)
    release(callback)
    return bound
end

function appFrame(original::Int32,painter::Int32,state::Int32,width::Float64,height::Float64,scale::Float64)::Int32
    if (@inline PortableHTTP.draw(painter,state,width,height,scale)) == 0 &&
       (@inline PortableCanvasDemo.draw_app(painter,state,width,height,scale)) == 0
        w = number(width)
        h = number(height)
        z = number(scale)
        release(BrowserWire.invoke(original,painter,state,w,h,z))
        release(w)
        release(h)
        release(z)
    end
    return Int32(1)
end

function bindApp(original::Int32)::Int32
    callback = module_handle(Val(:appFrame))
    bound = call_handle(callback,Val(:bind),Int32(2),original)
    release(callback)
    return bound
end
end
