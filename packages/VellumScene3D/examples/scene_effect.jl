# Run with `julia --project=<environment> packages/VellumScene3D/examples/scene_effect.jl cpu`
# or replace `cpu` with `vulkan`. Owned Vulkan needs VulkanCore and Shaderc_jll.
using Vellum, VellumScene3D, Statistics

# The macro returns a private CPU/Vulkan effect descriptor. All arguments are
# UInt32: packed scene color, stable object ID, zero-based x/y and four params.
brighten = @scene_effect function brighten_red(color::UInt32,id::UInt32,x::UInt32,y::UInt32,p0::UInt32,p1::UInt32,p2::UInt32,p3::UInt32)::UInt32
    red::UInt32 = min(effect_red(color)+min(p0,UInt32(255)),UInt32(255))
    return effect_rgb(red,effect_green(color),effect_blue(color))
end

function run_effect(choice,paint)
    choice in ("cpu","vulkan") || error("choose cpu or vulkan")
    canvas = Canvas(size=(160,120))
    camera,instance = transaction!(canvas) do edit
        lens = resource!(edit,:camera,Camera((0,0,0),(0,0,1),(0,1,0)))
        mesh = resource!(edit,:mesh,Mesh(((-1,-1,2),(1,-1,2),(0,1,2)),((1,2,3),)))
        material = resource!(edit,:material,Material(80,50,30))
        lens,Instance(7,mesh,material)
    end
    scene = Scene(snapshot(canvas),camera,(instance,))
    backend = choice=="cpu" ? SceneCPU() : SceneVulkan()
    surface = make_surface(backend,(160,120);effect=paint)
    try
        set_effect_params!(surface,(32,0,0,0))
        samples = Float64[]; allocation = Int[]; gpu = Float64[]
        ticket = nothing
        for i in 1:13
            elapsed = @elapsed begin
                work = @timed submit!(backend,surface,scene)
                ticket = work.value
                wait(ticket)
            end
            if i>3
                push!(samples,elapsed*1000)
                push!(allocation,work.bytes)
                if choice=="vulkan" && !isnothing(timings(ticket).gpu_ns)
                    push!(gpu,timings(ticket).gpu_ns/1e6)
                end
            end
        end
        println("$choice median submission + wait: ",round(median(samples);digits=3)," ms; submit allocation: ",Int(median(allocation))," bytes")
        if choice=="vulkan"
            stats = vulkan_statistics(surface)
            isempty(gpu) || println("median GPU interval: ",round(median(gpu);digits=3)," ms")
            println("effect pipeline compilations: ",stats.effect_compilations,
                    "; explicit color readback bytes before capture: ",stats.color_read_bytes)
        end
        # Detachment is optional; presentation can use the GPU surface directly.
        image = detached_image(ticket)
        println("captured ",image.width," × ",image.height," pixels")
    finally
        close(surface)
    end
end

choice = isempty(ARGS) ? "cpu" : only(ARGS)
if choice=="vulkan"
    @eval import VulkanCore, Shaderc_jll
end
run_effect(choice,brighten)
