"""
    DESKTOP_SOURCE_CACHE_BYTES

Maximum source texture payload in bytes across published and pending OpenGL draws.
"""
const DESKTOP_SOURCE_CACHE_BYTES = 256 * 1024^2

"""
    DESKTOP_TILED_CROP_BYTES

Maximum transient RGBA8 crop payload in bytes assembled by one desktop draw.
"""
const DESKTOP_TILED_CROP_BYTES = 256 * 1024^2

"""
    DESKTOP_FILTER_BYTES

Combined padded frame, layer and pass payload limit in bytes for a filtered draw.
"""
const DESKTOP_FILTER_BYTES = 128 * 1024^2

"""
    DesktopBackend

Render paths and isolated groups in a private OpenGL context. Offscreen
surfaces use GLX. Window surfaces borrow the caller's current EGL drawable.
The fields carry the device selector, optional image revision resolver and
shared byte and page limits used when opening a surface.
"""
struct DesktopBackend <: Vellum.Backend
    device::Union{Symbol,Tuple{UInt16,UInt16}}
    raster_registry::Union{Nothing,Vellum.ImageTiles.AbstractRasterResolver}
    source_cache_bytes::Int
    page_cache_slots::Int
    """
        DesktopBackend(; device=:auto, raster_registry=nothing,
                       source_cache_bytes=DESKTOP_SOURCE_CACHE_BYTES,
                       page_cache_slots=RasterPages.STREAM_SLOTS)

    Select the default device, a vendor name or a PCI vendor and product pair.
    Supply a resolver to stream immutable image revisions. The cache limits
    bound unique RGBA8 source bytes and tiled pages across published, inactive
    and pending draws. Invalid selectors and limits raise `ArgumentError`.
    The driver opens when the backend creates a surface.
    """
    function DesktopBackend(;device=:auto,raster_registry=nothing,source_cache_bytes=DESKTOP_SOURCE_CACHE_BYTES,
                            page_cache_slots=RasterPages.STREAM_SLOTS)
        source_cache_bytes isa Integer && !(source_cache_bytes isa Bool) &&
            0 <= source_cache_bytes <= typemax(Int) || throw(ArgumentError("invalid OpenGL source cache byte budget"))
        page_cache_slots isa Integer && !(page_cache_slots isa Bool) &&
            0 <= page_cache_slots <= RasterPages.STREAM_SLOTS || throw(ArgumentError("invalid OpenGL page cache slot budget"))
        device isa Symbol && device in (:auto,:amd,:intel,:nvidia) &&
            return new(device,raster_registry,source_cache_bytes,page_cache_slots)
        if device isa Tuple && length(device)==2 &&
           all(x -> x isa Integer && !(x isa Bool) && 0 < x <= typemax(UInt16), device)
            return new((UInt16(device[1]),UInt16(device[2])),raster_registry,source_cache_bytes,page_cache_slots)
        end
        throw(ArgumentError("invalid OpenGL device selector $device"))
    end
end

"""
    DesktopSurface

OpenGL target with a thread-owned context and pixel allocation. `backend`
owns admission policy and `requests` accepts offers across threads.
"""
struct DesktopSurface{S} <: Vellum.Surface
    backend::DesktopBackend
    native::S
    requests::QueueRequests
end

"""
    DesktopSurface(backend, native)

Wrap an initialized desktop target and give it an empty request queue.
"""
DesktopSurface(backend,native) = DesktopSurface(backend,native,QueueRequests())

"""
    DesktopSubmission <: Submission

An OpenGL draw pending publication on its owning thread. The frame and its
input textures become current together when `wait` or `completed` observes the fence.
"""
mutable struct DesktopSubmission{T,P} <: Vellum.Submission
    target::T
    candidate::P
    state::Symbol
end

"""Cache for the loaded desktop OpenGL extension; see `glx_extension`."""
const GLX_EXTENSION = Ref{Any}(nothing)

"""
    glx_extension()

Load the first-party Skia and Xlib implementation at the first native
request. Propagate provider load errors on Linux and FreeBSD.
"""
function glx_extension()
    # The extension stays loaded once acquired; re-resolving it cost tens of
    # kilobytes per call through _require_provider and get_extension.
    cached = GLX_EXTENSION[]
    isnothing(cached) || return cached
    (Sys.islinux() || Sys.isfreebsd()) || throw(ArgumentError("this desktop OpenGL provider requires Linux or FreeBSD"))
    Vellum._require_provider(Base.PkgId(Base.UUID("d59498f3-381e-4841-a765-4609d464ae1b"),"Skia"))
    Vellum._require_provider(Base.PkgId(Base.UUID("4f6342f7-b3d2-589e-9d20-edeb45f2b2bc"),"Xorg_libX11_jll"))
    ext = Base.get_extension(Vellum,:VellumGLXExt)
    isnothing(ext) && error("Vellum's desktop OpenGL extension failed to load")
    GLX_EXTENSION[] = ext
    return ext
end

"""
    glx_call(entry, args...; kwargs...)

Load the extension and invoke its entry point in its definition world.
Forward argument and driver errors to the caller.
"""
function glx_call(entry, args...; kwargs...)
    extension = glx_extension()
    return Base.invokelatest() do
        getproperty(extension, entry)(args...; kwargs...)
    end
end


"""
    DESKTOP_PATH_FEATURES

Portable path, text and image features shared by Skia and GTK snapshots.
"""
const DESKTOP_PATH_FEATURES = (:fill_path,:stroke_path,:path_precision_1_256px,:device_precision_1_256px,
    :curve_paths,:clip,:group,:gradient,:image,:linear_sampling,:text,:text_captured_glyphs_v1)

"""
    desktop_path_capabilities(registry, features=DESKTOP_PATH_FEATURES)

Include revision-aware image formats and extent limits when given a resolver.
"""
function desktop_path_capabilities(registry,features=DESKTOP_PATH_FEATURES)
    isnothing(registry) && return Vellum.Capabilities(;features)
    return Vellum.Capabilities(features=(features...,:image_provider_revision_v1,Symbol("image_storage.tiled"),:linear_srgb_image),
                               formats=RasterPages.PAGE_FORMATS,max_image_size=(RasterPages.SOURCE_SIDE,RasterPages.SOURCE_SIDE))
end

"""
    Vellum.capabilities(backend::DesktopBackend)

Report the portable operations and image formats that this backend admits.
"""
Vellum.capabilities(backend::DesktopBackend) = desktop_path_capabilities(backend.raster_registry,
    (DESKTOP_PATH_FEATURES...,:clear,:multiply,:effect_box_blur_v1))

"""
    Vellum.prepare_retention(backend::DesktopBackend, frame::Vellum.Frame)

Pin each tiled source revision until the plan closes. Frames with no tiled
sources require no pins. Propagate resolver failures before drawing.
"""
function Vellum.prepare_retention(backend::DesktopBackend,frame::Vellum.Frame)
    any(r->r.payload isa Vellum.RasterReference,frame.resources) || return nothing
    isnothing(backend.raster_registry) && Vellum.model_error(:resource_unavailable,"desktop renderer has no raster resolver")
    return Vellum.ImageTiles.retain_frame(backend.raster_registry,frame)
end

"""
    DesktopTextureKey

Texture identity for one half-open dense crop or an independently reusable
page of an exact raster revision.
"""
const DesktopTextureKey = Union{Tuple{Vellum.ImageData,NTuple{4,Int}},RasterPages.TileKey}

"""
    reserve_desktop_page!(candidate, key, capacity=RasterPages.STREAM_ACTIVE)

Count one distinct source page toward the candidate's whole-frame budget.
Reused pages count toward capacity. Exceeding the limit raises `ModelError`.
"""
function reserve_desktop_page!(candidate,key,capacity=RasterPages.STREAM_ACTIVE)
    key isa RasterPages.TileKey || return
    candidate.pages < min(capacity,RasterPages.STREAM_ACTIVE) ||
        Vellum.model_error(:resource_limit,"desktop frame exceeds the resident page budget")
    candidate.pages += 1
    return nothing
end

"""
    desktop_page_grid(crop)

Return the horizontal and vertical page ranges intersecting a half-open
texel crop. Check the total page count before requesting device storage.
"""
function desktop_page_grid(crop)
    l,t,r,b = crop
    side = RasterPages.SIDE
    xs,ys = (l÷side):((r-1)÷side),(t÷side):((b-1)÷side)
    length(xs)*Int128(length(ys)) <= RasterPages.STREAM_ACTIVE ||
        Vellum.model_error(:resource_limit,"desktop crop exceeds the resident page budget")
    return xs,ys
end

"""
    visit_desktop_pages(draw, retention, placement)

Visit the nonempty 64-pixel pages intersecting a source crop. Pass their exact
identity, crop-relative origin and a lazy pixel reader. Cached pages do no pixel IO.
The exact revision stays pinned through every upload. A failing reader releases its lease.
"""
function visit_desktop_pages(draw,retention,placement;cancelled=Returns(false))
    tiles = Vellum.ImageTiles
    side = RasterPages.SIDE
    l,t,_,_ = placement.crop
    xs,ys = placement.pages
    source = RasterPages.PageSource(placement.source)
    lease = tiles.acquire_revision(retention,placement.source)
    try
        shared = lease isa tiles.RevisionLease ? tiles.shared_tile_sources(lease,side) : nothing
        authority = isnothing(shared) ? nothing : get(shared,placement.source,nothing)
        for y in ys, x in xs
            RasterPages.check_cancelled(cancelled)
            key = if isnothing(authority)
                RasterPages.TileKey(source,x,y)
            else
                tiles.with_shared_tiles(index->RasterPages.page_key(source,x,y,index),authority)
            end
            isnothing(key) && continue
            read_page = () -> isnothing(authority) ? RasterPages.stage_page(lease,key,cancelled) :
                              RasterPages.shared_upload_bytes(authority,key,cancelled)
            draw(key,(x*side-l,y*side-t),read_page)
        end
    finally
        close(lease)
    end
end

"""
    Vellum.make_surface(backend::DesktopBackend, size)

Allocate a private GLX drawable and texture at a checked physical extent.
The caller owns the result on the creating thread.
"""
function Vellum.make_surface(backend::DesktopBackend,size)
    dimensions = Vellum.checked_dimensions(size...)
    native = glx_call(:open_target,dimensions,backend.device;backend.source_cache_bytes,backend.page_cache_slots)
    return DesktopSurface(backend,native)
end

"""
    window_surface(frame::Vellum.Frame, backend::DesktopBackend; size=frame.size) -> DesktopSurface

Render into a private texture on the device of the caller's current EGL
desktop OpenGL drawable. Pass a fixed render extent in physical pixels.
Vellum owns a private context and restores the caller's context and both
drawables after each GPU call. Keep the original EGL binding on the creating
thread during GPU calls and close the result before destroying the host objects.
The drawable must support a private OpenGL 3.3 core context and a normalized
RGB565, RGB(A)8, or RGB(A)10 framebuffer.
"""
function window_surface(frame::Vellum.Frame,backend::DesktopBackend;size=frame.size)
    extent = Vellum.checked_dimensions(size...)
    all(extent .<= MAX_WINDOW_EXTENT) || throw(ArgumentError("OpenGL render extent outside window profile"))
    plan = Vellum.prepare(backend,frame)
    try
        native = glx_call(:open_egl_window,extent,backend.device;backend.source_cache_bytes,backend.page_cache_slots)
        surface = DesktopSurface(backend,native)
        try
            return Vellum.execute!(backend,surface,plan)
        catch
            close(surface)
            rethrow()
        end
    finally
        close(plan)
    end
end

"""
    draw_window!(surface::DesktopSurface, extent::Tuple{Integer,Integer}; refresh=false) -> Symbol

Draw the latest completed frame into the borrowed EGL back buffer, fitted
to the current physical extent over black. The application swaps after
`:drawn`. A zero extent returns `:suspended`. An extent the EGL drawable
has yet to acknowledge returns `:transition`. A pending render returns
`:busy`. An already presented frame and extent return `:unchanged` unless
`refresh` is true. The draw completes on the device before return and
preserves the host's context and GL state. No pixel readback occurs.
"""
function draw_window!(surface::DesktopSurface,extent::Tuple{Integer,Integer};refresh::Bool=false)
    all(0 .<= extent .<= MAX_WINDOW_EXTENT) || throw(ArgumentError("OpenGL window extent outside profile"))
    return glx_call(:draw_egl_window!,surface.native,Int.(extent),refresh)
end

"""
    window_statistics(surface::DesktopSurface) -> NamedTuple

Return the count of successful back-buffer draws, the most recent frame
revision and extent, cumulative fitted pixels at four bytes per pixel,
and duration of the last draw in nanoseconds. The draw is synchronous,
so `fence_tracked` is false. The host owns the swap.
"""
window_statistics(surface::DesktopSurface) = glx_call(:egl_window_statistics,surface.native)

"""
    Vellum.submit!(backend::DesktopBackend, surface::DesktopSurface, plan::Vellum.PreparedFrame)

Queue a draw and return its GPU fence token. Readback continues to expose
the last completed frame until the token publishes. Each surface admits one pending draw.
"""
function Vellum.submit!(backend::DesktopBackend,surface::DesktopSurface,plan::Vellum.PreparedFrame;move=nothing)
    surface.backend === backend && plan.backend === backend || throw(ArgumentError("foreign OpenGL plan or surface"))
    return glx_call(:submit_frame!,surface.native,plan;move)
end

"""
    request_frame!(surface::DesktopSurface, frame::Vellum.Frame) -> QueuePreparation

Offer a frame from any Julia thread. A newer request supersedes one that is
queued or staging source pixels. The caller keeps the frame's source publications
available until the surface owner submits the request.
"""
request_frame!(surface::DesktopSurface,frame::Vellum.Frame) = request_frame!(surface.requests,frame)

"""
    submit!(backend::DesktopBackend, surface::DesktopSurface, ticket::QueuePreparation)

Stage the requested frame on the OpenGL owner and return its fence. Return
`nothing` while the target is busy or if the request was withdrawn while staging.
The previous frame stays published until the fence completes.
"""
function Vellum.submit!(backend::DesktopBackend,surface::DesktopSurface,ticket::QueuePreparation)
    surface.backend === backend && ticket.requests === surface.requests ||
        throw(ArgumentError("foreign OpenGL preparation or surface"))
    return glx_call(:submit_desktop_request!,surface.native,backend,ticket)
end

"""
    preparation_statistics(surface::DesktopSurface)

Read the current request state. This query takes the request lock and leaves
the application's GL binding in place.
"""
preparation_statistics(surface::DesktopSurface) = preparation_statistics(surface.requests)

"""
    Vellum.completed(item::DesktopSubmission)

Poll the fence on its owning thread. Publish its pixels and textures
together when the draw completes.
"""
Vellum.completed(item::DesktopSubmission) = glx_call(:advance!,item,UInt64(0))

"""
    Base.wait(item::DesktopSubmission)

Wait up to one second for a draw and return the completed token. A timeout
leaves the token available to wait on again. Throw `ArgumentError` for a
cancelled or failed token.
"""
function Base.wait(item::DesktopSubmission)
    item.state in (:pending,:complete) || throw(ArgumentError("OpenGL submission is $(item.state)"))
    glx_call(:advance!,item,WAIT_NS) || error("OpenGL fence timed out")
    return item
end

"""
    Vellum.cancel!(item::DesktopSubmission)

Discard the pending draw and preserve the completed pixels and textures.
Repeat cancellation of the same cancelled token safely.
"""
Vellum.cancel!(item::DesktopSubmission) = glx_call(:cancel_draw!,item)

"""
    Vellum.execute!(backend::DesktopBackend, surface::DesktopSurface, plan::Vellum.PreparedFrame)

Draw synchronously on the surface's device. Return the supplied surface
after publication. Drawing errors propagate after cancelling any pending
token.
"""
function Vellum.execute!(backend::DesktopBackend,surface::DesktopSurface,plan::Vellum.PreparedFrame;move=nothing)
    item = Vellum.submit!(backend,surface,plan;move)
    try
        glx_call(:advance!,item,typemax(UInt64)) || error("OpenGL draw did not complete")
    finally
        item.state === :pending && Vellum.cancel!(item)
    end
    return surface
end

"""
    Vellum.readback(surface::DesktopSurface)

Copy completed device pixels into an independent top-left premultiplied RGBA8
image. Propagate wrong-thread, closed-surface and readback errors.
"""
Vellum.readback(surface::DesktopSurface) = glx_call(:capture,surface.native)

"""
    Vellum.readback!(surface::DesktopSurface, image::Vellum.Image)

Copy the completed surface into `image`, reusing its storage instead of
allocating a new frame-sized buffer every presentation. The image extent must
match the surface. Propagate wrong-thread, closed-surface and readback errors.
"""
Vellum.readback!(surface::DesktopSurface,image::Vellum.Image) = glx_call(:capture!,surface.native,image)

"""
    statistics(surface::DesktopSurface)

Return the OpenGL driver identity, completed draws, pending state and resident source count.
`uploaded_bytes` includes transfers from abandoned candidates. `committed_upload_bytes`
counts the source transfers of frames that reached publication.
"""
function statistics(surface::DesktopSurface)
    return glx_call(:desktop_statistics,surface.native)
end

"""
    target_extent(surface::DesktopSurface)

Report the live surface's per-axis render limits in physical pixels.
"""
target_extent(surface::DesktopSurface) = glx_call(:desktop_limits,surface.native).extent

"""
    box_blur_radius(::DesktopBackend)

Return the first-party provider's maximum per-axis filter radius in pixels.
"""
box_blur_radius(::DesktopBackend) = BoxBlurPlan.MAX_RADIUS

"""
    device_limits(surface::DesktopSurface)

Return the selected device's per-axis render and texture limits in pixels.
"""
device_limits(surface::DesktopSurface) = glx_call(:desktop_limits,surface.native)

"""
    raster_statistics(surface::DesktopSurface)

Read cumulative GPU source bytes and the resident page count of the
published frame without a device call.
"""
raster_statistics(surface::DesktopSurface) = glx_call(:desktop_raster_statistics,surface.native)

"""
    page_cache_statistics(surface::DesktopSurface)

Report completed-frame active pages, cached inactive pages and their
physical page budget.
"""
page_cache_statistics(surface::DesktopSurface) = glx_call(:desktop_page_cache_statistics,surface.native)

"""
    source_cache_statistics(surface::DesktopSurface)

Report published, inactive and pending RGBA8 source payload and the combined
limit, in bytes. Pending additions count only new textures. Tiled crop
assembly has a separate scratch budget.
The counters cover Vellum-owned payloads and exclude driver overhead and framebuffers.
"""
source_cache_statistics(surface::DesktopSurface) = glx_call(:desktop_source_cache_statistics,surface.native)

"""
    Base.close(surface::DesktopSurface)

Release the private GPU resources on their creating thread. Withdraw queued
requests after teardown succeeds. Borrowed EGL window objects stay with
their host.
"""
function Base.close(surface::DesktopSurface)
    glx_call(:release!,surface.native)
    return close_queue_requests!(surface.requests)
end

"""
    DEVICE_COORDINATE_ERROR

Maximum allowed Float32 narrowing displacement in physical pixels.
"""
const DEVICE_COORDINATE_ERROR = 1/256

"""
    device_geometry(path, transform, winding, stroke=nothing)

Flatten and transform a fill or a styled stroke using the physical pixel
tolerance. Propagate geometry admission errors.
"""
function device_geometry(path,transform,winding,stroke=nothing)
    a,b,c,d,_,_ = transform.coefficients
    tolerance = DEVICE_COORDINATE_ERROR/max(hypot(a,b)+hypot(c,d),1.0)
    neutral = Vellum.Solid(0,0,0)
    return isnothing(stroke) ? Vellum.PortableGeometry.lower_fill(path,neutral;transform,winding,tolerance) :
           Vellum.PortableGeometry.lower_stroke(path,neutral,stroke;transform,tolerance)
end

"""
    device_contours(geom)

Convert physical contours to Float32 under the device error budget. Orient
overlapping stroke pieces consistently so their union fills correctly.
"""
function device_contours(geom)
    contours = Vellum.PortableGeometry.rebase(geom,(0,0))
    geom.union_pieces || return contours
    return map(contours) do points
        area = sum(eachindex(points);init=0.0) do i
            x,y = points[i]
            nx,ny = points[mod1(i+1,length(points))]
            Float64(x)*ny-Float64(y)*nx
        end
        area < 0 ? reverse(points) : points
    end
end

"""
    device_contours(geom, node, requirement)

Narrow a path, clip or glyph outline. Translate a geometry precision
rejection into a capability error for the owning node.
"""
function device_contours(geom,node,requirement)
    try
        return device_contours(geom)
    catch error
        error isa Vellum.ModelError && error.category in (:invalid_input,:unsupported) || rethrow()
        throw(Vellum.CapabilityError(node,requirement))
    end
end

"""
    outline_precision(op)

Return the device precision diagnostic for a path or a captured glyph outline.
"""
outline_precision(op) = op isa Vellum.TextRun ? :device_glyph_precision : :path_precision_1_256px

"""
    node_geometry(node, frame, viewport; text_cache=nothing, node_cache=nothing, outline_cache=nothing)

Lower captured glyphs, filled paths, strokes and clears into physical device
geometry using the frame's resources and the node transform. An optional
`text_cache` memoizes parsed faces, shaping and glyph outlines across calls, and
`outline_cache` reuses whole `PathData` outlines by run content.
An optional `node_cache` reuses the geometry of an identical source node under
the same viewport instead of re-lowering it; entries are replaced whenever the
source node or viewport changes identity.
"""
function node_geometry(node,frame,viewport;text_cache=nothing,node_cache=nothing,outline_cache=nothing)
    if node_cache !== nothing
        entry = get(node_cache,node.id,nothing)
        if !isnothing(entry) && entry[1] === node && entry[2] === viewport
            return entry[3]
        end
    end
    op = node.operation
    transform = viewport*op.state.transform
    geom = if op isa Vellum.TextRun
        path = Vellum._content_text_path(op,frame,node.id,Vellum.DOCUMENT_TEXT_COMMANDS,text_cache,outline_cache)
        device_geometry(path,transform,:nonzero)
    elseif op isa Vellum.StrokePath
        device_geometry(op.path,transform,:nonzero,op.state.stroke_style)
    elseif op isa Vellum.ClearRegion
        device_geometry(Vellum.rectangle_path(op.rectangle...),transform,:nonzero)
    else
        device_geometry(op.path,transform,op.winding)
    end
    node_cache !== nothing && (node_cache[node.id] = (node,viewport,geom))
    return geom
end

"""
    gradient_axis(brush, state, viewport)

Project the gradient axis into physical pixels while preserving its
constant-color lines under skew or unequal axis scales.
"""
function gradient_axis(brush,state,viewport,root_viewport=viewport)
    paint_vp = brush.space === :canvas ? root_viewport : viewport
    mapping = Vellum.PortableGeometry.paint_mapping(brush,state.transform)*Vellum.PortableGeometry.inverse_transform(paint_vp)
    a,b,c,d,_,_ = mapping.coefficients
    dx,dy = brush.stop .- brush.start
    span = hypot(dx,dy)
    nx,ny = (a*dx+b*dy)/span,(c*dx+d*dy)/span
    slope = hypot(nx,ny)
    dist = span/slope
    origin = Vellum.map_point(Vellum.PortableGeometry.inverse_transform(mapping),brush.start)
    return origin, origin .+ (dist*(nx/slope),dist*(ny/slope))
end

"""
    device_gradient(brush, state, viewport, size, node, root_viewport=viewport)

Narrow the physical gradient axis and stop offsets. Bound the displacement of
each stop line along the original axis over the device rectangle. The projection
difference is affine in the sample position, so its extrema occur at corners.
"""
function device_gradient(brush,state,viewport,size,node,root_viewport=viewport)
    first,last = gradient_axis(brush,state,viewport,root_viewport)
    start,stop = Float32.(first),Float32.(last)
    dx,dy = last .- first
    sx,sy = Float64.(stop) .- Float64.(start)
    length64,length32 = hypot(dx,dy),hypot(sx,sy)
    isfinite(length64) && isfinite(length32) && min(length64,length32)>0 ||
        throw(Vellum.CapabilityError(node,:device_gradient_precision))
    nx,ny = dx/length64,dy/length64
    scale = length64/length32
    qx,qy = (sx/length32)*scale,(sy/length32)*scale
    tx,ty = first .- start
    origin_error = qx*tx+qy*ty
    error = maximum(abs((qx-nx)*(x-first[1])+(qy-ny)*(y-first[2])+origin_error)
                    for x in (0,size[1]), y in (0,size[2]))
    positions = map(s -> Float32(s.position),brush.stops)
    offset_error = maximum(abs(Float64(value)-s.position) for (value,s) in zip(positions,brush.stops))
    error+length64*offset_error <= DEVICE_COORDINATE_ERROR ||
        throw(Vellum.CapabilityError(node,:device_gradient_precision))
    return (start,stop),positions
end

"""
    device_image_matrix(placement, node)

Bound the forward placement error across the crop-local rectangle. Each
output axis includes coefficient narrowing and four Float32 arithmetic
roundings. Reject collapsed matrices and crop extents before texture access.
"""
function device_image_matrix(placement,node)
    transform = placement.transform.coefficients
    values = Float32.(transform)
    a,b,c,d,_,_ = values
    w,h = placement.size
    isfinite(a*d-b*c) && a*d-b*c != 0 && all(x -> Float64(Float32(x)) == x,(w,h)) ||
        throw(Vellum.CapabilityError(node,:device_image_precision))
    unit = Float64(eps(Float32))/2
    roundoff = 4unit/(1-4unit)
    for (i,j,k) in ((1,3,5),(2,4,6))
        bound = abs(transform[i]-values[i])*w+abs(transform[j]-values[j])*h+abs(transform[k]-values[k])
        magnitude = abs(Float64(values[i]))*w+abs(Float64(values[j]))*h+abs(Float64(values[k]))
        bound+roundoff*magnitude <= DEVICE_COORDINATE_ERROR ||
            throw(Vellum.CapabilityError(node,:device_image_precision))
    end
    return values
end

"""
    DEVICE_PRECISION_REQUIREMENTS

Device precision diagnostics eligible for an explicitly budgeted raster fallback.
"""
const DEVICE_PRECISION_REQUIREMENTS = (:path_precision_1_256px,:device_clip_precision,
    :device_glyph_precision,:device_gradient_precision,:device_image_precision)

"""
    desktop_group_depth(nodes)

Return the deepest nesting of isolated groups for CPU scratch admission.
"""
function desktop_group_depth(nodes)
    return Vellum._nodes_group_depth(nodes)
end

"""
    desktop_group_halo(nodes, extent, logical)

Return the maximum accumulated horizontal and vertical filter radii along a
branch of the scene. Use the CPU renderer's rounding and range checks so
the preflight and the lowered frame reserve the same physical pixel halo.
"""
function desktop_group_halo(nodes,extent,logical)
    cpu = Vellum.CPUBackend
    horizontal = vertical = 0
    for node in nodes
        group = node.operation
        group isa Vellum.CompositeGroup || continue
        x,y = desktop_group_halo(group.nodes,extent,logical)
        effect = group.effect
        if effect !== nothing
            x = cpu.halo_sum(x,cpu.physical_radius(effect.radius_x,extent[1],logical[1]))
            y = cpu.halo_sum(y,cpu.physical_radius(effect.radius_y,extent[2],logical[2]))
        end
        horizontal,vertical = max(horizontal,x),max(vertical,y)
    end
    return horizontal,vertical
end

"""
    desktop_raster_fallback(plan)

Rasterize the complete stacking order at the explicit fallback resolution.
Reserve the bitmap, immutable copy, upload and device texture before
rendering. The CPU scratch charge includes the peak during growth for
nested filters. External revisions add source staging, halo-sized sample
storage and packed output.
"""
function desktop_raster_fallback(plan)
    frame,policy = plan.frame,plan.policy
    size = policy.raster_size
    size === nothing && Vellum.model_error(:invalid_input,"device raster fallback needs an explicit resolution")
    w,h = size
    tile,samples = 8,4
    depth = desktop_group_depth(frame.nodes)
    cpu = Vellum.CPUBackend
    scratch = cpu.scratch_payload(tile,tile,samples,depth,false)
    hx,hy = desktop_group_halo(frame.nodes,size,frame.size)
    tw,th = tile+2hx,tile+2hy
    if (hx,hy) != (0,0)
        scratch += cpu.scratch_payload(tw,th,samples,depth,true)-Vellum.PortableGeometry.ORIENTATION_BYTES
    end
    payload = 4*w*h
    external = any(r -> r.payload isa Vellum.RasterReference,frame.resources)
    provider_tile = 32
    cache = 16provider_tile^2
    workspace = external ? BigInt(32)*tw*th*samples^2+12provider_tile^2 : 1
    provider_bytes = external ? BigInt(payload)+cache+workspace : 0
    4Int128(payload)+scratch+provider_bytes <= policy.byte_budget ||
        Vellum.model_error(:resource_limit,"device raster fallback exceeds bitmap and scratch byte budget")
    renderer = cpu.Renderer(;tile_size=tile,samples,max_depth=depth,scratch_bytes=Int(scratch),
        raster_registry=plan.backend.raster_registry,provider_tile_size=provider_tile,
        provider_cache_bytes=cache,provider_workspace_bytes=Int(workspace),provider_output_bytes=payload)
    raster = try
        Vellum.rasterize(frame;backend=renderer,size)
    finally
        close(renderer)
    end
    replacement = Vellum.drawing(;size=frame.size) do edit
        Vellum.configure!(edit;sampling=:nearest)
        Vellum.draw_image!(edit,Vellum.resource!(edit,raster),(0,0,frame.size...))
    end
    frame = Vellum.Frame(replacement.schema_version,replacement.canvas,frame.revision,
                         replacement.size,replacement.nodes,replacement.resources)
    return Vellum.prepare(plan.backend,frame)
end

"""
    with_precision_fallback(draw, plan)

Run the draw callback. Retry a device precision rejection using a bounded
CPU raster only when the plan allows it. Close the replacement plan before
returning or propagating an error.
"""
function with_precision_fallback(draw,plan)
    try
        return draw(plan)
    catch error
        plan.policy.mode === :allow_rasterization && error isa Vellum.CapabilityError &&
            error.requirement in DEVICE_PRECISION_REQUIREMENTS || rethrow()
    end
    replacement = desktop_raster_fallback(plan)
    try
        return draw(replacement)
    finally
        close(replacement)
    end
end

"""
    image_placement(node, frame, viewport)

Resolve a sampled image's half-open texel bounds, physical transform and optional destination mask.
The provider can reuse the cropped texture before requesting any pixel bytes.
"""
function image_placement(node,frame,viewport)
    op = node.operation
    source = Vellum.resource(frame,op.image)
    meta = Vellum.image_metadata(source)
    placement = Vellum._image_crop_layout(op,node.id,meta.width,meta.height)
    isnothing(placement) && return nothing
    mask = placement.fractional ? device_geometry(Vellum.rectangle_path(op.destination...),viewport*op.state.transform,:nonzero) : nothing
    l,t,r,b = placement.crop
    pages = source isa Vellum.RasterReference ? desktop_page_grid(placement.crop) : nothing
    return (;source,placement.crop,size=(r-l,b-t),transform=viewport*placement.transform,mask,pages)
end

"""
    pci_id(path) -> Union{UInt16,Nothing}

Read one Linux sysfs PCI attribute. A malformed hexadecimal value returns
`nothing`. File errors propagate to the node discovery loop.
"""
function pci_id(path)
    value = strip(read(path, String))
    isascii(value) && occursin(r"\A0x[0-9a-fA-F]{1,4}\z", value) || return nothing
    return tryparse(UInt16, value[3:end]; base=16)
end

"""
    bridge_device(device; sysfs="/sys/class/drm", devdir="/dev/dri")

Return the PCI vendor and product as a pair of `UInt16` values. Exact
ID pairs go directly to the driver. Symbolic selectors require a unique
visible DRM node. Vanished nodes and malformed attributes are skipped.
An invalid selector, missing match, or ambiguous match raises `ArgumentError`.
"""
function bridge_device(device; sysfs="/sys/class/drm", devdir="/dev/dri")
    if device isa Tuple && length(device) == 2 &&
       all(x -> x isa Integer && !(x isa Bool) && 0 < x <= typemax(UInt16), device)
        return (UInt16(device[1]), UInt16(device[2]))
    end
    vendors = (amd=0x1002, intel=0x8086, nvidia=0x10de)
    device isa Symbol && device in (:auto, :amd, :intel, :nvidia) ||
        throw(ArgumentError("device must be :auto, :amd, :intel, :nvidia, or a nonzero 16-bit (vendor, product) tuple"))
    wanted = device === :auto ? nothing : getproperty(vendors, device)
    nodes = try
        readdir(sysfs)
    catch err
        err isa Union{SystemError,Base.IOError} || rethrow()
        String[]
    end
    matches = Tuple{UInt16,UInt16}[]
    for node in nodes
        occursin(r"\ArenderD[0-9]+\z", node) || continue
        ispath(joinpath(devdir, node)) || continue
        ids = try
            map(name -> pci_id(joinpath(sysfs, node, "device", name)), ("vendor", "device"))
        catch err
            err isa Union{SystemError,Base.IOError} || rethrow()
            continue
        end
        all(id -> id !== nothing && !iszero(id), ids) || continue
        (wanted === nothing || ids[1] == wanted) && push!(matches, ids)
    end
    length(matches) == 1 ||
        throw(ArgumentError("device=$device matched $(length(matches)) visible PCI DRM render nodes. Choose a unique vendor or an exact (vendor, product) pair."))
    return only(matches)
end

"""
    configured_bridge(target, device)

Select the legacy backend from its environment override or a discovered library.
Return nothing when neither is available. Resolve PCI IDs only for a bridge.
"""
function configured_bridge(target, device)
    variable = "VELLUM_$(uppercase(String(target)))_LIBRARY"
    path = get(ENV, variable, "")
    if isempty(path)
        directory = joinpath(pkgdir(Vellum), "build", String(target))
        library = Libdl.find_library(["libvellum_$target","libvetra_$target"],[directory])
        isempty(library) && return nothing
        path = Libdl.dlpath(library)
    end
    isfile(path) || throw(ArgumentError("native bridge not found at $(repr(path)); check $variable"))
    vendor, product = bridge_device(device)
    return NativeBackend{target}(abspath(path), vendor, product)
end

"""
    default_backend(device; linux=Sys.islinux(), freebsd=Sys.isfreebsd())

Select the configured OpenGL bridge or the offscreen GLX provider. Reject
platforms outside the Linux and FreeBSD desktop profile.
"""
function default_backend(device; linux=Sys.islinux(), freebsd=Sys.isfreebsd())
    linux || freebsd || throw(ArgumentError("opengl one-shot rendering is unavailable on this platform"))
    bridge = configured_bridge(:opengl, device)
    return bridge === nothing ? DesktopBackend(;device) : bridge
end
