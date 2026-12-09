# Raw pointer and keyboard clock interaction through the normal exported viewer.
using Test, VellumUI
import HTTP, JSON
include_string(Main,first(split(read(joinpath(pwd(),"tools/browser/demo_windows_smoke.jl"),String),"const DEMOS =")),joinpath(pwd(),"tools/browser/demo_helpers.jl"))
mktempdir() do dir
    bundle=joinpath(dir,"browser-programs.js");project=joinpath(pwd(),"public","playground")
    run(`$(Base.julia_cmd()) --startup-file=no --project=$project $(joinpath(pwd(),"tools","build_browser_programs.jl")) $bundle`)
    page=VellumUI.save_desktop(joinpath(dir,"clock.html");target=:canvas)
    shipped=read(joinpath(pkgdir(VellumUI),"assets","wasm","browser-programs.js"),String);html=read(page,String)
    occursin(shipped,html) || error("embedded browser bundle missing")
    write(page,replace(html,shipped=>read(bundle,String)))
    browser=get(ENV,"VELLUM_BROWSER","google-chrome");profile=joinpath(dir,"profile")
    process=run(pipeline(`$browser --headless --no-sandbox --disable-dev-shm-usage --remote-debugging-port=0 --user-data-dir=$profile --use-angle=swiftshader about:blank`;stderr=devnull);wait=false)
    try
        portfile=joinpath(profile,"DevToolsActivePort");timedwait(()->isfile(portfile),15)==:ok || error("browser did not start")
        port=parse(Int,first(readlines(portfile)));tabs=JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
        HTTP.WebSockets.open(only(filter(t->t["type"]=="page",tabs))["webSocketDebuggerUrl"]) do ws
            cdp(ws,"Page.enable");cdp(ws,"Emulation.setDeviceMetricsOverride",(width=1280,height=768,deviceScaleFactor=1,mobile=false))
            cdp(ws,"Page.navigate",(url="file://"*page,));ready(ws)
            function tap(x,y)
                mouse(ws,"mouseMoved",x,y);mouse(ws,"mousePressed",x,y;buttons=1);mouse(ws,"mouseReleased",x,y);sleep(.4)
            end
            clip=(x=500,y=280,width=600,height=400,scale=1)
            shotclock()=cdp(ws,"Page.captureScreenshot",(format="png",clip=clip))["data"]
            tap(448,14);sleep(1);tap(325,40);tap(320,104);sleep(.5)
            baseline=shotclock();sleep(.5);@test shotclock()==baseline
            @test isnothing(box(ws,"[data-key=app-clock-view]"))
            @test isnothing(box(ws,"[data-key=app-clock-pause]"))
            mouse(ws,"mouseMoved",800,400);mouse(ws,"mousePressed",800,400;buttons=1)
            mouse(ws,"mouseMoved",900,400;buttons=1);mouse(ws,"mouseReleased",900,400);sleep(.3)
            rotated=shotclock();@test rotated!=baseline
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="ArrowLeft",code="ArrowLeft",windowsVirtualKeyCode=37))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="ArrowLeft",code="ArrowLeft",windowsVirtualKeyCode=37));sleep(.3)
            @test shotclock()!=rotated
            beforecancel=shotclock()
            cdp(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,maxTouchPoints=1))
            cdp(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=800,y=400,id=3)]))
            cdp(ws,"Input.dispatchTouchEvent",(type="touchMove",touchPoints=[(x=880,y=400,id=3)]));sleep(.2)
            @test shotclock()!=beforecancel
            cdp(ws,"Input.dispatchTouchEvent",(type="touchCancel",touchPoints=[]));sleep(.3)
            @test shotclock()==beforecancel
            tap(380,125);sleep(.4);@test shotclock()!=beforecancel
        end
    finally
        process_running(process) && kill(process);wait(process)
    end
end
