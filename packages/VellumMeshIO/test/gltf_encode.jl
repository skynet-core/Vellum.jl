@testset "Mesh exports and explicit cross-format conversion" begin
    @test Set((:obj,:stl,:ply,:gltf,:glb)) ⊆ Set(p.format for p in meshformats() if p.read && p.write)
    points = [(0.,0.,0.),(1.,0.,0.),(1.,1.,0.),(0.,1.,0.)]
    corners = MeshCorner.(1:4,4:-1:1,1)
    material = Dict("ink"=>(0.5,0.25,1.))
    uv = [(0.,0.),(1.,0.),(1.,1.),(0.,1.)]
    normals = [(0.,0.,1.)]
    faces = [MeshFace(corners[[1,2,3]]; object="page",material="ink"),
             MeshFace(corners[[1,3,4]]; object="page",material="ink")]
    mesh = MeshAsset(points,faces;texcoords=uv,normals,materials=material)
    mktempdir() do dir
        for suffix in ("gltf","glb")
            file = joinpath(dir,"page."*suffix)
            @test writemesh(file,mesh) == file
            source = readmesh(file)
            @test source isa GLTFAsset
            @test source.document["nodes"][1]["name"] == "page"
            primitive = only(only(source.document["meshes"])["primitives"])
            accessor(field) = VellumMeshIO.gltf_accessor(source,primitive["attributes"][field])
            @test accessor("POSITION") == points
            @test accessor("TEXCOORD_0") == [(u,1-v) for (u,v) in reverse(uv)]
            @test accessor("NORMAL") == fill(only(normals),4)
            @test VellumMeshIO.gltf_accessor(source,primitive["indices"]) == [0,1,2,0,2,3]
            @test only(source.document["materials"])["pbrMetallicRoughness"]["metallicFactor"] == 0
            @test source.images == []
            obj = joinpath(dir,"flattened.obj")
            @test_throws ArgumentError writemesh(obj,source)
            @test writemesh(obj,source;allow_loss=true) == obj
            flattened = readmesh(obj)
            @test flattened.positions == points
            @test flattened.texcoords == reverse(uv)
            @test all(isapprox.(only(values(flattened.materials)),material["ink"]))
            @test_throws ArgumentError writemesh(IOBuffer(),source;format=:stl)
            out = IOBuffer()
            writemesh(out,source;format=:stl,allow_loss=true)
            @test length(readmesh(seekstart(out);format=:stl).faces) == 2
            original = read(file)
            source.document["nodes"][1]["mesh"] = 1234
            @test_throws ArgumentError writemesh(file,source)
            @test read(file) == original
        end
    end
    function roundtrip(asset;allow_loss=false)
        out = IOBuffer()
        writemesh(out,asset;format=:glb,allow_loss)
        return readmesh(seekstart(out);format=:glb)
    end
    polygon = MeshAsset(points,[MeshFace(MeshCorner.(1:4))])
    @test_throws ArgumentError roundtrip(polygon)
    @test length(meshgeometry(roundtrip(polygon;allow_loss=true);allow_loss=true).faces) == 2
    @test_throws ArgumentError roundtrip(MeshAsset(points,[MeshFace(MeshCorner.(1:3))]))
    @test_throws ArgumentError roundtrip(MeshAsset([(0.1,0.,0.),points[2:3]...],[MeshFace(MeshCorner.(1:3))]))
    @test isempty(roundtrip(MeshAsset([],[])).buffers)
    partial = MeshAsset(points[1:3],[MeshFace([MeshCorner(1,1),MeshCorner(2),MeshCorner(3)])];texcoords=[(0.,1.)])
    @test_throws ArgumentError roundtrip(partial)
    @test isempty(meshgeometry(roundtrip(partial;allow_loss=true);allow_loss=true).texcoords)
end

@testset "Cesium BoxTextured independent interchange fixture" begin
    source = readmesh(joinpath(@__DIR__,"fixtures","BoxTextured.glb"))
    @test source.image_mimes == ["image/png"]
    @test_throws ArgumentError writemesh(IOBuffer(),source;format=:glb,limits=MeshLimits(max_decoded_bytes=0))
    @test_throws ArgumentError readmesh(joinpath(@__DIR__,"fixtures","BoxTextured.glb");limits=MeshLimits(max_decoded_bytes=287))
    @test length(source.document["meshes"]) == 1
    @test_throws ArgumentError meshgeometry(source)
    reference = meshgeometry(source;allow_loss=true)
    @test length(reference.positions) == length(reference.normals) == length(reference.texcoords) == 24
    @test length(reference.faces) == 12
    for format in (:gltf,:glb)
        io = IOBuffer()
        writemesh(io,source;format)
        asset = readmesh(seekstart(io);format)
        @test asset.images == source.images
        @test asset.document["nodes"] == source.document["nodes"]
        @test asset.document["materials"] == source.document["materials"]
        @test asset.document["textures"] == source.document["textures"]
        mesh = meshgeometry(asset;allow_loss=true)
        @test (mesh.positions,mesh.normals,mesh.texcoords) == (reference.positions,reference.normals,reference.texcoords)
        @test [f.corners for f in mesh.faces] == [f.corners for f in reference.faces]
    end
end
