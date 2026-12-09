# Exercise the actual Code Editor in Chromium without an overlay text renderer.
using Test, Base64, VellumUI
import HTTP, JSON
include_string(Main,first(split(read(joinpath(@__DIR__,"demo_windows_smoke.jl"),String),"const DEMOS =")),joinpath(@__DIR__,"demo_helpers.jl"))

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
            cdp(ws,"Emulation.setDeviceMetricsOverride",(width=1920,height=936,deviceScaleFactor=1,mobile=false))
            page=VellumUI.save_desktop(joinpath(dir,"editor.html");target=:canvas)
            cdp(ws,"Page.navigate",(url="file://"*page,)); ready(ws)
            @testset "Live Code Editor" begin
                open_window(ws,"code-editor")
                editor="[data-window=code-editor] [data-key=demo-code]"
                wait_control(ws,editor)
                @test occursin("code_editor.rs",js(ws,"document.querySelector('[data-key=code-source]').href"))
                before=shot(ws,"code-editor")
                insert_text(ws,editor,"function alpha()\n    println(\"hello\")\n    return 23\nend")
                @test timedwait(()->js(ws,"document.querySelector('[data-key=demo-code]').value")=="function alpha()\n    println(\"hello\")\n    return 23\nend",5)==:ok
                @test js(ws,"document.activeElement.dataset.key") == "demo-code"
                @test js(ws,"getComputedStyle(document.querySelector('[data-key=demo-code]')).opacity") == "0"
                @test timedwait(()->shot(ws,"code-editor")!=before,5)==:ok
                # Selection and caret are drawn by Vellum while the textarea supplies the IME.
                baseline=shot(ws,"code-editor")
                js(ws,"(()=>{let e=document.querySelector('[data-key=demo-code]');e.setSelectionRange(0,8);e.dispatchEvent(new Event('select'));return true})()")
                @test timedwait(()->shot(ws,"code-editor")!=baseline,5)==:ok
                @test js(ws,"document.querySelector('[data-key=demo-code]').selectionEnd") == 8
                selected=shot(ws,"code-editor")
                js(ws,"(()=>{let e=document.querySelector('[data-key=demo-code]');e.setSelectionRange(2,2);e.dispatchEvent(new Event('select'));return true})()")
                @test timedwait(()->shot(ws,"code-editor")!=selected,5)==:ok
                output=joinpath(pwd(),"reports","code-editor-live")
                mkpath(output)
                write(joinpath(output,"focused.png"),base64decode(shot(ws,"code-editor")))
                click(ws,"[data-window=code-editor] [data-key=code-theme-toggle]")
                wait_control(ws,"[data-key=code-theme-dark]:not([hidden])")
                @test length(js(ws,"Array.from(document.querySelectorAll('[data-key^=code-theme-token-]:not([hidden])')).map(e=>e.dataset.key)")) == 6
                click(ws,"[data-key=code-theme-dark]")
                @test timedwait(()->js(ws,"document.querySelector('main').dataset.pending")=="0",5)==:ok
                click(ws,"[data-key=code-theme-token-2]")
                @test timedwait(()->js(ws,"document.querySelector('main').dataset.pending")=="0",5)==:ok
                wait_control(ws,"[data-key=code-theme-hue]:not([hidden])")
                original=js(ws,"document.querySelector('[data-key=code-theme-hue]').value")
                before=shot(ws,"code-editor")
                click(ws,"[data-key=code-theme-hue]";fx=0.1)
                @test timedwait(()->js(ws,"document.querySelector('[data-key=code-theme-hue]').value")!=original,5)==:ok
                chosen=js(ws,"document.querySelector('[data-key=code-theme-hue]').value")
                sleep(0.25)
                write(joinpath(output,"theme.png"),base64decode(shot(ws,"code-editor")))
                @test timedwait(()->shot(ws,"code-editor")!=before,5)==:ok
                click(ws,"[data-key=code-theme-light]")
                @test timedwait(()->js(ws,"document.querySelector('main').dataset.pending")=="0",5)==:ok
                click(ws,"[data-key=code-theme-dark]")
                @test timedwait(()->js(ws,"document.querySelector('[data-key=code-theme-hue]').value")==chosen,5)==:ok
                close_window(ws,"code-editor"); open_window(ws,"code-editor")
                wait_control(ws,"[data-key=code-theme-hue]:not([hidden])")
                @test js(ws,"document.querySelector('[data-key=demo-code]').value") == "function alpha()\n    println(\"hello\")\n    return 23\nend"
                @test js(ws,"document.querySelector('[data-key=code-theme-hue]').value") == chosen
                click(ws,"[data-key=code-theme-reset]")
                @test timedwait(()->js(ws,"document.querySelector('[data-key=code-theme-hue]').value")!=chosen,5)==:ok
                @test isempty(js(ws,"window.__errors"))
            end
        end
    finally
        process_running(process) && kill(process)
        wait(process)
    end
end
