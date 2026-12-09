# Run against a normal desktop export. Inspect Wasm-backed window properties
# through their published accessors. Drive all interaction through Chromium.
using Test, Base64, VellumUI
import Vellum, HTTP, JSON
include("raw_cdp.jl")

function read_property(ws,path)
    response=cdp(ws,"Runtime.evaluate",(expression=path,returnByValue=true))
    haskey(response,"exceptionDetails") && error(response["exceptionDetails"])
    return get(response["result"],"value",nothing)
end

function window_path(ws,key)
    prefix="Module._vellumWindowManager._declared"
    for index in 0:Int(read_property(ws,"$prefix.length"))-1
        path="$prefix[$index]"
        read_property(ws,"$path.key")==key && return path
    end
    error("Missing window $key")
end

function window_values(ws,key,properties)
    window=window_path(ws,key)
    return map(property->read_property(ws,"$window.$property"),properties)
end

wasm_property(ws,id)=read_property(ws,"Module.readProperty($id)")
wasm_input_bounds(ws,window_id,kind,id)=read_property(ws,"Module.inputBounds($window_id,$kind,$id)")

"""Locate a Settings control by its retained action ID, scrolling it into view."""
function control_point(ws,id;kind=14)
    win=window_path(ws,"settings")
    window_id=Int(read_property(ws,"$win.interactionId"))
    box()=wasm_input_bounds(ws,window_id,kind,id)
    rect=box()
    if isnothing(rect)
        cx=read_property(ws,"$win.x")+read_property(ws,"$win.w")/2
        cy=read_property(ws,"$win.y")+read_property(ws,"$win.h")/2
        function scroll(dy)
            cdp(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=cx,y=cy,deltaX=0,deltaY=dy))
            settle_view(ws)
        end
        scroll(-100000)
        step=max(40,read_property(ws,"$win.h")-read_property(ws,"$win.titleHeight")-64)
        for _ in 0:ceil(Int,wasm_property(ws,68)/step)
            rect=box()
            isnothing(rect) || break
            scroll(step)
        end
    end
    isnothing(rect) && error("Settings control $id is closed, covered or unavailable")
    return rect["x"]+rect["w"]/2,rect["y"]+rect["h"]/2
end

function settle_view(ws;timeout=5.0)
    cdp(ws,"Runtime.evaluate",(expression="new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)))",awaitPromise=true,returnByValue=true))
    timedwait(timeout;pollint=0.01) do
        try
            read_property(ws,"document.querySelector(\"main\")?.dataset.pending")=="0"
        catch
            false
        end
    end
end

function pointer(ws,x,y;dx=0,dy=0,mods=0)
    for (event,px,py,buttons) in (("mousePressed",x,y,1),("mouseMoved",x+dx,y+dy,1),("mouseReleased",x+dx,y+dy,0))
        cdp(ws,"Input.dispatchMouseEvent",(type=event,x=px,y=py,button="left",buttons=buttons,modifiers=mods,clickCount=1))
    end
    settle_view(ws)
end

function keypress(ws,key,code)
    for event in ("keyDown","keyUp")
        cdp(ws,"Input.dispatchKeyEvent",(type=event,key=key,code=key,windowsVirtualKeyCode=code))
    end
    settle_view(ws)
end

function shot(ws,x,y,w,h)
    clip=(;x,y,width=w,height=h,scale=1)
    bytes=cdp(ws,"Page.captureScreenshot",(format="png",clip))["data"]
    return Vellum.decode_png(base64decode(bytes))
end

function replay_scene(ws)
    clip=(x=1090,y=256,width=272,height=415,scale=1)
    view()=cdp(ws,"Page.captureScreenshot",(format="png",clip))["data"]
    function wheel(x,y,deltaX,deltaY;modifiers=0)
        cdp(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x,y,deltaX,deltaY,modifiers))
        settle_view(ws)
    end
    start=view()
    wheel(1345,450,10,35)
    panned=view()
    @test panned!=start
    wheel(1345,450,0,-40;modifiers=2)
    @test view()!=panned

    for (type,buttons) in (("mousePressed",1),("mouseReleased",0))
        cdp(ws,"Input.dispatchMouseEvent",(;type,x=1353,y=439,button="left",buttons,clickCount=2))
    end
    sleep(.35)
    @test view()==start

    pointer(ws,1350,407;dx=-22,dy=32)
    dragged=view()
    @test dragged!=start
    touch(type,touchPoints)=cdp(ws,"Input.dispatchTouchEvent",(;type,touchPoints))
    cdp(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,maxTouchPoints=2))
    try
        first=(id=3,x=1325,y=372)
        second=(id=4,x=1348,y=512)
        moved_first=(id=3,x=1320,y=353)
        moved_second=(id=4,x=1352,y=533)
        touch("touchStart",[first])
        touch("touchStart",[first,second])
        touch("touchMove",[moved_first,moved_second])
        sleep(.35)
        @test view()!=dragged

        touch("touchCancel",[])
        sleep(.35)
        cancelled=view()
        sleep(.35)
        @test view()==cancelled
        touch("touchStart",[first])
        touch("touchMove",[moved_first])
        touch("touchEnd",[])
        sleep(.35)
        @test view()!=cancelled
    finally
        cdp(ws,"Emulation.setTouchEmulationEnabled",(enabled=false,))
    end

    pointer(ws,1500,169;dx=-132,dy=246)
    exposed_clip=(x=1090,y=256,width=155,height=415,scale=1)
    exposed()=cdp(ws,"Page.captureScreenshot",(format="png",clip=exposed_clip))["data"]
    covered=exposed()
    scene_pan()=(wasm_property(ws,65),wasm_property(ws,66))
    covered_pan=scene_pan()
    covered_scroll=wasm_property(ws,67)
    wheel(1345,450,10,35)
    @test exposed()==covered
    @test scene_pan()==covered_pan
    @test wasm_property(ws,67)>covered_scroll
    wheel(1214,450,10,40)
    @test exposed()!=covered
    @test scene_pan()!=covered_pan
end

function replay(ws,path)
    cdp(ws,"Page.navigate",(url="file://"*abspath(path),))
    @test timedwait(()->try node(ws,"main[data-state=ready][data-frames]:not([data-frames='0'])")!=0 catch; false end,30)==:ok
    @test node(ws,"main [data-window], main .vd-window, main [data-part]")==0
    # Give the Gallery keyboard focus before opening another window. The old
    # per-window focus handler threw here and stopped scheduling the animation.
    pointer(ws,903,260)
    keypress(ws,"ArrowRight",39)
    cdp(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=1850,y=500,deltaX=0,deltaY=-5000))
    sleep(0.15)
    win=window_path(ws,"dancing-strings")
    prop(key)=read_property(ws,"$win.$key")
    @test !prop("open")
    pointer(ws,1850,267)
    @test prop("open")
    before=shot(ws,516,185,420,260)
    sleep(0.24)
    after=shot(ws,516,185,420,260)
    changed=count(x->any(y->abs(Int(before[y,x].r)-Int(after[y,x].r))>24,1:before.height),1:before.width)
    println(basename(path)," animation changed ",changed,"/",before.width," columns")
    @test changed>before.width*0.55
    x,y,w,h=prop.(("x","y","w","h"))
    pointer(ws,x+w/2,y+14;dx=80,dy=55)
    @test (prop("x"),prop("y"))==(x+80,y+55)
    x,y=prop.(("x","y"))
    pointer(ws,x+w-4,y+h-4;dx=50,dy=40)
    @test (prop("w"),prop("h"))==(w+50,h+40)
    pointer(ws,x+14,y+14); @test prop("collapsed")
    pointer(ws,x+14,y+14); @test !prop("collapsed")
    pointer(ws,x+130,y+115;dx=40,dy=20,mods=2)
    @test (prop("x"),prop("y"))==(x+40,y+20)
    pointer(ws,prop("x")+prop("w")-14,prop("y")+14)
    @test !prop("open")
    @test node(ws,"main [data-window], main .vd-window")==0
    replay_scene(ws)
end

function run_replays(paths; check=replay)
    mktempdir() do dir
        browser=get(ENV,"VELLUM_BROWSER","google-chrome")
        profile=joinpath(dir,"chromium")
        process=run(pipeline(`$browser --headless --no-sandbox --disable-dev-shm-usage --use-angle=swiftshader --use-vulkan=swiftshader --enable-features=Vulkan --enable-unsafe-webgpu --enable-unsafe-swiftshader --user-data-dir=$profile --remote-debugging-port=0 about:blank`;stderr=devnull);wait=false)
        try
            portfile=joinpath(profile,"DevToolsActivePort")
            timedwait(()->isfile(portfile),15)==:ok || error("Chromium did not start")
            port=parse(Int,first(readlines(portfile)))
            tabs=JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
            HTTP.WebSockets.open(only(t for t in tabs if t["type"]=="page")["webSocketDebuggerUrl"]) do ws
                cdp(ws,"Page.enable");cdp(ws,"DOM.enable")
                cdp(ws,"Emulation.setDeviceMetricsOverride",(width=1920,height=936,deviceScaleFactor=1,mobile=false))
                files=isempty(paths) ? [save_desktop(joinpath(dir,"$backend.html");target=backend) for backend in (:canvas,:webgl2,:webgpu)] : paths
                for file in files
                    @testset "$(basename(file))" begin check(ws,file) end
                end
            end
        finally
            process_running(process) && kill(process)
            wait(process)
        end
    end
end

if abspath(PROGRAM_FILE)==@__FILE__
    run_replays(ARGS)
end
