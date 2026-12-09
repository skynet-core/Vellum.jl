"""
    VellumOpenCVExt

Bind OpenCV's packaged C API to Vellum's scoped pixel-buffer operations.
"""
module VellumOpenCVExt

import Libdl, OpenCV_jll
import Vellum: ImageStorage, _PackagedOpenCV, _OpenCVView, _opencv_active,
    _with_packaged_opencv, opencv_invert!, opencv_gray

@static if !(Sys.isfreebsd() && Sys.ARCH === :aarch64)
    include("opencv/operations.jl")
end

"""
    provider()

Return OpenCV's process-resident core and image processing handles with the
version of the loaded artifact. The caller borrows both handles.
"""
function provider()
    version = Base.pkgversion(OpenCV_jll)
    return _PackagedOpenCV(OpenCV_jll.libopencv_core_handle, OpenCV_jll.libopencv_imgproc_handle,
        string(version.major, '.', version.minor, '.', version.patch))
end

end
