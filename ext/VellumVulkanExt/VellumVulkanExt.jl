module VellumVulkanExt

using Vellum
import VulkanCore
using VulkanCore.LibVulkan
import Shaderc_jll
import Vellum: VulkanBackend as Backend
import Vellum: OpenGLBackend as Packed

@static if Sys.isfreebsd() && Sys.ARCH === :aarch64 && !Shaderc_jll.is_available()
    """Shared Shaderc C library from FreeBSD ports when no JLL artifact resolves."""
    const libshaderc_shared = "libshaderc_shared.so.1"
else
    using Shaderc_jll: libshaderc_shared
end

using Vellum.VulkanBackend.QueueKernel: KERNEL_FUNCTIONS
include("shader.jl")

@static if VulkanCore.HAS_LOADER
include("window.jl")
include("device.jl")
include("submission.jl")
include("scene_adapter.jl")
else
"""
    open_target(device,size)

Explain the missing Vulkan loader when the first queue target is requested.
"""
open_target(device,size;kwargs...) = throw(ArgumentError("VulkanCore needs a Vulkan loader for this platform"))
open_scene_target(args...) = throw(ArgumentError("VulkanCore needs a Vulkan loader for this platform"))
end

end
