import Vellum: Scene3D as Scene

"""UInt32 words preceding the packed scene vertices and zero-based face indices."""
const SCENE_HEADER_WORDS = 44
"""Packed words per vertex, including three Float64 coordinates, color and object ID."""
const SCENE_VERTEX_WORDS = 8
"""Float64 words for one clipped polygon's bounds, identity and projected vertices."""
const SCENE_POLYGON_WORDS = 7+3Scene.MAX_CLIPPED_VERTICES

"""
    scene_program()

Generate the two-pass scene compute shader. The first dispatch walks the
indexed faces, clips them in camera space and writes subpixel polygons. The
second dispatch gives each pixel one writer for its color, ID and depth.
"""
function scene_program(effect=nothing)
    buffers = ShaderBuffer[
        ShaderBuffer(0,:SceneInputs,:words,:UInt32,:read), ShaderBuffer(1,:Polygons,:projected,:Float64,:readwrite),
        ShaderBuffer(2,:Overlay,:overlay,:UInt32,:read), ShaderBuffer(3,:SceneOutputs,:pixels,:UInt32,:write)]
    pass = [(name,:Int) for name in fieldnames(Backend.QueueKernel.DrawPass)]
    constants = [:FACE_HEADER_WORDS=>SCENE_HEADER_WORDS, :FACE_VERTEX_WORDS=>SCENE_VERTEX_WORDS,
        :FACE_POLYGON_WORDS=>SCENE_POLYGON_WORDS, :FACE_SUBPIXEL=>Scene.SUBPIXEL,
        :POLYGON_WORDS=>SCENE_POLYGON_WORDS, :SUBPIXEL=>Scene.SUBPIXEL, :HALF_SAMPLE=>Scene.HALF_SAMPLE]
    helpers = [
        :(function face_read_double(i::Int)::Float64
            return packDouble2x32(UVec2(at_offset(words,i),at_offset(words,i+1)))
        end),
        :(function face_round_even(x::Float64)::Float64
            return roundEven(x)
        end),
        :(function depth_low(value::Float64)::UInt32
            return unpackDouble2x32(value).x
        end),
        :(function depth_high(value::Float64)::UInt32
            return unpackDouble2x32(value).y
        end)]
    functions = join(shader_function.(helpers))
    if effect === nothing
        effect_body = :(function scene_effect(color::UInt32,id::UInt32,x::UInt32,y::UInt32)::UInt32
            return color
        end)
        effect_code = shader_function(effect_body)
    else
        components = [
            :(function effect_red(c::UInt32)::UInt32; return c & UInt32(255); end),
            :(function effect_green(c::UInt32)::UInt32; return (c >> 8) & UInt32(255); end),
            :(function effect_blue(c::UInt32)::UInt32; return (c >> 16) & UInt32(255); end),
            :(function effect_rgb(r::UInt32,g::UInt32,b::UInt32)::UInt32
                return min(r,UInt32(255)) | (min(g,UInt32(255)) << 8) | (min(b,UInt32(255)) << 16)
            end)]
        effect_body = :(function scene_effect(color::UInt32,id::UInt32,x::UInt32,y::UInt32)::UInt32
            return (user_effect(color,id,x,y,UInt32(pass.x),UInt32(pass.y),UInt32(pass.first),UInt32(pass.stop)) & UInt32(0x00ffffff)) | UInt32(0xff000000)
        end)
        # Explicit legacy user shader input remains supported by SceneEffect.
        effect_code = join(shader_function.(components)) * effect.vulkan_glsl * "\n" * shader_function(effect_body)
    end
    entry = :(function main()::Nothing
        if pass.mode==0
            face::Int = Int(gl_WorkGroupID.x)*64+Int(gl_LocalInvocationIndex)
            if face<Int(at_offset(words,41))
                face_project(face,pass.width,pass.height)
            end
        else
            p::PointI = PointI(gl_GlobalInvocationID.xy)
            if p.x<pass.width && p.y<pass.height
                scene_pixel(p,pass.width,pass.height)
            end
        end
        return nothing
    end)
    return shader_preamble(buffers,[:DrawPass=>pass],constants) * functions * SceneFaceKernel.SCENE_FACE_FUNCTIONS * effect_code * ScenePixelKernel.SCENE_PIXEL_FUNCTIONS * shader_function(entry)
end
