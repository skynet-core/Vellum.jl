# Julia-only Chrome DevTools gesture replay; pass a desktop HTML path as ARGS[1].
# Requires the desktop export built with the Julia Wasm window manager.
using Test, Base64
import Vellum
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
    process=run(pipeline(`$browser --headless --no-sandbox --disable-dev-shm-usage --remote-debugging-port=0 --user-data-dir=$profile --use-angle=swiftshader --use-vulkan=swiftshader --enable-unsafe-webgpu --enable-unsafe-swiftshader --enable-features=Vulkan about:blank`;stderr=devnull);wait=false)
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
            for (x,y,label,text) in ((400,765,"Text layout sample","Layout 😀"),(700,800,"Code editor","x = 1\ny = 2"),(1040,770,"Completion input","ret"))
                mouse(ws,"mousePressed",x,y,1);mouse(ws,"mouseReleased",x,y)
                selector="textarea[aria-label='"*label*"']"
                @test timedwait(()->node(ws,selector)!=0,5)==:ok
                cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
                cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
                cdp(ws,"Input.insertText",(text=text,));sleep(0.2)
                input=node(ws,selector)
                @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=input,fetchRelatives=false))["nodes"][1]["value"]["value"]==text
            end
            mouse(ws,"mousePressed",400,765,1);mouse(ws,"mouseReleased",400,765)
            @test timedwait(()->node(ws,"textarea[aria-label='Text layout sample']")!=0,5)==:ok
            input=node(ws,"textarea[aria-label='Text layout sample']")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=input,fetchRelatives=false))["nodes"][1]["value"]["value"]=="Layout 😀"
            mouse(ws,"mousePressed",365,13,1);mouse(ws,"mouseReleased",365,13);sleep(0.2)
            mouse(ws,"mousePressed",500,91,1);mouse(ws,"mouseReleased",500,91)
            @test timedwait(()->node(ws,"textarea[aria-label='HTTP URL']")!=0,5)==:ok
            cdp(ws,"Input.insertText",(text="https://example.test/π",));sleep(0.2)
            input=node(ws,"textarea[aria-label='HTTP URL']")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=input,fetchRelatives=false))["nodes"][1]["value"]["value"]=="https://example.test/π"
            mouse(ws,"mousePressed",280,13,1);mouse(ws,"mouseReleased",280,13);sleep(0.2)
            mouse(ws,"mousePressed",365,13,1);mouse(ws,"mouseReleased",365,13);sleep(0.2)
            mouse(ws,"mousePressed",500,91,1);mouse(ws,"mouseReleased",500,91)
            @test timedwait(()->node(ws,"textarea[aria-label='HTTP URL']")!=0,5)==:ok
            input=node(ws,"textarea[aria-label='HTTP URL']")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=input,fetchRelatives=false))["nodes"][1]["value"]["value"]=="https://example.test/π"

        end
    finally
        process_running(process) && kill(process); wait(process)
    end
end
