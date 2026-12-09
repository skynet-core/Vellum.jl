using Test, Vellum
import VellumScene3D
const PixelKernel = VellumScene3D.Engine.ScenePixelKernel

"""Build the projected-polygon ABI without invoking Vulkan or face clipping."""
function pixel_fixture()
    K = PixelKernel
    width,height = 4,4
    words = zeros(UInt32,44)
    words[41] = 0xff000000
    words[42] = 3
    projected = zeros(Float64,3K.POLYGON_WORDS)
    function triangle(face,id,color,points,depth)
        base = face*K.POLYGON_WORDS
        projected[base+1:base+7] = [3,color,id,0,0,1024,1024]
        for (j,(x,y)) in enumerate(points)
            offset = base+7+3(j-1)
            projected[offset+1:offset+3] = [x,y,depth]
        end
    end
    # Two halves meet on their diagonal. An identical coplanar face has lower ID.
    triangle(0,9,0xff0000ff,((0,0),(1024,0),(1024,1024)),0.5)
    triangle(1,9,0xff0000ff,((0,0),(1024,1024),(0,1024)),0.5)
    triangle(2,3,0xff00ff00,((0,0),(1024,0),(1024,1024)),0.5)
    return (;width,height,words,projected,overlay=zeros(UInt32,width*height+cld(width*height,4)),pixels=zeros(UInt32,4width*height))
end

@testset "CPU-executable scene pixel kernel" begin
    K = PixelKernel
    data = pixel_fixture()
    for y in 0:3, x in 0:3
        K.scene_pixel(data,K.PointI(x,y),4,4)
    end
    @test all(!=(0x00000000),data.pixels[17:32])
    @test Set(data.pixels[17:32]) == Set(UInt32[3,9])
    @test all(data.pixels[2*16+2i+1]==0 && data.pixels[2*16+2i+2]==0x3fe00000 for i in 0:15)
    @test all(data.pixels[i]==(data.pixels[16+i]==3 ? 0xff00ff00 : 0xff0000ff) for i in 1:16)
    baseline = copy(data.pixels)
    # Nonuniform reciprocal depth, both windings, and a degenerate triangle.
    data.projected[10] = 0.25
    data.projected[13] = 0.5
    data.projected[16] = 1.0
    @test K.scene_depth(data,7,10,13,512.0,256.0) == 0.5
    @test K.scene_depth(data,7,13,10,512.0,256.0) == 0.5
    @test K.scene_depth(data,7,7,13,512.0,256.0) == 0.0
    data.projected[10] = data.projected[13] = data.projected[16] = 0.5
    # Zero, half and full masks; annotation is premultiplied RGBA.
    data.words[44] = 0xff612306
    fill!(data.overlay,0x4013051e)
    for i in 0:3
        data.overlay[17+i] = 0xff8000ff
    end
    for y in 0:3, x in 0:3
        K.scene_pixel(data,K.PointI(x,y),4,4)
    end
    for i in 0:15
        mask = ((0xff8000ff >> (8*(i%4))) & 0xff)
        old = baseline[i+1]
        color = UInt32(0)
        for shift in 0:8:24
            clipped = (((old>>shift)&0xff)*mask+((data.words[44]>>shift)&0xff)*(255-mask)+127)÷255
            result = ((0x4013051e>>shift)&0xff)+(clipped*(255-0x40)+127)÷255
            color |= UInt32(result)<<shift
        end
        @test data.pixels[i+1]==color
        @test data.pixels[17+i]==(iszero(mask) ? 0 : baseline[17+i])
        @test data.pixels[33+2i:34+2i]==(iszero(mask) ? [0,0] : baseline[33+2i:34+2i])
    end
end
