using Test
using VellumMeshIO

@testset "Asset ownership and import limits" begin
    positions = [(0.0, 0.0, 0.0), (1.0, 0.0, 0.0), (0.0, 1.0, 0.0)]
    faces = [MeshFace(MeshCorner.(1:3); material="rouge")]
    materials = Dict("rouge" => (1.0, 0.0, 0.0))
    asset = MeshAsset(positions, faces; materials)
    positions[1] = (8.0, 8.0, 8.0)
    faces[1].corners[1] = MeshCorner(3)
    empty!(materials)
    @test asset.positions[1] == (0.0, 0.0, 0.0)
    @test asset.faces[1].corners[1].position == 1
    @test asset.materials["rouge"] == (1.0, 0.0, 0.0)
    @test_throws ArgumentError MeshCorner(0)
    @test_throws ArgumentError MeshFace(MeshCorner.(1:2))
    @test_throws ArgumentError MeshAsset(positions, faces)
    @test_throws ArgumentError MeshAsset([(Inf, 0, 0)], MeshFace[])
    @test_throws ArgumentError MeshAsset(positions, [MeshFace(MeshCorner.([1, 2, 4]))])
    @test_throws ArgumentError MeshLimits(max_bytes=-1)
    @test_throws ArgumentError MeshLimits(max_vertices=typemax(Int))

    obj = "mtllib a.mtl b.mtl\nv 0 0 0\nv 1 0 0\nv 0 1 0\nusemtl red\nf 1 2 3\n"
    mtls = Dict("a.mtl" => "newmtl red\nKd 1 0 0\n", "b.mtl" => "newmtl teal\nKd 0 1 1\n")
    total = sizeof(obj) + sum(sizeof, values(mtls))
    for encode in (IOBuffer, x -> collect(codeunits(x)))
        resolver = name -> encode(mtls[name])
        load(budget) = readmesh(IOBuffer(obj); format=:obj, resolver, limits=MeshLimits(max_bytes=budget))
        @test length(load(total).materials) == 2
        @test_throws ArgumentError load(total - 1)
        @test_throws ArgumentError load(sizeof(obj) - 1)
    end
    @test_throws ArgumentError readmesh(IOBuffer(obj); format=:obj)
    mktempdir() do dir
        path = joinpath(dir, "triangle.OBJ")
        write(path, obj)
        for (name, contents) in mtls
            write(joinpath(dir, name), contents)
        end
        @test length(readmesh(path; limits=MeshLimits(max_bytes=total)).faces) == 1
        @test_throws ArgumentError readmesh(path; limits=MeshLimits(max_bytes=total - 1))
        subdir = mkdir(joinpath(dir, "models"))
        nested = joinpath(subdir, "triangle.obj")
        write(nested, replace(obj, "a.mtl b.mtl" => "../a.mtl"))
        @test_throws ArgumentError readmesh(nested)
        write(nested, replace(obj, "a.mtl b.mtl" => "missing.mtl"))
        @test_throws "missing.mtl" readmesh(nested)
    end
end

@testset "Format discovery and file replacement" begin
    profiles = meshformats()
    @test all(id -> any(p -> p.format == id && p.read && p.write, profiles), (:obj, :stl))
    @test_throws ArgumentError readmesh(IOBuffer("xyz"); format=:unknown)
    triangle = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]
    face = MeshFace(MeshCorner.(1:3); material="ink")
    asset = MeshAsset(triangle, [face]; materials=Dict("ink" => (0, 0, 0)))
    @test_throws ArgumentError writemesh(IOBuffer(), asset; format=:unknown)
    output = IOBuffer()
    @test_throws ArgumentError writemesh(output, asset; format=:obj)
    @test_throws ArgumentError writemesh(output, asset; format=:obj, material_io=output)
    mktempdir() do dir
        path = joinpath(dir, "triangle.obj")
        @test writemesh(path, asset) == path
        original = Dict(file => read(joinpath(dir, file)) for file in readdir(dir))
        @test length(original) == 2
        # A second face fails during OBJ encoding after a new MTL has been prepared.
        asset.materials["ink"] = (0.25, 0.5, 0.75)
        push!(asset.faces, MeshFace(MeshCorner.(1:3); object="two\nlines", material="ink"))
        @test_throws ArgumentError writemesh(path, asset)
        @test original == Dict(file => read(joinpath(dir, file)) for file in readdir(dir))
        @test only(values(readmesh(path).materials)) == (0, 0, 0)
        pop!(asset.faces)
        writemesh(path, asset)
        @test readmesh(path).materials == asset.materials
        @test all(file -> isfile(joinpath(dir, file)), keys(original))
        obj = read(path)
        @test_throws ArgumentError writemesh(path, asset; format=:unknown)
        @test read(path) == obj
    end
end

@testset "Headless editing and round trip above 512 triangles" begin
    # 24 x 24 quads split into 1,152 independently addressable triangles.
    stride = 25
    positions = [(x, y, 0) for y in 0:24 for x in 0:24]
    faces = MeshFace[]
    for y in 1:24, x in 1:24
        a = (y - 1) * stride + x
        b, c, d = a + 1, a + stride + 1, a + stride
        push!(faces, MeshFace(MeshCorner.([a, b, c])), MeshFace(MeshCorner.([a, c, d])))
    end
    grid = MeshAsset(positions, faces)
    grid.positions[end] = (24.0, 24.0, 1.0)
    for format in (:obj, :stl)
        encoded = IOBuffer()
        writemesh(encoded, grid; format)
        decoded = readmesh(seekstart(encoded); format)
        @test length(decoded.faces) == 1152
        @test Set(decoded.positions) == Set(grid.positions)
        @test all(zip(decoded.faces, grid.faces)) do (a, b)
            [decoded.positions[c.position] for c in a.corners] == [grid.positions[c.position] for c in b.corners]
        end
    end
    @test isnothing(Base.get_extension(VellumMeshIO, :VellumMeshSceneExt))
end

include("obj.jl")
include("stl.jl")
include("gltf_accessors.jl")
include("gltf_container.jl")
include("gltf_encode.jl")
include("tool.jl")
include("ply.jl")
