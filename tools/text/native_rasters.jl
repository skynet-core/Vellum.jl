using Vellum
include(joinpath(pkgdir(Vellum),"test","fixtures","text","corpus.jl"))
include("raster_fixtures.jl")

"""
    visit_native_text_rasters(visit, devices; cases=text_raster_frames())

Render each text fixture on the documented native offscreen providers and
deliver premultiplied readback pixels with the provider name. Keep one surface
per physical extent for a provider and release it on failure or completion.
"""
function visit_native_text_rasters(visit,devices;cases=text_raster_frames())
    gl,vk = Vellum.OpenGLBackend,Vellum.VulkanBackend
    providers = ((:GLX,gl.DesktopBackend(),gl,nothing),
                 (:GSKOpenGL,vk.DesktopBackend(),vk,:opengl),
                 (:GSKVulkan,vk.DesktopBackend(),vk,:vulkan),
                 (:VulkanQueue,vk.QueueBackend(),vk,nothing))
    for (name,backend,provider,gsk) in providers
        surfaces = Dict{NTuple{2,Int},Surface}()
        try
            for (;case,glyph,frame) in cases
                extent = TEXT_EXTENT .* case.density
                surface = get!(surfaces,extent) do
                    target = isnothing(gsk) ? make_surface(backend,extent) :
                        vk.open_desktop_surface(extent,C_NULL,gsk;backend)
                    renderer = provider.statistics(target).renderer
                    devices[string(name)] = renderer
                    println(name," ",extent," · ",renderer)
                    target
                end
                plan = prepare(backend,frame)
                try
                    execute!(backend,surface,plan)
                    visit(case,glyph,name,readback(surface))
                finally
                    close(plan)
                end
            end
        finally
            foreach(close,values(surfaces))
        end
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    devices = Dict{String,String}()
    visitor = visit -> visit_native_text_rasters(visit,devices)
    if !isempty(ARGS) && first(ARGS) == "--record"
        length(ARGS) == 2 || throw(ArgumentError("pass a destination directory to --record"))
        record_device_rasters(visitor,abspath(last(ARGS)),"native-raster-baseline")
    elseif !isempty(ARGS) && first(ARGS) == "--hinting"
        cases = hinted_raster_frames()
        output = length(ARGS) == 1 ? joinpath(pkgdir(Vellum),"reports","text-qualification","native-hinting.tsv") : abspath(only(ARGS[2:end]))
        fitted = visit -> visit_native_text_rasters(visit,devices;cases)
        check_hinted_rasters(fitted,output,cases,(:GLX,:GSKOpenGL,:GSKVulkan,:VulkanQueue);device=devices)
    else
        output = isempty(ARGS) ? joinpath(pkgdir(Vellum),"reports","text-qualification","native-raster-gate.tsv") : abspath(only(ARGS))
        check_raster_atlas(visitor,output;stem="native-raster-baseline",
            configuration="native unhinted raster regression",device=devices)
    end
end
