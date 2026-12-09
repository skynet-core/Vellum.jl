using Test, Base64, VellumUI
import HTTP, JSON
include_string(Main,first(split(read(joinpath(pwd(),"tools/browser/demo_windows_smoke.jl"),String),"const DEMOS =")),joinpath(pwd(),"tools/browser/demo_helpers.jl"))
mktempdir() do dir
    browser=get(ENV,"VELLUM_BROWSER","google-chrome");profile=joinpath(dir,"profile")
    process=run(pipeline(`$browser --headless --no-sandbox --disable-dev-shm-usage --remote-debugging-port=0 --user-data-dir=$profile --use-angle=swiftshader --use-vulkan=swiftshader --enable-features=Vulkan --enable-unsafe-webgpu --enable-unsafe-swiftshader about:blank`;stderr=devnull);wait=false)
    try
        portfile=joinpath(profile,"DevToolsActivePort");timedwait(()->isfile(portfile),15)==:ok || error("browser did not start")
        port=parse(Int,first(readlines(portfile)));tabs=JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
        HTTP.WebSockets.open(only(filter(t->t["type"]=="page",tabs))["webSocketDebuggerUrl"]) do ws
            cdp(ws,"Page.enable");cdp(ws,"Emulation.setDeviceMetricsOverride",(width=1920,height=936,deviceScaleFactor=1,mobile=false))
            target=isempty(ARGS) ? :canvas : Symbol(only(ARGS))
            page=VellumUI.save_desktop(joinpath(dir,"input.html");target)
            cdp(ws,"Page.navigate",(url="file://"*page,));ready(ws)
            @test isnothing(box(ws,"[data-window=gallery] [data-key=radio1]"))
            baseline=shot(ws,"gallery");mouse(ws,"mouseMoved",903,260);mouse(ws,"mousePressed",903,260;buttons=1);mouse(ws,"mouseReleased",903,260)
            sleep(0.4);after=shot(ws,"gallery")
            @test after != baseline
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="ArrowRight",code="ArrowRight",windowsVirtualKeyCode=39))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="ArrowRight",code="ArrowRight",windowsVirtualKeyCode=39))
            sleep(0.4);@test shot(ws,"gallery") != after
            before=box(ws,"[data-window=gallery]:not([hidden])")
            for (kind,x,y,buttons) in (("mouseMoved",800,115,0),("mousePressed",800,115,1),("mouseMoved",840,145,1),("mouseReleased",840,145,0))
                cdp(ws,"Input.dispatchMouseEvent",(type=kind,x=x,y=y,button="left",buttons=buttons,clickCount=1,modifiers=2))
            end
            sleep(0.4);later=box(ws,"[data-window=gallery]:not([hidden])")
            @test later[1] > before[1]+20
            mouse(ws,"mouseMoved",565,14);mouse(ws,"mousePressed",565,14;buttons=1);mouse(ws,"mouseReleased",565,14);sleep(0.5)
            mouse(ws,"mouseMoved",350,87);mouse(ws,"mousePressed",350,87;buttons=1);mouse(ws,"mouseReleased",350,87);sleep(0.3)
            mouse(ws,"mouseMoved",350,87);mouse(ws,"mousePressed",350,87;buttons=1);mouse(ws,"mouseReleased",350,87);sleep(0.3)
            @test isnothing(box(ws,"[data-key=app-paint-canvas]"))
            @test isnothing(box(ws,"[data-key=app-paint-mode]"))
            paint0=cdp(ws,"Page.captureScreenshot",(format="png",clip=(x=900,y=450,width=200,height=150,scale=1)))["data"]
            mouse(ws,"mouseMoved",1000,500);mouse(ws,"mousePressed",1000,500;buttons=1);mouse(ws,"mouseMoved",1050,540;buttons=1);mouse(ws,"mouseReleased",1050,540)
            sleep(0.5);paint1=cdp(ws,"Page.captureScreenshot",(format="png",clip=(x=900,y=450,width=200,height=150,scale=1)))["data"]
            @test paint0 != paint1

        end
    finally
        process_running(process) && kill(process);wait(process)
    end
end
