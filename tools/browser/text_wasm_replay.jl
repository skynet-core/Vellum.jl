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
            # Gallery and Scene are painted; the editor surface exists only while focused.
            @test node(ws,"[data-window=gallery] [data-key=text]")==0
            mouse(ws,"mousePressed",900,164,1); mouse(ws,"mouseReleased",900,164)
            @test timedwait(()->node(ws,"textarea[aria-label='Gallery text']")!=0,8)==:ok
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
            cdp(ws,"Input.insertText",(text="A😀é",));sleep(0.3)
            t=node(ws,"textarea[aria-label='Gallery text']")
            value=cdp(ws,"Accessibility.getPartialAXTree",(nodeId=t,fetchRelatives=false))["nodes"][1]["value"]["value"]
            @test value=="A😀é"
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="z",code="KeyZ",modifiers=2,windowsVirtualKeyCode=90))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="z",code="KeyZ",modifiers=2,windowsVirtualKeyCode=90));sleep(0.2)
            t=node(ws,"textarea[aria-label='Gallery text']")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=t,fetchRelatives=false))["nodes"][1]["value"]["value"]=="Mira"
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="z",code="KeyZ",modifiers=10,windowsVirtualKeyCode=90))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="z",code="KeyZ",modifiers=10,windowsVirtualKeyCode=90));sleep(0.2)
            t=node(ws,"textarea[aria-label='Gallery text']")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=t,fetchRelatives=false))["nodes"][1]["value"]["value"]=="A😀é"
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="x",code="KeyX",modifiers=2,windowsVirtualKeyCode=88))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="x",code="KeyX",modifiers=2,windowsVirtualKeyCode=88));sleep(0.2)
            t=node(ws,"textarea[aria-label='Gallery text']")
            @test get(get(cdp(ws,"Accessibility.getPartialAXTree",(nodeId=t,fetchRelatives=false))["nodes"][1],"value",Dict()),"value","")==""
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="v",code="KeyV",modifiers=2,windowsVirtualKeyCode=86))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="v",code="KeyV",modifiers=2,windowsVirtualKeyCode=86));sleep(0.2)
            t=node(ws,"textarea[aria-label='Gallery text']")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=t,fetchRelatives=false))["nodes"][1]["value"]["value"]=="A😀é"
            # Reversed selection, replacement, and undo retain the Unicode value.
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="End",code="End",windowsVirtualKeyCode=35))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="End",code="End",windowsVirtualKeyCode=35))
            baseline=cdp(ws,"Page.captureScreenshot",(format="png",clip=(x=842,y=153,width=206,height=22,scale=1)))["data"]
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="Home",code="Home",modifiers=8,windowsVirtualKeyCode=36))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="Home",code="Home",modifiers=8,windowsVirtualKeyCode=36));sleep(0.2)
            selected=cdp(ws,"Page.captureScreenshot",(format="png",clip=(x=842,y=153,width=206,height=22,scale=1)))["data"]
            cdp(ws,"Input.insertText",(text="Z",));sleep(0.2)
            unselected=cdp(ws,"Page.captureScreenshot",(format="png",clip=(x=842,y=153,width=206,height=22,scale=1)))["data"]
            @test selected!=unselected && selected!=baseline
            image=Vellum.decode_png(base64decode(selected))
            @test count(pixel->Int(pixel.b)>Int(pixel.r)+60 && Int(pixel.b)>Int(pixel.g)+40,image)>30
            t=node(ws,"textarea[aria-label='Gallery text']")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=t,fetchRelatives=false))["nodes"][1]["value"]["value"]=="Z"
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="z",code="KeyZ",modifiers=2,windowsVirtualKeyCode=90))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="z",code="KeyZ",modifiers=2,windowsVirtualKeyCode=90));sleep(0.2)
            t=node(ws,"textarea[aria-label='Gallery text']")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=t,fetchRelatives=false))["nodes"][1]["value"]["value"]=="A😀é"
            # Copy to the independent Scene field using the platform clipboard.
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="c",code="KeyC",modifiers=2,windowsVirtualKeyCode=67))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="c",code="KeyC",modifiers=2,windowsVirtualKeyCode=67))
            mouse(ws,"mousePressed",1250,352,1);mouse(ws,"mouseReleased",1250,352)
            @test timedwait(()->node(ws,"textarea[aria-label='Scene text']")!=0,5)==:ok
            @test node(ws,"textarea[aria-label='Gallery text']")==0
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="v",code="KeyV",modifiers=2,windowsVirtualKeyCode=86))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="v",code="KeyV",modifiers=2,windowsVirtualKeyCode=86));sleep(0.2)
            scene=node(ws,"textarea[aria-label='Scene text']")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=scene,fetchRelatives=false))["nodes"][1]["value"]["value"]=="A😀é"
            mouse(ws,"mousePressed",900,164,1);mouse(ws,"mouseReleased",900,164)
            @test timedwait(()->node(ws,"textarea[aria-label='Gallery text']")!=0,5)==:ok
            t=node(ws,"textarea[aria-label='Gallery text']")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=t,fetchRelatives=false))["nodes"][1]["value"]["value"]=="A😀é"
            # Notes uses the same one transient adapter with a multiline model.
            mouse(ws,"mousePressed",1800,102,1);mouse(ws,"mouseReleased",1800,102);sleep(0.2)
            @test node(ws,"[data-window=notes] [data-key=notes-text]")==0
            mouse(ws,"mousePressed",540,185,1);mouse(ws,"mouseReleased",540,185)
            @test timedwait(()->node(ws,"textarea[aria-label=Notes]")!=0,5)==:ok
            cdp(ws,"Input.insertText",(text="one\n😀two",));sleep(0.2)
            note=node(ws,"textarea[aria-label=Notes]")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=note,fetchRelatives=false))["nodes"][1]["value"]["value"]=="one\n😀two"
            cdp(ws,"Input.imeSetComposition",(text="仮",selectionStart=1,selectionEnd=1))
            cdp(ws,"Input.imeSetComposition",(text="候補",selectionStart=2,selectionEnd=2))
            cdp(ws,"Input.insertText",(text="候補",));sleep(0.2)
            note=node(ws,"textarea[aria-label=Notes]")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=note,fetchRelatives=false))["nodes"][1]["value"]["value"]=="one\n😀two候補"
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="z",code="KeyZ",modifiers=2,windowsVirtualKeyCode=90))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="z",code="KeyZ",modifiers=2,windowsVirtualKeyCode=90));sleep(0.2)
            note=node(ws,"textarea[aria-label=Notes]")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=note,fetchRelatives=false))["nodes"][1]["value"]["value"]=="one\n😀two"
            cdp(ws,"Input.insertText",(text="x"^400,));sleep(0.2)
            note=node(ws,"textarea[aria-label=Notes]")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=note,fetchRelatives=false))["nodes"][1]["value"]["value"]=="one\n😀two"*("x"^400)
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="z",code="KeyZ",modifiers=2,windowsVirtualKeyCode=90))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="z",code="KeyZ",modifiers=2,windowsVirtualKeyCode=90));sleep(0.2)
            note=node(ws,"textarea[aria-label=Notes]")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=note,fetchRelatives=false))["nodes"][1]["value"]["value"]=="one\n😀two"
            mouse(ws,"mousePressed",844,143,1);mouse(ws,"mouseReleased",844,143);sleep(0.2)
            @test node(ws,"textarea[aria-label=Notes]")==0
            mouse(ws,"mousePressed",1800,102,1);mouse(ws,"mouseReleased",1800,102);sleep(0.2)
            mouse(ws,"mousePressed",540,185,1);mouse(ws,"mouseReleased",540,185)
            @test timedwait(()->node(ws,"textarea[aria-label=Notes]")!=0,5)==:ok
            note=node(ws,"textarea[aria-label=Notes]")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=note,fetchRelatives=false))["nodes"][1]["value"]["value"]=="one\n😀two"
            mouse(ws,"mousePressed",1810,727,1);mouse(ws,"mouseReleased",1810,727);sleep(0.2)
            @test node(ws,"[data-window=clipboard-test] [data-key=diagnostic-clipboard-text]")==0
            mouse(ws,"mousePressed",500,161,1);mouse(ws,"mouseReleased",500,161)
            @test timedwait(()->node(ws,"textarea[aria-label='Clipboard text']")!=0,5)==:ok
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
            cdp(ws,"Input.insertText",(text="clipped ✨",));sleep(0.2)
            textnode=node(ws,"textarea[aria-label='Clipboard text']")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=textnode,fetchRelatives=false))["nodes"][1]["value"]["value"]=="clipped ✨"
            mouse(ws,"mousePressed",804,104,1);mouse(ws,"mouseReleased",804,104);sleep(0.2)
            mouse(ws,"mousePressed",1810,727,1);mouse(ws,"mouseReleased",1810,727);sleep(0.2)
            mouse(ws,"mousePressed",500,161,1);mouse(ws,"mouseReleased",500,161)
            @test timedwait(()->node(ws,"textarea[aria-label='Clipboard text']")!=0,5)==:ok
            textnode=node(ws,"textarea[aria-label='Clipboard text']")
            @test cdp(ws,"Accessibility.getPartialAXTree",(nodeId=textnode,fetchRelatives=false))["nodes"][1]["value"]["value"]=="clipped ✨"

        end
    finally
        process_running(process) && kill(process); wait(process)
    end
end
