"""
    drawing(callback; size)::Frame

Build a semantic drawing and return its immutable frame.

Use a do block to receive an active edit with the requested logical `(width, height)`.
Callback and validation errors propagate before publication. External raster
references retain their existing provider lifetime.

# Examples

```jldoctest
julia> using Vellum

julia> frame = drawing(size=(32, 24)) do edit
           rectangle!(edit, 2, 3, 10, 8; fill=Solid(1, 0, 0))
       end;

julia> frame.size
(32.0, 24.0)
```
"""
function drawing(callback; size)
    canvas = Canvas(; size)
    transaction!(callback, canvas)
    return snapshot(canvas)
end

"""
    resource!(edit::CanvasEdit, source::ImageStorage.AbstractImageProvider; budget_bytes=typemax(Int))

Snapshot a pixel provider as a portable image resource and return its reference.
Read the source through a temporary lease, honoring row and pixel strides, and
convert to dense, top-left premultiplied sRGB RGBA8. `budget_bytes` bounds the
conversion and provider staging in bytes. The frame owns a separate immutable
copy. The lease and staging buffer are released when conversion or publication
fails. An inactive edit raises `ModelError` and provider errors propagate.
"""
function resource!(edit::CanvasEdit, source::ImageStorage.AbstractImageProvider; budget_bytes=typemax(Int))
    active_edit(edit)
    converted = ImageStorage.convert_buffer(source;format=:rgba8,alpha=:premultiplied,
                                            color_space=:srgb,budget_bytes)
    buffer = converted.buffer
    try
        metadata = ImageStorage.image_metadata(buffer)
        return resource!(edit, Image(metadata.width,metadata.height,buffer.owner.bytes))
    finally
        close(buffer)
    end
end

"""
    rectangle!(edit::CanvasEdit, x::Real, y::Real, width::Real, height::Real; fill)::UInt64

Draw a filled rectangle and return its retained node ID.

Use finite logical coordinates, nonnegative dimensions, and a paint such
as `Solid` or `LinearGradient`. The fill is scoped to this rectangle.
The state callback lowers the path into the edit with its current transform,
clip, opacity, and blend. Invalid geometry,
closed edits, and edits owned by another Julia task raise `ModelError`.

    rectangle!(edit, 1, 2, 5, 4; fill=Solid(0, 0, 1))
"""
function rectangle!(edit::CanvasEdit, x::Real, y::Real, width::Real, height::Real; fill)
    return with_state(edit; fill) do scoped
        lower!(scoped, rectangle_path(x, y, width, height); mode=:fill)
    end
end

"""
    _DrawingOmitted

Marker type for an option that the caller omitted.
"""
struct _DrawingOmitted end

"""
    _DRAWING_OMITTED

Shared marker that distinguishes omitted drawing keywords from explicit values.
"""
const _DRAWING_OMITTED = _DrawingOmitted()

"""
    _drawing_native_backend(target, device)

Resolve a validated one-shot target to its provider configuration. Forward the
device selector to the provider and let device-selection errors propagate.
"""
function _drawing_native_backend(target, device)
    target === :opengl && return OpenGLBackend.default_backend(device)
    return VulkanBackend.default_backend(device; queue=target === :vulkan_queue)
end

"""
    rasterize(frame::Frame; target=:cpu, device, size=frame.size, hinting=nothing, policy=RenderPolicy())::Image
    rasterize(frame::Frame; backend, size=frame.size, hinting=nothing, policy=RenderPolicy())::Image

Render a frame and return its own premultiplied RGBA image.

Set `size` to physical `(width, height)` in integer pixels. The default
creates and closes a temporary CPU renderer. Supply a `device` only for
`target=:opengl`, `:vulkan` or `:vulkan_queue`. The first-party offscreen OpenGL provider
uses the X11 display's OpenGL device. Symbolic device selectors check its
vendor and exact PCI matches require a driver with GLX_MESA_query_renderer.
On Linux with a display, Vulkan defaults to GTK 4.14+. On FreeBSD, on Windows,
on Linux without a display, or with an explicit vendor or ID pair, Vellum uses its
owned Vulkan compute queue. Select `:vulkan_queue` explicitly to use
the same provider with a display attached. Install VulkanCore and Shaderc_jll in the application project.
For the legacy native bridge adapters, `device=:auto`
requires exactly one visible PCI DRM render node. `:amd`, `:intel`, and
`:nvidia` require exactly one matching node; `(vendor, product)` selects
nonzero 16-bit PCI IDs directly, including devices without a public DRM node.
For several visible GPUs, choose a unique vendor or an exact PCI pair.
The installed driver determines reachability and capabilities.

Set `VELLUM_OPENGL_LIBRARY` or `VELLUM_VULKAN_LIBRARY` to select a compatible
native bridge. Native library loading starts with a native request.
For advanced configuration, pass an existing `backend` on its owning thread.
The caller owns that backend. Combining it with `target` or `device` raises
`ArgumentError`.
Browser output uses `savehtml`. Invalid choices and rendering errors propagate.

Pass a reusable [`TextHinting`](@ref) session to fit supported captured
outline text to the requested physical size on Linux amd64 and arm64, and FreeBSD amd64. Fitting
errors propagate before opening a render surface.

The desktop GLX and GTK providers accept an explicit rasterization policy
for device precision errors. Set both its raster resolution and byte budget.

    image = rasterize(frame; size=(640, 480))
"""
function rasterize(frame::Frame; backend=nothing, target=_DRAWING_OMITTED, device=_DRAWING_OMITTED,
                   size=frame.size, hinting::Union{Nothing,TextHinting}=nothing, policy::RenderPolicy=RenderPolicy())
    backend !== nothing && (target !== _DRAWING_OMITTED || device !== _DRAWING_OMITTED) &&
        throw(ArgumentError("backend conflicts with target or device"))
    if backend === nothing
        choice = target === _DRAWING_OMITTED ? :cpu : target
        choice isa Symbol && choice in (:cpu, :opengl, :vulkan, :vulkan_queue) ||
            throw(ArgumentError("expected :cpu, :opengl, :vulkan or :vulkan_queue"))
        if choice === :cpu
            device === _DRAWING_OMITTED || throw(ArgumentError("CPU target does not accept device"))
            renderer = CPUBackend.Renderer()
            try
                return rasterize(frame; backend=renderer, size, hinting, policy)
            finally
                close(renderer)
            end
        end
        native = _drawing_native_backend(choice, device === _DRAWING_OMITTED ? :auto : device)
        return rasterize(frame; backend=native, size, hinting, policy)
    end
    backend isa Backend || throw(ArgumentError("expected a drawing Backend, got $(typeof(backend))"))
    frame = hinting === nothing ? frame : hinted_frame(frame; size, hinting)
    surface = render(frame; backend, size, policy)
    try
        return _take_raster_image(surface)
    finally
        close(surface)
    end
end

"""
    savepng(path::AbstractString, frame::Frame; target=:cpu, device, size=frame.size, hinting=nothing, policy=RenderPolicy())::String
    savepng(path::AbstractString, frame::Frame; backend, size=frame.size, hinting=nothing, policy=RenderPolicy())::String

Render a frame, write it as PNG, and return the output path.

Use the physical size and backend options of [`rasterize`](@ref).
Existing output is preserved when rendering or encoding fails.
Rendering, codec, and filesystem errors propagate.
"""
function savepng(path::AbstractString, frame::Frame; backend=nothing, target=_DRAWING_OMITTED,
                 device=_DRAWING_OMITTED, size=frame.size, hinting::Union{Nothing,TextHinting}=nothing,
                 policy::RenderPolicy=RenderPolicy())
    return savepng(path, rasterize(frame; backend, target, device, size, hinting, policy))
end

"""
    savepng(path::AbstractString, image::Image)::String

Write a premultiplied RGBA image as PNG and return the output path.

The codec publishes the completed file by renaming a temporary file in
the destination directory. Codec and filesystem errors propagate.
"""
function savepng(path::AbstractString, image::Image)
    ImageCodecs.write_image(path, image; format=:png)
    return String(path)
end

"""
    circle_path(cx, cy, radius) -> PathData

Create a closed circle from four cubic Bézier segments in logical coordinates.
The radius must be finite and nonnegative. The cubic approximation has a maximum
radial error of approximately 0.000273 times the radius.
"""
function circle_path(cx::Real,cy::Real,radius::Real)
    x,y,r = logical(cx),logical(cy),nonnegative(radius)
    k = 4*(sqrt(2.0)-1)/3
    kr = k*r
    xr, yr = logical(x+r), logical(y+r)
    xmr, ymr = logical(x-r), logical(y-r)
    xkr, xmk = logical(x+kr), logical(x-kr)
    ykr, ymk = logical(y+kr), logical(y-kr)
    return _freeze_path_data(PathCommand[
        PathCommand(1,(xr,y),_ZERO_POINT,_ZERO_POINT),
        PathCommand(4,(xr,ykr),(xkr,yr),(x,yr)),
        PathCommand(4,(xmk,yr),(xmr,ykr),(xmr,y)),
        PathCommand(4,(xmr,ymk),(xmk,ymr),(x,ymr)),
        PathCommand(4,(xkr,ymr),(xr,ymk),(xr,y)),
        PathCommand(5,_ZERO_POINT,_ZERO_POINT,_ZERO_POINT),
    ]; validate=false)
end

"""
    line_path(x1, y1, x2, y2) -> PathData

Create an open line segment in logical coordinates.
"""
function line_path(x1::Real,y1::Real,x2::Real,y2::Real)
    p1 = (logical(x1),logical(y1))
    p2 = (logical(x2),logical(y2))
    return _freeze_path_data(PathCommand[
        PathCommand(1,p1,_ZERO_POINT,_ZERO_POINT),
        PathCommand(2,p2,_ZERO_POINT,_ZERO_POINT),
    ]; validate=false)
end

"""
    rounded_rect_path(x, y, width, height, radius) -> PathData

Create a closed rounded rectangle with uniform corner radius, clamped to half
of each dimension. Dimensions and radius must be finite and nonnegative. Corners
use the same cubic approximation as `circle_path`.
"""
function rounded_rect_path(x::Real,y::Real,width::Real,height::Real,radius::Real)
    x,y,w,h,r = logical(x),logical(y),nonnegative(width),nonnegative(height),nonnegative(radius)
    r = min(r,w/2,h/2)
    k = 4*(sqrt(2.0)-1)/3
    kr = k*r
    xw, yh = logical(x+w), logical(y+h)
    xr, xwr = logical(x+r), logical(x+w-r)
    yr, yhr = logical(y+r), logical(y+h-r)
    return _freeze_path_data(PathCommand[
        PathCommand(1,(xr,y),_ZERO_POINT,_ZERO_POINT),
        PathCommand(2,(xwr,y),_ZERO_POINT,_ZERO_POINT),
        PathCommand(4,(logical(xwr+kr),y),(xw,logical(yr-kr)),(xw,yr)),
        PathCommand(2,(xw,yhr),_ZERO_POINT,_ZERO_POINT),
        PathCommand(4,(xw,logical(yhr+kr)),(logical(xwr+kr),yh),(xwr,yh)),
        PathCommand(2,(xr,yh),_ZERO_POINT,_ZERO_POINT),
        PathCommand(4,(logical(xr-kr),yh),(x,logical(yhr+kr)),(x,yhr)),
        PathCommand(2,(x,yr),_ZERO_POINT,_ZERO_POINT),
        PathCommand(4,(x,logical(yr-kr)),(logical(xr-kr),y),(xr,y)),
        PathCommand(5,_ZERO_POINT,_ZERO_POINT,_ZERO_POINT),
    ]; validate=false)
end

"""
    circle!(edit::CanvasEdit, cx, cy, radius; fill) -> UInt64

Draw a filled circle and return its retained node ID. The paint is scoped to
this operation; the current transform, clip, opacity and blend still apply.
Use `circle_path` with `replace_node!` to replace its geometry.
"""
function circle!(edit::CanvasEdit,cx::Real,cy::Real,radius::Real;fill)
    with_state(edit;fill) do e
        lower!(e,circle_path(cx,cy,radius))
    end
end

"""
    line!(edit::CanvasEdit, x1, y1, x2, y2; stroke, width=1) -> UInt64

Draw an open stroked segment. Paint and stroke width are scoped to the line;
its cap, join, dashes and other state remain as configured on the edit.
"""
function line!(edit::CanvasEdit,x1::Real,y1::Real,x2::Real,y2::Real;stroke,width::Real=1)
    active_edit(edit)
    style = edit.state.stroke_style
    scoped_style = StrokeStyle(;width,cap=style.cap,join=style.join,miter_limit=style.miter_limit,
                               dashes=style.dashes,dash_offset=style.dash_offset)
    with_state(edit;stroke,stroke_style=scoped_style) do e
        lower!(e,line_path(x1,y1,x2,y2);mode=:stroke)
    end
end

"""
    rounded_rect!(edit::CanvasEdit, x, y, width, height, radius; fill) -> UInt64

Draw a filled rounded rectangle with a uniform radius and scoped paint. See
`rounded_rect_path` for geometry and radius rules.
"""
function roundedRect(edit::CanvasEdit,x::Real,y::Real,width::Real,height::Real,radius::Real;fill)
    with_state(edit;fill) do e
        lower!(e,rounded_rect_path(x,y,width,height,radius))
    end
end

"""Freeze an immediate mutable path as portable absolute Bézier commands.

Relative, smooth and axis-aligned commands are normalized. Elliptical arcs
use cubic approximations in segments of at most 90 degrees, matching PDF
export's existing conversion. The returned path does not alias the source.
"""
function portable_path(path::Path)
    commands = copy(path.commands)
    i = 1
    first_command = true
    while i <= length(commands)
        tag = commands[i]
        isfinite(tag) && isinteger(tag) && 0 <= tag <= 18 || model_error(:invalid_input,"invalid mutable path command")
        kind = PathCommandKind(Int(tag))
        first_command && !(kind in (Move,RMove)) && model_error(:invalid_input,"path must start with move")
        count = parameterCount(kind)
        i+count <= length(commands) || model_error(:invalid_input,"truncated mutable path command")
        all(isfinite,@view commands[i+1:i+count]) || model_error(:invalid_input,"nonfinite mutable path coordinate")
        if kind in (Arc,RArc)
            commands[i+4] in (0f0,1f0) && commands[i+5] in (0f0,1f0) || model_error(:invalid_input,"invalid arc flags")
        end
        i += count+1
        first_command = false
    end
    normalized = _affinePath(Path(commands,path.start,path.at),mat3()).commands
    result = PathCommand[]
    i = 1
    while i <= length(normalized)
        kind = PathCommandKind(Int(normalized[i])); count = parameterCount(kind)
        if kind === Move || kind === LineTo
            op = kind === Move ? Int32(1) : Int32(2)
            push!(result, PathCommand(op, (logical(normalized[i+1]), logical(normalized[i+2])), _ZERO_POINT, _ZERO_POINT))
        elseif kind === Quad
            push!(result, PathCommand(3, (logical(normalized[i+1]), logical(normalized[i+2])),
                                         (logical(normalized[i+3]), logical(normalized[i+4])), _ZERO_POINT))
        elseif kind === Cubic
            push!(result, PathCommand(4, (logical(normalized[i+1]), logical(normalized[i+2])),
                                         (logical(normalized[i+3]), logical(normalized[i+4])),
                                         (logical(normalized[i+5]), logical(normalized[i+6]))))
        elseif kind === Close
            push!(result, PathCommand(5, _ZERO_POINT, _ZERO_POINT, _ZERO_POINT))
        else
            model_error(:invalid_input,"failed to normalize mutable path")
        end
        i += count+1
    end
    return _freeze_path_data(result; validate=false)
end

"""Lower a copy of a mutable immediate `Path` to portable geometry.

Use `draw(edit,path;mode=:fill)` or `mode=:stroke`; subsequent mutations to
`path` cannot change published frames. Arcs are approximated by cubic curves.
"""
function lower!(edit::CanvasEdit,path::Path;kwargs...)
    active_edit(edit)
    lower!(edit,portable_path(path);kwargs...)
end
