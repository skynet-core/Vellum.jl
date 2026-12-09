# Native bridge qualification

The bridge adapters resolve 74 symbols. The shared 2D rows apply to both
`vetra_vector_` and `vetra_vulkan_`. Use `julia --project=. tools/ci.jl`
with `--native-providers` for the
offscreen graphics contracts, `--egl-window x11` for OpenGL window coverage,
and `--vulkan-window x11` for the Vulkan X11 path. The platform support
matrix tracks compositor and additional driver qualification. The source
comparison covers 17 OpenGL, 28 Vulkan 2D, 10 Vulkan scene, six Wayland,
and 13 image interop symbols.

| Bridge prefix | Suffixes | Julia implementation and regression |
| --- | --- | --- |
| Shared 2D | `target_extent`, `box_blur_radius` | Live `target_extent` and the 24-pixel filter profiles exercise size and radius admission on [OpenGL](../test/desktop_images.jl) and [Vulkan](../test/vulkan_queue.jl). |
| Shared 2D | `open`, `open_raster` | `make_surface` validates device selection. `render` runs initial source admission and owns startup cleanup. The [desktop](../test/desktop_images.jl) and [queue](../test/vulkan_queue.jl) suites open an unavailable device and use a valid device afterward. |
| Shared 2D | `submit`, `submit_raster`, `submit_latest` | Prepared frame submissions share `request_frame!` and an owner-thread staging gate. The [desktop](../test/desktop_images.jl) and [queue](../test/vulkan_queue.jl) tests supersede work during provider I/O and compare the previous pixels. |
| Shared 2D | `wait`, `abandon` | `wait`, `completed` and `cancel!` consume actual GL and Vulkan fences. Both suites inject timeout and verify publication and cancellation. |
| Shared 2D | `pixels`, `stats`, `close` | `readback` copies published pixels. `statistics` reports the completed revision, pending state, and cumulative and committed transfer counts. Tests close pending draws, check closed-surface errors and reopen on the same device. |
| Shared 2D | `raster_stats`, `page_cache_slots` | `raster_statistics`, `page_cache_statistics` and byte diagnostics expose page allocation and reuse. Tests evict inactive pages under separate byte and slot limits and preserve the active publication through a failed or cancelled draw. |
| `vetra_vector_` | `open_window`, `draw_window`, `window_stats` | `window_surface`, `draw_window!` and `window_statistics` exercise EGL thread ownership, host bindings, resize, refresh and cleanup. [EGL checks](../test/egl_window.jl) |
| `vetra_vulkan_` | `open_wayland`, `present`, `window_stats` | `window_surface`, `present!` and `window_statistics` manage a native swapchain on a borrowed window. [Vulkan window checks](../test/vulkan_window.jl) |
| `vetra_vulkan_` | `stream_capacity`, `layer_stream_capacity`, `open_stream` | `QueueBackend(source_pool=...)` admits the flat and layered profiles and reports their active and physical page limits. The [Vulkan queue suite](../test/vulkan_queue.jl) checks both profiles at capacity. |
| `vetra_vulkan_` | `begin_stream`, `stream_pages`, `finish_stream`, `abort_stream`, `combined_source_capacity`, `finish_stream_combined` | The owned queue stages bounded resident-only, combined and split uploads. The [Vulkan queue suite](../test/vulkan_queue.jl) checks a partial-upload failure, inactive page reuse and cancellation. |
| `vetra_vulkan_` | `upload_staging`, `diagnostics` | Three- and four-word staging records, `allocation_statistics` and `transfer_statistics` cover mapped capacity, transfer waits, copies and timing. [Vulkan queue checks](../test/vulkan_queue.jl) |
| `vetra_vulkan_scene_` | `open`, `open_configured`, `submit`, `finish`, `read`, `pick`, `stats`, `close`, `present`, `window_stats` | `SceneVulkan` uses the owned queue for indexed geometry, overlays, color, depth, IDs and window presentation. [Scene checks](../test/vulkan_scene.jl) · [Window checks](../test/vulkan_window.jl) |
| `vetra_wl_` | `open`, `present`, `detach`, `stats`, `capture`, `close` | The packaged Wayland client and `ShmPresenter` own shared-memory buffers, with live release, capture and detach checks. [Wayland checks](../test/wayland.jl) |
| `vtr_` | `abi_version`, `descriptor_size`, `opencv_version`, `borrow`, `release`, `describe`, `invert`, `rgb_to_bgr`, `opencv_gray`, `submit`, `wait`, `job_release`, `cancel` | `NativeInterop` retains the explicit ABI and job lifecycle. Packaged OpenCV covers scoped matrix and pixel leases and image operations. [Native interop](../src/native_api.jl) · [Packaged OpenCV checks](../test/storage.jl) · [Custom bridge checks](../test/opencv_bridge.jl) |

The headless [native interop tests](../test/native_interop.jl) exercise the
same C signatures during the core Julia suite. They check padded rows and
selected pixel offsets, output ownership after a borrow closes, cancellation,
and cleanup after native errors or malformed descriptors and handles. The custom
OpenCV test also exercises an actual native worker and finalizer ordering.
