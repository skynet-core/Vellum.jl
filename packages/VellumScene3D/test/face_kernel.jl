using Test, Random, Vellum
import VellumScene3D
const FaceKernel = VellumScene3D.Engine.SceneFaceKernel
const SceneEngine = VellumScene3D.Engine

module SceneDirectionTest
using VellumScene3D.Engine.SceneKernelLowering: @scene_kernel
using VellumScene3D.Engine.SceneFaceKernel: FaceInput, FaceOutput
@scene_kernel DIRECTION_SOURCE begin
    function copy_first(source::FaceInput,destination::FaceOutput)::Nothing
        destination[1] = source[1]
        return nothing
    end
end
end

"""Pack one triangle in the production scene word ABI, with an identity camera."""
function face_packet(points;near=0.25,far=5.0,sx=1.0,sy=1.0)
    words = zeros(UInt32,44+3*8+3)
    function putdouble(offset,value)
        bits = reinterpret(UInt64,Float64(value))
        words[offset+1] = UInt32(bits & 0xffffffff)
        words[offset+2] = UInt32(bits>>32)
    end
    camera = (0,0,0,0, 1,0,0,0, 0,1,0,0, 0,0,1,0, sx,sy,near,far)
    for (i,value) in pairs(camera)
        putdouble(2(i-1),value)
    end
    words[42] = 1
    words[43] = 3
    for (i,p) in pairs(points)
        base = 44+8(i-1)
        for j in 1:3
            putdouble(base+2(j-1),p[j])
        end
        words[base+7] = 0xff123456
        words[base+8] = 17
    end
    words[end-2:end] = [0,1,2]
    return (;words,projected=fill(-999.0,FaceKernel.FACE_POLYGON_WORDS))
end

"""Compare the typed face packet to the independently implemented SceneCPU clipping and projection."""
function compare_face(points;near=0.25,far=5.0,sx=1.0,sy=1.0,width=8,height=8)
    F = FaceKernel
    data = face_packet(points;near,far,sx,sy)
    F.face_project(data,0,width,height)
    input = Vector{NTuple{3,Float64}}(undef,12)
    output = similar(input)
    for (i,p) in pairs(points)
        input[i] = Float64.(p)
    end
    planes = ((1.,0.,sx,0.),(-1.,0.,sx,0.),(0.,1.,sy,0.),(0.,-1.,sy,0.),
              (0.,0.,1.,-near),(0.,0.,-1.,far))
    n = 3
    for plane in planes
        n<3 && break
        n = SceneEngine.plane_cut!(output,input,n,plane)
        input,output = output,input
    end
    @test data.projected[1]==n
    if n>=3
        expected = [SceneEngine.project(input[i],width,height,sx,sy) for i in 1:n]
        @test data.projected[2:3] == [Float64(0xff123456),17.0]
        @test data.projected[4:7] == [minimum(p[1] for p in expected),minimum(p[2] for p in expected),
                                      maximum(p[1] for p in expected),maximum(p[2] for p in expected)]
        for i in 1:n
            @test data.projected[8+3(i-1):10+3(i-1)] == collect(expected[i])
        end
    end
end

@testset "CPU-executable scene face kernel" begin
    @test occursin("in double source[36], out double destination[36]",SceneDirectionTest.DIRECTION_SOURCE)
    input = FaceKernel.VertexBuffer(undef)
    output = FaceKernel.VertexBuffer(undef)
    input[1] = 3.25
    SceneDirectionTest.copy_first(FaceKernel.face_input(input),FaceKernel.face_output(output))
    @test output[1] == 3.25
    @test_throws ArgumentError macroexpand(SceneDirectionTest,:(@scene_kernel BAD begin
        function invalid(buffer::VertexBuffer)::Nothing
            return nothing
        end
    end))
    for z in (prevfloat(0.25),0.25,nextfloat(0.25))
        compare_face(((-0.5,-0.5,z),(0.5,-0.5,1.0),(0.0,0.5,1.0)))
        compare_face(((-0.5,-0.5,z),(0.5,-0.5,0.1),(0.0,0.5,0.1)))
    end
    for tie in (100.5,101.5,512.5,513.5)
        x = 2*(tie/(256*8))-1
        for v in (prevfloat(x),x,nextfloat(x))
            compare_face(((v,-0.3,1.0),(0.5,-0.3,1.0),(0.0,0.5,1.0)))
        end
    end
    rng = MersenneTwister(0x57a9)
    for _ in 1:300
        points = ntuple(_ -> (4rand(rng)-2,4rand(rng)-2,6rand(rng)+0.05),3)
        compare_face(points)
    end
end
