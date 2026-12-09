# Drawing and backend execution

## Draw your first frame

```julia
using Vellum
frame = drawing(size=(96, 48)) do edit
    rectangle!(edit, 0, 0, 96, 48; fill=Solid(1, 1, 1))
    with_group(edit; opacity=0.5) do group
        clip(group, rectangle_path(8, 8, 64, 24))
        rectangle!(group, 0, 0, 40, 40; fill=Solid(1, 0, 0))
        rectangle!(group, 24, 0, 40, 40; fill=Solid(1, 0, 0))
    end
end
savepng("drawing.png", frame)
savehtml("drawing.html", frame; target=:compare)
```

The frame stores drawing operations in order. The two opaque rectangles are composed inside an isolated group. The renderer applies the group's opacity once, so the overlap and the single-covered region have the same color. A clip captures its transform when you create it. Coordinates start at the top left and increase right and down. `size=(width, height)` selects the physical pixel extent when rasterizing. Index the returned Julia image by one-based row and column.

## Paths, text and images

Use `PathData` to describe lines and curves, then `draw(edit, path; mode=:fill)` or `mode=:stroke`. A fill can use nonzero or even-odd winding. Set a transform with `configure!`, or scope it inside `with_state`. Shapes use logical coordinates. Rendering to a different physical size scales them with the frame. A provider that advertises `:path_precision_1_256px` promises a maximum precision loss of 1/256 physical pixel per axis when narrowing path coordinates.

`circle!(edit, cx, cy, radius; fill)`, `line!(edit, x1, y1, x2, y2; stroke, width=1)` and `rounded_rect!(edit, x, y, width, height, radius; fill)` each return a node ID. The current transform, clipping and opacity apply to the shape. To change a circle's geometry in another transaction, use `Vellum.replace_node!(edit, id, circle_path(cx, cy, radius))` under the desired drawing state. You can also pass a mutable `Path` to `Vellum.draw(edit, path)`. The frame takes an immutable copy, converting elliptical arcs to cubic segments. [Shape and snapshot checks](../../test/retained_shapes.jl)

For a caption that travels with a PNG or HTML drawing, add `HarfBuzz_jll` to your Julia project, register a font and capture the text at its baseline. The font below ships with the checkout. Open either output to see the same word.

```julia
using Vellum
file = joinpath(pkgdir(Vellum), "test", "fixtures", "LiberationSans-Regular.ttf")
caption = drawing(size=(144, 40)) do edit
    font = resource!(edit, :font, FontData("Liberation Sans", read(file)))
    with_state(edit; font, font_size=20, fill=Solid(0.1, 0.1, 0.1)) do text
        Vellum.capture_text!(text, "Departures", (8, 28))
    end
end
savepng("departures.png", caption)
savehtml("departures.html", caption; target=:webgl2)
```

Capture retains positioned glyphs and their exact font revisions. Use `draw_text!` for deferred shaping when your renderer can shape the run during replay. For images, pass an `Image` or a `Vellum.ImageStorage` provider to `resource!` and pass the returned reference to `draw_image!`. A strided buffer is copied according to its layout. The immutable frame can outlive the source buffer.

When shaping with a declared font fallback chain, a space uses the preceding face if that face supplies the glyph. A separator without that glyph uses the declared order. A hard line break or new text span resets the choice to the primary face.

Dense image snapshots use premultiplied sRGB RGBA8. With half-opacity red, the red and alpha bytes are both about 128. `Solid` accepts straight, normalized color channels. A backend must advertise support for operations that require a different color space. Nearest sampling selects the source texel. Linear sampling interpolates premultiplied channels and clamps at the source rectangle.

### Fit captured text for a display

On Linux amd64 and arm64, and FreeBSD amd64, `TextHinting` fits each captured run using its selected face. Pass `hinting=TextHinting(mode=:light)` to `rasterize` or `savepng` for grayscale antialiasing. For another renderer, prepare `hinted_frame(frame; size, hinting)` for that surface's physical pixel size and replay the resulting paths. Refit the original frame when the size changes.

For LCD antialiasing, capture solid, axis-aligned text in a separate frame and call `rasterize_lcd(text, background; geometry=:rgb)`. Use the physical stripe order of the final display. The four choices are `:rgb`, `:bgr`, `:vrgb`, and `:vbgr`. The background must be an opaque sRGB `Image`, for example the result of rasterizing the rest of the scene. The result is a new image with the same dimensions as the background. Present it pixel-for-pixel at the intended orientation and use grayscale when the display geometry is unknown. [Text qualification](Testing.md#check-fitted-grayscale-and-opaque-lcd-text)

## Portable frame contract

| Operation | Immediate `Context` | `Canvas` and immutable `Frame` |
| --- | --- | --- |
| Coordinates | Drawing coordinates start at the top-left pixel edge, with positive x to the right and positive y down. Path and transform coordinates use Float32. An `Image` is indexed by one-based `[row, column]`. | The same axes apply in logical units. Geometry and transforms use Float64. Replay maps the whole logical extent to the chosen physical width and height. |
| State and transforms | Draw calls use the current style and transform. Transform composition applies the right operand first. A clip is rasterized with the transform in effect when it is added. Subsequent clips intersect it, and `restore` restores the saved clip and transform. | Each operation captures the drawing state in effect when it is authored. Composition has the same order. A clip captures its own transform and winding rule and intersects the other clips on that operation. |
| Fill and opacity | `NonZero` fills when the signed winding count is nonzero. `EvenOdd` fills when the crossing count is odd. `saveLayer` starts a transparent target that `restore` composites back under its clip. `globalAlpha` applies to each fill, stroke, image or text draw through a temporary layer when the value differs from one. | `:nonzero` and `:evenodd` use the same fill rules. An isolated group composites its children on a transparent target in order, then applies the group opacity once to the completed result. Overlapping children therefore share a single group-opacity application. |
| Color | A `ColorRGBA` paint has straight byte channels. Rendering multiplies RGB by alpha for the premultiplied `ColorRGBX` bytes stored in the image. With zero alpha, conversion from straight color produces transparent black. | `Color` stores straight normalized channels and defaults to sRGB. `:linear_srgb` is an explicit declaration that requires backend support. Dense snapshots of `Image` store premultiplied sRGB RGBA8. `ImageStorage` can convert declared linear sRGB buffers to sRGB explicitly. Source-over composition combines premultiplied samples. |
| Image sampling | `drawImage` maps source pixel edges to the destination rectangle. Integer-aligned copies can blit directly. Smooth sampling uses bilinear weights around texel centers and transparent samples outside the image. | `draw_image!` uses a zero-based source rectangle in texel-edge coordinates and a destination rectangle in logical coordinates. `:nearest` selects a texel. `:linear` interpolates premultiplied texels at their centers and clamps the footprint to the source region. |
| Text positions | Text uses the current alignment, font size and baseline. The default is the alphabetic baseline. Positions are in drawing coordinates prior to the current transform. | A text run has a logical origin with alphabetic baseline placement by default. Captured glyphs retain font revisions, glyph IDs, positional offsets from that origin, and zero-based UTF-8 byte clusters. The drawing transform and physical scale apply during replay. |

`Context(image)` writes into the supplied image. Read or edit its pixels directly between draws. If a layer is open, its pending drawing reaches the parent target when restored. For retained drawing, `transaction!` publishes an edit to the canvas, `snapshot` captures that revision, and later canvas edits leave the frame unchanged. Rendering that frame produces an owned surface or a detached CPU image through the explicit readback API below.

### Device coordinate precision

The GLX and GTK renderers check Float32 placement at the actual physical target size. Path vertices, captured clip vertices, and glyph outlines can move by at most 1/256 pixel per axis during narrowing. For an image, the same per-axis limit covers the entire crop-local rectangle and includes a conservative allowance for Float32 affine arithmetic. For a gradient, each stop line can move by at most 1/256 pixel along the original gradient axis over the viewport. The checks cover placement. Raster coverage and color still depend on the renderer's sampling.

The default policy raises `CapabilityError` on the rejected node and preserves the last published frame. Pass `RenderPolicy(:allow_rasterization; raster_size=(width, height), byte_budget=bytes)` to `render`, `submit!`, `rasterize` or `savepng` to opt in on GLX and GTK. The fallback renders the whole frame in stacking order, then places the bitmap with nearest sampling. The budget covers the bitmap, its immutable copy, upload and texture, plus CPU pixel scratch and bounded provider buffers when needed. The renderer raises a resource-limit error before making the fallback bitmap if the budget is insufficient.

## Own a surface and read its pixels

```julia
renderer = CPUBackend.Renderer()
try
    surface = render(frame; backend=renderer)
    try
        image = readback(surface)
        @assert image[16, 16] == image[16, 32]
    finally
        close(surface)
    end
finally
    close(renderer)
end
```

`prepare` checks frame requirements against backend capabilities and retains resources for execution. `render` prepares the frame and executes it into a fresh surface. The caller owns that surface. `readback` makes a detached CPU image, and `rasterize` combines these steps for a one-shot image. Pass a backend object to use your own provider. Implement `capabilities`, `make_surface`, `execute!` and `readback`. A provider with native handles also implements `close` for its surface. For presentation, keep the pixels on the device and pass completed work to the platform presenter according to its ownership and thread requirements.

## Draw an indexed 3D scene on Vulkan

Install `VellumScene3D` from `packages/VellumScene3D` alongside Vellum, and add `VulkanCore` and `Shaderc_jll` for the Vulkan renderer. `Scene` references immutable mesh, material and camera resources. Configure `faces` up to 512 and choose a physical target up to 384 × 384 pixels. The queue projects and clips indexed faces on the device and publishes the color, depth and object IDs when the fence completes.

`wait(ticket; timeout=seconds)` sets the wait budget for an owned Vulkan scene. The default is one second. A timeout keeps the ticket pending so the caller can wait again or cancel the candidate.

```julia
using Vellum
import VellumScene3D as Scenes

renderer = Scenes.SceneVulkan()
surface = make_surface(renderer, (320, 200))
try
    ticket = wait(submit!(renderer, surface, scene))
    hit = Scenes.pick(ticket, 160, 100)
    image = Scenes.detached_image(ticket)
finally
    close(surface)
end
```

Picking uses zero-based physical coordinates and returns an object ID and positive camera-space depth. Background and fully masked pixels return `nothing`. Pass `overlay=Scenes.SceneOverlay(mask, annotations)` to compose a viewport mask and premultiplied labels. Labels leave the underlying pick visible. For a live GLFW window opened with `client_api=:none`, use `Scenes.window_surface(renderer, size, window)` and `present!` to offer the color plane without copying it to Julia. The host owns event dispatch. Close the target before destroying its window.

During the Vellum 0.1 series, `Vellum.Scene3D` loads the same renderer on demand. Installing and loading `VellumScene3D` selects its implementation for both interfaces. Shared scene, target and ticket types let existing scenes and pending submissions cross that boundary. `Scenes.SceneCPU()` supports the same indexed scene without a graphics driver. The surface-plot workshop uses the optional package when its consumer project includes it.

For a per-pixel color effect, write one typed Julia function with `Scenes.@scene_effect`. Pass it as `effect=paint` to `make_surface` and update its four parameters with `Scenes.set_effect_params!`. Switching between `Scenes.SceneCPU()` and the owned `Scenes.SceneVulkan()` keeps the scene and effect declaration the same. An advanced effect can supply a Vulkan GLSL function and an explicit Julia CPU variant. The existing `Scenes.shade_image(f, ticket)` host callback still reconstructs world positions from completed depth and ID planes and reads those planes back on Vulkan. [Effect contract and raw variant](Scene-effects.md) · [Editable crystal workshop](../../tutorials/mesh_paint.ipynb) · [Scene kernels](../../packages/VellumScene3D/src/face_kernel.jl)

## Draw into a window your application owns

On Linux, a GTK 4.14+ host can give Vellum exclusive drawing access to a live `GdkSurface*` on Wayland or X11. The host creates the toplevel and dispatches GTK events on its main thread. Pass its pointer when constructing the presenter. Select `:opengl` or `:vulkan` at this one call site.

```julia
presenter = GdkPresenter(window_pointer; target=:vulkan)
present!(presenter, frame)
```

Call `present!` again when your model produces a new frame. Updates before the next display tick coalesce. GDK requests a redraw when the window is shown, exposed or resized. Vellum draws the latest frame directly to the window and reuses unchanged native nodes at the same extent. A hidden window retains its frame for the next redraw.

From an event handler after redraw, inspect `presentation_statistics(presenter)` for the submitted revision, logical window size, native renderer name and number of reused nodes. Close the presenter before the host destroys its surface. You can attach a new presenter to the same live window. The display device and compositor handle scanout. [GDK surface](https://docs.gtk.org/gdk4/class.Surface.html) · [GSK window rendering](https://docs.gtk.org/gsk4/method.Renderer.render.html)

If a draw fails on the GTK frame clock, the previous completed frame remains
published. `presentation_statistics(presenter)` and another offer of the same
frame report the captured error. Offer a different frame to retry drawing.

## Keep image tiles on the desktop GPU

Keep the surface open across edits. A desktop backend with a raster registry can draw an immutable tiled source. Set `tile_size=64` and `share_pages=true` on an owned revision to reuse unchanged tile identities. The renderer uploads each changed page and samples across page boundaries. The following example changes the right half from blue to green. Its second draw uploads 256 bytes.

```julia
using Vellum
tiles = Vellum.ImageTiles
registry = tiles.RasterRegistry(namespace=17, source_bytes=65536,
                               max_assets=2, max_revisions=4, max_leases=16)
provider = Vellum.OpenGLBackend   # Vellum.VulkanBackend uses the same drawing code
backend = provider.DesktopBackend(raster_registry=registry)
surface = make_surface(backend, (256, 32))
page(r, g, b) = tiles.RgbaTile(64, 1, repeat(UInt8[r, g, b, 255], 64))
left = page(255, 0, 0)
try
    for right in (page(0, 0, 255), page(0, 255, 0))
        source = tiles.OwnedTileRevision(128, 1, [((0, 0), left), ((1, 0), right)];
                                         tile_size=64, share_pages=true)
        descriptor, pin = tiles.publish_revision!(registry, source)
        try
            frame = drawing(size=(256, 32)) do e
                draw_image!(e, resource!(e, :image, descriptor), (0, 0, 256, 32))
            end
            plan = prepare(backend, frame)
            try
                execute!(backend, surface, plan)
            finally
                close(plan)
            end
            @show provider.statistics(surface).uploaded_bytes  # 512, then 768
            @show readback(surface)[16, 200]
        finally
            close(pin)
        end
    end
finally
    close(surface)
    close(registry)
end
```

On the desktop OpenGL backend, `token = submit!(backend, surface, frame)` queues one candidate and returns a GPU fence token. Readback still returns the previous completed frame. Call `completed(token)` to poll, `wait(token)` to wait up to one second, or `cancel!(token)` to drain and discard the candidate. Keep these operations on the surface's creating thread. The GSK Vulkan provider currently supports synchronous offscreen execution. Pass the same registry to `GdkPresenter(window_pointer; target=:vulkan, raster_registry=registry)` for event-driven window drawing.

`OpenGLBackend.DesktopBackend(source_cache_bytes=..., page_cache_slots=...)`
bounds the combined RGBA8 payload and tiled page count. The defaults are
256 MiB and 16,320 pages, with up to 8,160 active pages per frame. A reused
texture counts once. Inactive tiled pages stay available for later frames.
When the cache is full, OpenGL evicts the least recently drawn inactive
pages outside both frames' working sets. Tiled crop assembly has its
own 256 MiB scratch limit per draw. Ask `source_cache_statistics(surface)`
for published, inactive and pending bytes, `page_cache_statistics(surface)`
for the page counts, and `device_limits(surface)` for live render and texture
dimensions.

Solid fills and images support multiply compositing. Isolated groups apply
their blend and opacity when they are composited, and clear regions obey
the current transform and clips.

Use `with_group(edit; effect=BoxBlur(rx, ry))` for nested or overlapping box
filters, with up to 24 physical pixels of radius per axis. The renderer applies
horizontal and vertical uniform filters to premultiplied channels, and it
includes off-frame geometry where the filter reaches it. A 128 MiB limit
bounds the admitted padded layer and pass payload for one draw.

Call `OpenGLBackend.request_frame!(surface, frame)` from any Julia thread to
replace an older request. The surface owner calls `submit!(backend, surface, ticket)`,
which stages source pixels and returns the accepted draw's fence. A newer request
supersedes work still staging sources. Query `preparation_status(ticket)` from
any Julia thread. The owner can cancel an accepted draw before it publishes.

### Submit to an owned Vulkan queue

Use `rasterize(frame; target=:vulkan_queue)` to select Vellum's own Vulkan renderer with or without a display. It supports fills, strokes, captured text, clips, clears, gradients, isolated groups and dense or tiled image sampling. A frame can contain 4,096 draw/group records, eight group levels and up to 64 packed RGBA8 images of up to 4,096 pixels per side. The packet limit is 16 MiB and the two-bank source atlas has a 128 MiB budget. Vulkan can rasterize up to 4,096 pixels on each axis, subject to the device's dispatch and storage limits.

Apply `with_group(edit; effect=BoxBlur(3, 6))` to filter an isolated group on the GPU before compositing. Groups can nest or overlap. Radii use logical units and support up to 24 physical pixels per axis. Each unpublished output has a 128 MiB budget for pixels and filter scratch together. Select `VELLUM_TUTORIAL_RENDERER=vulkan_queue` with `VELLUM_TUTORIAL_HOST=wayland` or `x11` for the native dashboard and glass workshops.

Native GLFW windows use the physical framebuffer size for Vulkan rendering up to the 4,096-pixel limit on each axis. For larger windows, the GPU scales the rendered image to the full window while preserving its aspect ratio.

On a live queue, `VulkanBackend.device_limits(surface)` reports the selected
device's dispatch and storage limits. `allocation_statistics(surface)`
reports allocated buffer bytes and atlas, page and staging payloads.
`upload_staging_statistics(surface)` gives the mapped capacity, peak occupancy
and accepted source batches. `transfer_statistics(surface)` records cumulative
source copies, atlas relocations, completed standalone transfer waits, and separate
host enqueue and GPU timings. `page_cache_statistics(surface)` gives the active
and inactive page counts and their physical capacity. These queries do not wait
on a draw or copy pixels.

```julia
using Vellum
frame = drawing(size=(64, 48)) do edit
    rectangle!(edit, 8, 8, 32, 16; fill=Solid(0, 1, 0))
end
queue = Vellum.VulkanBackend.QueueBackend()
surface = make_surface(queue, frame.size)
try
    token = submit!(queue, surface, frame)
    wait(token)
    image = readback(surface)
    @assert image[12, 12] == rgbx(0, 255, 0, 255)
    @show Vellum.VulkanBackend.statistics(surface).gpu_ns
finally
    close(surface)
end
```

One draw can be pending per surface. Readback returns the previous published pixels until `wait` or `completed` observes the new fence. `wait(token; timeout=seconds)` sets the wait budget for an owned Vulkan submission. It defaults to one second. A timeout keeps the submission pending, so a caller can allow longer for cold shader compilation and wait again. `cancel!` discards the candidate while the GPU finishes safely. Pass `raster_registry=registry` to the backend to reuse immutable pages, including inactive cached pages. A failed source read leaves the completed drawing available.

The queue allocates up to 2 MiB of mapped source staging per surface. Resident draws skip transfers, small updates copy with the draw, and larger updates reuse that allocation after each transfer fence. `Vellum.VulkanBackend.statistics(surface)` reports active and cached pages, staging bytes, and separate counts for combined uploads and split transfers. `uploaded_bytes` includes transfers submitted for a candidate that later fails or is cancelled. `committed_upload_bytes` advances when a draw is published.

For larger working sets, pass `source_pool=:streamed_8k` or `source_pool=:streamed_layers` to `QueueBackend`. The pools allow 8,160 and 10,240 active 64 × 64 pages, respectively, and reserve 16,320 physical slots across two device buffers. The published and candidate active pages must fit together before any source reads begin. A failed or cancelled upload releases the inactive cache entries it overwrote. The device must support six storage-buffer bindings and a 128 MiB storage range per binding.

To replace an obsolete request, call `VulkanBackend.request_frame!(surface, frame)` from any Julia thread. The owner calls `submit!(queue, surface, ticket)` to stage the latest frame. A newer request supersedes queued work and stops a loading request between page reads or transfer batches. `submit!` returns `nothing` if the queue is busy or the request is withdrawn during staging. Once `submit!` returns a fence token, use that token to poll, wait or cancel the draw. Keep the requested source publication available until the owner can acquire its pins.

Vulkan owns the device, queue, completed device buffers and presentation images associated with a surface. `readback` returns a detached CPU image that can outlive the surface. The provider selects the device at surface creation. OpenGL uses the X11 display's GLX device for private offscreen targets and the host's EGL device for borrowed drawables. Vulkan can select an owned compute device or the display's GTK renderer. Explicit legacy bridge overrides are resolved by the providers before they select a native device.

### Present to a borrowed EGL drawable

With a desktop OpenGL context and its draw and read surfaces current in EGL,
create a window target with `Vellum.OpenGLBackend.window_surface(frame, backend; size=(240,120))`,
where `backend = Vellum.OpenGLBackend.DesktopBackend()`. The drawable must
permit a private OpenGL 3.3 core context. Vellum renders in that context and
restores the original binding and OpenGL state after each GPU call.
Presentation supports normalized RGB565, RGB(A)8 and RGB(A)10 framebuffers.

Use `submit!(backend, surface, frame)` and observe the fence to publish a new
frame. Call `Vellum.OpenGLBackend.draw_window!(surface, framebuffer_size)` to
fit the completed frame within the current physical dimensions. Swap with the
host after `:drawn`. A `:transition` status means the drawable extent has yet
to match the requested size. Let the host finish resizing and retry. Use
`refresh=true` after clearing or otherwise invalidating the back buffer.
`window_statistics` records completed back-buffer draws and their extents.
Keep all GPU calls on the creating thread with the original EGL binding, and
close the Vellum surface before destroying the host context or drawables.

### Present directly on X11 or Wayland

For a static panel, give the native event loop a mounted label. From the checkout
root, follow the UI package setup and add the GLFW and Vulkan providers to its
project. [Package setup](../../packages/README.md#run-examples-and-keep-the-output)

```sh
julia --project=@vellum-examples -e 'using Pkg; Pkg.add(["GLFW_jll","VulkanCore","Shaderc_jll"])'
```

```julia
using VellumUI
panel = mount(Label(:status, "Ready"); size=(240, 120))
try
    run_window(panel; title="Status", platform=:wayland, target=:vulkan_queue)
finally
    close(panel)
end
```

Use `platform=:x11` for X11 or `target=:cpu` to draw on the CPU. Resize or uncover
the window to request a fresh presentation. On a settled X11 or Wayland display
the host sleeps until an event or a scheduled deadline. Applications that own a
GPU surface can present a completed frame directly using the interfaces below.

For the lower-level calls below, set `host = Vellum.GLHost` after importing
`Vellum`. During the Vellum 0.1 series, `open_window`, `with_frame_window` and
`run_interactive` still resolve the default host when called without a
provider. For an explicit system library, pass its path to
`host.glfw_host(library=path)`. `VELLUM_GLFW_LIBRARY` also selects an override
for the default host. Use and close each window on its opening thread.
`host.with_window` keeps its callback on that thread across yields. An
explicit `:x11` or `:wayland` selection applies to that open. Later calls
with automatic platform selection let GLFW discover the available display.

`run_interactive(...; reduced_motion=true)` settles timed visual feedback
before drawing. Timers for drawings without custom visual feedback continue
to dispatch their authored actions. GLFW redraws the current frame when a
minimized window becomes usable again.

The Vulkan presenter keeps a device buffer for completed
frames, copies it to a device image, and blits it into an acquired FIFO swapchain
image. Passing a `before_swap` callback explicitly requests a CPU image for
inspection. With an existing GLFW window opened with `client_api=:none`,
borrow its native handles with `host.vulkan_window(window)` and pass them to
`Vellum.VulkanBackend.window_surface(frame,queue,native_window)`. Call
`present!(surface,host.framebuffer_size(window))` to offer each frame.

For other toolkits, wrap the borrowed handles with `Vellum.VulkanBackend.X11Window`
or `Vellum.VulkanBackend.WaylandWindow`. Close the Vellum surface before destroying
the window. On Linux, a Wayland toolkit that delegates integer buffer scaling can
pass `buffer_scale=2` to `present!` for a 2× display. A host with its own fractional
viewport manages its logical destination. A zero extent suspends presentation.
Dispatch host events before retrying a busy acquisition or an out-of-date window.
An out-of-date swapchain returns `:resize`. Retry with the current framebuffer extent. If the driver reports surface loss, close the Vellum surface and reopen it on a live host window. The previous completed offscreen frame can still be read before close. If the device is lost, close and recreate the Vellum target before submitting or reading again. CPU images already returned by `readback` remain usable. The host retains ownership of the window and its display connection throughout.

### Present directly on Win32

On Windows, the Vulkan host accepts `platform=:win32` with
GLFW 3.4 or later. For an existing Win32 toolkit window, wrap its `HWND` as
`Vellum.VulkanBackend.Win32Window(hwnd)` and pass it to `window_surface`.
Open, present and close the surface on the window's message thread. Dispatch
messages between retries, use the client extent in physical pixels and close
the Vulkan surface before the host destroys its window. The native Windows
driver and presentation checks are pending. [Qualification status](Testing.md#qualify-win32-vulkan)

## Paint a pressure-sensitive layer

Install `VellumBrushes` and Vellum in a consumer project. From the checkout
root, this runs the paint-layer example and writes `paint.png`.

```sh
julia --project=/tmp/vellum-paint -e 'using Pkg; Pkg.develop([PackageSpec(path=pwd()), PackageSpec(path="packages/VellumBrushes")])'
julia --project=/tmp/vellum-paint packages/VellumBrushes/examples/paint_layer.jl paint.png
```

The brush package owns stroke sampling, preview tiles and history. Call
`paint_revision(layer)` to capture immutable paint, then publish it with
`ImageTiles.publish_revision!`. Keep the returned pin until the last frame
using that revision finishes. To update a layer, publish to the same asset ID
and use `revise_resource!` to advance the canvas resource. Older pinned frames
can still render their original pixels.

During the Vellum 0.1 series, existing `Vellum.Brushes` calls load the same
operations on first use. The compatibility API and `VellumBrushes` share
`PaintLayer`, `RoundBrush` and `PointerSample` types, so existing layers can
pass to the new API during migration.

## Prepare a zoomed image viewport

Add `packages/VellumImagePreviews` to the application project with
`Pkg.develop(path="packages/VellumImagePreviews")` from the checkout root.
It owns the read-only region cache, image pyramid, zoom selection and
viewport worker. During the Vellum 0.1 series, the existing
`Vellum.ImageTiles` entry points load the same implementation on demand.

```julia
using Vellum, VellumImagePreviews

image = read_image("source.png")
storage = Vellum.ImageStorage
source = storage.wrap_buffer(image.data,
    storage.PixelDescriptor(image.width, image.height); owner=image)
try
    levels = VellumImagePreviews.pyramid(source; tile_size=32)
    if levels === source
        savepng("preview.png", image)
    else
        try
            w, h = min(image.width, 200), min(image.height, 200)
            view = view_request(levels, (0, 0, w, h); zoom=0.5)
            lease = prepare_region(levels, view)
            try
                width, height = view.region[3:4]
                bytes = UInt8[storage.read_channel(lease, y, x, c)
                    for y in 1:height for x in 1:width for c in 1:4]
                savepng("preview.png", Image(width, height, bytes))
            finally
                close(lease)
            end
        finally
            close(levels)
        end
    end
finally
    close(source)
end
```

For interactive zoom, create a `Previewer(levels)` when a pyramid is
returned. Call `request!` after the viewport changes and `take_ready!`
to collect completed pixels. Close each result after replay, then close the
worker before the pyramid. Use `Vellum.ImageTiles.visible_tiles` and the
raster revision API for core tile access and resource publication.

## Schedule a retained editor view

Application authors can mount controls and present the resulting panel directly. Type into the field and its greeting updates. The HTML export chooses its renderer with `target`. For a snapshot of that same panel, call `Vellum.savepng("panel.png", panel)` or obtain its immutable frame with `Vellum.snapshot(panel)`. [UI tutorial](../../tutorials/ui_demo.jl)

```julia
using Vellum, VellumUI
panel = mount(TextField(:name;text="Ada"),Label(:greeting,(:name,),n->"Hello, $n"))
try
    Vellum.savehtml("panel.html",panel;target=:webgl2)
    Vellum.savepng("panel.png",panel)
finally
    close(panel)
end
```

Add `VellumCanvasViews` to the application project with
`Pkg.develop(path="packages/VellumCanvasViews")` from the checkout root.
On a GLFW host, create the view with
`VellumCanvasViews.CanvasView(canvas; rate_limit=60, wake=()->Vellum.GLHost.wake!(window))`.
Other hosts can supply a callback that posts their own event. Call the scheduler
once on mount. On each wake, consume `take_ready!(view)` for presentation, then
call `request_work!(view, now)` with elapsed monotonic seconds. Render a returned
ticket's immutable frame. A worker can call `complete!(view, ticket)` to wake the
host when its result is ready. If an edit made the ticket stale, the scheduler
frees the slot and signals the host to request the current revision.

After a model or selection edit, call `invalidate!(view)`. Several invalidations
before the host checks the view post one wake. After servicing the view, inspect
`next_work_time(view, now)`. A value in the future is the absolute time for one
timer. A value equal to `now` means work is due. When it returns `nothing`, the host
can disarm its timer and sleep until its next event. A 60 Hz rate limit therefore
costs zero scheduled frames while a static view is settled. Hosts that already
drive their own display cadence can continue to omit the `wake` keyword.

For example, a host can service the initial wake at time zero as follows. Pass the same monotonic clock, in seconds, on subsequent updates. Completing a ticket makes its matching frame available for presentation. [Scheduler and ticket tests](../../packages/VellumCanvasViews/test/runtests.jl)

```julia
import VellumCanvasViews as Views
panel = mount(TextField(:name))
try
    work = Views.request_work!(panel.view,0.0)
    image = Vellum.rasterize(work.frame)
    @assert Views.complete!(panel.view,work)
    @assert Views.take_ready!(panel.view) === work
    @assert isnothing(Views.next_work_time(panel.view,0.0))
finally
    close(panel)
end
```

Keep the selected node ID in the editor. Use it in a canvas transaction
to edit the node, and invalidate the view when selection changes.
The runnable example recolors the selected shape and exports the
completed frame. [Editor selection example](../../packages/VellumCanvasViews/examples/selection.jl)

```sh
julia --project=. packages/VellumCanvasViews/examples/selection.jl selected.png
```

During Vellum 0.1, calls through `Vellum.CanvasView` and the existing
scheduling functions load the same implementation. Views and tickets created
before loading the package can be used through the new API.

## Synchronize raster revisions

Add `VellumAssetSync` with
`Pkg.develop(path="packages/VellumAssetSync")` from the checkout root.
Create an `AssetService(store; session, namespaces)` on the publisher and
an `AssetClient(input, output; session)` on the receiver with the same
session ID. The application owns the streams and calls `serve_asset!` for
each request. Close both session objects and the streams on disconnect.

Export the raster on the publisher with `Wire.export_asset!`. Keep its
publication alive while the receiver imports that exact binding through
`VellumAssetSync.import_asset!`. Import referenced revisions before decoding
a snapshot or applying a delta with the receiver's `Wire.RasterAssetResolver`.
Publish the returned snapshot only after validation succeeds. An older
snapshot retains its own raster revision until closed. Close the import pin
once the decoded snapshot has acquired its own lease.

During Vellum 0.1, the existing `Wire.AssetService` and `Wire.AssetClient`
entry points use the same session types and implementation. Snapshot, delta
and offline bundle codecs are available directly through `Wire`.

## Export a browser gallery

A single frame, canvas or snapshot exports directly with
`Vellum.savehtml("drawing.html", frame)`. For a scene selector or
pointer and keyboard controls, add the `VellumGallery` consumer package.
From the checkout root, run
`Pkg.develop(path="packages/VellumGallery")` in the application project.

```julia
using Vellum
import VellumGallery as Gallery

overview = drawing(size=(160, 80)) do edit
    rectangle!(edit, 8, 8, 144, 64; fill=Solid(0.20, 0.43, 0.66))
end
detail = drawing(size=(160, 80)) do edit
    rectangle!(edit, 24, 16, 112, 48; fill=Solid(0.73, 0.33, 0.24))
end
Gallery.savehtml("gallery.html", (;overview, detail); target=:compare)
```

The gallery owns selection, browser controls and timers. Vellum
compiles and replays the drawing with embedded Wasm and first-party
browser bindings. During the Vellum 0.1 series, an existing
`Vellum.savehtml` call with named scenes or an `InteractiveDrawing`
loads the same gallery host on demand.

## Lay out styled paragraphs

Add `packages/VellumParagraphs` to the application project with
`Pkg.develop(path="packages/VellumParagraphs")` from the checkout root.
For shaped text, also install `HarfBuzz_jll` or use the configured system
HarfBuzz provider. The paragraph package applies wrapping, alignment,
clipping and ellipsis to Vellum's positioned glyphs.

```julia
using Vellum
import VellumParagraphs as Paragraphs

font = read_font("test/fixtures/LiberationSans-Regular.ttf")
font.size = 16
paragraph = Paragraphs.new_paragraph("Office אבג with style", font;
    width=106, height=42, lineHeight=20, hAlign=CenterAlign)
layout = Paragraphs.layout_paragraph(paragraph)
image = new_image(130, 62)
Paragraphs.fill_paragraph!(Context(image), layout, 12, 10)
savepng("paragraph.png", image)
```

The existing `Vellum.layout_paragraph` and bounded `Vellum.typeset` entry
points load the same policy on demand during the Vellum 0.1 series. Both
APIs accept the same `Paragraph`, `ParagraphLayout` and `Arrangement` types.
Portable `draw_text!` and unbounded `typeset` keep their natural glyph
placement in core.

## Lease a region of CPU pixels

`Vellum.ImageStorage` wraps application-owned contiguous bytes. Declare the
pixel format, alpha convention and byte strides before sharing the allocation.
Use views or region leases when several consumers need pixels from the same
allocation.

```julia
using Vellum

S = Vellum.ImageStorage
bytes = zeros(UInt8, 24)
layout = S.PixelDescriptor(3, 2; format=:gray8, row_stride=12)
pixels = S.wrap_buffer(bytes, layout)
try
    before = S.storage_revision(pixels)
    S.with_pixels(pixels, (1, 1, 1, 1); access=:write) do lease
        S.write_channel!(lease, 0x80, 1, 1, 1)
    end
    @assert bytes[14] == 0x80
    @assert S.damage_since(pixels, before) == (14, 14)
finally
    close(pixels)
end
```

Regions use zero-based pixel coordinates. Channel access within a lease uses
one-based row, column and channel indices. A write lease publishes one
revision when it closes. Use `mark_modified!` after a coordinated external
write to record its region and get the assigned revision. Damage is reported
as an inclusive range of root byte indices. The current revision gives
`(0, 0)`. Revisions more than one step behind invalidate the entire allocation.

A packed read from padded storage requires `layout=:packed, copy_policy=:allow`.
The resulting lease owns its copy. Use `convert_buffer` when the application
needs an independently owned conversion or wants to supply a matte when
removing alpha.

## Process leased pixels with OpenCV

Install `OpenCV_jll` in the application project, or install OpenCV 4 from
ports on FreeBSD aarch64. During the Vellum 0.1 series, calls such as
`opencv_gray(buffer)` continue to choose the default provider. New code can
call `opencv_provider()` once and pass the resulting handle to each operation.

```julia
using Vellum

provider = opencv_provider()
pixels = Vellum.ImageStorage.allocate_buffer(4, 3; format=:bgr8, alpha=:none)
try
    opencv_invert!(pixels; roi=(1, 1, 2, 1), library=provider)
    gray = opencv_gray(pixels; library=provider)
    try
        @assert gray.report.copied_bytes == 12
    finally
        close(gray.buffer)
    end
finally
    close(pixels)
end
```

The ROI is zero-based. A buffer can have padded rows if its storage supplies
the full pitch for every row. `with_opencv` leases the selected pixels to the
callback's task. The view expires when the callback returns or throws. The
provider handle borrows resident libraries. Close the Gray8 output separately
from the source buffer. Applications using a custom native bridge can pass its
path or `Vellum.NativeInterop.NativeLibrary` through `library`.

Custom bridges that implement the job ABI can submit a BGR inversion with
`NativeInterop.submit_invert!(bridge, pixels, roi)`, where `bridge` is a
`NativeInterop.NativeLibrary` and `roi` uses zero-based coordinates.
The job holds an exclusive write lease on the borrowed region until
`wait(job)` or `close(job)` returns. Use `wait` to report native processing
errors. `NativeInterop.cancel!(job)` requests cancellation. Follow it with
`wait(job)` or `close(job)` to join the work and release its lease. If the
application closes the source first, the job keeps its storage alive through
completion.

## Register a format

`ImageCodecs.providers(registry)` reports availability, header inspection, still reads and writes, sequences, page inspection and reads, independent tile access, and supported encoded bit depths. `nothing` means a provider has left its bit depths unspecified. An empty tuple declares that it supports no depths. The registered operations and availability are reported separately because some providers can inspect headers while their optional decoder is absent.

Use `inspect_image(path; registry)` or `inspect_image(io; registry)` to identify a format from a bounded prefix and inspect its header. Auto-detection on IO requires seeking. Supply `format` explicitly for nonseekable streams when the chosen inspector can read sequentially. The registry charges header reads even when an inspector seeks back and reads the same bytes again. It applies encoded, pixel and decoded byte limits before invoking the whole-image decoder. Codec callbacks also receive those limits and must enforce them on their internal work.

Use `ImageCodecs.inspect_pages(path)` to inspect the directory chain of a multipage TIFF. The returned headers describe each page's encoded dimensions, channels, alpha and orientation. Use `ImageCodecs.read_page(path, index)` to decode one page by its one-based index. It reads that page's strips and returns an owned premultiplied RGBA8 buffer. Close the returned `DecodedImage` when finished. The generic still-image API reads the first page.

```julia
using Vellum
pages = ImageCodecs.inspect_pages("document.tiff")
page = ImageCodecs.read_page("document.tiff", length(pages))
try
    @show page.source.width page.source.height page.source.orientation
finally
    close(page)
end
```

TIFF page access supports classic little- and big-endian files with uncompressed or PackBits strips, 8- or 16-bit unsigned grayscale or RGB samples, and declared alpha. It assumes sRGB and rejects explicit color calibration, tiles, and unsupported compression or sample layouts. Header and page limits apply across directory traversal. Decoding also checks the encoded input extent, decoded dimensions, temporary strip storage and orientation copy against the codec limits. Both page APIs accept seekable IO and restore its original position.

With `libwebp_jll` added to the active project, WebP supports still and animated input. For animated GIF and WebP files, use `ImageCodecs.eachframe(io)` to get composited images in display order. Each frame carries a duration in seconds and a disposal rule. The sequence exposes the encoded loop count. The decoder enforces frame and decoded-byte limits across the sequence. The still-image decoding API returns the first frame. WebP encodes losslessly by default. Set an integer quality to encode lossy RGB with lossless alpha.

WebP normalizes EXIF orientation on still images and on each composited canvas. Inspection reports the encoded dimensions and orientation. Tagged WebP inspection on IO requires seeking past compressed chunks, and the decoded-byte budget includes the orientation copy. Untagged colors are interpreted as sRGB. Add `LittleCMS_jll` to the active project to decode embedded RGB ICC profiles. The decoder converts straight RGB to sRGB before premultiplying and preserves alpha. ICC inspection reports `:icc` as the encoded color space and charges the profile against the header budget. [WebP container specification](https://www.rfc-editor.org/rfc/rfc9649.html)

```julia
using Vellum
swatch = Image(2, 1)
swatch[1, 1] = rgbx(rgba(255, 32, 0, 128))
bytes = encode_webp(swatch)
@assert decode_webp(bytes).data == swatch.data
lossy = ImageCodecs.encode_image(swatch; format=:webp, quality=85).bytes
@assert decode_webp_dimensions(lossy) == (2, 1)
```

Supply a bounded signature probe to make a codec discoverable by the byte and stream decoding APIs. This example recognizes a six-byte swatch consisting of a two-byte signature followed by one straight-alpha RGBA pixel. Its decoder converts the color to Vellum's premultiplied representation.

```julia
C = ImageCodecs
registry = C.CodecRegistry()
probe = prefix -> prefix == UInt8[0x56, 0x31]
inspect_swatch = (io, limits, cancelled) -> begin
    limits.header_bytes >= 2 || throw(ArgumentError("swatch header exceeds the byte budget"))
    probe(read(io, 2)) || throw(ArgumentError("invalid swatch signature"))
    C.ImageHeader(1, 1, :swatch, :rgba, 8, :straight, :srgb, :declared, 1)
end
decode_swatch = (bytes, header, limits, cancelled) -> begin
    length(bytes) == 6 || throw(ArgumentError("expected one RGBA pixel"))
    image = Image(1, 1)
    image[1, 1] = rgbx(rgba(bytes[3:6]...))
    image
end
C.register_provider!(registry, C.CodecProvider(:example, :swatch, Returns(true),
    inspect_swatch, decode_swatch, nothing; probe, probe_bytes=2))
result = C.decode_image(UInt8[0x56, 0x31, 255, 0, 0, 255]; registry)
try
    @assert result.source.format == :swatch
finally
    close(result)
end
```

### Browser line quality

Vellum keeps drawing and hit testing in logical coordinates. The browser renderer uses a denser backing image for curves, strokes, glyph masks and translucent groups. For a 640 × 374 scene on a 2× display, the backing canvas is 2560 × 1496, which the browser composites into 1280 × 748 display pixels. Moving the window to a display with a different density refreshes the scene. Extra sampling stops at 8 megapixels or 8192 pixels per side, preserving at least the native display density. This costs up to four times as many backing pixels as rendering at native density alone.

Build the sound panel step by step in the [Liquid Glass framework lesson](../../tutorials/liquid_glass.jl) or [interactive Julia notebook](../../tutorials/liquid_glass.ipynb). The same controls handle keyboard, mouse and touch input on the browser canvas. Native windows reuse the Julia reducer and drawing.
