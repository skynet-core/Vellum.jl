# Browser integration check using a disposable profile and the DevTools protocol.
using Test, Base64, Vellum
using Vellum: @browser
import JSON, HTTP
include("replay.jl")

function protocol(ws, method, params=(;))
    HTTP.WebSockets.send(ws, JSON.json((id=1,method=method,params=params)))
    while true
        response = JSON.parse(String(HTTP.WebSockets.receive(ws)))
        if get(response,"id",nothing) == 1
            haskey(response,"error") && error(response["error"])
            return response["result"]
        end
    end
end

"""
    navigate(ws, url)

Open a page and surface Chromium's navigation error before looking for a renderer in its document.
"""
function navigate(ws,url)
    result = protocol(ws,"Page.navigate",(;url))
    haskey(result,"errorText") && error("Chromium could not open $url: $(result["errorText"])")
end

function evaluate(ws, expr;awaitPromise=false)
    response = protocol(ws,"Runtime.evaluate",(;expression=expr,returnByValue=true,awaitPromise))
    haskey(response,"exceptionDetails") && error(response["exceptionDetails"])
    return get(response["result"],"value",nothing)
end

"""Capture the composited pixels of one browser viewport region."""
function capture_replay_pixels(ws,box)
    payload = protocol(ws,"Page.captureScreenshot",(format="png",clip=(;box...,scale=1)))
    return decode_png(base64decode(payload["data"]))
end

"""Set the common browser test viewport and physical pixel density."""
function set_replay_viewport(ws,ratio;width=900,height=800)
    protocol(ws,"Emulation.setDeviceMetricsOverride",(;width,height,deviceScaleFactor=ratio,mobile=false))
end

"""Install the device probe before navigating to a renderer export."""
function install_adapter_probe(ws)
    protocol(ws,"Page.addScriptToEvaluateOnNewDocument",(source=replay_adapter_probe*"()",))
end

"""Press and release a key through Chromium's native input path."""
function press_browser_key(ws,key,code,keycode)
    for kind in ("keyDown","keyUp")
        protocol(ws,"Input.dispatchKeyEvent",(;type=kind,key,code,windowsVirtualKeyCode=keycode))
    end
end

"""Check that pointer and keyboard events change both the Wasm state and the displayed tutorial pixels."""
function check_workshops(ws,dir)
    for source in ("surface_plot","touch_controls","signal_desk","glass_market")
        name = replace(source,"_"=>"-")
        run_tutorial(source,dir)
        navigate(ws,"file://"*joinpath(dir,name*".html"))
        scene = @browser document.querySelector("section") && document.querySelector("section").dataset.scene
        @test timedwait(() -> evaluate(ws,scene)=="1",20) == :ok
        before = protocol(ws,"Page.captureScreenshot",(format="png",))["data"]
        if source == "signal_desk"
            x,y,w,h = control_boxes(ws)[2]
            protocol(ws,"Input.dispatchMouseEvent",(type="mouseMoved",x=x+w/2,y=y+h/2))
            protocol(ws,"Input.dispatchMouseEvent",(type="mousePressed",x=x+w/2,y=y+h/2,
                     button="left",buttons=1,clickCount=1))
            @test evaluate(ws,scene) == "1"
            protocol(ws,"Input.dispatchMouseEvent",(type="mouseMoved",x=1,y=1,buttons=1))
            protocol(ws,"Input.dispatchMouseEvent",(type="mouseReleased",x=1,y=1,button="left",clickCount=1))
            @test evaluate(ws,scene) == "1"
        end
        workshop_transition(ws,source)
        after = protocol(ws,"Page.captureScreenshot",(format="png",))["data"]
        a,b = decode_png(base64decode(before)),decode_png(base64decode(after))
        @test count(i -> a.data[i] != b.data[i],eachindex(a.data)) > 1000
        if source == "surface_plot"
            evaluate(ws,@browser document.querySelector("[aria-label='Camera azimuth']").focus())
            press_browser_key(ws,"ArrowRight","ArrowRight",39)
            @test timedwait(()->evaluate(ws,scene)=="4",5)==:ok
        elseif source == "signal_desk"
            evaluate(ws,@browser document.querySelector("[aria-label=Hour]").focus())
            press_browser_key(ws,"ArrowRight","ArrowRight",39)
            @test timedwait(()->evaluate(ws,scene)=="4",5)==:ok
        elseif source == "glass_market"
            protocol(ws,"Emulation.setEmulatedMedia",(features=[(name="prefers-reduced-motion",value="reduce")],))
            try
                evaluate(ws,@browser document.querySelector("[aria-label='Reveal progress']").focus())
                press_browser_key(ws,"ArrowRight","ArrowRight",39)
                @test timedwait(()->evaluate(ws,scene)=="9",5)==:ok
                expression = "new Promise(done => requestAnimationFrame(() => requestAnimationFrame(() => done(document.querySelector('section').dataset.scene))))"
                result = protocol(ws,"Runtime.evaluate",(;expression,awaitPromise=true,returnByValue=true))
                @test result["result"]["value"]=="9"
            finally
                protocol(ws,"Emulation.setEmulatedMedia",(features=[],))
            end
        elseif source == "touch_controls"
            boxes = control_boxes(ws)
            x,y,w,h = boxes[1]
            @test evaluate(ws,@browser document.querySelector("[role=switch]").getAttribute("aria-checked")) == "true"
            evaluate(ws,@browser document.querySelector("input").focus())
            press_browser_key(ws,"ArrowRight","ArrowRight",39)
            @test timedwait(() -> evaluate(ws,@browser document.querySelector("input").value)=="4",5) == :ok
            evaluate(ws,@browser document.querySelector("[aria-label=Cool]").click())
            @test timedwait(() -> evaluate(ws,@browser document.querySelector("[aria-label=Cool]").getAttribute("aria-checked"))=="true",5) == :ok
            # Remove the entire fallback subtree. The switch and range must still paint and respond.
            evaluate(ws,@browser document.activeElement.blur())
            @test evaluate(ws,@browser document.querySelector(".drawing").children.length) == 1
            @test evaluate(ws,@browser Array.from(document.querySelectorAll("canvas button,canvas input"),c->c.getClientRects().length)) == zeros(Int,4)
            tree = protocol(ws,"Accessibility.getFullAXTree")["nodes"]
            @test all((("switch","Reading light"),("slider","Brightness"),("radio","Cool"))) do (role,name)
                any(n->!n["ignored"] && get(get(n,"role",Dict()),"value","")==role &&
                    get(get(n,"name",Dict()),"value","")==name,tree)
            end
            pixels() = protocol(ws,"Page.captureScreenshot",(format="png",))["data"]
            settled = pixels()
            evaluate(ws,@browser document.querySelector("canvas").replaceChildren())
            @test pixels() == settled
            oldstate = evaluate(ws,scene)
            for kind in ("mousePressed","mouseReleased")
                protocol(ws,"Input.dispatchMouseEvent",(type=kind,x=x+w/2,y=y+h/2,button="left",clickCount=1))
            end
            @test timedwait(()->evaluate(ws,scene)!=oldstate,5) == :ok
            @test pixels() != settled
            oldstate = evaluate(ws,scene)
            sx,sy,sw,sh = boxes[2]
            protocol(ws,"Input.dispatchMouseEvent",(type="mousePressed",x=sx+sw/2,y=sy+sh/2,button="left",buttons=1,clickCount=1))
            protocol(ws,"Input.dispatchMouseEvent",(type="mouseMoved",x=sx+sw-1,y=sy+sh/2,buttons=1))
            protocol(ws,"Input.dispatchMouseEvent",(type="mouseReleased",x=sx+sw-1,y=sy+sh/2,button="left",clickCount=1))
            @test timedwait(()->evaluate(ws,scene)!=oldstate,5) == :ok
        end
    end
end

"""Project logical control rectangles into actual viewport coordinates for pointer input."""
function control_boxes(ws,selector="canvas")
    boxes = @browser selector -> begin
        @var gallery = JSON.parse(document.getElementById("gallery").textContent)
        @var r = document.querySelector(selector).getBoundingClientRect()
        @var s = gallery.sizes[0]
        return gallery.interaction.controls.map(c -> [r.left+c.rect[0]*r.width/s[0],r.top+c.rect[1]*r.height/s[1],
                                                      c.rect[2]*r.width/s[0],c.rect[3]*r.height/s[1]])
    end
    return evaluate(ws,boxes * "(" * JSON.json(selector) * ")")
end

"""Verify same-candle updates, stream reconnection and hover data against the live Binance feed in Chromium."""
function check_live_market(ws,dir)
    lesson = Module(gensym(:Market))
    Core.eval(lesson,:(include(path) = Base.include($lesson,path)))
    withenv("VELLUM_TUTORIAL_OUTPUT"=>dir) do
        cd(dir) do
            Base.include(lesson,joinpath(pkgdir(Vellum),"tutorials","candlesticks.jl"))
        end
    end
    observe = @browser () -> begin
        window.marketConnections = []
        window.WebSocket = @new Proxy(window.WebSocket,d(construct=(socket_type,args)->begin
            @var socket = Reflect.construct(socket_type,args)
            @var connection = d(socket=socket,messages=0)
            window.marketConnections.push(connection)
            socket.addEventListener("message",()->(connection.messages=connection.messages+1))
            return socket
        end))
    end
    hook = protocol(ws,"Page.addScriptToEvaluateOnNewDocument",(source=observe*"()",))["identifier"]
    try
        navigate(ws,"file://"*joinpath(dir,"candlesticks.html"))
    finally
        protocol(ws,"Page.removeScriptToEvaluateOnNewDocument",(identifier=hook,))
    end
    ready = @browser document.querySelector("canvas") && Number(document.querySelector("canvas").dataset.count)===48
    timedwait(()->evaluate(ws,ready)===true,40) == :ok ||
        error("Binance chart unavailable: "*string(evaluate(ws,@browser document.querySelector("main").textContent)))
    x,y = evaluate(ws,@browser begin
        @var r = document.querySelector("canvas").getBoundingClientRect()
        return [r.left+r.width*618/704,r.top+r.height*215/420]
    end)
    plain,_ = capture_webgl(ws)
    protocol(ws,"Input.dispatchMouseEvent",(type="mouseMoved",x,y))
    info = @browser [document.querySelector("canvas").dataset.openTime,document.querySelector("canvas").dataset.trades,
        document.querySelector("canvas").getAttribute("aria-description"),document.querySelector("canvas").dataset.hover]
    @test timedwait(()->occursin("Vol",evaluate(ws,info)[3]),5)==:ok
    first = evaluate(ws,info)
    @test first[1]==first[4] && all(s->occursin(s,first[3]),("UTC","O   ","H   ","L   ","C   ","Vol"))
    hovered,_ = capture_webgl(ws)
    px(value) = floor(Int,value*hovered.width/704)+1
    py(value) = floor(Int,value*hovered.height/420)+1
    @test hovered[py(215),px(610)] == rgbx(0x26,0x31,0x40,0xff) != plain[py(215),px(610)]
    @test any(i->hovered[py(267),i]!=plain[py(267),i],px(615):px(619))
    previous = first[1:2]
    @test timedwait(35;pollint=0.25) do
        current = evaluate(ws,info)[1:2]
        updated = current[1]==previous[1] && parse(Int,current[2])>parse(Int,previous[2])
        previous = current
        updated
    end === :ok
    receiving = @browser window.marketConnections.length>0 &&
        window.marketConnections.at(-1).socket.readyState===1 && window.marketConnections.at(-1).messages>0
    timedwait(()->evaluate(ws,receiving)===true,30)==:ok || error("Binance WebSocket has not delivered market data")
    connections = evaluate(ws,@browser begin
        window.marketConnections.at(-1).socket.close(1000)
        return window.marketConnections.length
    end)
    @test timedwait(()->evaluate(ws,@browser window.marketConnections.length)>connections &&
                         evaluate(ws,receiving)===true,30)==:ok
    evaluate(ws,@browser document.querySelector("[aria-label='+']").click())
    @test evaluate(ws,@browser Number(document.querySelector("canvas").dataset.count)) == 36
    protocol(ws,"Input.dispatchMouseEvent",(type="mouseMoved",x=x-250,y))
    protocol(ws,"Input.dispatchMouseEvent",(type="mousePressed",x=x-250,y,button="left",buttons=1,clickCount=1))
    protocol(ws,"Input.dispatchMouseEvent",(type="mouseMoved",x=x-120,y,button="left",buttons=1))
    @test timedwait(()->evaluate(ws,@browser document.querySelector("canvas").dataset.follow)=="false",5)==:ok
    protocol(ws,"Input.dispatchMouseEvent",(type="mouseReleased",x=x-120,y,button="left",clickCount=1))
    evaluate(ws,@browser document.querySelector("[aria-label='Latest']").click())
    @test evaluate(ws,@browser document.querySelector("canvas").dataset.follow)=="true"
    evaluate(ws,@browser document.querySelector("[aria-label='5m']").click())
    @test timedwait(()->evaluate(ws,@browser Number(document.querySelector("canvas").dataset.count))==36,30)==:ok
    @test evaluate(ws,@browser Number(document.querySelector("canvas").dataset.openTime)) % 300_000 == 0
end

"""Open local reports, follow a timing row to its covered source, and verify the measured distributions."""
function check_reports(ws)
    root = dirname(dirname(@__DIR__))
    for (file, heading) in (("reports/coverage.html","Vellum unit test coverage"),
                            ("profiles/cpu.html","Vellum CPU profile"),
                            ("profiles/gpu.html","Vellum GPU profile"),
                            ("profiles/cpu-methods.html","Vellum CPU method timings"),
                            ("profiles/vulkan-methods.html","Vulkan device method timings"))
        navigate(ws,"file://" * joinpath(root,file))
        title = @browser document.title
        @test timedwait(() -> evaluate(ws,title)==heading,10) == :ok
        if startswith(file,"reports/")
            @test evaluate(ws,@browser begin
                @var section = document.querySelector("details")
                section.querySelector("summary").click()
                return section.open && section.querySelector(".line").getBoundingClientRect().height > 0
            end)
        elseif endswith(file,"-methods.html")
            link = evaluate(ws,"document.querySelector('tr td a').href")
            navigate(ws,link)
            @test timedwait(()->evaluate(ws,"!!document.querySelector(':target') && document.querySelector(':target').getBoundingClientRect().height > 0"),10)===:ok
        else
            @test evaluate(ws,@browser document.querySelectorAll("tr meter").length) > 0
        end
    end
    for api in ("OpenGL","Vulkan")
        slug = lowercase(api)
        dir = joinpath(root,"profiles")
        navigate(ws,"file://"*joinpath(dir,slug*".html"))
        @test timedwait(()->evaluate(ws,@browser document.title)==api*" frame profile",10)===:ok
        @test evaluate(ws,@browser document.querySelectorAll("table tr").length) == 4
        timeline = JSON.parsefile(joinpath(dir,slug*".trace.json"))
        samples = filter(e -> e["name"]==api*" draw",timeline["traceEvents"])
        @test length(samples)==30 && all(e -> e["dur"]>0,samples)
    end
    screenshot_report = joinpath(root,"reports","vulkan-windows","index.html")
    navigate(ws,"file://"*screenshot_report)
    @test timedwait(10) do
        evaluate(ws,@browser document.title==="Wayland compositor pixels" && document.images.length===4 &&
            Array.from(document.images).every(img -> img.complete && img.naturalWidth===320 && img.naturalHeight===200))
    end === :ok
    profile = JSON.parsefile(joinpath(root,"profiles","cpu.cpuprofile"))
    ids = Set(n["id"] for n in profile["nodes"])
    @test !isempty(profile["samples"])
    @test all(in(ids), profile["samples"])
    @test sum(profile["timeDeltas"]) == profile["endTime"] - profile["startTime"]
    paths = joinpath(root,"profiles")
    cpu = split.(readlines(joinpath(paths,"cpu.tsv"))[2:end],'\t')
    gpu = split.(readlines(joinpath(paths,"gpu.tsv"))[4:end],'\t')
    methods = Set(Tuple(row[1:3]) for row in cpu)
    @test all(row -> !startswith(row[6],"src/") || Tuple(row[5:7]) in methods,gpu)
    vk = split.(readlines(joinpath(paths,"vulkan-methods.tsv"))[2:end],'\t')
    @test length(unique(first.(vk))) == length(vk) == 13
    @test all(row -> row[2] == string(only(Base.methods(getproperty(Vellum.VulkanBackend.QueueKernel,Symbol(row[1])))).sig),vk)
    @test all(row -> Tuple(row[2:4]) in methods && parse(Int,row[5])==8192 && parse(Int,row[6])==51 &&
              0 < parse(Float64,row[7]) <= parse(Float64,row[8]),vk)
    direct = split.(readlines(joinpath(paths,"cpu-methods.tsv"))[2:end],'\t')
    @test all(row -> Tuple(row[2:4]) in methods && parse(Int,row[6])==51 &&
              0 < parse(Float64,row[7]) <= parse(Float64,row[8]) &&
              parse(Int,row[9]) >= 0 && parse(Int,row[10]) >= 0,direct)
    @test all(name->any(row->row[1]==name,direct),("blendNormal","decodeWebP","webp_signature"))
    @test all(row -> row[4]=="measured" && 0 < parse(Float64,row[3]) <= parse(Float64,row[8]),gpu)
end

include("tutorials.jl")
include("retained_ui.jl")
if "--desktop-ui" in ARGS
    import VellumUI
    include("settings.jl")
end
include("desktop_reference.jl")
include("scene_touch.jl")
include("about.jl")
include("code_example.jl")
include("shadow.jl")
include("top_apps.jl")
include("window_resize.jl")
include("grip.jl")
include("link.jl")
include("table.jl")
include("smoothing.jl")
include("profile.jl")
const check_text_rasters = "--text-rasters" in ARGS
const check_text_hinting = "--text-hinting" in ARGS
const record_text_rasters = findfirst(arg -> startswith(arg,"--text-raster-record="),ARGS)
const check_desktop_profile = "--desktop-profile" in ARGS
if check_desktop_profile
    include("desktop_profile.jl")
end
if check_text_rasters || check_text_hinting || !isnothing(record_text_rasters)
    include("text_rasters.jl")
end

@testset "Browser gallery selection and rendered pixels" begin
    browser = get(ENV,"VELLUM_BROWSER","google-chrome")
    mktempdir() do dir
        mobile = "--mobile-smoke" in ARGS
        retained = "--retained-ui" in ARGS
        desktop = "--desktop-ui" in ARGS
        profile_options = check_desktop_profile ? desktop_profile_options(ARGS) : nothing
        pages = (mobile || retained || desktop || check_desktop_profile) ? nothing : replay_pages(dir)
        profile = joinpath(dir,"chrome")
        # Chrome chooses an unused loopback port and publishes it in this private profile.
        chrome_mode = "--headed" in ARGS ? String[] : ["--headless"]
        flags = filter(arg -> !(arg in ("--headed","--reports","--workshops","--live-binance","--tutorial-proof","--smoothing","--browser-profile","--text-rasters","--text-hinting","--mobile-smoke","--retained-ui","--desktop-ui","--desktop-profile")) &&
                              !any(prefix->startswith(arg,prefix),("--text-raster-record=","--desktop-profile-reference=",
                                  "--desktop-profile-candidate=","--desktop-profile-output=")),ARGS)
        # Compare screenshots in the same sRGB space as the reference pixels.
        chrome = run(pipeline(`$browser $chrome_mode --no-first-run --no-default-browser-check --disable-background-networking --force-color-profile=srgb --remote-debugging-address=127.0.0.1 --remote-debugging-port=0 --user-data-dir=$profile --window-size=900,800 --enable-unsafe-webgpu $flags about:blank`;stderr=stderr);wait=false)
        try
            portfile = joinpath(profile,"DevToolsActivePort")
            timedwait(() -> isfile(portfile) || !process_running(chrome), 15) === :ok && isfile(portfile) ||
                error("browser did not start")
            port = parse(Int,first(readlines(portfile)))
            tabs = JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
            tab = only(filter(t -> t["type"]=="page" && t["url"]=="about:blank", tabs))
            HTTP.WebSockets.open(tab["webSocketDebuggerUrl"]) do ws
                set_replay_viewport(ws,1)
                protocol(ws,"Page.enable")
                protocol(ws,"Network.enable")
                protocol(ws,"Network.setBlockedURLs",(urls=["http://*","https://*","ws://*","wss://*"],))
                if mobile
                    @testset "Offline phone viewport and touch input" check_mobile_touch(ws,dir)
                end
                if retained
                    @testset "Offline retained UI" check_retained_ui(ws,dir)
                end
                if desktop
                    @testset "Floating desktop reference" check_desktop_reference(ws)
                end
                if check_desktop_profile
                    @testset "WebGL2 floating desktop profiles" profile_desktop_pair(ws,profile_options...)
                end
                (mobile || retained || desktop || check_desktop_profile) && return
                if check_text_rasters || check_text_hinting || !isnothing(record_text_rasters)
                    run_text_rasters(ws,dir,record_text_rasters;hinting=check_text_hinting)
                    return
                end
                install_adapter_probe(ws)
                check_replay(ws,dir,pages...)
                if "--browser-profile" in ARGS
                    for target in (:canvas,:webgl2,:webgpu)
                        @testset "$target frame profile" profile_browser(ws,dir,target)
                    end
                end
                "--reports" in ARGS && check_reports(ws)
                if "--workshops" in ARGS
                    check_workshops(ws,dir)
                    check_gallery_feedback(ws,dir)
                end
                "--tutorial-proof" in ARGS && tutorial_proof(ws,dir)
                "--smoothing" in ARGS && check_smoothing(ws,dir)
                if "--live-binance" in ARGS
                    protocol(ws,"Network.setBlockedURLs",(urls=String[],))
                    check_live_market(ws,dir)
                end
            end
        finally
            kill(chrome)
            wait(chrome)
        end
    end
end
