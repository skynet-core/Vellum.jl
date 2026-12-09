include(joinpath(@__DIR__,"..","..","test","fixtures","drawing_contract.jl"))
include(joinpath(@__DIR__,"..","..","test","fixtures","retained_panel.jl"))

"""Inspect the actual module imports and executable script origins in the exported page."""
function check_wasm_boundary(ws, expected)
    imports = evaluate(ws,@browser begin
        @var encoded = document.getElementById("module").textContent
        @var binary = Uint8Array.from(atob(encoded), c->c.charCodeAt(0))
        @var compiled = @new WebAssembly.Module(binary)
        return WebAssembly.Module.imports(compiled).map(i->[i["module"],i.name,i.kind])
    end)
    @test sort(imports) == [["vellum",name,"function"] for name in sort(expected)]
    @test evaluate(ws,@browser document.querySelectorAll("script[src]").length) == 0
    @test evaluate(ws,@browser performance.getEntriesByType("resource").filter(entry->
        entry.name.startsWith("http:") || entry.name.startsWith("https:")).length) == 0
end

"""Record the adapter returned to the replay code by the browser's actual WebGPU request."""
const replay_adapter_probe = @browser ()->begin
    window.vellumAdapter = nothing
    window.vellumDevices = []
    window.vellumDeviceErrors = []
    if window.GPU
        GPU.prototype.requestAdapter = @new Proxy(GPU.prototype.requestAdapter,d(apply=(fn,self,args)->
            Reflect.apply(fn,self,args).then(adapter->begin
                if adapter
                    @var info = adapter.info
                    window.vellumAdapter = [info.vendor,info.architecture,info.device,info.description,info.isFallbackAdapter]
                end
                return adapter
            end)))
    end
    if window.GPUAdapter
        GPUAdapter.prototype.requestDevice = @new Proxy(GPUAdapter.prototype.requestDevice,d(apply=(fn,self,args)->
            Reflect.apply(fn,self,args).then(device->begin
                window.vellumDevices.push(device)
                device.addEventListener("uncapturederror",ev->window.vellumDeviceErrors.push(ev.error.message))
                device.lost.then(info->window.vellumDeviceErrors.push(info.message))
                return device
            end)))
    end
end

"""Wait for the replay device and two opportunities for the browser compositor to paint."""
function wait_replay_frame(ws)
    expression = @browser begin
        @var frame = resolve -> requestAnimationFrame(() -> requestAnimationFrame(resolve))
        return Promise.all(vellumDevices.map(device->device.queue.onSubmittedWorkDone())).then(()->
            @new Promise(frame)).then(()->vellumDeviceErrors)
    end
    errors = evaluate(ws,expression;awaitPromise=true)
    isempty(errors) || error("Browser WebGPU reported errors during replay: $errors")
end

"""Observe real browser API submissions and vertex uploads, including their Wasm caller."""
const trace_device_calls = @browser ()->begin
    window.vellumTrace = d(canvas=0,webgl2=0,webgpu=0,uploads=0)
    @var watch = (proto,method,target)->begin
        @var original = proto[method]
        proto[method] = @new Proxy(original,d(apply=(fn,self,args)->begin
            if target==="uploads" || (window.vellumTrace[target]===0 && (@new Error()).stack.includes("wasm-function"))
                window.vellumTrace[target] = window.vellumTrace[target]+1
            end
            return Reflect.apply(fn,self,args)
        end))
    end
    watch(CanvasRenderingContext2D.prototype,"fill","canvas")
    watch(WebGL2RenderingContext.prototype,"drawArraysInstanced","webgl2")
    watch(WebGL2RenderingContext.prototype,"bufferData","uploads")
    if window.GPURenderPassEncoder
        watch(GPURenderPassEncoder.prototype,"draw","webgpu")
    end
end

"""Read status only from renderer outputs already parsed by the browser."""
const gallery_state = @browser Array.from(document.querySelectorAll("main > section[data-state] > output"),
    output -> [output.parentElement.id,output.parentElement.dataset.state,output.parentElement.dataset.scene,output.textContent])

"""Return the largest absolute difference among the premultiplied RGBA8 channels."""
replay_pixel_error(actual,expected) = maximum(abs(Int(getfield(actual,i))-Int(getfield(expected,i))) for i in 1:4)

"""Capture the matching compositor frame or return the last screenshot for error reporting."""
function rendered_replay_pixels(matches,ws,box)
    pixels = capture_replay_pixels(ws,box)
    if !matches(pixels)
        timedwait(2;pollint=0.05) do
            pixels = capture_replay_pixels(ws,box)
            matches(pixels)
        end
    end
    return pixels
end

"""Compare the visible output of every browser renderer with zero-based reference pixels."""
function check_scene(ws, label, probes; tolerance=0, ink_regions=(), pixel_ratio=1, edge_probes=())
    targets = ["canvas","webgl2","webgpu"]
    ready(rows) = first.(rows)==targets && all(s -> s[2]=="ready" && s[3]==label,rows)
    last = []
    for i in 1:300
        last = evaluate(ws,gallery_state)
        any(s->s[2]=="error",last) && error("renderer failed: $last")
        ready(last) && break
        sleep(0.1)
    end
    if !ready(last)
        page = evaluate(ws,@browser [document.location.href,document.title,document.readyState,document.body.innerText.slice(0,400)])
        error("Scene $label did not become ready. Renderer outputs: $last. Document: $page")
    end
    @test first.(last)==targets
    positions = evaluate(ws,@browser Array.from(document.querySelectorAll("canvas"), c -> begin
        @var r = c.getBoundingClientRect()
        return [Math.floor(r.left),Math.floor(r.top),r.width,r.height]
    end))
    wait_replay_frame(ws)
    @test length(positions) == 3
    for (target,(x,y,width,height)) in zip(targets,positions)
        pixel(img,px,py) = img[py * pixel_ratio + 1,px * pixel_ratio + 1]
        screenshot = rendered_replay_pixels(ws,(;x,y,width,height)) do img
            all(replay_pixel_error(pixel(img,px,py),color)<=tolerance for (px,py,color) in probes)
        end
        if pixel_ratio != 1
            @test size(screenshot) == round.(Int,(height * pixel_ratio,width * pixel_ratio))
        end
        for (px,py,color) in probes
            actual = pixel(screenshot,px,py)
            passed = replay_pixel_error(actual,color) <= tolerance
            passed || @error "Browser pixel differs from its reference" target label px py actual expected=color
            @test (target,px,py,passed) == (target,px,py,true)
        end
        # A fractional CSS canvas origin can shift the screenshot by part of a
        # logical pixel. Compare partial coverage within one logical pixel.
        for (px,py,color) in edge_probes
            x,y = px * pixel_ratio + 1,py * pixel_ratio + 1
            neighbors = (screenshot[y+j,x+i] for j in -pixel_ratio:pixel_ratio, i in -pixel_ratio:pixel_ratio)
            error = minimum(p -> replay_pixel_error(p,color),neighbors)
            @test (target,px,py,error <= 32) == (target,px,py,true)
        end
        for (columns,rows) in ink_regions
            @test any(screenshot[py * pixel_ratio + 1,px * pixel_ratio + 1].r < 96
                      for py in rows, px in columns)
        end
    end
end

"""Export the single, retained and contract fixtures used by each browser engine."""
function replay_pages(dir)
    function square(fill)
        drawing(size=(16,16)) do e
            rectangle!(e,0,0,16,16;fill)
        end
    end
    layered = drawing(size=(16,16)) do edit
        white = Image(2,2)
        fill!(white,rgba(255,255,255,255))
        draw_image!(edit,resource!(edit,white),(0,0,16,16))
        with_group(edit;opacity=0.5) do group
            clip(group,rectangle_path(0,0,8,8))
            red = Solid(1,0,0)
            rectangle!(group,0,0,16,16;fill=red)
            rectangle!(group,2,0,14,16;fill=red)
        end
    end
    counters = drawing(size=(116,44)) do e
        rectangle!(e,0,0,116,44;fill=Solid(1,1,1))
        font = resource!(e,:font,FontData("Liberation Sans",read(joinpath(pkgdir(Vellum),"test","fixtures","LiberationSans-Regular.ttf"))))
        configure!(e;font,font_size=32,fill=Solid(0,0,0))
        Vellum.capture_text!(e,"B8OD0",(3,35))
    end
    revisions = retained_panel()
    scenes = (red=square(Solid(1,0,0)),blue=square(Solid(0,0,1)),layered=layered,
              contract=drawing_contract_frame(),counters=counters,
              gradient=revisions[1],edited=revisions[2],removed=revisions[3])
    single_page = savehtml(joinpath(dir,"single.html"),scenes.red;target=:compare)
    page = savehtml(joinpath(dir,"gallery.html"),scenes;target=:compare)
    if Base.find_package("VellumGallery") !== nothing
        @eval import VellumGallery
        packaged = Base.invokelatest() do
            VellumGallery.savehtml(joinpath(dir,"packaged-gallery.html"),scenes;target=:compare)
        end
        @test read(packaged) == read(page)
        page = packaged
    end
    return single_page,page
end

"""Send fresh model data through a Wasm drawing layer and inspect pixels and API calls on each device."""
function check_data_devices(ws,dir)
    layer = drawing_layer(:items) do edit,row,model
        rectangle!(edit,0,0,48,30;fill=row.color)
        draw_label!(edit,row.text,21,23;size=18,fill=0xffffff)
    end
    font = FontData("Liberation Sans",read(joinpath(pkgdir(Vellum),"test","fixtures","LiberationSans-Regular.ttf")))
    view = DataDrawing("Live backend check",(48,30),font,[layer])
    model = (first=(items=[(color=0xff0000,text="O")],),second=(items=[(color=0x0000ff,text="8")],))
    driver = @browser host->begin
        host.update(host.config.first)
        host.canvas.addEventListener("click",()->host.update(host.config.second))
    end
    for target in (:canvas,:webgl2,:webgpu)
        @info "Checking live Wasm draws" target
        path = savehtml(joinpath(dir,"live-$target.html"),view;target,driver,config=model)
        navigate(ws,"file://"*path)
        ready = "location.pathname.endsWith('/live-$target.html') && document.querySelector('main')?.dataset.state==='ready'"
        timedwait(()->evaluate(ws,ready),15)===:ok || error("Live $target failed to initialize")
        check_wasm_boundary(ws,["count","value","rect","label"])
        evaluate(ws,trace_device_calls*"()")
        evaluate(ws,"document.querySelector('canvas').click()")
        @test evaluate(ws,"vellumTrace.$target")==1
        wait_replay_frame(ws)
        x,y,w,h = evaluate(ws,@browser begin
            @var r = document.querySelector("canvas").getBoundingClientRect()
            return [r.x,r.y,r.width,r.height]
        end)
        blue = rgbx(0,0,255,255)
        pixels = rendered_replay_pixels(img->img[4,4]==blue,ws,(;x,y,width=w,height=h))
        @test pixels[4,4]==blue
        @test any(p->p.r>180 && p.g>180,pixels)
        # This driver supplies no density callback. The live host must still
        # recreate its backing store and repaint the current model on its own.
        backing() = evaluate(ws,@browser document.querySelector("canvas").width)
        width = backing()
        set_replay_viewport(ws,2;width=901)
        timedwait(()->backing()==2width,5)
        @test backing()==2width
        @test rendered_replay_pixels(img->img[4,4]==blue,ws,(;x,y,width=w,height=h))[4,4]==blue
        set_replay_viewport(ws,1)
    end
end

include("webgl_batch.jl")
include("clip_groups.jl")

"""Replay the same offline scene changes, scale checks and live data in each browser engine."""
function check_replay(ws,dir,single_page,page)
    # Poll the same partially parsed DOM that a slow page navigation can expose.
    evaluate(ws,@browser document.body.innerHTML = "<main><section id=canvas data-state=loading></section></main>")
    @test isempty(evaluate(ws,gallery_state))
    navigate(ws,"file://"*single_page)
    check_scene(ws,"Scene",[(4,4,rgbx(255,0,0,255))])
    @test evaluate(ws,@browser document.querySelector("select") === nothing)
    navigate(ws,"file://"*page)
    check_scene(ws,"red",[(4,4,rgbx(255,0,0,255))])
    check_wasm_boundary(ws,["draw"])
    evaluate(ws,trace_device_calls*"()")
    evaluate(ws,@browser document.querySelector("select").dispatchEvent(@new Event("change")))
    @test timedwait(()->evaluate(ws,"[vellumTrace.canvas,vellumTrace.webgl2,vellumTrace.webgpu]")==[1,1,1],10)===:ok
    evaluate(ws,@browser begin
        @var select = document.querySelector("select")
        select.selectedIndex = 1
        select.dispatchEvent(@new Event("change"))
    end)
    check_scene(ws,"blue",[(4,4,rgbx(0,0,255,255))])
    evaluate(ws,@browser begin
        @var select = document.querySelector("select")
        select.selectedIndex = 2
        select.dispatchEvent(@new Event("change"))
    end)
    # The half-opacity mix can differ by two code values in native Canvas 2D.
    # Test the same color in the single-covered and overlapping regions.
    pink = rgbx(255,128,128,255)
    check_scene(ws,"layered",[(1,4,pink),(4,4,pink),(12,12,rgbx(255,255,255,255))];tolerance=2)
    evaluate(ws,@browser begin
        @var select = document.querySelector("select")
        select.selectedIndex = 3
        select.dispatchEvent(@new Event("change"))
    end)
    ink_regions = ((66:76,11:22),(78:87,11:22))
    check_scene(ws,"contract",drawing_contract_probes();tolerance=2,ink_regions,
                edge_probes=(drawing_contract_edge(1),))
    backing_widths = @browser Array.from(document.querySelectorAll("canvas"),c->c.width)
    widths_at_unit_scale = evaluate(ws,backing_widths)
    evaluate(ws,@browser begin
        @var select = document.querySelector("select")
        select.selectedIndex = 4
        select.dispatchEvent(@new Event("change"))
    end)
    probes = [(x,y,rgbx(255,255,255,255)) for (x,y) in
               ((14,18),(14,28),(32,18),(32,28),(55,24),(77,24),(99,24))]
    push!(probes,(6,24,rgbx(0,0,0,255)))
    check_scene(ws,"counters",probes;tolerance=2)
    records = @browser document.getElementById("webgl2").dataset.recordings
    visited = Set{Int}()
    for (index,name,pixel) in ((5,"gradient",rgbx(232,23,0,255)),(6,"edited",rgbx(0,0,255,255)),
                              (7,"removed",rgbx(30,36,56,255)),(6,"edited",rgbx(0,0,255,255)))
        prior = evaluate(ws,records)
        uploads = evaluate(ws,"vellumTrace.uploads")
        evaluate(ws,"document.querySelector('select').selectedIndex = $index")
        evaluate(ws,@browser document.querySelector("select").dispatchEvent(@new Event("change")))
        check_scene(ws,name,[(11,15,pixel),(169,89,rgbx(30,36,56,255))];tolerance=3)
        @test parse(Int,evaluate(ws,records)) == parse(Int,prior) + (index in visited ? 0 : 1)
        if index in visited
            @test evaluate(ws,"vellumTrace.uploads")==uploads
        end
        push!(visited,index)
    end
    renderer = evaluate(ws,@browser begin
        @var gl = document.querySelector("#webgl2 canvas").getContext("webgl2")
        @var ext = gl.getExtension("WEBGL_debug_renderer_info")
        return [gl.getParameter(gl.VERSION),gl.getParameter(ext ? ext.UNMASKED_RENDERER_WEBGL : gl.RENDERER)]
    end)
    @test startswith(renderer[1],"WebGL 2")
    println("Retained browser revisions: ",join(renderer," / "))
    adapter = evaluate(ws,"window.vellumAdapter")
    @test adapter isa Vector && length(adapter)==5
    println("Browser WebGPU adapter [vendor, architecture, device, description, fallback] · ",JSON.json(adapter))
    set_replay_viewport(ws,2)
    evaluate(ws,@browser begin
        @var select = document.querySelector("select")
        select.selectedIndex = 3
        select.dispatchEvent(@new Event("change"))
    end)
    check_scene(ws,"contract",drawing_contract_probes();tolerance=2,ink_regions,pixel_ratio=2,
                edge_probes=(drawing_contract_edge(2),))
    @test evaluate(ws,backing_widths) == 2 .* widths_at_unit_scale
    set_replay_viewport(ws,1)
    check_data_devices(ws,dir)
    check_webgl_batch(ws,dir)
    check_sequential_clips(ws,dir)
end
