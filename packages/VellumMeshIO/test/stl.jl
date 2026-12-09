@testset "Unitless ASCII and binary STL" begin
    # Construct binary records independently of the package writer.
    function binary_fixture()
        io = IOBuffer()
        header = zeros(UInt8, 80)
        header[1:5] .= codeunits("solid")
        write(io, header, htol(UInt32(2)))
        for xyz in ((0,0,1, 0,0,0, 1,0,0, 0,1,0), (0,0,1, 1,0,0, 1,1,0, 0,1,0))
            for v in xyz
                write(io, htol(reinterpret(UInt32, Float32(v))))
            end
            write(io, UInt16(0))
        end
        return take!(io)
    end
    function exported(asset, format; allow_loss=false)
        io = IOBuffer()
        writemesh(io, asset; format, allow_loss)
        return take!(io)
    end
    function input(bytes; kwargs...)
        return readmesh(IOBuffer(bytes); format=:stl, kwargs...)
    end
    function triangles(asset)
        return [[asset.positions[c.position] for c in f.corners] for f in asset.faces]
    end
    fixture = binary_fixture()
    b = input(fixture)
    @test length(b.positions) == 4 && length(b.faces) == 2
    @test b.normals == [(0.0, 0.0, 1.0)]
    @test all(all(c.normal == 1 for c in f.corners) for f in b.faces)
    @test map(c -> c.position, b.faces[2].corners) == [2, 4, 3]
    @test exported(b,:stl)[81:end] == fixture[81:end]
    @test triangles(input(exported(b,:stl_ascii))) == triangles(b)

    facet = """
        facet normal 0.0 0 1e0
          outer  loop
            vertex  0 0 0
            vertex +1.0 0 0
            vertex  0 1e0 0
          endloop
        endfacet
        """
    ascii = "solid left shoe\n$facet\nendsolid left shoe\nsolid right\n$facet\nendsolid\n"
    a = input(replace(ascii, "\n"=>"\r\n"))
    @test [f.object for f in a.faces] == ["left shoe", "right"]
    @test a.positions == [(0,0,0), (1,0,0), (0,1,0)]
    @test a.normals == [(0,0,1)]
    again = input(exported(a,:stl_ascii))
    @test [f.object for f in again.faces] == ["left shoe", "right"]
    @test triangles(again) == triangles(a)
    @test_throws ArgumentError exported(a,:stl)
    @test triangles(input(exported(a,:stl;allow_loss=true))) == triangles(a)

    @test_throws ArgumentError input(fixture[1:end-1])
    @test_throws ArgumentError input(vcat(fixture, UInt8(0)))
    attrs = copy(fixture)
    attrs[end] = 1
    @test_throws ArgumentError input(attrs)
    infinite = copy(fixture)
    infinite[85:88] .= (0, 0, 0x80, 0x7f)
    @test_throws ArgumentError input(infinite)
    for damaged in (replace(ascii,"endloop"=>"endsolid"),replace(ascii,"facet normal 0.0"=>"facet normal NaN"),
                    replace(ascii,"vertex +1.0 0 0"=>"vertex +1.0 0"),ascii*"trailing text",
                    replace(ascii,"endsolid left shoe"=>"endsolid other"))
        @test_throws ArgumentError input(damaged)
    end
    @test_throws ArgumentError input(fixture; limits=MeshLimits(max_vertices=3))
    @test_throws ArgumentError input(ascii; limits=MeshLimits(max_faces=1))
    @test_throws ArgumentError input(fixture; limits=MeshLimits(max_corners=5))
    @test_throws ArgumentError input(fixture; limits=MeshLimits(max_bytes=length(fixture)-1))

    square = [(0,0,0), (1,0,0), (1,1,0), (0,1,0)]
    quad = MeshAsset(square,[MeshFace(MeshCorner.(1:4))])
    @test_throws ArgumentError exported(quad,:stl)
    split = input(exported(quad,:stl;allow_loss=true))
    @test length(split.faces) == 2 && Set(split.positions) == Set(square)
    @test split.normals == [(0,0,1)]
    different_normals = MeshAsset(square[1:3], [MeshFace([MeshCorner(1,0,1),MeshCorner(2,0,2),MeshCorner(3,0,2)])];
                                  normals=[(1,0,0),(0,1,0)])
    @test_throws ArgumentError exported(different_normals,:stl_ascii)
    @test input(exported(different_normals,:stl_ascii;allow_loss=true)).normals == [(0,0,1)]
    fractional = MeshAsset([(0.1,0,0),(1,0,0),(0,1,0)], [MeshFace(MeshCorner.(1:3))])
    @test_throws ArgumentError exported(fractional,:stl)
    @test input(exported(fractional,:stl_ascii)).positions == fractional.positions
    @test input(exported(fractional,:stl;allow_loss=true)).positions[1][1] == Float64(0.1f0)
    outside = MeshAsset([(1e100,0,0),(2e100,0,0),(0,1e100,0)], [MeshFace(MeshCorner.(1:3))])
    @test_throws ArgumentError exported(outside,:stl;allow_loss=true)
end
