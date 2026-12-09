# Inspect the public exports after the first frame. The default command fails
# for per-widget DOM. Pass --inventory to print the current migration baseline.
using VellumUI
import Vellum, HTTP, JSON
include("raw_cdp.jl")

function query_count(ws, root, selector)
    length(cdp(ws,"DOM.querySelectorAll",(nodeId=root,selector=selector))["nodeIds"])
end

function measure_view(ws, path)
    cdp(ws,"Page.navigate",(url="file://"*abspath(path),))
    ready=timedwait(30) do
        try
            node(ws,"main[data-state=ready][data-frames]:not([data-frames='0'])")!=0
        catch
            false # Navigation invalidated the previous document.
        end
    end
    ready===:ok || error("The first frame did not render for $path")
    root=cdp(ws,"DOM.getDocument",(depth=0,))["root"]["nodeId"]
    # Count hidden elements too. A collapsed window still owns any mounted DOM.
    chrome=query_count(ws,root,"main [data-part]")
    windows=query_count(ws,root,"main .vd-window, main [data-window]")
    widgets=query_count(ws,root,"main .vd-hit, main [data-key], main input, main textarea, main button, main a[href], main [role=tabpanel], main [role=tab], main [role=tablist]")
    renderer=query_count(ws,root,".vellum-renderer-toolbar select")
    canvas=query_count(ws,root,"main canvas")
    return (;canvas,windows,chrome,widgets,renderer)
end

function report_widgets(ws)
    root=cdp(ws,"DOM.getDocument",(depth=0,))["root"]["nodeId"]
    ids=cdp(ws,"DOM.querySelectorAll",(nodeId=root,selector="main .vd-hit"))["nodeIds"]
    for id in ids
        attrs=cdp(ws,"DOM.getAttributes",(nodeId=id,))["attributes"]
        props=Dict(zip(attrs[1:2:end],attrs[2:2:end]))
        println("  ",props["data-kind"]," ",props["data-key"])
    end
end

function check_ownership(inventory; details=false)
    mktempdir() do dir
        browser=get(ENV,"VELLUM_BROWSER","google-chrome")
        profile=joinpath(dir,"profile")
        process=run(pipeline(`$browser --headless --no-sandbox --disable-dev-shm-usage --enable-unsafe-webgpu --enable-unsafe-swiftshader --enable-features=Vulkan --use-angle=swiftshader --use-vulkan=swiftshader --remote-debugging-port=0 --user-data-dir=$profile about:blank`;stderr=devnull);wait=false)
        panel=mount(TextField(:name;text="Vellum"), Slider(:level,0:10;value=3))
        checkbox=mount(CheckBox(:enabled,"Enabled"))
        table=mount(Table(:records,100))
        desktop=mount_desktop(floating_window(:form,"Form",(30,60,250,150);body=panel))
        failures=String[]
        try
            portfile=joinpath(profile,"DevToolsActivePort")
            timedwait(()->isfile(portfile),15)===:ok || error("Chromium did not start")
            port=parse(Int,first(readlines(portfile)))
            tabs=JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
            page=only(filter(t->t["type"]=="page",tabs))
            HTTP.WebSockets.open(page["webSocketDebuggerUrl"]) do ws
                cdp(ws,"Page.enable"); cdp(ws,"DOM.enable")
                cdp(ws,"Emulation.setDeviceMetricsOverride",(width=1920,height=1024,deviceScaleFactor=1,mobile=false))
                for target in (:canvas,:webgl2,:webgpu), (name,model) in (
                        ("demo",nothing), ("desktop",desktop), ("panel",panel), ("table",table), ("checkbox",checkbox))
                    path=joinpath(dir,"$name-$target.html")
                    isnothing(model) ? save_desktop(path;target) : Vellum.savehtml(path,model;target)
                    result=measure_view(ws,path)
                    println(name," ",target," ",result)
                    details && target==:canvas && report_widgets(ws)
                    if result.canvas!=1 || any(>(0),(result.windows,result.chrome,result.widgets,result.renderer))
                        push!(failures,"$name/$target")
                    end
                end
            end
        finally
            close(desktop); close(table); close(checkbox); close(panel)
            process_running(process) && kill(process)
            wait(process)
        end
        if !inventory && !isempty(failures)
            error("The canvas-only DOM gate is open for " * join(failures,", "))
        end
    end
end

if abspath(PROGRAM_FILE)==@__FILE__
    check_ownership("--inventory" in ARGS;details="--details" in ARGS)
end
