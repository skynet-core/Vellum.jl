"""
    VellumGLFWExt

Supply the GLFW host implementation and the path of the packaged library.
"""
module VellumGLFWExt

import GLFW_jll
import Vellum.GLHost as H

include("glfw/provider.jl")

"""
    provider()

Resolve the packaged GLFW library path and return its window host provider.
The returned handle creates no window and acquires no display connection.
"""
provider() = H.Provider(GLFW_jll.get_libglfw_path(), @__MODULE__)

end
