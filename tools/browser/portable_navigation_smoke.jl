# Browser replay for Julia-owned desktop navigation. Build a private bundle;
# this never replaces the shipped browser asset.
using Test, Base64, VellumUI
import HTTP, JSON
include_string(Main,first(split(read(joinpath(pwd(),"tools/browser/demo_windows_smoke.jl"),String),"const DEMOS =")),joinpath(pwd(),"tools/browser/demo_helpers.jl"))
mktempdir() do dir
    bundle=joinpath(dir,"browser-programs.js")
    project=joinpath(pwd(),"public","playground")
    run(`$(Base.julia_cmd()) --startup-file=no --project=$project $(joinpath(pwd(),"tools","build_browser_programs.jl")) $bundle`)
    target=Symbol(get(ENV,"VELLUM_RENDERER","canvas"))
    page=VellumUI.save_desktop(joinpath(dir,"desktop.html");target)
    shipped=read(joinpath(pkgdir(VellumUI),"assets","wasm","browser-programs.js"),String)
    html=read(page,String);occursin(shipped,html) || error("embedded browser bundle missing")
    write(page,replace(html,shipped=>read(bundle,String)))
    browser=get(ENV,"VELLUM_BROWSER","google-chrome"); profile=joinpath(dir,"profile")
    process=run(pipeline(`$browser --headless --no-sandbox --disable-dev-shm-usage --remote-debugging-port=0 --user-data-dir=$profile --use-angle=swiftshader --use-vulkan=swiftshader --enable-features=Vulkan --enable-unsafe-webgpu --enable-unsafe-swiftshader about:blank`;stderr=devnull);wait=false)
    try
        portfile=joinpath(profile,"DevToolsActivePort");timedwait(()->isfile(portfile),15)==:ok || error("browser did not start")
        port=parse(Int,first(readlines(portfile)));tabs=JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
        HTTP.WebSockets.open(only(filter(t->t["type"]=="page",tabs))["webSocketDebuggerUrl"]) do ws
            cdp(ws,"Page.enable");cdp(ws,"Emulation.setDeviceMetricsOverride",(width=1920,height=936,deviceScaleFactor=1,mobile=false))
            cdp(ws,"Page.navigate",(url="file://"*page,));ready(ws)
            screenshot()=cdp(ws,"Page.captureScreenshot",(format="png",))["data"]
            function tap(x,y)
                mouse(ws,"mouseMoved",x,y);mouse(ws,"mousePressed",x,y;buttons=1);mouse(ws,"mouseReleased",x,y);sleep(.4)
            end
            cdp(ws,"DOM.enable");doc=cdp(ws,"DOM.getDocument")
            selects=cdp(ws,"DOM.querySelectorAll",(nodeId=doc["root"]["nodeId"],selector="select"))
            @test isempty(selects["nodeIds"])
            @test isnothing(box(ws,"[data-key=app-http]"))
            @test isnothing(box(ws,"[data-key=continuous]"))
            first=screenshot();tap(350,14);http=screenshot();@test first!=http
            tap(448,14);sleep(1.0);clock=screenshot();@test http!=clock
            tap(265,14);demos=screenshot();@test demos!=clock
            tap(200,178);continuous=screenshot();@test demos!=continuous
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="ArrowLeft",code="ArrowLeft",windowsVirtualKeyCode=37))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="ArrowLeft",code="ArrowLeft",windowsVirtualKeyCode=37))
            sleep(.4);@test screenshot()!=continuous
            before=screenshot();tap(60,315);closedsettings=screenshot();@test closedsettings!=before
            tap(60,315);@test screenshot()!=closedsettings
            tap(140,98);sleep(1)
            focusclip=(x=184,y=88,width=85,height=24,scale=1)
            beforetab=cdp(ws,"Page.captureScreenshot",(format="png",clip=focusclip))["data"]
            cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="Tab",code="Tab",windowsVirtualKeyCode=9))
            cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="Tab",code="Tab",windowsVirtualKeyCode=9));sleep(.4)
            @test cdp(ws,"Page.captureScreenshot",(format="png",clip=focusclip))["data"]!=beforetab
            tap(60,14);dark=screenshot();@test dark!=demos
            galleryclip=(x=690,y=60,width=375,height=610,scale=1)
            prior=cdp(ws,"Page.captureScreenshot",(format="png",clip=galleryclip))["data"]
            mouse(ws,"mouseMoved",800,80);mouse(ws,"mousePressed",800,80;buttons=1)
            mouse(ws,"mouseMoved",840,110;buttons=1);mouse(ws,"mouseReleased",840,110);sleep(.4)
            moved=cdp(ws,"Page.captureScreenshot",(format="png",clip=galleryclip))["data"];@test moved!=prior
            tap(60,483);arranged=cdp(ws,"Page.captureScreenshot",(format="png",clip=galleryclip))["data"]
            @test arranged!=moved
            cdp(ws,"Emulation.setDeviceMetricsOverride",(width=390,height=844,deviceScaleFactor=1,mobile=false))
            cdp(ws,"Page.navigate",(url="file://"*page,));ready(ws)
            tap(100,541);picker=screenshot();tap(250,41);closed=screenshot();@test picker!=closed
            tap(80,449);expanded=screenshot();@test expanded!=closed
            tap(80,472);sleep(.7);canvas=screenshot()
            tap(180,472);sleep(.7);@test screenshot()!=canvas
            tap(160,14);open=screenshot();@test open!=closed
            wheel(ws,200,71,220);scrolled=screenshot();@test scrolled!=open
            cdp(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,maxTouchPoints=1))
            cdp(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=200,y=111,id=3)]))
            cdp(ws,"Input.dispatchTouchEvent",(type="touchMove",touchPoints=[(x=200,y=56,id=3)]))
            cdp(ws,"Input.dispatchTouchEvent",(type="touchEnd",touchPoints=[]));sleep(.4)
            @test screenshot()!=scrolled

        end
    finally
        process_running(process) && kill(process);wait(process)
    end
end
