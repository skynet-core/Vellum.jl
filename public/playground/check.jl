# End-to-end browser check against a running playground.
pushfirst!(LOAD_PATH,@__DIR__)
push!(LOAD_PATH,normpath(joinpath(@__DIR__,"..","..")))
using Test, Vellum, Base64
import HTTP, JSON
include(joinpath(pkgdir(Vellum),"docs","lessons.jl"))
include(joinpath(pkgdir(Vellum),"docs","lesson_edits.jl"))

"""Call a Chrome DevTools method and wait for its response."""
function cdp(ws,method,params=(;))
    HTTP.WebSockets.send(ws,JSON.json((;id=1,method,params)))
    while true
        response = JSON.parse(String(HTTP.WebSockets.receive(ws)))
        get(response,"id",0)==1 || continue
        haskey(response,"error") && error(response["error"])
        return response["result"]
    end
end

"""Evaluate a browser test expression by value."""
function evaluate(ws,expression)
    result = cdp(ws,"Runtime.evaluate",(;expression,returnByValue=true))
    haskey(result,"exceptionDetails") && error(result["exceptionDetails"])
    get(result["result"],"value",nothing)
end

"""Compare displayed pixels after editing and switching renderers, and verify that an invalid edit preserves the drawing."""
function check_editor(ws)
    js(expr) = evaluate(ws,expr)
    ready() = js("document.getElementById('status')?.textContent")=="Rendered"
    function wait_ready()
        status = timedwait(()->ready() || js("document.getElementById('status')?.textContent")=="Run failed",88)
        if status!==:ok || !ready()
            message = js("document.getElementById('errors').hidden ? document.getElementById('status').textContent : document.getElementById('errors').textContent")
            error("Preview failed: "*string(message))
        end
    end
    function run_source(source)
        js("document.getElementById('source').value="*JSON.json(source)*";document.getElementById('run').click()")
    end
    function select(id,value)
        js("(()=>{const control=document.getElementById("*JSON.json(id)*");control.value="*JSON.json(value)*";control.dispatchEvent(new Event('change'))})()")
        wait_ready()
    end
    function preview_pixels()
        x,y,w,h = js("(()=>{const r=document.getElementById('preview').getBoundingClientRect();return [r.x+4,r.y+4,r.width-8,Math.min(r.height,innerHeight-r.y)-8]})()")
        shot = cdp(ws,"Page.captureScreenshot",(format="png",clip=(;x,y,width=w,height=h,scale=1)))
        decode_png(base64decode(shot["data"]))
    end
    function check_retained_model(backend,expected_name)
        state = js("""(() => {
            const frame = document.querySelector('#preview iframe');
            const preview = new DOMParser().parseFromString(frame.srcdoc, 'text/html');
            const view = JSON.parse(preview.getElementById('view').textContent);
            const { widgets, workspace } = view.config;
            const row = key => widgets.find(w => w.key === key);
            const slots = row('summary').parts.map(p => typeof p === 'number' ? widgets[p].key : p);
            return [view.target, row('name').text, row('level').index, slots,
                    workspace.pages.map(p=>p.key), row('shape').options, row('swatch').kind];
        })()""")
        @test state==[backend,expected_name,100,["name"," at ","level","%"],
                      ["editor","gallery","colors"],["Round","Bevel","Square"],"swatch"]
    end
    ink_pixels(pixels) = count(p->max(abs(Int(p.r)-234),abs(Int(p.g)-240),abs(Int(p.b)-237))>48,pixels)
    function matching_pixels(color)
        response = cdp(ws,"Page.captureScreenshot",(format="png",))
        image = decode_png(base64decode(response["data"]))
        count(==(color),image)
    end
    wait_ready()
    @test startswith(js("document.getElementById('details').textContent"),"WebGL2")
    if haskey(ENV,"VELLUM_PLAYGROUND_SCREENSHOT")
        shot = cdp(ws,"Page.captureScreenshot",(format="png",))
        write(ENV["VELLUM_PLAYGROUND_SCREENSHOT"],base64decode(shot["data"]))
    end
    red = """using Vellum
    paint(value) = Solid(value,0,1-value)
    drawing(size=(192,128)) do e
        for stripe in 0:3
            rectangle!(e,48stripe,0,48,128;fill=paint(1))
        end
    end"""
    run_source(red)
    wait_ready()
    @test matching_pixels(rgbx(255,0,0,255)) > 15_000
    select("backend","canvas")
    @test startswith(js("document.getElementById('details').textContent"),"Canvas 2D")
    @test matching_pixels(rgbx(255,0,0,255)) > 15_000
    run_source(replace(red,"fill=paint(1)"=>"fill=paint(0)"))
    wait_ready()
    @test matching_pixels(rgbx(0,0,255,255)) > 15_000
    run_source("using Vellum\nunknown_drawing_name()")
    @test timedwait(()->js("document.getElementById('status').textContent")=="Run failed",85)===:ok
    @test occursin("unknown_drawing_name",js("document.getElementById('errors').textContent"))
    @test matching_pixels(rgbx(0,0,255,255)) > 15_000
    catalog = js("Array.from(document.querySelectorAll('#lesson option'),o=>o.value).filter(Boolean)")
    @test sort(catalog)==sort(browser_tutorial_names(pkgdir(Vellum)))
    @test Set(tutorial_names(pkgdir(Vellum)))==Set(keys(lesson_edits))
    backends = ("canvas"=>"Canvas 2D","webgl2"=>"WebGL2","webgpu"=>"WebGPU")
    requested = get(ENV,"VELLUM_PLAYGROUND_LESSON",nothing)
    isnothing(requested) || requested in catalog || error("Unknown playground lesson: $requested")
    for name in (isnothing(requested) ? catalog : [requested])
        @testset "$name" begin
            js("document.getElementById('backend').value='canvas'")
            select("lesson",name)
            source = read(joinpath(pkgdir(Vellum),"tutorials",name*".jl"),String)
            @test js("document.getElementById('source').value")==source
            baseline = map(backends) do (backend,label)
                backend=="canvas" || select("backend",backend)
                @test startswith(js("document.getElementById('details').textContent"),label)
                name=="ui_demo" && check_retained_model(backend,"Mira")
                pixels = preview_pixels()
                @test ink_pixels(pixels) > 1000
                if name=="liquid_glass" && backend=="webgl2" && haskey(ENV,"VELLUM_FRAMEWORK_SCREENSHOT")
                    shot = cdp(ws,"Page.captureScreenshot",(format="png",))
                    write(ENV["VELLUM_FRAMEWORK_SCREENSHOT"],base64decode(shot["data"]))
                end
                pixels
            end
            revised = edit_lesson(name,source)
            run_source(revised)
            wait_ready()
            for i in reverse(eachindex(backends))
                backend,label = backends[i]
                original = baseline[i]
                backend=="webgpu" || select("backend",backend)
                @test startswith(js("document.getElementById('details').textContent"),label)
                name=="ui_demo" && check_retained_model(backend,"Zoë")
                @test js("document.getElementById('source').value")==revised
                @test timedwait(6;pollint=0.15) do
                    pixels = preview_pixels()
                    size(pixels)==size(original) && ink_pixels(pixels)>1000 && pixels!=original
                end === :ok
            end
        end
    end
end

url = isempty(ARGS) ? "http://127.0.0.1:8080" : only(ARGS)
@testset "Julia editor and live canvas" begin
    @test HTTP.get(url*"/health").status == 200
    mktempdir() do profile
        browser = get(ENV,"VELLUM_BROWSER","google-chrome")
        blocked = "MAP *.binance.vision ~NOTFOUND"
        chrome = run(pipeline(`$browser --no-first-run --disable-background-networking --host-resolver-rules=$blocked --user-data-dir=$profile --headless --enable-unsafe-webgpu --enable-unsafe-swiftshader --use-angle=swiftshader --enable-features=Vulkan --use-vulkan=swiftshader --force-color-profile=srgb --remote-debugging-address=127.0.0.1 --remote-debugging-port=0 --window-size=1280,860 $url`;stderr=devnull);wait=false)
        try
            portfile = joinpath(profile,"DevToolsActivePort")
            timedwait(()->isfile(portfile),20)===:ok || error("Chromium startup failed")
            port = first(readlines(portfile))
            tabs = JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
            tab = only(filter(t->t["type"]=="page" && startswith(t["url"],url),tabs))
            HTTP.WebSockets.open(check_editor,tab["webSocketDebuggerUrl"])
        finally
            kill(chrome)
            wait(chrome)
        end
    end
end
