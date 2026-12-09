using Test, Vellum, GLFW_jll
include("ci_wsi.jl")
include("x11_test_input.jl")

"""Drag the Vulkan orbit slider and advance it by keyboard on the private display."""
function check_orbit_window(expected,actual,platform)
    H = Vellum.GLHost
    control = only(actual.controls)
    width,height = first(actual.frames).size
    x,y,w,h = control.rect
    pointer(stop) = ((x+w*(stop-1)/(control.steps-1))/width,(y+h/2)/height)
    seen = Int[]
    visited = (1,2,5,6)
    handle = Ref{Union{Nothing,H.Window}}(nothing)
    expired = false
    with_test_input() do display
        right = ccall((:XKeysymToKeycode,libX11),Cuchar,(Ptr{Cvoid},Culong),display,0xff53)
        button(down) = ccall((:XTestFakeButtonEvent,"libXtst.so.6"),Cint,
            (Ptr{Cvoid},Cuint,Cint,Culong),display,1,down,0)
        arrow(down) = ccall((:XTestFakeKeyEvent,"libXtst.so.6"),Cint,
            (Ptr{Cvoid},Cuint,Cint,Culong),display,right,down,0)
        timer = Timer(60) do _
            expired = true
            isnothing(handle[]) || H.request_close!(handle[])
        end
        first_input = nothing
        try
            H.run_interactive(actual;platform,target=:vulkan_queue,before_swap=(window,state,image)->begin
                handle[] = window
                expired && return H.request_close!(window)
                state in seen && return
                push!(seen,state)
                @test H.backend(window) === platform
                @test (image.width,image.height) == H.framebuffer_size(window)
                reference = rasterize(expected.frames[state];size=(image.width,image.height))
                @test maximum(abs(Int(a)-Int(b)) for (a,b) in zip(image.data,reference.data)) <= 2
                if state == 1
                    first_input = Timer(0.2) do _
                        destination = move_test_pointer(display,window,pointer(2))
                        focus_test_window(display,destination,platform)
                        button(true)
                        ccall((:XFlush,libX11),Cint,(Ptr{Cvoid},),display)
                    end
                elseif state == 2
                    move_test_pointer(display,window,pointer(5))
                elseif state == 5
                    button(false)
                    arrow(true)
                elseif state == 6
                    H.request_close!(window)
                end
                ccall((:XFlush,libX11),Cint,(Ptr{Cvoid},),display)
            end)
            @test Tuple(seen) == visited
        finally
            close(timer)
            isnothing(first_input) || close(first_input)
            button(false)
            arrow(false)
        end
    end
end

mktempdir() do output
    lesson = Module(gensym(:VulkanOrbit))
    Core.eval(lesson,:(include(path) = Base.include($lesson,path)))
    withenv("VELLUM_TUTORIAL_HOST"=>"browser","VELLUM_TUTORIAL_RENDERER"=>"webgl2","VELLUM_TUTORIAL_OUTPUT"=>output) do
        Base.include(lesson,joinpath(pkgdir(Vellum),"tutorials","surface_plot.jl"))
    end
    expected,actual = Base.invokelatest() do
        lesson.plot_app,lesson.orbit_application(lesson.S.SceneVulkan(faces=512))
    end
    with_private_x11(;extent=(1024,768)) do directory,_,environment
        withenv(environment...) do
            @testset "X11 Vulkan orbit" check_orbit_window(expected,actual,:x11)
            with_nested_weston(directory,environment;extent=(1024,768),input=true) do socket
                withenv("WAYLAND_DISPLAY"=>socket) do
                    @testset "Wayland Vulkan orbit" check_orbit_window(expected,actual,:wayland)
                end
            end
        end
    end
end
