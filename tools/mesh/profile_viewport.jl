using SHA, Vellum, VellumMeshIO, VellumScene3D
import GLFW_jll
include(joinpath(@__DIR__,"..","..","test","fixtures","x11_capture.jl"))

"""Fit the complete OBJ or STL geometry in a square perspective viewport, looking along negative Z."""
function preview_camera(asset)
    bounds = ntuple(axis -> extrema(p[axis] for p in asset.positions),3)
    center = map(r -> (first(r)+last(r))/2,bounds)
    radius = sqrt(sum(r -> ((last(r)-first(r))/2)^2,bounds))
    distance = max(0.01,2.5radius)
    eye = (center[1],center[2],center[3]+distance)
    return Camera(eye,center,(0,1,0);near=max(0.001,distance-radius*1.01),far=distance+max(radius*1.01,0.01))
end

"""Copy the displayed drawable until its complete pixels match the completed scene."""
function visible_pixels(window,expected)
    host = Vellum.GLHost
    display = ccall(host.symbol(window.library,:glfwGetX11Display),Ptr{Cvoid},())
    xid = ccall(host.symbol(window.library,:glfwGetX11Window),Culong,(Ptr{Cvoid},),window.handle)
    extent = host.framebuffer_size(window)
    deadline = time_ns()+10_000_000_000
    while true
        host.poll_events(window)
        image = capture_x11(display,xid,0,0,extent)
        image.data == expected && return image
        if time_ns() >= deadline
            index = findfirst(i -> image.data[i] != expected[i],eachindex(expected))
            offset = 4*((index-1)÷4)
            error("X11 frame differs at pixel $(offset÷4): captured $(image.data[offset+1:offset+4]), expected $(expected[offset+1:offset+4]); $(count(i -> image.data[i] != expected[i],eachindex(expected))) differing channels")
        end
        sleep(0.001)
    end
end

"""Render a complete fresh import and time until the same frame can be captured from its X11 window."""
function measure_mesh_frame(path,backend,window,cpu_present)
    size = Vellum.GLHost.framebuffer_size(window)
    started = time_ns()
    input = @timed readmesh(path)
    asset = input.value
    prepared = @timed addmesh!(Canvas(;size),backend,asset,preview_camera(asset);allow_loss=true)
    scene = prepared.value
    surface = isnothing(cpu_present) ? window_surface(backend,size,window) : make_surface(backend,size)
    try
        ticket = submit!(backend,surface,scene)
        isnothing(cpu_present) ? wait(ticket;timeout=120) : wait(ticket)
        if isnothing(cpu_present)
            Vellum.VulkanBackend.present!(surface,size)
        end
        snapshot = detached_image(ticket)
        if !isnothing(cpu_present)
            canvas = Canvas(;size)
            transaction!(canvas) do edit
                configure!(edit;sampling=:nearest)
                VellumScene3D.attach!(edit,snapshot,(0,0,size...))
            end
            cpu_present(Vellum.snapshot(canvas))
        end
        expected = codeunits(snapshot.pixels.bytes)
        captured = visible_pixels(window,expected)
        verified = time_ns()
        background = scene.background
        pixel = findfirst(i -> ntuple(k -> captured.data[4(i-1)+k],4) != background,1:prod(size))
        isnothing(pixel) && error("empty mesh viewport")
        x,y = mod(pixel-1,size[1]),div(pixel-1,size[1])
        isnothing(pick(ticket,x,y)) && error("the visible foreground pixel has no mesh ID")
        return (faces=sum(f -> length(f.corners)-2,asset.faces),parts=length(scene.instances),
                read_ms=1000input.time,read_bytes=input.bytes,prepare_ms=1000prepared.time,
                prepare_bytes=prepared.bytes,visible_ms=(verified-started)/1e6,
                maxrss_bytes=Sys.maxrss(),frame_sha256=bytes2hex(sha256(captured.data)))
    finally
        close(surface)
    end
end

"""Open a new 96 × 96 X11 window for every sample, using a CPU image upload or the native Vulkan swapchain."""
function profile_mesh_viewport(path,target,samples)
    target in ("cpu","vulkan") || error("select cpu or vulkan")
    samples >= 1 || error("provide at least one measured sample")
    backend = target == "cpu" ? SceneCPU(faces=16_384) : SceneVulkan(faces=16_384)
    println("# Julia ",VERSION,"; ",Sys.CPU_NAME,"; ",target,"; input SHA256 ",bytes2hex(open(sha256,path)))
    for sample in 0:samples
        result = if target == "cpu"
            Vellum.GLHost.with_frame_window(96,96,"Mesh preview";platform=:x11,target=:cpu) do w,present
                measure_mesh_frame(path,backend,w,present)
            end
        else
            Vellum.GLHost.with_window(96,96,"Mesh preview";platform=:x11,client_api=:none) do w
                measure_mesh_frame(path,backend,w,nothing)
            end
        end
        sample == 0 && println(join(("sample",keys(result)...),'\t'))
        println(join((sample,values(result)...),'\t'))
        flush(stdout)
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    length(ARGS) in (2,3) || error("usage: profile_viewport.jl INPUT.obj cpu|vulkan [samples]")
    ARGS[2] == "vulkan" && (@eval import VulkanCore, Shaderc_jll)
    profile_mesh_viewport(ARGS[1],ARGS[2],length(ARGS) == 3 ? parse(Int,ARGS[3]) : 9)
end
