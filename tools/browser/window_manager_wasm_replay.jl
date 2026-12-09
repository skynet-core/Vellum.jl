# Julia-only Chrome DevTools gesture replay; pass a desktop HTML path as ARGS[1].
# Requires the desktop export built with the Julia Wasm window manager.
using Test
import HTTP, JSON
include("raw_cdp.jl")
function box(ws,selector)
    id=node(ws,selector); id==0 && return nothing
    try
        q=cdp(ws,"DOM.getBoxModel",(nodeId=id,))["model"]["border"]
        return (q[1],q[2],q[3]-q[1],q[6]-q[2])
    catch
        return nothing
    end
end
function mouse(ws,kind,x,y,buttons=0)
    cdp(ws,"Input.dispatchMouseEvent",(type=kind,x=x,y=y,button="left",buttons=buttons,clickCount=1))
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
            selector="[data-window=dancing-strings]:not([hidden])"
            # Open through the picker's real button.
            picker="[data-key=picker-dancing-strings]:not([hidden])"
            @test timedwait(()->box(ws,picker)!==nothing,8)==:ok
            drag(ws,picker,0,0)
            @test timedwait(()->box(ws,selector)!==nothing,8)==:ok
            before=box(ws,selector); drag(ws,"[data-window=dancing-strings] [data-part=title]",80,55); sleep(0.2); after=box(ws,selector)
            @show before after
            @test after[1]>before[1]+40 && after[2]>before[2]+25
            before=after; drag(ws,"[data-window=dancing-strings] [data-part=resize]",50,40); sleep(0.2); after=box(ws,selector)
            @show before after
            @test after[3]>before[3]+20 && after[4]>before[4]+15
            before=after; drag(ws,"[data-window=dancing-strings] [data-part=resize-w]",-30,0); sleep(0.2); after=box(ws,selector)
            @test after[1]<before[1]-15 && after[3]>before[3]+15
            before=after; drag(ws,"[data-window=dancing-strings] [data-part=resize-nw]",-20,-15); sleep(0.2); after=box(ws,selector)
            @test after[1]<before[1]-10 && after[2]<before[2]-7
            # Releasing outside the close region must not close the window.
            drag(ws,"[data-window=dancing-strings] [data-part=close]",-100,50); sleep(0.2)
            @test box(ws,selector)!==nothing
            drag(ws,"[data-window=dancing-strings] [data-part=collapse]",0,0); sleep(0.2); collapsed=box(ws,selector)
            @show collapsed
            @test collapsed[4]<after[4]
            drag(ws,"[data-window=dancing-strings] [data-part=collapse]",0,0); sleep(0.2)
            @test box(ws,selector)[4]>collapsed[4]
            closeid=node(ws,"[data-window=dancing-strings] [data-part=close]")
            cdp(ws,"DOM.focus",(nodeId=closeid,))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="Enter",code="Enter",text="\r",unmodifiedText="\r",windowsVirtualKeyCode=13))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="Enter",code="Enter",windowsVirtualKeyCode=13))
            sleep(0.2)
            @test box(ws,selector)===nothing
        end
    finally
        process_running(process) && kill(process); wait(process)
    end
end
