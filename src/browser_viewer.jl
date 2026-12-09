# Julia-authored host bindings for browser input and Wasm display lists.
"""Choose a backing resolution for vector edges. Limit extra samples to 8 megapixels and 8192 pixels per side, while preserving the display's native density."""
const _browser_sampling = @browser size -> begin
    @var native = Math.max(1,window.devicePixelRatio || 1)
    return Math.max(native,Math.min(2*native,8192/Math.max(size[0],size[1]),Math.sqrt(8388608/(size[0]*size[1]))))
end

"""Redraw on display density changes, including moving a window between monitors."""
const _browser_watch_density = @browser redraw -> begin
    @var density = window.devicePixelRatio
    @var changed = () -> begin
        if density !== window.devicePixelRatio
            density = window.devicePixelRatio
            redraw()
        end
    end
    @var watch = () -> begin
        @var query = window.matchMedia("(resolution: "+window.devicePixelRatio+"dppx)")
        query.addEventListener("change",() -> begin
            watch()
            changed()
        end,d(once=true))
    end
    window.addEventListener("resize",changed)
    watch()
end

"""
    _browser_single_host

Select the only scene in a standalone drawing export.
"""
const _browser_single_host = @browser () -> begin
    @var ignore = () -> nothing
    @var selection = () -> d(index=0,focus=-1)
    return d(selection=selection,didDraw=ignore,mounted=ignore,ready=ignore)
end

"""
    _browser_start

Instantiate the portable scene module and replay the scene and focus lists
requested by the host. Reuse decoded commands and retained device resources.
"""
const _browser_start = @browser makeHost -> begin
    @var gallery = JSON.parse(document.getElementById("gallery").textContent)
    @var bytes = Uint8Array.from(atob(document.getElementById("module").textContent), c -> c.charCodeAt(0))
    @var decoder = @new TextDecoder()
    @var program = nothing
    @var host = nothing
    @var stages = []
    @var decoded = @new Map()
    @var meshes = @new Map()
    @var emit = nothing
    @var draw = (offset, size) -> begin
        if !decoded.has(offset)
            @var cmd = @new Uint8Array(program.memory.buffer,offset,size)
            @var op = JSON.parse(decoder.decode(cmd))
            if op.mesh
                @var bytes = op.mesh
                @var key = String(bytes.address)+"/"+String(bytes.count)
                if !meshes.has(key)
                    meshes.set(key,@new(Float32Array(program.memory.buffer,bytes.address,bytes.count)))
                end
                op.mesh = meshes.get(key)
            end
            if op.kind==="image"
                op.data = @new Uint8Array(program.memory.buffer,op.data.address,op.data.count)
            end
            decoded.set(offset,op)
        end
        emit(decoded.get(offset))
    end
    @var show = stage -> begin
        @var selection = host.selection(stage)
        @var index = selection.index
        @var size = gallery.sizes[index]
        if !stage.cache[index]
            # The retained plan refers to the module's immutable display list. The module
            # replays it on every presentation. Prepared device resources survive replay.
            stage.cache[index] = visit -> begin
                emit = op->visit(stage.renderer.prepare(op))
                program["scene"+(index+1)]()
            end
            stage.panel.dataset.recordings = String(Number(stage.panel.dataset.recordings || 0)+1)
        end
        stage.renderer.resize(size[0],size[1],sampling(size))
        stage.renderer.render(visit->begin
            stage.cache[index](visit)
            if selection.focus >= 0
                program["focus"+(selection.focus+1)]()
            end
        end)
        stage.panel.dataset.scene = gallery.labels[index]
        host.didDraw(stage,index)
        stage.panel.dataset.state = "ready"
        stage.status.textContent = ""
    end
    @var failed = (stage, error) -> begin
        stage.panel.dataset.state = "error"
        stage.status.textContent = String(error)
    end
    @var display = stage -> Promise.resolve().then(() -> show(stage)).then(undefined, error -> failed(stage,error))
    @var redraw = () -> stages.forEach(display)
    watchDensity(redraw)
    @var mount = target -> begin
        @var panel = document.getElementById(target)
        @var stage = d(panel=panel,status=panel.querySelector("output"),cache=[])
        openDevice(target).then(renderer -> begin
            stage.renderer = renderer
            panel.querySelector(".drawing").appendChild(renderer.canvas)
            host.mounted(stage)
            stages.push(stage)
            display(stage)
            if stages.length === 1
                host.ready()
            end
        end).then(undefined, error -> failed(stage,error))
    end
    WebAssembly.instantiate(bytes, d(vellum=d(draw=draw))).then(result -> begin
        program = result.instance.exports
        host = makeHost(gallery,program,redraw,display)
        gallery.targets.forEach(mount)
    end).then(undefined, error -> begin
        document.getElementById("error").textContent = String(error)
    end)
end

"""Embed Vellum notices and only the first-party device bindings needed by this export."""
function _write_browser_devices(io,targets; surface=_browser_surface)
    for name in ("NOTICE","LICENSE")
        print(io,"<script type=text/plain id=vellum-",lowercase(name),">")
        write(io,read(joinpath(pkgdir(Vellum),name)))
        println(io,"</script>")
    end
    print(io,"<script>const surface=",surface,",openDevice=",_browser_open_device)
    :canvas in targets && print(io,",canvasDevice=",_browser_canvas_device)
    :webgl2 in targets && print(io,",glDevice=",_browser_gl_device)
    :webgpu in targets && print(io,",gpuDevice=",_browser_gpu_device)
    println(io,";</script>")
end

"""Write the common standalone browser document header."""
function _write_browser_header(io)
    println(io,"<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width,initial-scale=1'><title>Vellum viewer</title>")
end

"""
    _write_browser_replay_html(io, labels, sizes, targets, wasm, host; interaction=nothing, show_headings=true)

Embed the display module and first-party browser devices. The host selects
which scene and optional focus display list to replay on each device.
"""
function _write_browser_replay_html(io,labels,sizes,targets,wasm,host;
                                   interaction=nothing,show_headings::Bool=true)
    config = JSON.json((; labels, sizes, targets, interaction))
    println(io,"<main>")
    for target in targets
        heading = show_headings ? "<h2>$target</h2>" : ""
        println(io, "<section id=\"", target, "\" data-state=\"loading\">",heading,
                "<output aria-live=\"polite\">Loading…</output><div class=drawing></div></section>")
    end
    println(io, "</main><output id=error></output><script id=gallery type=application/json>",
            replace(config, "<"=>"\\u003c"), "</script>")
    println(io, "<script id=module type=application/wasm>", base64encode(wasm), "</script>")
    _write_browser_devices(io,targets)
    println(io, "<script>const sampling=",_browser_sampling,",watchDensity=",_browser_watch_density,
            ";",_browser_start,"(",host,");</script>")
end

"""
    _write_browser_html(io, labels, sizes, targets, wasm; interaction=nothing)

Write a standalone replay for one drawing. Existing gallery callers forward
multi-scene and interactive exports to the optional gallery host.
"""
function _write_browser_html(io,labels,sizes,targets,wasm;interaction=nothing)
    if !isnothing(interaction) || length(labels)>1
        return _gallery_call(:_write_gallery_html,io,labels,sizes,targets,wasm;interaction)
    end
    _write_browser_header(io)
    _write_browser_replay_html(io,labels,sizes,targets,wasm,_browser_single_host)
end

include("browser/gallery_api.jl")
