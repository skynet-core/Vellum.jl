"""
    _with_packaged_opencv(f, region, access, cv::_PackagedOpenCV)

Borrow the requested pixel region and return the callback result. Bind the
view to the lease's Julia task and invalidate it before releasing the lease,
including when the callback throws. Storage and callback errors propagate.
"""
function _with_packaged_opencv(f, region, access, cv::_PackagedOpenCV)
    ImageStorage.with_pixels(region; access) do lease
        view = _OpenCVView((; cv, lease), current_task(), access === :write, true)
        try
            f(view)
        finally
            view.active = false
        end
    end
end

"""
    _opencv_mat(f, cv, lease)

Call `f` with a CvMat header borrowing the leased bytes at their original
row pitch. Keep the lease alive throughout the callback and release only
the header on exit. Raise an error if OpenCV cannot allocate the header.
"""
function _opencv_mat(f, cv, lease)
    d = lease.buffer.descriptor
    channels = ImageStorage.channels(d.metadata.format)
    typecode = (channels-1) << 3  # CV_MAKETYPE(CV_8U, channels)
    header = ccall(Libdl.dlsym(cv.core,:cvCreateMatHeader),Ptr{Cvoid},(Cint,Cint,Cint),
                   d.metadata.height,d.metadata.width,typecode)
    header == C_NULL && error("OpenCV could not allocate a matrix header")
    try
        GC.@preserve lease begin
            ccall(Libdl.dlsym(cv.core,:cvSetData),Cvoid,(Ptr{Cvoid},Ptr{UInt8},Cint),
                  header,ImageStorage.lease_pointer(lease),d.row_stride)
            return f(header)
        end
    finally
        ccall(Libdl.dlsym(cv.core,:cvReleaseMat),Cvoid,(Ref{Ptr{Cvoid}},),Ref(header))
    end
end

"""
    opencv_invert!(view::_OpenCVView{<:NamedTuple})

Invert the active BGR view in place using its borrowed data. Raise `ArgumentError`
for a read-only, expired or another task's view.
"""
function opencv_invert!(view::_OpenCVView{<:NamedTuple})
    _opencv_active(view)
    view.writable || throw(ArgumentError("OpenCV view is read-only"))
    cv, lease = view.handle
    _opencv_mat(cv,lease) do input
        ccall(Libdl.dlsym(cv.core,:cvNot),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),input,input)
    end
end

"""
    opencv_gray(view::_OpenCVView{<:NamedTuple})

Convert the active BGR view into a separately owned Gray8 buffer. Read the
source at its leased row pitch and report the output bytes. The caller closes
the returned buffer. Expired views and provider errors propagate.
"""
function opencv_gray(view::_OpenCVView{<:NamedTuple})
    _opencv_active(view)
    cv, lease = view.handle
    m = lease.buffer.descriptor.metadata
    result = ImageStorage.allocate_buffer(m.width,m.height;format=:gray8,alpha=:none)
    try
        _opencv_mat(cv,lease) do input
            ImageStorage.with_pixels(result;access=:write) do output
                _opencv_mat(cv,output) do target
                    ccall(Libdl.dlsym(cv.imgproc,:cvCvtColor),Cvoid,(Ptr{Cvoid},Ptr{Cvoid},Cint),
                          input,target,6)  # COLOR_BGR2GRAY
                end
            end
        end
        return (buffer=result, report=ImageStorage.CopyReport(m.width*m.height,(:opencv_gray,)))
    catch
        close(result)
        rethrow()
    end
end
