include(joinpath(@__DIR__,"..","..","docs","lessons.jl"))

"""
    run_tutorial(name, dir; edit_source=nothing)

Execute a Literate tutorial in an isolated module and directory. An optional
source edit models changing a documented lesson parameter.
"""
function run_tutorial(name,dir;edit_source=nothing,renderer="webgl2")
    sandbox = Module(gensym(:Tutorial))
    Core.eval(sandbox,:(include(path) = Base.include($sandbox,path)))
    file = joinpath(pkgdir(Vellum),"tutorials",name*".jl")
    cd(dir) do
        withenv("VELLUM_TUTORIAL_HOST"=>"browser","VELLUM_TUTORIAL_RENDERER"=>renderer,"VELLUM_TUTORIAL_OUTPUT"=>dir) do
            if isnothing(edit_source)
                Base.include(sandbox,file)
            else
                Base.include_string(sandbox,edit_source(read(file,String)),file)
            end
        end
    end
    return sandbox
end

"""Exercise the reading light through the touch input path on a phone-sized Chromium viewport."""
function check_mobile_touch(ws,dir)
    run_tutorial("touch_controls",dir;renderer="compare")
    viewport(w,h) = protocol(ws,"Emulation.setDeviceMetricsOverride",
                              (width=w,height=h,deviceScaleFactor=2,mobile=true))
    touch(kind,points=[]) = protocol(ws,"Input.dispatchTouchEvent",(type=kind,touchPoints=points))
    viewport(390,844)
    protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,))
    navigate(ws,"file://"*joinpath(dir,"touch-controls.html"))
    ready = @browser document.querySelectorAll("section[data-state=ready]").length
    timedwait(() -> evaluate(ws,ready)==3,30) == :ok || error("comparison renderers did not start")
    for (index,id) in enumerate(("canvas","webgl2","webgpu"))
        selector = "#" * id * " canvas"
        evaluate(ws,"document.querySelector(" * JSON.json(selector) * ").scrollIntoView({block:'center'})")
        switch,slider,segments = control_boxes(ws,selector)
        point(box,f=0.5) = [(x=box[1]+f*box[3],y=box[2]+box[4]/2)]
        read_control(query,property) = evaluate(ws,"document.querySelector(" *
            JSON.json("#" * id * " " * query) * ")." * property)
        power() = read_control("[role=switch]","getAttribute('aria-checked')")
        initial = power()
        touch("touchStart",point(switch))
        touch("touchCancel")
        @test power() == initial
        touch("touchStart",point(switch))
        touch("touchEnd")
        @test power() == (initial == "true" ? "false" : "true")
        for (stop,fraction) in enumerate((0.02,0.25,0.5,0.75,0.98))
            touch(stop == 1 ? "touchStart" : "touchMove",point(slider,fraction))
            # Chromium coalesces pointer moves until the next frame.
            @test timedwait(() -> read_control("input[type=range]","value") == string(stop),
                            2;pollint=0.01) == :ok
        end
        touch("touchEnd")
        # The three renderers share the application state. Select alternating tones.
        cool = isodd(index)
        touch("touchStart",point(segments,cool ? 0.75 : 0.25))
        touch("touchEnd")
        tone() = read_control("[aria-label=Cool]","getAttribute('aria-checked')")
        @test tone() == string(cool)
        viewport(844,390)
        @test read_control("input[type=range]","value") == "5"
        @test tone() == string(cool)
        viewport(390,844)
    end
end

"""
    workshop_transition(ws, name)

Change the selected workshop with browser pointer events. Wait for its
expected Wasm scene before returning the new frame index.
"""
function workshop_transition(ws,name)
    controls = (surface_plot=(1,0.25,3),touch_controls=(1,0.5,11),
                signal_desk=(2,0.5,3),glass_market=(1,0.5,8))
    control,fraction,destination = getproperty(controls,Symbol(name))
    scene = @browser document.querySelector("section") && document.querySelector("section").dataset.scene
    @test timedwait(() -> evaluate(ws,scene)=="1",20) == :ok
    boxes = control_boxes(ws)
    x,y,w,h = boxes[control]
    for kind in ("mousePressed","mouseReleased")
        protocol(ws,"Input.dispatchMouseEvent",(type=kind,x=x+w*fraction,y=y+h/2,
                 button="left",buttons=kind=="mousePressed" ? 1 : 0,clickCount=1))
    end
    if name == "glass_market"
        @test timedwait(() -> evaluate(ws,scene)!="1",3;pollint=0.01) == :ok
        @test timedwait(() -> evaluate(ws,scene)=="1",15) == :ok
        x,y,w,h = boxes[2]
        protocol(ws,"Input.dispatchMouseEvent",(type="mousePressed",x=x+w-1,y=y+h/2,
                 button="left",buttons=1,clickCount=1))
        protocol(ws,"Input.dispatchMouseEvent",(type="mouseMoved",x=x+w/2,y=y+h/2,buttons=1))
        protocol(ws,"Input.dispatchMouseEvent",(type="mouseReleased",x=x+w/2,y=y+h/2,
                 button="left",clickCount=1))
    end
    timedwait(() -> evaluate(ws,scene)==string(destination),5)
    observed = parse(Int,evaluate(ws,scene))
    @test (name,observed) == (name,destination)
    return observed
end

"""
    check_tutorial_idle(ws)

After compositing a settled workshop, observe two animation frames and
assert that WebGL2 submits no additional draws or buffer uploads.
"""
function check_tutorial_idle(ws)
    evaluate(ws,"vellumTrace.webgl2 = vellumTrace.uploads = 0")
    expr = "new Promise(done => requestAnimationFrame(() => requestAnimationFrame(() => done([vellumTrace.webgl2,vellumTrace.uploads]))))"
    result = protocol(ws,"Runtime.evaluate",(expression=expr,awaitPromise=true,returnByValue=true))
    @test result["result"]["value"] == [0,0]
end

"""
    capture_tutorial(ws, url, ready; imports=nothing)

Capture the composed WebGL2 canvas and its renderer. When imports are supplied,
trace its first Wasm draw and verify that the export uses embedded bindings.
"""
function capture_tutorial(ws,url,ready;imports=nothing)
    trace = isnothing(imports) ? nothing :
        protocol(ws,"Page.addScriptToEvaluateOnNewDocument",(source=trace_device_calls*"()",))["identifier"]
    try
        navigate(ws,"file://"*url)
        timedwait(()->evaluate(ws,ready)===true,30)==:ok || error("renderer failed to display $url")
        if !isnothing(trace)
            check_wasm_boundary(ws,imports)
            @test evaluate(ws,"vellumTrace.webgl2") == 1
        end
        return capture_webgl(ws)
    finally
        isnothing(trace) || protocol(ws,"Page.removeScriptToEvaluateOnNewDocument",(identifier=trace,))
    end
end

"""Read the current WebGL2 scene after the browser has composited its canvas."""
function capture_webgl(ws)
    info = evaluate(ws,@browser begin
        @var canvas = document.querySelector("canvas")
        @var gl = canvas.getContext("webgl2")
        @var ext = gl.getExtension("WEBGL_debug_renderer_info")
        @var r = canvas.getBoundingClientRect()
        return [gl.getParameter(gl.VERSION),gl.getParameter(ext ? ext.UNMASKED_RENDERER_WEBGL : gl.RENDERER),
                r.x,r.y,r.width,r.height]
    end)
    startswith(info[1],"WebGL 2") || error("expected a WebGL2 context")
    x,y,w,h = info[3:6]
    data = protocol(ws,"Page.captureScreenshot",(format="png",clip=(;x,y,width=w,height=h,scale=1)))
    return decode_png(base64decode(data["data"])),join(info[1:2]," / ")
end

"""Exercise the glass tutorial through real browser input and capture settled visual states."""
function glass_gestures(ws,app)
    scene = @browser document.querySelector("section").dataset.scene
    observed() = parse(Int,evaluate(ws,scene))
    function expect(state,action)
        destination = app.transitions[state,action]
        while app.timers[destination][1] > 0
            destination = app.transitions[destination,app.timers[destination][2]]
        end
        if timedwait(()->observed()==destination,5;pollint=0.02)!==:ok
            @error "Glass interaction settled in a different scene" state action destination actual=observed()
        end
        @test observed()==destination
        return destination
    end
    snapshots = []
    x,y,w,h = first(control_boxes(ws))
    mouse(kind;px=x+w/2,py=y+h/2,down=false) = protocol(ws,"Input.dispatchMouseEvent",
        (type=kind,x=px,y=py,button=kind=="mouseMoved" ? "none" : "left",buttons=down ? 1 : 0,clickCount=1))
    function key(kind,name,code,keycode)
        protocol(ws,"Input.dispatchKeyEvent",(type=kind,key=name,code,windowsVirtualKeyCode=keycode))
    end
    feedback(i,phase) = Vellum.feedback_action(app.controls,i,phase)
    mouse("mouseMoved";px=1,py=1)
    state = expect(1,feedback(0,:idle))
    mouse("mouseMoved")
    state = expect(state,feedback(1,:hover))
    push!(snapshots,("hover",state,capture_webgl(ws)))
    mouse("mousePressed";down=true)
    state = expect(state,feedback(1,:press))
    push!(snapshots,("pressed",state,capture_webgl(ws)))
    mouse("mouseMoved";px=1,py=1,down=true)
    state = expect(state,feedback(0,:idle))
    mouse("mouseReleased";px=1,py=1)
    @test evaluate(ws,@browser document.querySelector("[aria-label=Route]").getAttribute("aria-checked")) == "true"
    mouse("mouseMoved")
    state = expect(state,feedback(1,:hover))
    mouse("mousePressed";down=true)
    state = expect(state,feedback(1,:press))
    mouse("mouseReleased")
    state = expect(app.transitions[state,feedback(1,:hover)],1)
    @test evaluate(ws,@browser document.querySelector("[aria-label=Route]").getAttribute("aria-checked")) == "false"
    push!(snapshots,("toggled",state,capture_webgl(ws)))
    key("keyDown","Tab","Tab",9)
    key("keyUp","Tab","Tab",9)
    state = expect(state,feedback(2,:focus))
    push!(snapshots,("focus",state,capture_webgl(ws)))
    key("keyDown"," ","Space",32)
    state = expect(state,feedback(2,:press))
    key("keyUp"," ","Space",32)
    state = expect(app.transitions[state,feedback(2,:focus)],2)
    @test evaluate(ws,@browser document.querySelector("[aria-label=Places]").getAttribute("aria-checked")) == "true"
    protocol(ws,"Emulation.setEmulatedMedia",(features=[(name="prefers-reduced-motion",value="reduce")],))
    try
        key("keyDown","Enter","Enter",13)
        @test app.timers[observed()][1] == 0
        key("keyUp","Enter","Enter",13)
        @test app.timers[observed()][1] == 0
        @test evaluate(ws,@browser document.querySelector("[aria-label=Places]").getAttribute("aria-checked")) == "false"
        protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,))
        protocol(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=x+w/2,y=y+h/2)],))
        protocol(ws,"Input.dispatchTouchEvent",(type="touchCancel",touchPoints=[],))
        @test evaluate(ws,@browser document.querySelector("[aria-label=Route]").getAttribute("aria-checked")) == "false"
        protocol(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=x+w/2,y=y+h/2)],))
        protocol(ws,"Input.dispatchTouchEvent",(type="touchEnd",touchPoints=[],))
        @test timedwait(()->evaluate(ws,@browser document.querySelector("[aria-label=Route]").getAttribute("aria-checked"))=="true",3)==:ok
    finally
        protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=false,))
        protocol(ws,"Emulation.setEmulatedMedia",(features=[],))
    end
    return snapshots
end

"""Verify real backdrop filtering on high-contrast stripes with identical glass tint and magnification."""
function check_frost(ws,api,dir)
    stripes = drawing(size=(128,48)) do e
        rectangle!(e,0,0,128,48;fill=Solid(1,1,1))
        for x in 0:8:120
            rectangle!(e,x,0,4,48;fill=Solid(0,0,0))
        end
    end
    source = rasterize(stripes)
    frame = drawing(size=(128,48)) do e
        draw_image!(e,resource!(e,source),(0,0,128,48))
        for (x,blur) in ((6,0),(70,9))
            surface = Base.invokelatest(api.prepare_glass!,e,source,(x,6,50,36),8;blur_radius=blur)
            Base.invokelatest(api.paint_glass!,e,surface;zoom=1,light=0,dark=0)
        end
    end
    path = savehtml(joinpath(dir,"material-proof.html"),frame;target=:webgl2)
    ready = @browser document.querySelector("[data-state=ready]")!==nothing
    browser,_ = capture_tutorial(ws,path,ready)
    for (name,img) in ((:cpu,rasterize(frame)),(:opengl,rasterize(frame;target=:opengl)),
                       (:vulkan,rasterize(frame;target=:vulkan)),(:webgl2,browser))
        contrast(cols) = maximum(Int(img[24,x].r) for x in cols)-minimum(Int(img[24,x].r) for x in cols)
        clear,frosted = contrast(17:46),contrast(81:110)
        println("Backdrop stripe contrast ",name," · clear ",clear," · frosted ",frosted)
        @test clear>240 && frosted<15
        savepng(joinpath(pkgdir(Vellum),"reports","tutorials","material-$name.png"),img)
    end
end

"""Exercise the mixer with a switch click, a volume drag and a reduced-motion keyboard reset."""
function mixer_gestures(ws,app)
    boxes = control_boxes(ws)
    function click_at(i,fraction)
        x,y,w,h = boxes[i]
        for kind in ("mousePressed","mouseReleased")
            protocol(ws,"Input.dispatchMouseEvent",(type=kind,x=x+w*fraction,y=y+h/2,button="left",
                     buttons=kind=="mousePressed" ? 1 : 0,clickCount=1))
        end
    end
    values() = evaluate(ws,@browser [document.querySelector("[aria-label='Spatial audio']").getAttribute("aria-checked"),
                                     document.querySelector("[aria-label=Volume]").value])
    @test values()==["true","3"]
    click_at(1,0.5)
    x,y,w,h = boxes[2]
    protocol(ws,"Input.dispatchMouseEvent",(type="mousePressed",x=x+1,y=y+h/2,
             button="left",buttons=1,clickCount=1))
    @test timedwait(()->values()==["false","1"],5)==:ok
    protocol(ws,"Input.dispatchMouseEvent",(type="mouseMoved",x=x+w-1,y=y+h/2,buttons=1))
    protocol(ws,"Input.dispatchMouseEvent",(type="mouseReleased",x=x+w-1,y=y+h/2,button="left",clickCount=1))
    @test timedwait(()->values()==["false","4"],5)==:ok
    protocol(ws,"Input.dispatchMouseEvent",(type="mouseMoved",x=1,y=1))
    state() = parse(Int,evaluate(ws,@browser document.querySelector("section").dataset.scene))
    @test timedwait(()->app.timers[state()][1]==0,4)==:ok
    snapshot = ("changed",state(),capture_webgl(ws))
    protocol(ws,"Emulation.setEmulatedMedia",(features=[(name="prefers-reduced-motion",value="reduce")],))
    try
        evaluate(ws,@browser document.querySelector("[aria-label='Reset mix']").focus())
        press_browser_key(ws,"Enter","Enter",13)
        @test timedwait(()->values()==["true","3"],5)==:ok
        @test app.timers[state()][1]==0
    finally
        protocol(ws,"Emulation.setEmulatedMedia",(features=[],))
    end
    return snapshot
end

"""
    check_gallery_feedback(ws, dir)

Exercise the two animated glass lessons in WebGL2 and compare their
interaction screenshots with the corresponding CPU frames.
"""
function check_gallery_feedback(ws,dir)
    for (name,entry) in (("glass_controls",:atlas),("liquid_glass",:mixer))
        @testset "$name control feedback" begin
            lesson = run_tutorial(name,dir)
            app = Base.invokelatest(getproperty,lesson,entry)
            page = joinpath(dir,replace(name,"_"=>"-")*".html")
            initial = capture_tutorial(ws,page,@browser document.querySelector("[data-state=ready]") !== nothing)
            states = name == "glass_controls" ? glass_gestures(ws,app) : [mixer_gestures(ws,app)]
            for (label,state,(actual,_)) in [("initial",1,initial);states]
                @testset "$label pixels" begin
                    reference = rasterize(app.frames[state])
                    @test size(actual) == size(reference)
                    opaque = findall(==(0xff),reference.data[4:4:end])
                    @test length(opaque) >= length(reference)÷2
                    error = sum(abs(Int(actual.data[4i+j])-Int(reference.data[4i+j]))
                                for i in opaque for j in -3:-1)/(3length(opaque))
                    @test error < 6
                end
            end
        end
    end
end

"""
    tutorial_proof(ws, dir)

Capture each lesson's initial and changed drawing on the requested renderers.
Retain native surfaces across revisions and record pixel and node-reuse evidence.
"""
function tutorial_proof(ws,dir)
    root = pkgdir(Vellum)
    destination = joinpath(root,"reports","tutorials")
    mkpath(destination)
    io = IOBuffer()
    print(io,"<!doctype html><meta charset=utf-8><title>Vellum tutorial rendering checks</title><style>body{font:16px system-ui;max-width:1200px;margin:30px auto;padding:0 18px}section{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:12px}figure{margin:0}img{width:100%;background:#fff}figcaption{padding:8px 0 20px;overflow-wrap:anywhere}</style>",
          "<h1>Tutorial rendering checks</h1><p>Each row of images uses the same Julia source and input. The comparison uses opaque CPU pixels. Error is the mean absolute RGB channel difference on a 0–255 scale. Open an image for its full resolution.</p>")
    manifest = []
    catalog = (("route",:frame),("touch_controls",:panel),("surface_plot",:plot_app),
               ("signal_desk",:panel),("glass_market",:preview),("candlesticks",:view),("glass_controls",:atlas),("liquid_glass",:mixer),
               ("ui_demo",:panel))
    @test sort(first.(collect(catalog))) == browser_tutorial_names(root)
    for (name,entry) in catalog
        lesson = run_tutorial(name,dir)
        app = Base.invokelatest(getproperty,lesson,entry)
        page = joinpath(dir,name*"-proof.html")
        if app isa Frame
            frame = app
            savehtml(page,frame;target=:webgl2)
        elseif app isa InteractiveDrawing
            frame = first(app.frames)
            page = joinpath(dir,replace(name,"_"=>"-")*".html")
            isfile(page) || error("tutorial did not export $page")
        elseif name == "ui_demo"
            frame = snapshot(app.canvas)
            page = joinpath(dir,"ui-demo.html")
        else
            # Pin a three-bar dataset so every target gets identical prices, volume and tooltip data.
            rows = [(time=1_700_000_000_000+60_000i,open=101.0+i,high=111.0+i,low=96.0+i,
                     price=103.0+(-1)^i*4,volume=12.0+i,trades=4,closed=true) for i in 1:3]
            model = Base.invokelatest(()->lesson.BinanceChart.chart_model("BTCUSDT",rows,"Pinned test candles";index=1,y=185))
            frame = drawing(app,model)
            driver = @browser host -> begin
                window.tutorialMarket = host
                host.update(host.config)
            end
            savehtml(page,app;target=:webgl2,config=model,driver)
        end
        ready = @browser document.querySelector("[data-state=ready]")!==nothing
        imports = name == "ui_demo" ? ["count","value","rect","label","clipped_label"] :
            app isa DataDrawing ? ["count","value","rect","label"] : ["draw"]
        web = if name == "ui_demo"
            # Its responsive panel lays out the same rows when given the native logical extent.
            w,h = Int.(frame.size)
            protocol(ws,"Emulation.setDeviceMetricsOverride",(width=w,height=h,deviceScaleFactor=1,mobile=false))
            try
                capture_tutorial(ws,page,ready;imports)
            finally
                set_replay_viewport(ws,1)
            end
        else
            capture_tutorial(ws,page,ready;imports)
        end
        cases = [(name,frame,web)]
        map_pixels = nothing
        if name == "route"
            edited = run_tutorial(name,dir;edit_source=source->replace(source,"route_y = 32"=>"route_y = 64";count=1))
            moved = Base.invokelatest(getproperty,edited,:frame)
            before,after = rasterize(frame),rasterize(moved)
            @test before[20,60] == after[20,60]
            @test before[33,24] != after[33,24] && before[65,24] != after[65,24]
            moved_page = savehtml(joinpath(dir,"route-moved.html"),moved;target=:webgl2)
            push!(cases,("route-moved",moved,capture_tutorial(ws,moved_page,ready;imports)))
        elseif name in ("surface_plot","touch_controls","signal_desk","glass_market")
            state = workshop_transition(ws,name)
            label = Dict("surface_plot"=>"orbited","touch_controls"=>"powered",
                         "signal_desk"=>"channel","glass_market"=>"scrubbed")[name]
            changed = capture_webgl(ws)
            @test changed[1].data != web[1].data
            push!(cases,("$name-$label",app.frames[state],changed))
            check_tutorial_idle(ws)
        elseif name == "candlesticks"
            candle = last(rows)
            rows[end] = merge(candle,(price=candle.price-6,volume=candle.volume+4,trades=candle.trades+2,closed=false))
            @test last(rows).time == candle.time && length(rows) == 3
            model = Base.invokelatest(()->lesson.BinanceChart.chart_model("BTCUSDT",rows,"Pinned test candles";index=2,y=195))
            evaluate(ws,"window.tutorialMarket.update("*JSON.json(model)*")")
            changed = capture_webgl(ws)
            @test changed[1].data != web[1].data
            push!(cases,("candlesticks-updated",drawing(app,model),changed))
            check_tutorial_idle(ws)
        elseif name == "glass_controls"
            map_pixels = Base.invokelatest(()->rasterize(drawing(lesson.paint_map!;size=lesson.extent)))
            for (label,state,capture) in glass_gestures(ws,app)
                push!(cases,(name*"-"*label,app.frames[state],capture))
            end
        elseif name=="liquid_glass"
            label,state,capture = mixer_gestures(ws,app)
            push!(cases,(name*"-"*label,app.frames[state],capture))
            Base.invokelatest(() -> check_frost(ws,lesson.GlassUI.GlassMaterial,dir))
        end
        surfaces = Dict{String,Tuple{Backend,Surface}}()
        corners = Dict{String,Vector{ColorRGBX}}()
        retained = name in ("signal_desk","glass_market")
        try
            for (label,expected,web_result) in cases
                shared = nothing
                if retained && label != name
                    old = Dict(n.id=>n for n in frame.nodes)
                    shared = count(node->get(old,node.id,nothing) === node,expected.nodes)
                    @test shared == length(frame.nodes)-1 == length(expected.nodes)-1
                    @test !any(n->n.id==last(frame.nodes).id,expected.nodes)
                end
                print(io,"<h2>",replace(label,"_"=>" "),"</h2>")
                name=="surface_plot" && print(io,"<p>CPU depth-tested mesh. Devices render the final vector and image composition.</p>")
                name=="liquid_glass" && print(io,"<p>CPU-prepared glass source textures feed the composed frame.</p>")
                print(io,"<section>")
                reference = rasterize(expected)
                mask = findall(==(0xff),reference.data[4:4:end])
                @assert length(mask)>=length(reference)÷2
                for (target,provider) in (("cpu",nothing),("vulkan",Vellum.VulkanBackend),
                        ("vulkan-queue",Vellum.VulkanBackend),("opengl",Vellum.OpenGLBackend),("webgl2",nothing))
                    reused = nothing
                    if target=="cpu"
                        result,driver = reference,"Vellum CPU"
                    elseif target=="webgl2"
                        result,driver = web_result
                    else
                        backend,surface = get!(surfaces,target) do
                            b = target=="vulkan-queue" ? provider.QueueBackend() : provider.DesktopBackend()
                            (b,make_surface(b,expected.size))
                        end
                        plan = prepare(backend,expected)
                        try
                            execute!(backend,surface,plan)
                        finally
                            close(plan)
                        end
                        stats = provider.statistics(surface)
                        result,driver = readback(surface),stats.renderer
                        reused = get(stats,:reused,nothing)
                        if !isnothing(shared) && target=="vulkan"
                            @test reused == shared
                        end
                    end
                    @assert size(result)==size(reference)
                    if retained
                        corner = [result[y,x] for y in 1:8 for x in 1:8]
                        if label == name
                            corners[target] = corner
                        else
                            @test corner == corners[target]
                        end
                    end
                    error = sum(abs(Int(result.data[4i+j])-Int(reference.data[4i+j])) for i in mask for j in -3:-1)/(3length(mask))
                    filename = "$label-$target.png"
                    savepng(joinpath(destination,filename),result)
                    passed = error < 6
                    if target=="vulkan-queue"
                        @test maximum(i -> abs(Int(result.data[i])-Int(reference.data[i])),eachindex(result.data)) <= 2
                    end
                    if label=="glass_controls"
                        # Shadow depth over sand and water, measured against the same unobstructed map.
                        for x in (115,252)
                            depth = map((353,358,364,371)) do y
                                sum(Int(getfield(map_pixels[y+1,k],c))-Int(getfield(result[y+1,k],c))
                                    for k in x:x+4 for c in (:r,:g,:b))/15
                            end
                            println("Toolbar shadow ",target," x=",x," · RGB darkening at y=353,358,364,371: ",round.(depth;digits=1))
                            @test depth[1]>depth[2]>depth[3]>depth[4]-0.5
                            @test depth[1]>12 && depth[2]>4 && abs(depth[4])<2
                        end
                    end
                    println("Tutorial pixels ",label," / ",target," mean RGB error ",round(error;digits=3)," · ",driver)
                    @test passed
                    intermediate = name=="surface_plot" ? "CPU depth-tested mesh" :
                                   name=="liquid_glass" ? "CPU glass source textures" : nothing
                    push!(manifest,(;tutorial=name,scene=label,target,driver,julia=string(VERSION),os=string(Sys.KERNEL),
                        arch=string(Sys.ARCH),cpu_intermediate=intermediate,retained_nodes_reused=reused,
                        mean_rgb_error=error,passed,pixels=length(mask),image=filename))
                    print(io,"<figure><a href='",filename,"'><img src='",filename,"' alt='",label," on ",target,"'></a><figcaption><strong>",target,
                          "</strong> · ",replace(driver,"&"=>"&amp;","<"=>"&lt;")," · ",passed ? "Pass" : "Fail"," · error ",round(error;digits=3),"</figcaption></figure>")
                end
                print(io,"</section>")
            end
        finally
            foreach(pair->close(last(pair)),values(surfaces))
        end
    end
    write(joinpath(destination,"measurements.json"),JSON.json(manifest,2))
    write(joinpath(destination,"index.html"),take!(io))
end
