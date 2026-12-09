# Julia-only Chrome DevTools gesture replay; pass a desktop HTML path as ARGS[1].
# Requires the desktop export built with the Julia Wasm window manager.
using Test, Base64
import HTTP, JSON
function cdp(ws,method,params=(;))
    HTTP.WebSockets.send(ws,JSON.json((id=1,method,params)))
    while true
        r=JSON.parse(String(HTTP.WebSockets.receive(ws)))
        get(r,"id",0)==1 || continue
        haskey(r,"error") && error(r["error"])
        return r["result"]
    end
end
function node(ws,selector)
    root=cdp(ws,"DOM.getDocument",(depth=0,))["root"]["nodeId"]
    cdp(ws,"DOM.querySelector",(nodeId=root,selector=selector))["nodeId"]
end
function box(ws,selector)
    id=node(ws,selector); id==0 && return nothing
    try
        q=cdp(ws,"DOM.getBoxModel",(nodeId=id,))["model"]["border"]
        return (q[1],q[2],q[3]-q[1],q[6]-q[2])
    catch
        return nothing
    end
end
function mouse(ws,kind,x,y,buttons=0; modifiers=0)
    cdp(ws,"Input.dispatchMouseEvent",(type=kind,x=x,y=y,button="left",buttons=buttons,modifiers=modifiers,clickCount=1))
end
function drag(ws,selector,dx,dy)
    x,y,w,h=box(ws,selector); x+=w/2; y+=h/2
    mouse(ws,"mousePressed",x,y,1); mouse(ws,"mouseMoved",x+dx,y+dy,1); mouse(ws,"mouseReleased",x+dx,y+dy)
end
mktempdir() do dir
    browser=ENV["VELLUM_BROWSER"]; profile=joinpath(dir,"profile")
    process=run(pipeline(`$browser --headless --no-sandbox --disable-dev-shm-usage --remote-debugging-port=0 --user-data-dir=$profile --use-angle=swiftshader about:blank`;stderr=devnull);wait=false)
    try
        timedwait(()->isfile(joinpath(profile,"DevToolsActivePort")),15)==:ok || error("browser start")
        port=parse(Int,first(readlines(joinpath(profile,"DevToolsActivePort"))))
        tabs=JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
        HTTP.WebSockets.open(only(filter(t->t["type"]=="page",tabs))["webSocketDebuggerUrl"]) do ws
            cdp(ws,"Page.enable"); cdp(ws,"DOM.enable"); cdp(ws,"Performance.enable")
            cdp(ws,"Emulation.setDeviceMetricsOverride",(width=1920,height=1024,deviceScaleFactor=1,mobile=false))
            started=time_ns()
            cdp(ws,"Page.navigate",(url="file://"*abspath(only(ARGS)),))
            @test timedwait(()->try node(ws,"main[data-state=ready]")!=0 catch; false end,30)==:ok
            println("Ready after ",round((time_ns()-started)/1e6;digits=1)," ms")
            metric0=Dict(m["name"]=>m["value"] for m in cdp(ws,"Performance.getMetrics")["metrics"])
            sleep(1)
            metric1=Dict(m["name"]=>m["value"] for m in cdp(ws,"Performance.getMetrics")["metrics"])
            println("Idle task time in 1 second: ",round(1000*(metric1["TaskDuration"]-metric0["TaskDuration"]);digits=1)," ms")
            notes="[data-window=notes]:not([hidden])"; gallery="[data-window=gallery]:not([hidden])"; scene="[data-window=scene]:not([hidden])"
            @test timedwait(()->box(ws,notes)!==nothing && box(ws,gallery)!==nothing && box(ws,scene)!==nothing,8)==:ok
            @test node(ws,"[data-window=notes] [data-part]")==0
            before=box(ws,notes); other=box(ws,gallery); third=box(ws,scene)
            println("Consumer initial bounds: ",before," / ",other," / ",third)
            # Existing gallery/scene keys are consumer text fields, not demo state.
            gallery_field=node(ws,"[data-window=gallery] [data-key=name]"); @test gallery_field!=0
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=gallery_field,fetchRelatives=false))["nodes"][1]["value"]["value"] == "First"
            scene_field=node(ws,"[data-window=scene] [data-key=name]"); @test scene_field!=0
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=scene_field,fetchRelatives=false))["nodes"][1]["value"]["value"] == "Second"
            x,y,w,h=before
            mouse(ws,"mousePressed",x+w/2,y+14,1); mouse(ws,"mouseMoved",x+w/2+70,y+54,1); mouse(ws,"mouseReleased",x+w/2+70,y+54)
            sleep(0.2); after=box(ws,notes)
            @test after[1]>before[1]+50 && after[2]>before[2]+25
            @test box(ws,gallery)==other && box(ws,scene)==third
            x,y,w,h=after
            mouse(ws,"mousePressed",x+w-5,y+h-5,1); mouse(ws,"mouseMoved",x+w+35,y+h+25,1); mouse(ws,"mouseReleased",x+w+35,y+h+25)
            sleep(0.2); resized=box(ws,notes)
            @test resized[3]>after[3]+20 && resized[4]>after[4]+15
            # Focus the actual editable note and type, then keep it through a drag.
            note=node(ws,"[data-window=notes] [data-key=note]"); @test note!=0
            cdp(ws,"DOM.focus",(nodeId=note,)); cdp(ws,"Input.insertText",(text=" edited",))
            value_before=cdp(ws,"Accessibility.getPartialAXTree",(nodeId=note,fetchRelatives=false))["nodes"][1]["value"]["value"]
            @test occursin("edited",value_before)
            x,y,w,h=resized
            mouse(ws,"mousePressed",x+w/2,y+14,1); mouse(ws,"mouseMoved",x+w/2+20,y+24,1); mouse(ws,"mouseReleased",x+w/2+20,y+24)
            sleep(0.2); @test box(ws,notes)[1]>resized[1]+10
            note=node(ws,"[data-window=notes] [data-key=note]"); @test note!=0
            value_after=cdp(ws,"Accessibility.getPartialAXTree",(nodeId=note,fetchRelatives=false))["nodes"][1]["value"]["value"]
            @test value_after==value_before
            canvas=node(ws,"canvas"); cdp(ws,"DOM.focus",(nodeId=canvas,))
            for i in 1:3
                cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="Tab",code="Tab",windowsVirtualKeyCode=9))
                cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="Tab",code="Tab",windowsVirtualKeyCode=9))
            end
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="Enter",code="Enter",text="\r",unmodifiedText="\r",windowsVirtualKeyCode=13))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="Enter",code="Enter",windowsVirtualKeyCode=13))
            sleep(0.2); @test box(ws,notes)===nothing
            @test box(ws,gallery)==other && box(ws,scene)==third

        end
    finally
        process_running(process) && kill(process); wait(process)
    end
end
