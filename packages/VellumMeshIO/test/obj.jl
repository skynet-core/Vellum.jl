@testset "OBJ polygon topology, grouping and separate indices" begin
    model = """
    # A concave outline with a texture seam and an independent normal pool.
    o Capot bleu
    g façade hidden
    v 0 0 0 1
    v 4 0 0
    v 4 4 0
    v 2 1 0
    v 0 4 0
    vt 1
    vt 0.25 0.75 0
    vn 0 0 1
    s 7
    f -5/2/1 -4/1/1 -3/2/1 \\
       -2/1/1 -1/2/1 # crease
    o
    g
    s 0
    f 1//1 2//1 5//1
    f 3/1 4/2 5/2
    f 1 2 4
    """
    asset = readmesh(IOBuffer(model); format=:obj)
    @test length(asset.positions) == 5
    @test asset.texcoords == [(1.0, 0.0), (0.25, 0.75)]
    @test asset.normals == [(0.0, 0.0, 1.0)]
    @test length(asset.faces) == 4
    first_face = first(asset.faces)
    @test first_face.object == "Capot bleu"
    @test collect(first_face.groups) == ["façade", "hidden"]
    @test first_face.smoothing == "7"
    @test getproperty.(first_face.corners, :position) == [1, 2, 3, 4, 5]
    @test getproperty.(first_face.corners, :texcoord) == [2, 1, 2, 1, 2]
    @test all(c -> c.normal == 1, first_face.corners)
    @test isempty(asset.faces[2].object) && isempty(asset.faces[2].groups)
    @test asset.faces[2].smoothing == "off"
    @test all(c -> c.texcoord == 0 && c.normal == 1, asset.faces[2].corners)
    @test all(c -> c.normal == 0, asset.faces[3].corners)
    @test all(c -> c.texcoord == c.normal == 0, asset.faces[4].corners)

    output = IOBuffer()
    writemesh(output, asset; format=:obj)
    replay = readmesh(seekstart(output); format=:obj)
    @test replay.positions == asset.positions
    @test replay.normals == asset.normals && replay.texcoords == asset.texcoords
    for (a, b) in zip(asset.faces, replay.faces)
        @test (a.corners, a.groups, a.object, a.smoothing) == (b.corners, b.groups, b.object, b.smoothing)
    end
end

@testset "OBJ diffuse material sidecars" begin
    geometry = """
    mtllib colors.mtl grayscale.mtl
    mtllib colors.mtl
    v 0 0 0
    v 1 0 0
    v 0 1 0
    usemtl Rouge vif
    f 1 2 3
    usemtl Gris
    f 1 3 2
    """
    files = Dict("colors.mtl" => "newmtl Rouge vif\nKd 0.75 0.125 0.25\n",
                 "grayscale.mtl" => "newmtl Gris\nKd 0.25\n")
    loaded = String[]
    function resolve_mtl(filename)
        push!(loaded, filename)
        return collect(codeunits(files[filename]))
    end
    asset = readmesh(IOBuffer(geometry); format=:obj, resolver=resolve_mtl)
    @test loaded == ["colors.mtl", "grayscale.mtl"]
    @test asset.materials == Dict("Rouge vif" => (0.75, 0.125, 0.25), "Gris" => (0.25, 0.25, 0.25))
    @test getproperty.(asset.faces, :material) == ["Rouge vif", "Gris"]
    mktempdir() do dir
        path = joinpath(dir, "two triangles.obj")
        writemesh(path, asset)
        @test occursin("mtllib ", read(path, String))
        companion = only(filter(p -> endswith(p, ".mtl"), readdir(dir)))
        @test occursin("newmtl Rouge vif", read(joinpath(dir, companion), String))
        replay = readmesh(path)
        @test replay.materials == asset.materials
        @test getproperty.(replay.faces, :material) == getproperty.(asset.faces, :material)
    end
    @test_throws ArgumentError readmesh(IOBuffer(replace(geometry, "usemtl Gris" => "usemtl absent"));
                                        format=:obj, resolver=resolve_mtl)
    for content in ("newmtl A\nKd 1 0 0\nmap_Kd tile.png\n", "newmtl A\n", "Kd 1 0 0\n",
                    "newmtl A\nKd 1 0 0\nnewmtl A\nKd 1 1 0\n", "newmtl A\nKd 2 1 0\n")
        @test_throws ArgumentError readmesh(IOBuffer(geometry); format=:obj,
                                            resolver=_ -> collect(codeunits(content)))
    end
end

@testset "OBJ rejects malformed geometry and bounds counts while parsing" begin
    vertices = "v 0 0 0\nv 1 0 0\nv 0 1 0\n"
    for record in ("f 0 2 3", "f -4 -2 -1", "f 1 2 4", "f 1/0 2 3", "f 1// 2 3",
                   "f 1/ 2 3", "f 1/2/3/4 2 3", "f 1 2", "f / 2 3", "v NaN 0 1",
                   "v 1 2 3 4", "vt 2 3 1", "s -1", "curv 0 1 1 2 3", "f 1 2 3 \\")
        @test_throws ArgumentError readmesh(IOBuffer(vertices * record); format=:obj)
    end
    @test_throws ArgumentError readmesh(IOBuffer(UInt8[0xff]); format=:obj)
    @test_throws ArgumentError readmesh(IOBuffer(vertices * "f 1 2 3"); format=:obj,
                                        limits=MeshLimits(max_vertices=2))
    @test_throws ArgumentError readmesh(IOBuffer(vertices * "f 1 2 3\nf 1 3 2"); format=:obj,
                                        limits=MeshLimits(max_corners=5))
    @test_throws ArgumentError readmesh(IOBuffer(vertices * "f 1 2 3 1"); format=:obj,
                                        limits=MeshLimits(max_face_corners=3))
    bad_smoothing = MeshFace(MeshCorner.(1:3); smoothing="1\nv 0 0 0")
    asset = MeshAsset([(0, 0, 0), (1, 0, 0), (0, 1, 0)], [bad_smoothing])
    @test_throws ArgumentError writemesh(IOBuffer(), asset; format=:obj)
end
