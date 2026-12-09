"""CPU-executable per-pixel scene kernel and its generated Vulkan functions."""
module ScenePixelKernel

using Vellum.VulkanBackend.QueueKernel: PointI, at_offset
using ..SceneKernelLowering: @scene_kernel
import Vellum.Scene3D as Scene

const POLYGON_WORDS = 7+3Scene.MAX_CLIPPED_VERTICES
const SUBPIXEL = Scene.SUBPIXEL
const HALF_SAMPLE = Scene.HALF_SAMPLE

"""Preserve the low word of an IEEE-754 Float64 in the scene output ABI."""
depth_low(x::Float64) = UInt32(reinterpret(UInt64,x) & 0xffffffff)
"""Preserve the high word of an IEEE-754 Float64 in the scene output ABI."""
depth_high(x::Float64) = UInt32(reinterpret(UInt64,x) >> 32)

"""The CPU packet runner uses an identity effect unless its caller supplies a separate scene renderer effect."""
scene_effect(data,color::UInt32,id::UInt32,x::UInt32,y::UInt32) = color

@scene_kernel SCENE_PIXEL_FUNCTIONS begin
    """Signed edge value in projected subpixel coordinates."""
    function scene_edge(data,a::Int,b::Int,x::Float64,y::Float64)::Float64
        value::Float64 = (at_offset(data.projected,b)-at_offset(data.projected,a))*(y-at_offset(data.projected,a+1))-
                         (at_offset(data.projected,b+1)-at_offset(data.projected,a+1))*(x-at_offset(data.projected,a))
        return value
    end

    """Apply the top-left ownership rule to an oriented edge."""
    function scene_inside(data,value::Float64,a::Int,b::Int)::Bool
        return value>0.0 || (value==0.0 && (at_offset(data.projected,b+1)<at_offset(data.projected,a+1) ||
            (at_offset(data.projected,b+1)==at_offset(data.projected,a+1) && at_offset(data.projected,b)>at_offset(data.projected,a))))
    end

    """Return reciprocal depth at the sample, or zero outside the triangle."""
    function scene_depth(data,a::Int,b::Int,c::Int,x::Float64,y::Float64)::Float64
        area::Float64 = scene_edge(data,a,b,at_offset(data.projected,c),at_offset(data.projected,c+1))
        if area==0.0
            return 0.0
        end
        if area<0.0
            swap::Int = b
            b = c
            c = swap
            area = -area
        end
        e1::Float64 = scene_edge(data,b,c,x,y)
        e2::Float64 = scene_edge(data,c,a,x,y)
        e3::Float64 = scene_edge(data,a,b,x,y)
        if !scene_inside(data,e1,b,c) || !scene_inside(data,e2,c,a) || !scene_inside(data,e3,a,b)
            return 0.0
        end
        value::Float64 = (e1*at_offset(data.projected,a+2)+e2*at_offset(data.projected,b+2)+e3*at_offset(data.projected,c+2))/area
        return value
    end

    """Read an 8-bit channel from a packed RGBA word."""
    function scene_channel(color::UInt32,shift::Int)::UInt32
        return (color >> shift) & UInt32(255)
    end

    """Mask the scene over a background, then composite a premultiplied annotation."""
    function scene_overlay_channel(color::UInt32,background::UInt32,label::UInt32,mask::UInt32,shift::Int)::UInt32
        clipped::UInt32 = (scene_channel(color,shift)*mask+scene_channel(background,shift)*(UInt32(255)-mask)+UInt32(127))÷UInt32(255)
        result::UInt32 = scene_channel(label,shift)+(clipped*(UInt32(255)-scene_channel(label,24))+UInt32(127))÷UInt32(255)
        return result
    end

    """Write the color, object ID, and reciprocal-depth words for one pixel."""
    function scene_pixel(data,p::PointI,width::Int,height::Int)::Nothing
        size::Int = width*height
        i::Int = p.y*width+p.x
        color::UInt32 = at_offset(data.words,40)
        id::UInt32 = UInt32(0)
        depth::Float64 = 0.0
        x::Float64 = Float64(p.x*SUBPIXEL+HALF_SAMPLE)
        y::Float64 = Float64(p.y*SUBPIXEL+HALF_SAMPLE)
        for face in 0:(Int(at_offset(data.words,41))-1)
            base::Int = face*POLYGON_WORDS
            count::Int = Int(at_offset(data.projected,base))
            if count<3 || x<at_offset(data.projected,base+3) || x>at_offset(data.projected,base+5) ||
                    y<at_offset(data.projected,base+4) || y>at_offset(data.projected,base+6)
                continue
            end
            object_id::UInt32 = UInt32(at_offset(data.projected,base+2))
            a::Int = base+7
            b::Int = base+10
            for j in 2:(count-1)
                c::Int = base+7+3*j
                value::Float64 = scene_depth(data,a,b,c,x,y)
                if value>depth || (value==depth && value>0.0 && object_id<id)
                    depth = value
                    id = object_id
                    color = UInt32(at_offset(data.projected,base+1))
                end
                b = c
            end
        end
        if id!=UInt32(0)
            color = scene_effect(data,color,id,UInt32(p.x),UInt32(p.y))
        end
        if at_offset(data.words,43)!=UInt32(0)
            mask::UInt32 = (at_offset(data.overlay,size+i÷4) >> (8*(i%4))) & UInt32(255)
            background::UInt32 = at_offset(data.words,43)
            label::UInt32 = at_offset(data.overlay,i)
            red::UInt32 = scene_overlay_channel(color,background,label,mask,0)
            green::UInt32 = scene_overlay_channel(color,background,label,mask,8)
            blue::UInt32 = scene_overlay_channel(color,background,label,mask,16)
            alpha::UInt32 = scene_overlay_channel(color,background,label,mask,24)
            color = red | (green << 8) | (blue << 16) | (alpha << 24)
            if mask==UInt32(0)
                id = UInt32(0)
                depth = 0.0
            end
        end
        data.pixels[i+1] = color
        data.pixels[size+i+1] = id
        data.pixels[2*size+2*i+1] = depth_low(depth)
        data.pixels[2*size+2*i+2] = depth_high(depth)
        return nothing
    end
end

end
