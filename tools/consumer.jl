using Pkg

"""Run a consumer check in a temporary project containing this checkout as a dependency."""
function with_consumer(check;root=dirname(@__DIR__))
    previous = Base.active_project()
    mktempdir() do consumer
        try
            Pkg.activate(consumer)
            Pkg.develop(path=root)
            cmd = `$(Base.julia_cmd()) --startup-file=no --project=$consumer`
            check(addenv(cmd,"JULIA_LOAD_PATH"=>join(("@","@stdlib"),Sys.iswindows() ? ';' : ':')),root)
        finally
            Pkg.activate(dirname(previous))
        end
    end
end

"""
    headless_command(cmd::Cmd)

Configure a consumer subprocess to run offline after package installation
and without display addresses or caller-selected native libraries.
"""
function headless_command(cmd::Cmd)
    return addenv(cmd,"JULIA_PKG_OFFLINE"=>"true","JULIA_PKG_SERVER"=>"",
        "DISPLAY"=>nothing,"WAYLAND_DISPLAY"=>nothing,"WAYLAND_SOCKET"=>nothing,
        "VELLUM_GLFW_LIBRARY"=>nothing,"VELLUM_INTEROP_LIBRARY"=>nothing,
        "VELLUM_OPENGL_LIBRARY"=>nothing,"VELLUM_VULKAN_LIBRARY"=>nothing)
end

"""
    vulkan_unit_test(root; coverage="none")

Install the Vulkan bindings in an isolated consumer and exercise Vellum's
driver-independent Vulkan tests with physical driver discovery disabled.
"""
function vulkan_unit_test(root;coverage="none")
    with_consumer(;root) do cmd,repository
        Pkg.add(["VulkanCore","Shaderc_jll"])
        test = joinpath(repository,"test","vulkan_unit.jl")
        no_driver = joinpath(dirname(Base.active_project()),"absent-vulkan-driver.json")
        offline = addenv(headless_command(cmd),"VK_DRIVER_FILES"=>no_driver,"VK_ICD_FILENAMES"=>no_driver)
        run(`$offline --code-coverage=$coverage $test`)
    end
end

"""
    gsk_unit_test(root; coverage="none")

Exercise desktop GSK with GTK's CPU renderer in a consumer with no display.
"""
function gsk_unit_test(root;coverage="none")
    Sys.islinux() || error("the GSK unit suite requires the Linux GTK runtime")
    with_consumer(;root) do cmd,repository
        test = joinpath(repository,"test","gsk_unit.jl")
        offline = addenv(headless_command(cmd),"GDK_BACKEND"=>"wayland,x11",
            "VELLUM_TEST_OPENGL"=>nothing,"VELLUM_TEST_VULKAN_QUEUE"=>nothing)
        run(`$offline --code-coverage=$coverage $test`)
    end
end
