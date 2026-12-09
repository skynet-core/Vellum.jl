include(joinpath(pkgdir(Vellum),"test","fixtures","text","corpus.jl"))
include("../text/raster_fixtures.jl")

"""Physical RGBA8 limits for WebGL2's multisampled edges in composited Chromium captures."""
const WEBGL_TEXT_LIMITS = (
    horizontal_1x=(peak_alpha=64,cell_alpha=160,peak_rgb=48),
    horizontal_2x=(peak_alpha=48,cell_alpha=96,peak_rgb=36),
    rotated_2x=(peak_alpha=48,cell_alpha=80,peak_rgb=36))

"""Wait until all three composited canvases have received the selected Wasm scene."""
function wait_text_raster_scene(ws,label)
    result = timedwait(15;pollint=0.01) do
        states = evaluate(ws,gallery_state)
        any(state -> state[2] == "error",states) && error("browser text rendering failed: $states")
        return first.(states) == ["canvas","webgl2","webgpu"] &&
            all(state -> state[2] == "ready" && state[3] == label,states)
    end
    result === :ok || error("browser text scene $label did not become ready")
end

"""
    visit_browser_text_rasters(visit, ws, directory, devices; samples=text_raster_frames())

Export the shaped corpus through the regular gallery and capture all three
visible browser canvases at the requested display density. Deliver each image
with its original physical extent and transparent premultiplied pixels.
"""
function visit_browser_text_rasters(visit,ws,directory,devices;samples=text_raster_frames())
    version = protocol(ws,"Browser.getVersion")
    devices["browser"] = version["product"]
    println("Text raster browser · ",devices["browser"])
    protocol(ws,"Emulation.setDefaultBackgroundColorOverride",(color=(r=0,g=0,b=0,a=0),))
    width,height = TEXT_EXTENT
    batches = ((density,batch) for density in (1,2)
        for batch in Iterators.partition(filter(sample -> sample.case.density == density,samples),8))
    try
        for (page,(density,cases)) in enumerate(batches)
            labels = ["glyph-$i" for i in eachindex(cases)]
            scenes = NamedTuple{Tuple(Symbol.(labels))}(Tuple(sample.frame for sample in cases))
            file = savehtml(joinpath(directory,"text-$page.html"),scenes;target=:compare)
            protocol(ws,"Emulation.setDeviceMetricsOverride",(width=900,height=800,deviceScaleFactor=density,mobile=false))
            navigate(ws,"file://"*file)
            wait_text_raster_scene(ws,first(labels))
            check_wasm_boundary(ws,["draw"])
            if page == 1
                devices["WebGL2"] = evaluate(ws,@browser begin
                    @var gl = document.querySelector("#webgl2 canvas").getContext("webgl2")
                    @var info = gl.getExtension("WEBGL_debug_renderer_info")
                    return gl.getParameter(info ? info.UNMASKED_RENDERER_WEBGL : gl.RENDERER)
                end)
                response = protocol(ws,"Runtime.evaluate",(expression="""
                    navigator.gpu.requestAdapter().then(a => {
                        if (!a) throw new Error('WebGPU adapter unavailable');
                        const {vendor, architecture, device, description} = a.info;
                        return [vendor, architecture, device, description].filter(Boolean).join(' · ');
                    })
                    """,awaitPromise=true,returnByValue=true))
                haskey(response,"exceptionDetails") && error(response["exceptionDetails"])
                devices["WebGPU"] = response["result"]["value"]
            end
            css = """
                * { background: transparent !important; box-shadow: none !important }
                body { visibility: hidden }
                canvas { position: fixed !important; visibility: visible !important;
                         margin: 0 !important; padding: 0 !important; border: 0 !important;
                         top: 0 !important; width: $(width)px !important; height: $(height)px !important }
                #canvas canvas { left: 0 !important }
                #webgl2 canvas { left: $(width)px !important }
                #webgpu canvas { left: $(2width)px !important }
                """
            evaluate(ws,"(()=>{const sheet=document.createElement('style');sheet.textContent="*
                JSON.json(css)*";document.head.appendChild(sheet);return true})()")
            bounds = evaluate(ws,@browser Array.from(document.querySelectorAll("canvas"),c -> begin
                @var r = c.getBoundingClientRect()
                return [r.left,r.top,r.width,r.height,c.width,c.height]
            end))
            expected = [[i*width,0,width,height,2density*width,2density*height] for i in 0:2]
            bounds == expected || error("unexpected browser text canvas geometry $bounds")
            pw,ph = width*density,height*density
            for (i,(;case,glyph)) in pairs(cases)
                if i > 1
                    evaluate(ws,"document.querySelector('select').selectedIndex = $(i-1)")
                    evaluate(ws,@browser document.querySelector("select").dispatchEvent(@new Event("change")))
                    wait_text_raster_scene(ws,labels[i])
                end
                payload = protocol(ws,"Page.captureScreenshot",(format="png",clip=(x=0,y=0,width=3width,height,scale=1)))
                image = decode_png(base64decode(payload["data"]))
                (image.width,image.height) == (3pw,ph) || error("unexpected text screenshot extent")
                for (column,engine) in pairs((:Canvas2D,:WebGL2,:WebGPU))
                    patch = Image(pw,ph)
                    copy_raster_patch!(patch,0,0,image,(column-1)*pw,0,pw,ph)
                    iszero(patch[1,1].a) || error("the $engine text capture has an opaque background")
                    visit(case,glyph,engine,patch)
                end
            end
        end
    finally
        protocol(ws,"Emulation.setDefaultBackgroundColorOverride")
        protocol(ws,"Emulation.setDeviceMetricsOverride",(width=900,height=800,deviceScaleFactor=1,mobile=false))
    end
end

"""Run the offline browser raster gate or explicitly record fresh candidate baselines."""
function run_text_rasters(ws,directory,record;hinting=false)
    devices = Dict{String,String}()
    visitor = visit -> visit_browser_text_rasters(visit,ws,directory,devices)
    stem = "browser-raster-baseline"
    if hinting
        isnothing(record) || throw(ArgumentError("record mode requires unhinted raster fixtures"))
        samples = hinted_raster_frames()
        output = joinpath(pkgdir(Vellum),"reports","text-qualification","browser-hinting.tsv")
        fitted = visit -> visit_browser_text_rasters(visit,ws,directory,devices;samples)
        check_hinted_rasters(fitted,output,samples,(:Canvas2D,:WebGL2,:WebGPU);device=devices)
    elseif isnothing(record)
        output = joinpath(pkgdir(Vellum),"reports","text-qualification","browser-raster-gate.tsv")
        check_raster_atlas(visitor,output;stem,configuration="offline browser unhinted raster regression",
            device=devices,renderer_limits=(WebGL2=WEBGL_TEXT_LIMITS,))
    else
        destination = abspath(last(split(ARGS[record],'=';limit=2)))
        record_device_rasters(visitor,destination,stem)
    end
end
