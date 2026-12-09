@testset "PLY scan properties and byte order" begin
    scan = """ply
format ascii 1.0
comment calibrated scan
obj_info camera 4
element vertex 4
property float32 z
property int x
property double y
property uint8 red
property uchar green
property uchar blue
property ushort confidence
property short temperature
property char quality
property uint scan_id
element face 1
property list uchar int vertex_indices
end_header
0 0 0 255 0 1 65530 -9 -5 2147483650
0 1 0 4 99 2 134 0 5 5
0 1 1 6 85 3 456 1 0 7
0 0 1 9 44 4 32769 16 1 8
4 0 1 2 3
"""
    readscan(source; kwargs...) = readmesh(IOBuffer(source); format=:ply, kwargs...)
    asset = readscan(replace(scan,"\n"=>"\r\n"))
    @test asset isa PLYAsset
    @test asset.vertices["confidence"] == UInt16[65530,134,456,32769]
    @test asset.vertices["quality"] == Int8[-5,5,0,1]
    @test asset.vertices["scan_id"] == UInt32[2147483650,5,7,8]
    @test asset.vertices["red"] == UInt8[255,4,6,9]
    @test asset.faces == [[1,2,3,4]]
    @test asset.metadata == ["comment calibrated scan","obj_info camera 4"]
    @test_throws ArgumentError meshgeometry(asset)
    @test only(meshgeometry(asset; allow_loss=true).faces).corners == MeshCorner.(1:4)
    @test any(p -> p.format==:ply && :vertex_colors in p.features, meshformats())
    asset.vertices["blue"][3] = 251
    for format in (:ply,:ply_ascii,:ply_little_endian,:ply_big_endian)
        io = IOBuffer()
        writemesh(io, asset; format)
        decoded = readmesh(seekstart(io); format=:ply)
        @test decoded.vertices == asset.vertices
        @test decoded.faces == asset.faces
        @test decoded.metadata == asset.metadata
        @test all(k -> eltype(decoded.vertices[k]) === eltype(asset.vertices[k]), keys(asset.vertices))
    end
    # Independently authored wire representation with multibyte scalars, count and indices.
    for (encoding, little) in (("binary_little_endian",true),("binary_big_endian",false))
        body = IOBuffer()
        print(body, "ply\nformat $encoding 1.0\nelement face 1\nproperty list ushort uint vertex_index\n",
              "element vertex 3\nproperty short x\nproperty float y\nproperty float z\nend_header\n")
        word(bytes) = write(body, little ? reverse(bytes) : bytes)
        word(UInt8[0,3])
        for index in UInt8[0,2,1]
            word(UInt8[0,0,0,index])
        end
        for x in (UInt8[0xff,0x00],UInt8[0x01,0x23],UInt8[0x05,0x67])
            word(x)
            word(UInt8[0x3f,0xc0,0,0]) # Float32(1.5)
            word(UInt8[0xbf,0,0,0])    # Float32(-0.5)
        end
        bytes = take!(body)
        decoded = readscan(bytes)
        @test decoded.faces == [[1,3,2]]
        @test decoded.vertices["x"] == Int16[-256,291,1383]
        @test decoded.vertices["y"] == fill(1.5f0,3)
        @test decoded.vertices["z"] == fill(-0.5f0,3)
        @test_throws ArgumentError readscan(bytes[1:end-1])
        @test_throws ArgumentError readscan(vcat(bytes,UInt8(0)))
    end
    for limits in (MeshLimits(max_vertices=3), MeshLimits(max_faces=0), MeshLimits(max_corners=3),
                   MeshLimits(max_face_corners=3), MeshLimits(max_decoded_bytes=32), MeshLimits(max_bytes=30))
        @test_throws ArgumentError readscan(scan; limits)
    end
    for (before, after) in (("ply\n","ply2\n"),("1.0","1.1"),("vertex 4","vertex -4"),("vertex 4","vertex 99999999999999999999"),
            ("vertex 4","voxel 4"),("float32 z","string z"),("int x","float z"),("int x","int intensity"),
            ("ushort confidence","list uchar int neighbors"),("element face 1","element face 1\nproperty float temperature"),
            ("list uchar int","list float int"),("list uchar int","list uchar float"),("vertex_indices","color_indices"),
            ("4 0 1 2 3","4 0 1 2 4"),("4 0 1 2 3","4 0 1 2 -1"),("4 0 1 2 3","2 0 1"),
            ("4 0 1 2 3","4 0 1 2"),("4 0 1 2 3","4 0 1 2 3 0"),("65530","65536"),("0 0 0 255","NaN 0 0 255"),
            ("end_header","end"),("end_header","element vertex 0\nend_header"),("uchar green","uchar x y"),
            ("element face 1","element face 1\nproperty list uchar int vertex_index"),("4 0 1 2 3","4 0 1 2 3\n10"))
        @test_throws ArgumentError readscan(replace(scan,before=>after))
    end
    points = PLYAsset(Dict(k=>[0.0,1] for k in ("x","y","z")),Vector{Int}[])
    @test isempty(meshgeometry(points).faces)
    io = IOBuffer()
    writemesh(io,points;format=:ply)
    @test isempty(readmesh(seekstart(io);format=:ply).faces)
    @test_throws ArgumentError PLYAsset(Dict(k=>Int64[1] for k in ("x","y","z")), [])
    push!(points.vertices["x"],123)
    @test_throws ArgumentError writemesh(IOBuffer(),points;format=:ply)
    mktempdir() do dir
        path = joinpath(dir,"scan.PLY")
        @test writemesh(path,asset) == path
        original = read(path)
        @test readmesh(path).vertices == asset.vertices
        push!(asset.faces[1],42)
        @test_throws ArgumentError writemesh(path,asset)
        @test read(path) == original
        pop!(asset.faces[1])
        push!(asset.metadata,"comment ok\nelement vertex 100")
        @test_throws ArgumentError writemesh(path,asset)
        pop!(asset.metadata)
        for f in (:obj, :stl, :glb, :gltf)
            @test_throws ArgumentError writemesh(IOBuffer(),asset;format=f)
            io = IOBuffer()
            writemesh(io,asset;format=f,allow_loss=true)
            @test position(io)>0
        end
    end
end

@testset "PLY polygon conversion" begin
    p = [(0.,0.,0.),(1.,0.,0.),(0.,1.,0.)]
    n = [(0.,0.,1.) for _ in 1:3]
    uv=[(0.,0.),(1.,0.),(0.,1.)]
    corners = [MeshCorner(i,i,i) for i in 1:3]
    mesh = MeshAsset(p,[MeshFace(corners)]; normals=n, texcoords=uv)
    io=IOBuffer()
    writemesh(io,mesh;format=:ply)
    scan=readmesh(seekstart(io);format=:ply)
    copy=meshgeometry(scan)
    @test copy.positions==p && copy.normals==n && copy.texcoords==uv
    @test only(copy.faces).corners==corners
    push!(mesh.faces,MeshFace([MeshCorner(1,2,2),MeshCorner(2,2,2),MeshCorner(3,3,3)]))
    @test_throws ArgumentError writemesh(IOBuffer(),mesh;format=:ply)
    io=IOBuffer()
    writemesh(io,mesh;format=:ply,allow_loss=true)
    flat=readmesh(seekstart(io);format=:ply)
    @test Set(keys(flat.vertices))==Set(("x","y","z")) && length(flat.faces)==2
    grouped=MeshAsset(p,[MeshFace(MeshCorner.(1:3);groups=["original"])])
    @test_throws ArgumentError writemesh(IOBuffer(),grouped;format=:ply)
end
