# Real Chromium CDP smoke: picker reachability and retained interactive demos.
using Test, VellumUI
import HTTP, JSON

function cdp(ws,method,params=(;))
    HTTP.WebSockets.send(ws,JSON.json((id=1,method,params)))
    while true
        response=JSON.parse(String(HTTP.WebSockets.receive(ws)))
        get(response,"id",0)==1 || continue
        haskey(response,"error") && error(response["error"])
        return response["result"]
    end
end
function js(ws,source)
    response=cdp(ws,"Runtime.evaluate",(;expression=source,returnByValue=true))
    haskey(response,"exceptionDetails") && error(response["exceptionDetails"])
    return get(response["result"],"value",nothing)
end
function box(ws,selector)
    js(ws,"(()=>{const e=document.querySelector("*JSON.json(selector)*");if(!e||!e.getClientRects().length)return null;const r=e.getBoundingClientRect();return [r.x,r.y,r.width,r.height]})()")
end
function mouse(ws,kind,x,y;buttons=0)
    cdp(ws,"Input.dispatchMouseEvent",(;type=kind,x,y,button="left",buttons,clickCount=1))
end
function click(ws,selector;fx=0.5,fy=0.5,dx=0,dy=0)
    rect=box(ws,selector)
    isnothing(rect) && error("Missing control $selector")
    x,y,w,h=rect; x+=fx*w; y+=fy*h
    mouse(ws,"mouseMoved",x,y)
    mouse(ws,"mousePressed",x,y;buttons=1)
    if dx!=0 || dy!=0
        mouse(ws,"mouseMoved",x+dx/2,y+dy/2;buttons=1)
        mouse(ws,"mouseMoved",x+dx,y+dy;buttons=1)
    end
    mouse(ws,"mouseReleased",x+dx,y+dy)
end
function ready(ws)
    timedwait(()->js(ws,"Boolean(document.querySelector(\"main[data-state=ready]\"))")===true,30)==:ok || error("desktop failed to load: "*string(js(ws,"JSON.stringify(window.__errors)")))
end
function wait_control(ws,selector)
    timedwait(()->!isnothing(box(ws,selector)),8)==:ok || error("Missing control $selector")
end
function wheel(ws,x,y,delta)
    cdp(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=x,y=y,deltaX=0,deltaY=delta))
    sleep(0.08)
end
function seek(ws,key;compact=false)
    selector="[data-key="*(compact ? "window-" : "picker-")*key*"]:not([hidden])"
    x,y=compact ? (190,90) : (1850,500)
    wheel(ws,x,y,-5000)
    for i in 0:15
        !isnothing(box(ws,selector)) && return selector
        wheel(ws,x,y,160)
    end
    error("Picker did not expose $key")
end
function close_window(ws,key)
    selector="[data-window="*key*"] [data-part=close]:not([hidden])"
    wait_control(ws,selector)
    click(ws,selector)
    timedwait(()->isnothing(box(ws,"[data-window="*key*"]:not([hidden])")),8)==:ok || error("Window did not close: $key")
end
function open_window(ws,key;compact=false)
    if compact && isnothing(box(ws,"[data-key=compact-picker-scroll]:not([hidden])"))
        click(ws,"[data-key=picker]")
        wait_control(ws,"[data-key=compact-picker-scroll]:not([hidden])")
    end
    selector=seek(ws,key;compact)
    click(ws,selector)
    wait_control(ws,"[data-window="*key*"]:not([hidden])")
end
function shot(ws,key)
    rect=box(ws,"[data-window="*key*"]:not([hidden])")
    isnothing(rect) && error("Missing window $key")
    x,y,w,h=rect
    cdp(ws,"Page.captureScreenshot",(format="png",clip=(x=x,y=y,width=w,height=h,scale=1)))["data"]
end
function insert_text(ws,selector,text)
    click(ws,selector)
    cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
    cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
    cdp(ws,"Input.insertText",(;text))
end

const DEMOS = ["band","bezier-curve","code-editor","code-example","completion","dancing-strings","drag-and-drop","font-book","frame","highlighting","interactive-container","misc-demos","modals","multi-touch","painting","panels","popups","scene","screenshot","scrolling","sliders","strip","table","textedit","text-layout","tooltips","undo-redo","gallery","window-options"]
const TESTS = ["clipboard-test","cursor-test","grid-test","id-test","input-event-history","input-test","layout-test","manual-layout-test","svg-test","tessellation-test","window-resize-test"]

function run_smoke(ws,dir)
    page=VellumUI.save_desktop(joinpath(dir,"demo.html");target=:canvas)
    cdp(ws,"Emulation.setDeviceMetricsOverride",(width=1920,height=936,deviceScaleFactor=1,mobile=false))
    cdp(ws,"Page.navigate",(url="file://"*page,)); ready(ws)
    # Close initially-open gallery/scene before exercising every launcher.
    for key in ("gallery","scene")
        !isnothing(box(ws,"[data-window="*key*"]:not([hidden])")) && close_window(ws,key)
    end
    @testset "Wide picker launchers" begin
        for key in [DEMOS;TESTS]
            open_window(ws,key)
            @test !isnothing(box(ws,"[data-window="*key*"]:not([hidden])"))
            close_window(ws,key)
        end
    end
    @testset "Demo edits change rendered output" begin
        cases=[("frame","frame-margin",:slider),
            ("popups","demo-popup-toggle",:click),("tooltips","demo-tooltip",:hover),
            ("window-options","window-option-movable",:click),("panels","demo-panel-right",:click),
            ("strip","demo-strip-width",:slider),("text-layout","demo-layout-text",:text),
            ("code-editor","demo-code",:text),("completion","demo-completion",:text),
            ("painting","canvas-painting",:drag),("interactive-container","canvas-interactive-container",:drag),
            ("bezier-curve","canvas-bezier-curve",:drag),("drag-and-drop","canvas-drag-and-drop",:drag),
            ("band","canvas-band",:slider),("misc-demos","canvas-misc-count",:click)]
        for (key,control,kind) in cases
            open_window(ws,key)
            selector="[data-window="*key*"] [data-key="*control*"]:not([hidden])"
            wait_control(ws,selector); sleep(0.12)
            before=shot(ws,key)
            if kind==:slider
                click(ws,selector;fx=0.8)
            elseif kind==:text
                insert_text(ws,selector,key=="completion" ? "fu" : "changed sample")
            elseif kind==:drag
                click(ws,selector;fx=0.2,fy=0.2,dx=80,dy=55)
            elseif kind==:hover
                x,y,w,h=box(ws,selector); mouse(ws,"mouseMoved",x+w/2,y+h/2)
            else
                click(ws,selector)
            end
            @test timedwait(()->shot(ws,key)!=before,5)==:ok
            if key=="popups"
                @test js(ws,"document.activeElement.dataset.key") == "demo-popup-0"
                click(ws,"[data-window=popups] [data-key=demo-popup-2]")
                @test timedwait(()->js(ws,"document.activeElement.dataset.key")=="demo-popup-toggle",5)==:ok
                click(ws,"[data-window=popups] [data-key=demo-popup-toggle]")
                wait_control(ws,"[data-window=popups] [data-key=demo-popup-0]:not([hidden])")
                cdp(ws,"Input.dispatchKeyEvent",(type="keyDown",key="Escape",code="Escape",windowsVirtualKeyCode=27))
                cdp(ws,"Input.dispatchKeyEvent",(type="keyUp",key="Escape",code="Escape",windowsVirtualKeyCode=27))
                @test timedwait(()->js(ws,"document.activeElement.dataset.key")=="demo-popup-toggle",5)==:ok
            end
            close_window(ws,key)
        end
    end
    @testset "Notes retains multiline content" begin
        open_window(ws,"notes")
        selector="[data-window=notes] [data-key=notes-text]"
        wait_control(ws,selector); insert_text(ws,selector,"First line\nSecond line")
        @test timedwait(()->js(ws,"document.querySelector('[data-key=notes-text]').value")=="First line\nSecond line",5)==:ok
        close_window(ws,"notes"); open_window(ws,"notes")
        @test js(ws,"document.querySelector('[data-key=notes-text]').value") == "First line\nSecond line"
        close_window(ws,"notes")
    end
    @testset "Touch, animation and screenshot" begin
        open_window(ws,"multi-touch")
        surface="[data-window=multi-touch] [data-key=canvas-multi-touch]"
        wait_control(ws,surface)
        x,y,w,h=box(ws,surface)
        before=shot(ws,"multi-touch")
        cdp(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,maxTouchPoints=2))
        cdp(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=x+w*0.3,y=y+h*0.3,id=1)]))
        cdp(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=x+w*0.3,y=y+h*0.3,id=1),(x=x+w*0.7,y=y+h*0.7,id=2)]))
        @test timedwait(()->shot(ws,"multi-touch")!=before,5)==:ok
        cdp(ws,"Input.dispatchTouchEvent",(type="touchEnd",touchPoints=[]))
        cdp(ws,"Emulation.setTouchEmulationEnabled",(enabled=false,))
        close_window(ws,"multi-touch")
        open_window(ws,"dancing-strings"); sleep(0.1)
        first=shot(ws,"dancing-strings"); sleep(0.3)
        @test shot(ws,"dancing-strings") != first
        close_window(ws,"dancing-strings")
        @test timedwait(()->js(ws,"document.querySelector('main').dataset.pending")=="0",5)==:ok
        frames=js(ws,"document.querySelector('main').dataset.frames"); sleep(0.35)
        @test js(ws,"document.querySelector('main').dataset.frames") == frames
        cdp(ws,"Browser.setDownloadBehavior",(behavior="allow",downloadPath=dir))
        open_window(ws,"screenshot")
        @test !isfile(joinpath(dir,"vellum-desktop.png"))
        click(ws,"[data-window=screenshot] [data-key=canvas-screenshot]")
        @test timedwait(()->isfile(joinpath(dir,"vellum-desktop.png")),10)==:ok
        @test read(joinpath(dir,"vellum-desktop.png"))[1:8] == UInt8[0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a]
        close_window(ws,"screenshot")
    end
    cdp(ws,"Emulation.setDeviceMetricsOverride",(width=390,height=650,deviceScaleFactor=1,mobile=false))
    cdp(ws,"Page.navigate",(url="file://"*page,)); ready(ws)
    wait_control(ws,"[data-key=welcome-continue]"); click(ws,"[data-key=welcome-continue]"); wait_control(ws,"[data-key=picker]:not([hidden])")
    !isnothing(box(ws,"[data-window=gallery]:not([hidden])")) && close_window(ws,"gallery")
    @testset "Compact picker launchers" begin
        for key in [DEMOS;TESTS]
            open_window(ws,key;compact=true)
            @test !isnothing(box(ws,"[data-window="*key*"]:not([hidden])"))
            close_window(ws,key)
        end
    end
    @testset "Caller-supplied Notes takes precedence" begin
        panel=VellumUI.mount(VellumUI.TextField(:custom_note;text="Supplied"))
        try
            spec=VellumUI.floating_window(:notes,"Custom notes",(20,80,300,180);body=panel)
            custom=VellumUI.save_desktop(joinpath(dir,"custom-notes.html");target=:canvas,windows=(spec,))
            cdp(ws,"Page.navigate",(url="file://"*custom,)); ready(ws)
            wait_control(ws,"[data-key=welcome-continue]"); click(ws,"[data-key=welcome-continue]")
            wait_control(ws,"[data-window=notes] [data-key=custom_note]")
            @test js(ws,"document.querySelector('[data-key=custom_note]').value") == "Supplied"
            @test isnothing(box(ws,"[data-window=notes] [data-key=notes-text]"))
        finally
            close(panel)
        end
    end
    @test isempty(js(ws,"window.__errors"))
end

mktempdir() do dir
    browser=get(ENV,"VELLUM_BROWSER","google-chrome")
    profile=joinpath(dir,"profile")
    process=run(pipeline(`$browser --headless --no-sandbox --disable-dev-shm-usage --remote-debugging-port=0 --user-data-dir=$profile --use-angle=swiftshader about:blank`;stderr=devnull);wait=false)
    try
        portfile=joinpath(profile,"DevToolsActivePort")
        timedwait(()->isfile(portfile),15)==:ok || error("Browser did not start")
        port=parse(Int,first(readlines(portfile)))
        tabs=JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
        HTTP.WebSockets.open(only(filter(t->t["type"]=="page",tabs))["webSocketDebuggerUrl"]) do ws
            cdp(ws,"Page.enable")
            cdp(ws,"Page.addScriptToEvaluateOnNewDocument",(source="window.__errors=[];window.addEventListener('error',e=>window.__errors.push(e.message));window.addEventListener('unhandledrejection',e=>window.__errors.push(String(e.reason)))",))
            run_smoke(ws,dir)
        end
    finally
        process_running(process) && kill(process)
        wait(process)
    end
end
