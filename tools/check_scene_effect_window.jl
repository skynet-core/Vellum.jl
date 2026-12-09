# Real owned Vulkan/X11 presentation without a scene color or pick readback.
using Test, Vellum, VellumScene3D, GLFW_jll
import VulkanCore, Shaderc_jll
include("ci_wsi.jl")
include(joinpath(@__DIR__,"..","test","fixtures","x11_capture.jl"))

paint = @scene_effect function present_red(color::UInt32,id::UInt32,x::UInt32,y::UInt32,p0::UInt32,p1::UInt32,p2::UInt32,p3::UInt32)::UInt32
    return effect_rgb(min(effect_red(color)+min(p0,UInt32(255)),UInt32(255)),effect_green(color),effect_blue(color))
end
canvas = Canvas(size=(96,96))
camera,instance = transaction!(canvas) do edit
    lens = resource!(edit,:camera,Camera((0,0,0),(0,0,1),(0,1,0)))
    mesh = resource!(edit,:mesh,Mesh(((-1,-1,2),(1,-1,2),(0,1,2)),((1,2,3),)))
    color = resource!(edit,:material,Material(80,50,30))
    lens,Instance(7,mesh,color)
end
scene = Scene(snapshot(canvas),camera,(instance,))
@testset "GPU effect presentation without readback" begin
with_private_x11(;extent=(400,300)) do _,_,environment
    withenv(environment...) do
        Vellum.GLHost.with_window(96,96,"Scene effect";platform=:x11,client_api=:none) do window
            backend = SceneVulkan()
            surface = window_surface(backend,(96,96),window;effect=paint)
            try
                set_effect_params!(surface,(32,0,0,0))
                wait(submit!(backend,surface,scene);timeout=120)
                before = vulkan_statistics(surface)
                @test before.color_read_bytes==before.pick_read_bytes==0
                Vellum.VulkanBackend.present!(surface,(96,96))
                after = vulkan_statistics(surface)
                @test after.color_read_bytes==after.pick_read_bytes==0
                H = Vellum.GLHost
                display = ccall(H.symbol(window.library,:glfwGetX11Display),Ptr{Cvoid},())
                xid = ccall(H.symbol(window.library,:glfwGetX11Window),Culong,(Ptr{Cvoid},),window.handle)
                found = timedwait(10;pollint=0.02) do
                    H.poll_events(window)
                    pixels = capture_x11(display,xid,0,0,(96,96))
                    p = pixels[49,49]
                    (p.r,p.g,p.b,p.a)==(112,50,30,255)
                end
                @test found===:ok
            finally
                close(surface)
            end
        end
    end
end

end
