using Libdl
import FileWatching
using .H: Vellum, Window, symbol, with_window, without_context, framebuffer_size,
          window_size, should_close, wait_events, swap_buffers, proc_address,
          poll_events, cursor_position, key_state, mouse_button_state,
          InputState, input_actions!, glfw_version, GLFW_TRUE, GLFW_VISIBLE, GLFW_DECORATED,
          GLFW_CONTEXT_VERSION_MAJOR, GLFW_CONTEXT_VERSION_MINOR, GLFW_OPENGL_FORWARD_COMPAT,
          GLFW_OPENGL_PROFILE, GLFW_OPENGL_CORE_PROFILE, GLFW_CLIENT_API, GLFW_NO_API,
          GLFW_PLATFORM, GLFW_ANY_PLATFORM, GLFW_EXPLICIT_PLATFORMS, GLFW_WAYLAND_LIBDECOR,
          GLFW_WAYLAND_PREFER_LIBDECOR, GLFW_WAYLAND_DISABLE_LIBDECOR

include("creation.jl")
include("frame_window.jl")
include("workshop_events.jl")
include("interactive_loop.jl")
