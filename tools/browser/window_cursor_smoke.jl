# Real browser cursor and edge-drag checks, using a private Wasm build.
using Test, VellumUI
import HTTP, JSON
include_string(Main,first(split(read(joinpath(pwd(),"tools/browser/demo_windows_smoke.jl"),String),"const DEMOS =")),joinpath(pwd(),"tools/browser/demo_helpers.jl"))
mktempdir() do dir
    bundle=joinpath(dir,"browser-programs.js");project=joinpath(pwd(),"public","playground")
    run(`$(Base.julia_cmd()) --startup-file=no --project=$project $(joinpath(pwd(),"tools","build_browser_programs.jl")) $bundle`)
    page=VellumUI.save_desktop(joinpath(dir,"desktop.html");target=:canvas)
    shipped=read(joinpath(pkgdir(VellumUI),"assets","wasm","browser-programs.js"),String);html=read(page,String)
    occursin(shipped,html) || error("embedded browser bundle missing")
    write(page,replace(html,shipped=>read(bundle,String)))
    browser=get(ENV,"VELLUM_BROWSER","google-chrome");profile=joinpath(dir,"profile")
    process=run(pipeline(`$browser --headless --no-sandbox --disable-dev-shm-usage --remote-debugging-port=0 --user-data-dir=$profile --use-angle=swiftshader about:blank`;stderr=devnull);wait=false)
    try
        portfile=joinpath(profile,"DevToolsActivePort");timedwait(()->isfile(portfile),15)==:ok || error("browser did not start")
        port=parse(Int,first(readlines(portfile)));tabs=JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
        HTTP.WebSockets.open(only(filter(t->t["type"]=="page",tabs))["webSocketDebuggerUrl"]) do ws
            cdp(ws,"Page.enable");cdp(ws,"Emulation.setDeviceMetricsOverride",(width=1920,height=936,deviceScaleFactor=1,mobile=false))
            cdp(ws,"Page.navigate",(url="file://"*page,));ready(ws)
            cdp(ws,"DOM.enable");doc=cdp(ws,"DOM.getDocument");root=doc["root"]["nodeId"]
            function cursor()
                node=cdp(ws,"DOM.querySelector",(nodeId=root,selector="main canvas"))["nodeId"]
                attrs=cdp(ws,"DOM.getAttributes",(nodeId=node,))["attributes"]
                index=findfirst(==("style"),attrs);isnothing(index) ? "" : attrs[index+1]
            end
            for (x,y,expected) in ((697,67,"nwse-resize"),(875,67,"ns-resize"),(1053,67,"nesw-resize"),
                (697,300,"ew-resize"),(1053,300,"ew-resize"),(697,659,"nesw-resize"),
                (875,659,"ns-resize"),(1053,659,"nwse-resize"),(697,80,"ew-resize"),(1053,80,"ew-resize"))
                mouse(ws,"mouseMoved",x,y);@test occursin(expected,cursor())
            end
            cdp(ws,"Input.dispatchMouseEvent",(type="mouseMoved",x=697,y=300,button="none",buttons=0,modifiers=2))
            @test occursin("move",cursor())
            clip=(x=650,y=60,width=420,height=610,scale=1)
            before=cdp(ws,"Page.captureScreenshot",(format="png",clip=clip))["data"]
            mouse(ws,"mouseMoved",697,300);mouse(ws,"mousePressed",697,300;buttons=1)
            mouse(ws,"mouseMoved",660,300;buttons=1);@test occursin("ew-resize",cursor())
            mouse(ws,"mouseReleased",660,300);sleep(.2)
            @test cdp(ws,"Page.captureScreenshot",(format="png",clip=clip))["data"]!=before
            mouse(ws,"mouseMoved",500,800);@test !occursin("resize",cursor())
        end
    finally
        process_running(process) && kill(process);wait(process)
    end
end
