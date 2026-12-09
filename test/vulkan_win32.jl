using Test, Vellum
using Vellum: GLHost
include("win32_capture.jl")

"""
    accept_win32_frame(window, surface, extent)

Pump the Win32 messages and retry transient swapchain statuses until the
queue accepts the completed frame or a ten-second test deadline expires.
"""
function accept_win32_frame(window,surface,extent)
    result = :busy
    status = timedwait(10;pollint=0.02) do
        GLHost.poll_events(window)
        result = present!(surface,extent)
        return !(result in (:busy,:resize))
    end
    @test status === :ok
    @test result === :accepted
end

"""
    test_vulkan_win32()

Compare offscreen, resident and displayed client pixels with the CPU
renderer. Attach to a real GLFW Win32 window, resize it, suspend
presentation and reopen the surface while keeping the window alive.
"""
function test_vulkan_win32()
    Sys.iswindows() || error("Win32 Vulkan qualification needs a Windows desktop")
    frame = drawing(size=(32,24)) do edit
        rectangle!(edit,0,0,32,24;fill=Solid(0,0,1))
        rectangle!(edit,8,8,16,8;fill=Solid(1,0,0))
    end
    expected = rasterize(frame)
    @test rasterize(frame;target=:vulkan).data == expected.data
    backend = VulkanBackend.QueueBackend()
    GLHost.with_window(96,72,"Vellum Vulkan qualification";platform=:win32,client_api=:none) do window
        @test GLHost.backend(window) === :win32
        borrowed = GLHost.vulkan_window(window)
        @test borrowed isa VulkanBackend.Win32Window
        surface = VulkanBackend.window_surface(frame,backend,window)
        try
            @test readback(surface).data == expected.data
            @test_throws "already has a Vulkan queue surface" VulkanBackend.window_surface(frame,backend,borrowed)
            first_extent = GLHost.framebuffer_size(window)
            accept_win32_frame(window,surface,first_extent)
            check_win32_displayed(window,borrowed.handle,expected,first_extent)
            first_stats = VulkanBackend.window_statistics(surface)
            @test (first_stats.width,first_stats.height) == first_extent
            @test present!(surface,(0,0)) === :suspended

            resize = GLHost.symbol(window.library,:glfwSetWindowSize)
            ccall(resize,Cvoid,(Ptr{Cvoid},Cint,Cint),window.handle,120,84)
            @test timedwait(10;pollint=0.02) do
                GLHost.poll_events(window)
                GLHost.window_size(window) == (120,84) && GLHost.framebuffer_size(window) != first_extent
            end === :ok
            extent = GLHost.framebuffer_size(window)
            accept_win32_frame(window,surface,extent)
            check_win32_displayed(window,borrowed.handle,expected,extent)
            stats = VulkanBackend.window_statistics(surface)
            @test (stats.width,stats.height) == extent
            @test stats.accepted > first_stats.accepted && stats.swapchains > first_stats.swapchains
            @test readback(surface).data == expected.data
        finally
            close(surface)
        end

        reopened = VulkanBackend.window_surface(frame,backend,borrowed)
        try
            accept_win32_frame(window,reopened,GLHost.framebuffer_size(window))
            @test readback(reopened).data == expected.data
        finally
            close(reopened)
        end
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    @testset "Win32 Vulkan window" test_vulkan_win32()
end
