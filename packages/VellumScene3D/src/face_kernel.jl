"""CPU-executable face clipping and projection, lowered into the Vulkan scene pass."""
module SceneFaceKernel
using Vellum.VulkanBackend.QueueKernel: MVector, at_offset
using ..SceneKernelLowering: @scene_kernel
import Vellum.Scene3D as Scene

const VertexBuffer = MVector{3Scene.MAX_CLIPPED_VERTICES,Float64}
const FACE_HEADER_WORDS = 44
const FACE_VERTEX_WORDS = 8
const FACE_POLYGON_WORDS = 7+3Scene.MAX_CLIPPED_VERTICES
const FACE_SUBPIXEL = Scene.SUBPIXEL

"""Decode two little-endian packet words as the original IEEE-754 Float64."""
function face_read_double(data,i::Int)::Float64
    bits = UInt64(at_offset(data.words,i)) | (UInt64(at_offset(data.words,i+1)) << 32)
    return reinterpret(Float64,bits)
end
"""Round projected fixed-point coordinates to nearest, ties to even."""
face_round_even(x::Float64) = round(x,RoundNearest)

"""A read-only bounded vertex view; input and output views must not alias."""
struct FaceInput
    buffer::VertexBuffer
end
"""A write-only bounded vertex view; input and output views must not alias."""
struct FaceOutput
    buffer::VertexBuffer
end
Base.getindex(view::FaceInput,i::Int) = view.buffer[i]
Base.setindex!(view::FaceOutput,value,i::Int) = setindex!(view.buffer,value,i)
face_input(buffer::VertexBuffer) = FaceInput(buffer)
face_output(buffer::VertexBuffer) = FaceOutput(buffer)

@scene_kernel SCENE_FACE_FUNCTIONS begin
    """One ordered camera basis projection from a packed world vertex."""
    function face_camera_coordinate(data,offset::Int,basis::Int)::Float64
        x::Float64 = face_read_double(data,offset)-face_read_double(data,0)
        y::Float64 = face_read_double(data,offset+2)-face_read_double(data,2)
        z::Float64 = face_read_double(data,offset+4)-face_read_double(data,4)
        value::Float64 = x*face_read_double(data,basis)+y*face_read_double(data,basis+2)+z*face_read_double(data,basis+4)
        return value
    end

    """Clip the flat xyz buffer against a plane into a distinct bounded buffer."""
    function face_cut(points::FaceInput,clipped::FaceOutput,count::Int,nx::Float64,ny::Float64,nz::Float64,d::Float64)::Int
        size::Int = 0
        px::Float64 = points[3*count-2]
        py::Float64 = points[3*count-1]
        pz::Float64 = points[3*count]
        before::Float64 = px*nx+py*ny+pz*nz+d
        for i in 1:count
            x::Float64 = points[3*i-2]
            y::Float64 = points[3*i-1]
            z::Float64 = points[3*i]
            after::Float64 = x*nx+y*ny+z*nz+d
            if (before<0.0)!=(after<0.0) && before!=0.0 && after!=0.0
                t::Float64 = before/(before-after)
                ix::Float64 = px+t*(x-px)
                iy::Float64 = py+t*(y-py)
                iz::Float64 = pz+t*(z-pz)
                size += 1
                clipped[3*size-2] = ix
                clipped[3*size-1] = iy
                clipped[3*size] = iz
            end
            if after>=0.0
                size += 1
                clipped[3*size-2] = x
                clipped[3*size-1] = y
                clipped[3*size] = z
            end
            px = x
            py = y
            pz = z
            before = after
        end
        return size
    end

    """Clip and project one face into the fixed polygon packet used by the pixel pass."""
    function face_project(data,face::Int,width::Int,height::Int)::Nothing
        indices::Int = FACE_HEADER_WORDS+Int(at_offset(data.words,42))*FACE_VERTEX_WORDS+3*face
        base::Int = face*FACE_POLYGON_WORDS
        first_vertex::Int = FACE_HEADER_WORDS+Int(at_offset(data.words,indices))*FACE_VERTEX_WORDS
        points::VertexBuffer = VertexBuffer(undef)
        clipped::VertexBuffer = VertexBuffer(undef)
        for i in 0:2
            offset::Int = FACE_HEADER_WORDS+Int(at_offset(data.words,indices+i))*FACE_VERTEX_WORDS
            points[3*i+1] = face_camera_coordinate(data,offset,8)
            points[3*i+2] = face_camera_coordinate(data,offset,16)
            points[3*i+3] = face_camera_coordinate(data,offset,24)
        end
        sx::Float64 = face_read_double(data,32)
        sy::Float64 = face_read_double(data,34)
        count::Int = 3
        plane::Int = 0
        while plane<6 && count>=3
            nx::Float64 = 0.0
            ny::Float64 = 0.0
            nz::Float64 = 0.0
            d::Float64 = 0.0
            if plane==0
                nx = 1.0
                nz = sx
            elseif plane==1
                nx = -1.0
                nz = sx
            elseif plane==2
                ny = 1.0
                nz = sy
            elseif plane==3
                ny = -1.0
                nz = sy
            elseif plane==4
                nz = 1.0
                d = -face_read_double(data,36)
            else
                nz = -1.0
                d = face_read_double(data,38)
            end
            count = face_cut(face_input(points),face_output(clipped),count,nx,ny,nz,d)
            for i in 1:(3*count)
                points[i] = clipped[i]
            end
            plane += 1
        end
        data.projected[base+1] = Float64(count)
        if count<3
            return nothing
        end
        data.projected[base+2] = Float64(at_offset(data.words,first_vertex+6))
        data.projected[base+3] = Float64(at_offset(data.words,first_vertex+7))
        lox::Float64 = Float64(width)*Float64(FACE_SUBPIXEL)
        loy::Float64 = Float64(height)*Float64(FACE_SUBPIXEL)
        hix::Float64 = 0.0
        hiy::Float64 = 0.0
        for i in 0:(count-1)
            inverse::Float64 = 1.0/points[3*i+3]
            x::Float64 = (1.0+points[3*i+1]*inverse/sx)*Float64(width)/2.0
            y::Float64 = (1.0-points[3*i+2]*inverse/sy)*Float64(height)/2.0
            px::Float64 = face_round_even(clamp(x,0.0,Float64(width))*Float64(FACE_SUBPIXEL))
            py::Float64 = face_round_even(clamp(y,0.0,Float64(height))*Float64(FACE_SUBPIXEL))
            offset::Int = base+7+3*i
            data.projected[offset+1] = px
            data.projected[offset+2] = py
            data.projected[offset+3] = inverse
            lox = min(lox,px)
            loy = min(loy,py)
            hix = max(hix,px)
            hiy = max(hiy,py)
        end
        data.projected[base+4] = lox
        data.projected[base+5] = loy
        data.projected[base+6] = hix
        data.projected[base+7] = hiy
        return nothing
    end
end
end
