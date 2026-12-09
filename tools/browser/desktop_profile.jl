using SHA: sha256

const desktop_profile_steps = 30
const desktop_profile_captures = (0,10,20,30)
desktop_profile_state(i) = i == 0 ? "startup" : "drag-$i"

"""Read the two immutable exported pages and the directory for raw profile output."""
function desktop_profile_options(args)
    function option(name;fallback="")
        prefix = "--desktop-profile-$name="
        matches = filter(arg->startswith(arg,prefix),args)
        isempty(matches) && return fallback
        length(matches)==1 || error("Provide $prefix once")
        return split(only(matches),'=';limit=2)[2]
    end
    reference,candidate = option("reference"),option("candidate")
    for (name,path) in (("reference",reference),("candidate",candidate))
        isfile(path) || error("Pass an existing desktop HTML file with --desktop-profile-$name=FILE")
    end
    output = option("output";fallback=joinpath(pkgdir(Vellum),"reports","desktop-webgl-batching"))
    isempty(output) && error("Provide a directory with --desktop-profile-output=DIR")
    return abspath.((reference,candidate,output))
end

"""Add logical primitive counters to an offline desktop export without altering its Wasm or device."""
function instrument_desktop_profile(source,destination)
    html = read(source,String)
    for (kind,operation) in (("rectangle",r"ops\.push\(\{\"x\":r\.x,[^}]+\}\)"),
                             ("label",r"ops\.push\(\{\"x\":0,\"y\":0,[^}]+\}\)"))
        length(findall(operation,html)) == 1 ||
            error("Expected one desktop $kind command producer in $source")
        html = replace(html,operation => (expr->"(window.batchProfile.operation(\"$kind\",active,clip),$expr)"))
    end
    write(destination,html)
end

"""Summarize the fixed drag positions while keeping every frame's raw observations."""
function desktop_profile_stats(drag)
    metrics = ("draws","instances","buffer_uploads","buffer_bytes","callback_ms","gpu_ns","completion_ms")
    return Dict(metric => begin
        sorted = sort([frame[metric] for frame in drag])
        n = length(sorted)
        (;median=(sorted[cld(n,2)]+sorted[fld(n,2)+1])/2,p95=sorted[ceil(Int,0.95*n)])
    end for metric in metrics)
end

"""Capture startup, raise Gallery, then measure thirty fixed pointer positions through Chromium."""
function profile_desktop_page(ws,source,out)
    mkpath(out)
    mktempdir() do temporary
        page = joinpath(temporary,"profiled-desktop.html")
        instrument_desktop_profile(source,page)
        set_replay_viewport(ws,1;width=1920,height=936)
        navigate(ws,"file://"*page)
        desktop_shot(ws,out,"webgl2","startup")
        renderer = evaluate(ws,"window.batchProfile.renderer")
        evaluate(ws,"!!window.batchProfile.ext") === true ||
            error("WebGL2 elapsed-time queries are unavailable on $renderer")

        title = desktop_part("gallery","title")
        gallery = desktop_window("gallery")
        evaluate(ws,"window.batchProfile.phase='raise'")
        desktop_gesture(ws,title)
        desktop_settle(ws,"raise Gallery for profiling")
        origin = desktop_rect(ws,gallery)
        x,y,w,h = desktop_rect(ws,title)
        x += w/2
        y += h/2
        send(type,x,y,buttons) = protocol(ws,"Input.dispatchMouseEvent",
            (;type,x,y,buttons,button="left",clickCount=1))
        send("mousePressed",x,y,1)
        try
            for i in 1:desktop_profile_steps
                evaluate(ws,"window.batchProfile.phase='drag-$i'")
                send("mouseMoved",x+2i,y+i,1)
                desktop_settle(ws,"drag profile position $i")
                @test desktop_rect(ws,gallery) ≈ origin .+ [2i,i,0,0] atol=1e-6
                i in desktop_profile_captures && desktop_shot(ws,out,"webgl2","drag-$i")
            end
        finally
            evaluate(ws,"window.batchProfile.phase='release'")
            send("mouseReleased",x+2*desktop_profile_steps,y+desktop_profile_steps,0)
            desktop_settle(ws,"release Gallery after profiling")
        end

        complete = "window.batchProfile.errors.length>0||window.batchProfile.frames.every(s=>s.completion_ms!==undefined&&s.gpu_ns!==undefined)"
        timedwait(()->evaluate(ws,complete)===true,20) === :ok || error("WebGL2 profile did not complete")
        errors = evaluate(ws,"window.batchProfile.errors")
        isempty(errors) || error(join(errors,"\n"))
        frames = evaluate(ws,"window.batchProfile.frames")
        startup = filter(f->f["phase"]=="startup",frames)
        drag = filter(f->startswith(f["phase"],"drag-"),frames)
        @test !isempty(startup)
        @test [f["phase"] for f in drag] == ["drag-$i" for i in 1:desktop_profile_steps]
        @test all(f->f["draws"]>0 && f["rectangle"]>0 && f["label"]>0,frames)
        @test all(f->length(f["regions"])>1,frames)
        browser = evaluate(ws,"navigator.userAgent")
        screenshots = Dict(desktop_profile_state(i) => bytes2hex(open(sha256,
            joinpath(out,"webgl2-$(desktop_profile_state(i)).png"))) for i in desktop_profile_captures)
        result = (;renderer,browser,source_sha256=bytes2hex(open(sha256,source)), viewport=(1920,936),
            device_pixel_ratio=1,scene_clock_hz=60,startup_draws=sum(f->f["draws"],startup),
            timings=(;callback="instrumented requestAnimationFrame callback in milliseconds",
                       gpu="EXT_disjoint_timer_query_webgl2 elapsed nanoseconds",
                       completion="milliseconds from callback return to the first signaled fence poll"),
            screenshots,drag_stats=desktop_profile_stats(drag),frames)
        write(joinpath(out,"profile.json"),JSON.json(result,2))
        return nothing
    end
end

"""Measure both saved exports and compare each captured viewport's pixels and SHA-256."""
function profile_desktop_pair(ws,reference,candidate,output)
    source = read(joinpath(@__DIR__,"desktop_profile.js"),String)*replay_adapter_probe*"();"
    probe = protocol(ws,"Page.addScriptToEvaluateOnNewDocument",(;source))["identifier"]
    reference_out = joinpath(output,"reference")
    candidate_out = joinpath(output,"candidate")
    try
        @testset "Reference desktop" profile_desktop_page(ws,reference,reference_out)
        @testset "Candidate desktop" profile_desktop_page(ws,candidate,candidate_out)
        report = Dict()
        for i in desktop_profile_captures
            state = desktop_profile_state(i)
            file = "webgl2-$state.png"
            baseline = Vellum.read_image(joinpath(reference_out,file))
            current = Vellum.read_image(joinpath(candidate_out,file))
            same_pixels = baseline.data == current.data
            @test same_pixels
            report[state] = (;same_pixels, before=bytes2hex(open(sha256,joinpath(reference_out,file))),
                             after=bytes2hex(open(sha256,joinpath(candidate_out,file))),
                             error=desktop_image_error(baseline,current))
        end
        write(joinpath(output,"comparison.json"),JSON.json(report,2))
    finally
        protocol(ws,"Page.removeScriptToEvaluateOnNewDocument",(identifier=probe,))
    end
end
