# Julia-only Chrome DevTools visual replay. No Runtime.evaluate or injected JS.
# Run: VELLUM_BROWSER=/path/to/chrome julia --project=public/playground tools/browser/dancing_strings_visual.jl [OUTPUT_DIR]
using Test, Base64, VellumUI
import Vellum, HTTP, JSON, Statistics

function dancing_cdp(ws,method,params=(;))
    HTTP.WebSockets.send(ws,JSON.json((id=1,method,params)))
    while true
        r=JSON.parse(String(HTTP.WebSockets.receive(ws)))
        get(r,"id",0)==1 || continue
        haskey(r,"error") && error("CDP $method: $(r["error"])")
        return r["result"]
    end
end
function dancing_ready(ws)
    try
        document=dancing_cdp(ws,"DOM.getDocument",(depth=0,))["root"]["nodeId"]
        result=dancing_cdp(ws,"DOM.querySelector",(nodeId=document,selector="main[data-state='ready'][data-frames]:not([data-frames='0'])"))
        return result["nodeId"]!=0
    catch
        # Navigation can invalidate a document node between the two CDP calls.
        return false
    end
end
function dancing_shot(ws,rect)
    payload=dancing_cdp(ws,"Page.captureScreenshot",(format="png",clip=(x=rect[1],y=rect[2],width=rect[3],height=rect[4],scale=1)))
    return base64decode(payload["data"])
end
function dancing_difference(a,b)
    max(abs(Int(a.r)-Int(b.r)),abs(Int(a.g)-Int(b.g)),abs(Int(a.b)-Int(b.b)))
end
function dancing_column_coverage(images)
    a,b=images[1],images[end]
    return count(x->any(y->dancing_difference(a[y,x],b[y,x])>24,3:a.height-2),3:a.width-2)/(a.width-4)
end
function dancing_neutral_ink(image,dark)
    count(pixel->begin
        r,g,b=Int(pixel.r),Int(pixel.g),Int(pixel.b)
        (dark ? min(r,g,b)>100 : max(r,g,b)<100) && max(r,g,b)-min(r,g,b)<=8
    end,image)
end
function dancing_continuity(image)
    background=image[3,3]
    occupied=[any(y->dancing_difference(image[y,x],background)>28,3:image.height-2) for x in 3:image.width-2]
    gap=0; largest=0
    for value in occupied
        gap=value ? 0 : gap+1
        largest=max(largest,gap)
    end
    return count(identity,occupied)/length(occupied),largest
end
function dancing_runs(image,x)
    # Canvas area corners are plain background. Tolerance absorbs antialiasing.
    background=image[3,3]; inside=false; runs=0
    for y in 3:image.height-2
        ink=dancing_difference(image[y,x],background)>28
        if ink && !inside
            runs+=1
        end
        inside=ink
    end
    return runs
end

function dancing_visual_test(output)
    mkpath(output)
    browser=get(ENV,"VELLUM_BROWSER","google-chrome")
    mode=get(ENV,"VELLUM_GPU_MODE","swiftshader")
    flags=mode=="radeon" ? ["--use-angle=vulkan"] : ["--use-angle=swiftshader","--use-vulkan=swiftshader"]
    mktempdir() do dir
        profile=joinpath(dir,"profile")
        child=run(pipeline(`$browser --headless --no-sandbox --disable-dev-shm-usage --enable-unsafe-webgpu --enable-unsafe-swiftshader --enable-features=Vulkan $flags --remote-debugging-port=0 --user-data-dir=$profile --window-size=1280,800 about:blank`;stderr=devnull);wait=false)
        try
            portfile=joinpath(profile,"DevToolsActivePort")
            timedwait(()->isfile(portfile),15)==:ok || error("Chromium did not start")
            port=parse(Int,first(readlines(portfile)))
            tabs=JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
            HTTP.WebSockets.open(only(filter(t->t["type"]=="page",tabs))["webSocketDebuggerUrl"]) do ws
                dancing_cdp(ws,"Page.enable"); dancing_cdp(ws,"DOM.enable"); dancing_cdp(ws,"Performance.enable")
                dancing_cdp(ws,"Emulation.setDeviceMetricsOverride",(width=1280,height=800,deviceScaleFactor=1,mobile=false))
                for theme in ("light","dark"), target in (:canvas,:webgl2,:webgpu)
                    dancing_cdp(ws,"Emulation.setEmulatedMedia",(features=[(name="prefers-color-scheme",value=theme)],))
                    spec=floating_window("dancing-strings","Dancing Strings",(400,110,512,256);open=true)
                    page=save_desktop(joinpath(dir,"$(target).html");target,windows=(spec,))
                    dancing_cdp(ws,"Page.navigate",(url="file://"*page,))
                    @test timedwait(()->dancing_ready(ws),30)==:ok
                    sleep(0.6)
                    rect=(415.0,200.0,480.0,120.0)
                    captures=Vector{UInt8}[]
                    stats0=Dict(m["name"]=>m["value"] for m in dancing_cdp(ws,"Performance.getMetrics")["metrics"])
                    start=time_ns()
                    for i in 1:3
                        push!(captures,dancing_shot(ws,rect))
                        write(joinpath(output,"$(mode)-$(theme)-$(target)-$(i).png"),captures[end])
                        sleep(0.35)
                    end
                    elapsed=(time_ns()-start)/1e9
                    stats1=Dict(m["name"]=>m["value"] for m in dancing_cdp(ws,"Performance.getMetrics")["metrics"])
                    taskms=1000*(get(stats1,"TaskDuration",0)-get(stats0,"TaskDuration",0))
                    images=Vellum.decode_png.(captures)
                    coverage=dancing_column_coverage(images)
                    medians=[Statistics.median([dancing_runs(image,x) for x in 30:15:450]) for image in images]
                    continuity,gap=dancing_continuity(images[2])
                    neutral=dancing_neutral_ink(images[2],theme=="dark")
                    println("Dancing Strings $mode $theme $target: changed columns=",round(coverage;digits=3),", stroke coverage=",round(continuity;digits=3),", max gap=",gap,", frame medians=",medians,", neutral ink=",neutral,", elapsed=",round(elapsed;digits=2),"s, CDP task=",round(taskms;digits=1),"ms")
                    @test coverage>0.55
                    @test continuity>0.90 && gap<=3
                    @test maximum(medians)==3
                    @test neutral>100
                end
            end
        finally
            process_running(child) && kill(child)
            wait(child)
        end
    end
end

@testset "Dancing Strings visual replay" begin
    dancing_visual_test(isempty(ARGS) ? joinpath(pwd(),"reports","work","dancing-strings-visual") : abspath(only(ARGS)))
end
