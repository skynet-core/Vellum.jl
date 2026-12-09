import .NativeInterop: opencv_gray, opencv_version

"""
    _OpenCVBridge

A verified adapter and the OpenCV version it reports. Native outputs may
outlive a facade call, so the originating library stays resident.
"""
struct _OpenCVBridge
    """Vellum ABI handle kept alive through allocated outputs."""
    library::NativeInterop.NativeLibrary
    """Provider version returned during successful validation."""
    version::String
end

"""Resident providers indexed by canonical path and resolved request aliases."""
const _opencv_bridges = Dict{String,_OpenCVBridge}()
"""
    _opencv_handles

Verified providers supplied directly by callers. Identity includes the
optional entry table alongside the resident library handle.
"""
const _opencv_handles = IdDict{NativeInterop.NativeLibrary,_OpenCVBridge}()
"""Protect loading and publication of verified native providers."""
const _opencv_lock = ReentrantLock()
"""
    _PackagedOpenCV

An OpenCV C API provider with process-resident `core` and `imgproc` library
handles and a `version` containing the major, minor and patch numbers.
"""
struct _PackagedOpenCV
    core::Ptr{Cvoid}
    imgproc::Ptr{Cvoid}
    version::String
end

"""System OpenCV handles retained for the process when the platform lacks a packaged artifact."""
const _system_cv = Ref{Union{Nothing,_PackagedOpenCV}}(nothing)

"""
    _system_opencv(core_name="libopencv_core.so", imgproc_name="libopencv_imgproc.so")

Open the system core and image-processing libraries and require OpenCV major
version 4. Close partially acquired handles on failure.
"""
function _system_opencv(core_name="libopencv_core.so",imgproc_name="libopencv_imgproc.so")
    core = Libdl.dlopen(core_name)
    imgproc = C_NULL
    try
        imgproc = Libdl.dlopen(imgproc_name)
        version = map((:_ZN2cv15getVersionMajorEv,:_ZN2cv15getVersionMinorEv,:_ZN2cv18getVersionRevisionEv)) do sym
            ccall(Libdl.dlsym(core,sym),Cint,())
        end
        first(version)==4 || error("Vellum requires OpenCV 4")
        return _PackagedOpenCV(core,imgproc,join(version,'.'))
    catch
        imgproc==C_NULL || Libdl.dlclose(imgproc)
        Libdl.dlclose(core)
        rethrow()
    end
end

"""
    opencv_provider()

Load the optional OpenCV provider and return a handle for reuse through the
`library` keyword of [`with_opencv`](@ref), [`opencv_invert!`](@ref) and
[`opencv_gray`](@ref). The handle borrows process-resident libraries. It
owns no image storage and requires no `close` call. Install `OpenCV_jll` in
the application project, or use OpenCV 4 from ports on FreeBSD aarch64.
Provider loading errors propagate.
"""
function opencv_provider()
    if Sys.isfreebsd() && Sys.ARCH===:aarch64
        return lock(_opencv_lock) do
            isnothing(_system_cv[]) && (_system_cv[] = _system_opencv())
            _system_cv[]
        end
    end
    _require_provider(Base.PkgId(Base.UUID("33b9d88c-85f9-5d73-bd91-4e2b95a9aa0b"),"OpenCV_jll"))
    extension = Base.get_extension(@__MODULE__, :VellumOpenCVExt)
    extension === nothing && error("OpenCV_jll loaded without VellumOpenCVExt")
    return Base.invokelatest(() -> extension.provider())
end

"""
    _packaged_opencv()

Resolve the default OpenCV provider for callers using the compatibility API.
"""
_packaged_opencv() = opencv_provider()

"""
    _verify_opencv(library::NativeInterop.NativeLibrary) -> _OpenCVBridge

Read the version and check the facade's required entry points. A missing
OpenCV provider or null version raises `ArgumentError`. Loader errors propagate.
"""
function _verify_opencv(library::NativeInterop.NativeLibrary)
    version = NativeInterop.opencv_version(library)
    isempty(strip(version)) && throw(ArgumentError("native bridge has no OpenCV provider"))
    for name in (:vtr_borrow, :vtr_release, :vtr_invert, :vtr_rgb_to_bgr, :vtr_opencv_gray, :vtr_describe)
        NativeInterop.symbol(library, name)
    end
    return _OpenCVBridge(library, version)
end

"""
    _opencv_bridge(library::NativeInterop.NativeLibrary)

Verify the resident library and its entry table before caching this provider.
"""
function _opencv_bridge(library::NativeInterop.NativeLibrary)
    return lock(_opencv_lock) do
        get!(_opencv_handles, library) do
            _verify_opencv(library)
        end
    end
end

"""
    _opencv_bridge(library::_PackagedOpenCV)

Use the existing provider and borrow its resident native handles.
"""
_opencv_bridge(library::_PackagedOpenCV) = library

"""
    _opencv_bridge(library)

Resolve an explicit path or the configured default and open it lazily.
Cache only compatible OpenCV providers. Close a newly opened handle if
validation fails. Missing and malformed paths raise `ArgumentError`.
"""
function _opencv_bridge(library)
    path = library === nothing ? get(ENV, "VELLUM_INTEROP_LIBRARY", nothing) : library
    path === nothing && return _packaged_opencv()
    path isa AbstractString || throw(ArgumentError("library must be a path, NativeLibrary or OpenCV provider"))
    request = isabspath(path) ? String(path) : abspath(path)
    return lock(_opencv_lock) do
        cached = get(_opencv_bridges, request, nothing)
        cached === nothing || return cached
        canonical = try
            realpath(request)
        catch error
            error isa Union{Base.IOError,SystemError} || rethrow()
            throw(ArgumentError("OpenCV bridge not found at $(repr(path)). Set VELLUM_INTEROP_LIBRARY."))
        end
        bridge = get!(_opencv_bridges, canonical) do
            handle = NativeInterop.NativeLibrary(canonical)
            try
                _verify_opencv(handle)
            catch
                Libdl.dlclose(handle.handle)
                rethrow()
            end
        end
        _opencv_bridges[request] = bridge
        return bridge
    end
end

"""
    opencv_version(; library=nothing) -> String

Return the real provider's version. Set `library` to a provider handle, bridge
path or loaded native library. The default uses the OpenCV package artifact. Set
`VELLUM_INTEROP_LIBRARY` to select a compatible custom bridge. Loading is lazy. Missing, incompatible and
provider-free bridges raise an error.
"""
opencv_version(; library=nothing) = _opencv_bridge(library).version

"""
    _OpenCVView

A borrowed OpenCV handle tied to one Julia task and callback scope. The
view's `writable` and `active` flags govern permitted access.
"""
mutable struct _OpenCVView{H}
    """Native borrowed handle, valid only while the callback runs."""
    handle::H
    """Lease task allowed to use this view."""
    task::Task
    """Whether the lease permits mutation."""
    writable::Bool
    """Whether the callback scope remains open."""
    active::Bool
end

"""
    _opencv_active(view::_OpenCVView)

Require an active view on its owning task. Otherwise raise `ArgumentError`.
"""
function _opencv_active(view::_OpenCVView)
    view.active && view.task === current_task() ||
        throw(ArgumentError("OpenCV view is outside its owning task or scope"))
    nothing
end

"""
    _opencv_region(source::ImageStorage.PixelBuffer, roi)

Borrow a zero-based `(x,y,width,height)` view without copying pixels.
`nothing` selects the entire source. Invalid bounds raise `ArgumentError`.
"""
function _opencv_region(source::ImageStorage.PixelBuffer, roi)
    m = ImageStorage.image_metadata(source)
    region = roi === nothing ? (0, 0, m.width, m.height) : roi
    region isa Tuple && length(region) == 4 &&
        all(n -> n isa Integer && !(n isa Bool) && 0 <= n <= typemax(Int), region) ||
        throw(ArgumentError("ROI must be a tuple of four nonnegative representable integers"))
    return ImageStorage.buffer_view(source, map(Int, region))
end

"""
    _opencv_compatible(buffer::ImageStorage.PixelBuffer)

Check that a borrowed BGR8 sRGB region has a three-byte pixel stride,
C-compatible dimensions and sufficient backing bytes for every row pitch.
"""
function _opencv_compatible(buffer::ImageStorage.PixelBuffer)
    d = buffer.descriptor
    m = d.metadata
    (m.format, m.alpha, m.color_space) == (:bgr8, :none, :srgb) &&
        m.width <= typemax(Cint) && m.height <= typemax(Cint) &&
        d.pixel_stride == 3 && 3m.width <= d.row_stride <= typemax(Cint) &&
        d.row_stride <= (buffer.owner.byte_length - d.offset) ÷ m.height
end

"""
    with_opencv(f::Function, buffer::ImageStorage.PixelBuffer; roi=nothing, access=:read, library=nothing)

Borrow BGR8 sRGB pixels without copying and return the result of `f`.
The optional ROI is zero-based `(x, y, width, height)`.
Use the view in the owning task during the callback. Closing a write
lease invalidates the region once, including when `f` throws.
Pass a handle from [`opencv_provider`](@ref) to select the packaged or system
provider explicitly.
Invalid regions, unsupported layouts, conflicting leases and provider
errors propagate before a callback can use the view.
"""
function with_opencv(f::Function, buffer::ImageStorage.PixelBuffer;
                     roi=nothing, access=:read, library=nothing)
    access in (:read, :write) || throw(ArgumentError("access must be :read or :write"))
    region = _opencv_region(buffer, roi)
    _opencv_compatible(region) ||
        throw(ImageStorage.UnsupportedStorageError("OpenCV requires BGR8 sRGB, tight pixels and accessible full row pitches"))
    access == :write && region.readonly && throw(ArgumentError("buffer is read-only"))
    return _with_opencv(f, region, access, _opencv_bridge(library))
end

"""
    _with_opencv(f, region, access, bridge::_OpenCVBridge)

Run a callback under an independent storage lease on a validated BGR
region. The task-scoped view closes before releasing the native handle
and the storage lease. Callback and storage errors propagate.
"""
function _with_opencv(f, region, access, bridge::_OpenCVBridge)
    lease = ImageStorage.new_lease(region, access)
    try
        handle = NativeInterop.borrowed(bridge.library, lease)
        try
            view = _OpenCVView(handle, current_task(), access == :write, true)
            try
                f(view)
            finally
                view.active = false
            end
        finally
            close(handle)
        end
    finally
        close(lease)
    end
end

"""
    _with_packaged_opencv

Run a callback with a scoped matrix for a packaged or system C API provider.
The provider supplies the implementation on the applicable platform.
"""
function _with_packaged_opencv end

"""
    _with_opencv(f, region, access, cv::_PackagedOpenCV)

Pass the borrowed region to the optional provider. Enter its current method
world because the compatibility API can load the extension on this call.
"""
function _with_opencv(f, region, access, cv::_PackagedOpenCV)
    return Base.invokelatest(_with_packaged_opencv, f, region, access, cv)
end

@static if Sys.isfreebsd() && Sys.ARCH === :aarch64
    include("../ext/opencv/operations.jl")
end

"""
    opencv_invert!(view::_OpenCVView)

Invert the active writable BGR region in place. Lease and provider errors
propagate. Return `nothing` on success.
"""
function opencv_invert!(view::_OpenCVView)
    _opencv_active(view)
    view.writable || throw(ArgumentError("OpenCV view is read-only"))
    NativeInterop.invert!(view.handle)
    nothing
end

"""
    opencv_invert!(source::ImageStorage.PixelBuffer; roi=nothing, library=nothing) -> Nothing

Invert a BGR8 region under one scoped write lease. The ROI is zero-based.
Unsupported layouts, storage conflicts and provider errors propagate.
"""
function opencv_invert!(source::ImageStorage.PixelBuffer; roi=nothing, library=nothing)
    with_opencv(source; roi, access=:write, library) do view
        opencv_invert!(view)
    end
end

"""
    opencv_gray(view::_OpenCVView)

Read the active view into an independently owned Gray8 buffer with a payload
report. The caller closes the returned buffer. Lease and provider errors propagate.
"""
function opencv_gray(view::_OpenCVView)
    _opencv_active(view)
    NativeInterop.opencv_gray(view.handle)
end

"""
    _opencv_bgr(region, ::_PackagedOpenCV, matte, budget_bytes)

Convert the selected region through ImageStorage. Return the independently
owned packed BGR8 buffer and payload report. A matte in destination sRGB
is required when dropping alpha. Reject allocations over `budget_bytes`.
"""
_opencv_bgr(region, ::_PackagedOpenCV, matte, budget_bytes) =
    ImageStorage.convert_buffer(region;format=:bgr8,alpha=:none,color_space=:srgb,matte,budget_bytes)

"""
    _opencv_bgr(region, bridge::_OpenCVBridge, matte, budget_bytes)

Convert to an independently owned packed BGR8 buffer under the remaining
payload budget. Use the verified native channel swap for RGB8 with tight
pixels and account for a row repack in the copy report.
"""
function _opencv_bgr(region, bridge::_OpenCVBridge, matte, budget_bytes)
    d = region.descriptor
    m = d.metadata
    tight_rgb = (m.format, m.alpha, m.color_space) == (:rgb8, :none, :srgb) &&
        d.pixel_stride == 3 && d.row_stride ÷ 3 >= m.width
    if tight_rgb && matte === nothing
        row_bytes = Base.checked_mul(3, m.width)
        Base.checked_mul(row_bytes, m.height) <= budget_bytes ||
            throw(ArgumentError("conversion exceeds byte budget"))
        result = NativeInterop.with_native(NativeInterop.rgb_to_bgr, bridge.library, region)
        d.row_stride == row_bytes && return result
        try
            report = ImageStorage.CopyReport(result.report.copied_bytes,
                (result.report.conversions..., :layout))
            return (buffer=result.buffer, report=report)
        catch
            close(result.buffer)
            rethrow()
        end
    end
    return ImageStorage.convert_buffer(region; format=:bgr8, alpha=:none,
        color_space=:srgb, matte, budget_bytes)
end

"""
    opencv_gray(source::ImageStorage.PixelBuffer; roi=nothing, library=nothing,
                copy_policy=:forbid, matte=nothing, budget_bytes=typemax(Int))

Return `(buffer, report)` with an independently owned Gray8 buffer. Borrow
eligible BGR input, or use `:allow` for an explicit conversion of the ROI
to BGR8. Dropping alpha requires a matte in destination sRGB. The budget
covers conversion and result payload bytes. Close the returned buffer
when finished. Invalid arguments, storage and provider errors propagate.
"""
function opencv_gray(source::ImageStorage.PixelBuffer; roi=nothing, library=nothing,
                     copy_policy=:forbid, matte=nothing, budget_bytes=typemax(Int))
    copy_policy in (:forbid, :allow) || throw(ArgumentError("invalid copy policy"))
    budget_bytes isa Integer && budget_bytes >= 0 || throw(ArgumentError("invalid byte budget"))
    region = _opencv_region(source, roi)
    m = ImageStorage.image_metadata(region)
    m.width <= typemax(Cint) && m.height <= typemax(Cint) ||
        throw(ArgumentError("OpenCV dimensions exceed Cint"))
    graybytes = Base.checked_mul(m.width, m.height)
    graybytes <= budget_bytes || throw(ArgumentError("gray allocation exceeds byte budget"))
    if _opencv_compatible(region)
        return _with_opencv(opencv_gray, region, :read, _opencv_bridge(library))
    end
    copy_policy == :allow ||
        throw(ImageStorage.UnsupportedStorageError("OpenCV input requires explicit conversion"))
    lib = _opencv_bridge(library)
    converted = _opencv_bgr(region, lib, matte, budget_bytes-graybytes)
    try
        result = _with_opencv(opencv_gray, converted.buffer, :read, lib)
        try
            report = ImageStorage.CopyReport(Base.checked_add(converted.report.copied_bytes,
                result.report.copied_bytes), (converted.report.conversions..., result.report.conversions...))
            (buffer=result.buffer, report=report)
        catch
            close(result.buffer)
            rethrow()
        end
    finally
        close(converted.buffer)
    end
end

"""
    opencv_gray(source::Image; kwargs...)

Read a premultiplied RGBA image and return independent Gray8 storage.
Choose `copy_policy=:allow` and an explicit sRGB matte. ROI and budget have
the same meanings as for a pixel buffer. Conversion and provider errors
propagate. Close the returned buffer when finished.
"""
function opencv_gray(source::Image; kwargs...)
    d = ImageStorage.PixelDescriptor(source.width, source.height;
        format=:rgba8, alpha=:premultiplied, color_space=:srgb)
    wrapper = ImageStorage.wrap_buffer(source.data, d; owner=source, readonly=true)
    try
        opencv_gray(wrapper; kwargs...)
    finally
        close(wrapper)
    end
end
