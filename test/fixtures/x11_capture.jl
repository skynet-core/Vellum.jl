"""Xlib XImage fields through the color masks of a true-color drawable."""
struct XImageHeader
    geometry::NTuple{4,Cint}
    data::Ptr{Cvoid}
    format::NTuple{7,Cint}
    masks::NTuple{3,Culong}
end

"""
    capture_x11(display, drawable, x, y, extent)

Read the drawable with XGetImage and copy its physical pixels into an owned
opaque RGBA image. The origin is zero-based in drawable pixels.
"""
function capture_x11(display,drawable,x,y,extent)
    width,height = extent
    img = ccall((:XGetImage,"libX11.so.6"),Ptr{XImageHeader},
        (Ptr{Cvoid},Culong,Cint,Cint,Cuint,Cuint,Culong,Cint),display,drawable,x,y,width,height,typemax(Culong),2)
    img != C_NULL || error("could not capture the X11 drawable")
    try
        masks = unsafe_load(img).masks
        all(!iszero,masks) || error("the test drawable requires a true-color visual")
        shifts = trailing_zeros.(masks)
        image = Image(width,height)
        for row in 0:height-1, column in 0:width-1
            pixel = ccall((:XGetPixel,"libX11.so.6"),Culong,(Ptr{XImageHeader},Cint,Cint),img,column,row)
            channels = map(masks,shifts) do mask,shift
                round(Int,255*((pixel & mask) >> shift)/(mask >> shift))
            end
            image[row+1,column+1] = rgbx(channels...,255)
        end
        return image
    finally
        ccall((:XDestroyImage,"libX11.so.6"),Cint,(Ptr{XImageHeader},),img)
    end
end
