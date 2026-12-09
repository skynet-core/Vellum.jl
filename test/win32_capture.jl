"""
    Win32BitmapHeader

Win32 BITMAPINFOHEADER prefix with fixed-width fields. A negative height selects
top-down rows. The fixture uses 32-bit BI_RGB and reserves one color-table entry.
"""
struct Win32BitmapHeader
    size::UInt32
    width::Int32
    height::Int32
    planes::UInt16
    bits_per_pixel::UInt16
    compression::UInt32
    image_bytes::UInt32
    x_pixels_per_meter::Int32
    y_pixels_per_meter::Int32
    colors_used::UInt32
    important_colors::UInt32
end

"""
    Win32BitmapInfo

Header followed by the first RGBQUAD slot. The top-down 32-bit capture uses
direct color and supplies a zeroed table slot.
"""
struct Win32BitmapInfo
    header::Win32BitmapHeader
    first_color::UInt32
end

"""
    capture_win32_client(hwnd, extent) -> Image

Copy the visible client rectangle of an unobscured test window from the
desktop DC. Require the Win32 physical extent to match the swapchain. Return
an owned RGBA image and release all native objects on success or failure.
"""
function capture_win32_client(hwnd,extent)
    width,height = extent
    rect = Ref{NTuple{4,Int32}}()
    ok = ccall((:GetClientRect,"user32.dll"),Cint,(Ptr{Cvoid},Ref{NTuple{4,Int32}}),hwnd,rect)
    iszero(ok) && error("GetClientRect failed")
    left,top,right,bottom = rect[]
    (right-left,bottom-top) == extent || error("Win32 client extent does not match the swapchain")
    origin = Ref((left,top))
    ok = ccall((:ClientToScreen,"user32.dll"),Cint,(Ptr{Cvoid},Ref{NTuple{2,Int32}}),hwnd,origin)
    iszero(ok) && error("ClientToScreen failed")
    screen_x,screen_y = origin[]
    size = 4*width*height
    header = Win32BitmapHeader(sizeof(Win32BitmapHeader),width,-height,1,32,0,size,0,0,0,0)
    info = Ref(Win32BitmapInfo(header,0))
    data = Ref{Ptr{UInt8}}(C_NULL)
    desktop = ccall((:GetDC,"user32.dll"),Ptr{Cvoid},(Ptr{Cvoid},),C_NULL)
    desktop != C_NULL || error("GetDC failed for the desktop")
    memory = bitmap = previous = Ptr{Cvoid}(C_NULL)
    try
        memory = ccall((:CreateCompatibleDC,"gdi32.dll"),Ptr{Cvoid},(Ptr{Cvoid},),desktop)
        memory != C_NULL || error("CreateCompatibleDC failed")
        bitmap = ccall((:CreateDIBSection,"gdi32.dll"),Ptr{Cvoid},
            (Ptr{Cvoid},Ref{Win32BitmapInfo},UInt32,Ref{Ptr{UInt8}},Ptr{Cvoid},UInt32),
            desktop,info,0,data,C_NULL,0)
        bitmap != C_NULL && data[] != C_NULL || error("CreateDIBSection failed")
        previous = ccall((:SelectObject,"gdi32.dll"),Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid}),memory,bitmap)
        previous != C_NULL || error("SelectObject failed")
        status = ccall((:BitBlt,"gdi32.dll"),Cint,
            (Ptr{Cvoid},Cint,Cint,Cint,Cint,Ptr{Cvoid},Cint,Cint,UInt32),
            memory,0,0,width,height,desktop,screen_x,screen_y,0x40cc0020)
        iszero(status) && error("BitBlt failed for the Win32 client rectangle")
        iszero(ccall((:GdiFlush,"gdi32.dll"),Cint,())) && error("GdiFlush failed")
        return win32_bgrx_pixels(data[],extent)
    finally
        previous == C_NULL || ccall((:SelectObject,"gdi32.dll"),Ptr{Cvoid},
            (Ptr{Cvoid},Ptr{Cvoid}),memory,previous)
        memory == C_NULL || ccall((:DeleteDC,"gdi32.dll"),Cint,(Ptr{Cvoid},),memory)
        bitmap == C_NULL || ccall((:DeleteObject,"gdi32.dll"),Cint,(Ptr{Cvoid},),bitmap)
        ccall((:ReleaseDC,"user32.dll"),Cint,(Ptr{Cvoid},Ptr{Cvoid}),C_NULL,desktop)
    end
end

"""
    win32_bgrx_pixels(input::Ptr{UInt8}, extent) -> Image

Copy top-down packed BGRX bytes from a live 32-bit DIB into opaque RGBA8.
The caller owns the source buffer for the duration of the copy.
"""
function win32_bgrx_pixels(input::Ptr{UInt8},extent)
    image = Image(extent...)
    for start in 1:4:length(image.data)
        image.data[start] = unsafe_load(input,start+2)
        image.data[start+1] = unsafe_load(input,start+1)
        image.data[start+2] = unsafe_load(input,start)
        image.data[start+3] = 0xff
    end
    return image
end

"""
    win32_nearest_reference(source::Image, extent) -> Image

Fit CPU pixels inside the client extent and sample the center of each
destination pixel with nearest filtering. Center black bars around the fit.
"""
function win32_nearest_reference(source::Image,extent)
    width,height = extent
    sw,sh = size(source)
    ideal_scale = min(width//sw,height//sh)
    fitted_width = max(1,round(Int,ideal_scale*sw))
    fitted_height = max(1,round(Int,ideal_scale*sh))
    left,top = (width-fitted_width)÷2,(height-fitted_height)÷2
    result = Image(width,height)
    fill!(result,rgbx(0,0,0,255))
    for y in 0:fitted_height-1, x in 0:fitted_width-1
        sx = 1 + (2x+1)*sw÷(2*fitted_width)
        sy = 1 + (2y+1)*sh÷(2*fitted_height)
        result[top+y+1,left+x+1] = getColor(source,sx,sy)
    end
    return result
end

"""
    check_win32_displayed(window, hwnd, source, extent)

Pump messages and wait for the desktop DC to expose the exact fitted CPU image.
Run while the test window has no overlapping windows.
"""
function check_win32_displayed(window,hwnd,source,extent)
    expected = win32_nearest_reference(source,extent)
    max_error = -1
    status = timedwait(10;pollint=0.03) do
        GLHost.poll_events(window)
        actual = capture_win32_client(hwnd,extent)
        max_error = maximum(abs(Int(a)-Int(b)) for (a,b) in zip(actual.data,expected.data))
        return iszero(max_error)
    end
    @test status === :ok
    @test max_error == 0
end
