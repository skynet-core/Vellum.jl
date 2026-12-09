@testset "glTF geometry, accessors, node and material integrity" begin
    # Interleave float32 positions with UNORM8 texture coordinates and two padding bytes.
    bytes = IOBuffer()
    for (point,uv) in (((0,0,0),(0,255)),((1,0,0),(255,128)),((0,1,0),(127,0)))
        foreach(x -> write(bytes,htol(reinterpret(UInt32,Float32(x)))),point)
        write(bytes,UInt8[uv...,0,0])
    end
    write(bytes,UInt8[0,1,2])
    main = take!(bytes)
    d(kv...) = Dict{String,Any}(kv...)
    doc = d("asset"=>d("version"=>"2.0"),"scene"=>0,
            "buffers"=>[d("byteLength"=>51)],
            "bufferViews"=>[d("buffer"=>0,"byteLength"=>48,"byteStride"=>16,"target"=>34962),
                            d("buffer"=>0,"byteOffset"=>48,"byteLength"=>3,"target"=>34963)],
            "accessors"=>[d("componentType"=>5126,"type"=>"VEC3","count"=>3,"bufferView"=>0,
                            "min"=>[0,0,0],"max"=>[1,1,0]),
                          d("componentType"=>5121,"type"=>"VEC2","count"=>3,"bufferView"=>0,
                            "byteOffset"=>12,"normalized"=>true),
                          d("componentType"=>5121,"type"=>"SCALAR","count"=>3,"bufferView"=>1)],
            "meshes"=>[d("primitives"=>[d("attributes"=>d("POSITION"=>0,"TEXCOORD_0"=>1),"indices"=>2)])],
            "nodes"=>[d("children"=>[1,2]),d("mesh"=>0),d("mesh"=>0,"translation"=>[2,0,0])],
            "scenes"=>[d("nodes"=>[0])])
    make(doc=deepcopy(doc),payload=copy(main)) = GLTFAsset(doc,[payload],Vector{UInt8}[],String[])
    check(a; kwargs...) = VellumMeshIO.validate_gltf(a,MeshLimits(;kwargs...))
    vals(a,i) = VellumMeshIO.gltf_accessor(a,i)
    base = make()
    @test check(base) === base
    @test vals(base,0) == [(0,0,0),(1,0,0),(0,1,0)]
    @test vals(base,1) == [(0,1),(1,128/255),(127/255,0)]
    @test vals(base,2) == UInt8[0,1,2]
    for bound in ((max_vertices=2,),(max_faces=0,),(max_face_corners=2,),(max_bytes=50,),(max_corners=2,))
        @test_throws ArgumentError check(base;bound...)
    end
    @test check(base;max_vertices=3,max_faces=1,max_bytes=51,max_corners=3) === base
    mutations = [
        a -> (a["accessors"][1]["count"]=typemax(Int)),
        a -> (a["accessors"][1]["max"]=[2,2,2]),
        a -> delete!(a["accessors"][1],"min"),
        a -> (a["accessors"][1]["bufferView"]=2),
        a -> (a["accessors"][1]["byteOffset"]=2),
        a -> (a["accessors"][2]["byteOffset"]=1),
        a -> (a["accessors"][2]["normalized"]=false),
        a -> (a["accessors"][3]["normalized"]=true),
        a -> (a["accessors"][3]["count"]=2),
        a -> (a["bufferViews"][2]["byteLength"]=4),
        a -> (a["bufferViews"][2]["byteOffset"]=typemax(Int)),
        a -> (a["bufferViews"][2]["target"]=34962),
        a -> (a["bufferViews"][2]["byteStride"]=4),
        a -> (a["bufferViews"][1]["byteStride"]=9),
        a -> delete!(a["bufferViews"][1],"byteStride"),
        a -> (a["meshes"][1]["primitives"][1]["mode"]=5),
        a -> (a["meshes"][1]["primitives"][1]["material"]=1),
        a -> (a["meshes"][1]["primitives"][1]["targets"]=[d("POSITION"=>0)]),
        a -> (a["nodes"][2]["children"]=[0]),
        a -> (a["nodes"][2]["children"]=[2]),
        a -> (a["nodes"][1]["children"]=[1,1]),
        a -> (a["nodes"][1]["children"]=[5]),
        a -> (a["nodes"][1]["mesh"]=true),
        a -> (a["nodes"][1]["rotation"]=[1,1,1,0]),
        a -> (a["nodes"][1]["matrix"]=[1,0,0,0,1,1,0,0,0,0,1,0,0,0,0,1]),
        a -> (a["nodes"][3]["matrix"]=[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1]),
        a -> (a["scenes"][1]["nodes"]=[1]),
        a -> (a["scenes"][1]["nodes"]=[0,0]),
        a -> (a["scene"]=2),
        a -> (a["skins"]=[d()]),
        a -> (a["animations"]=[d()]),
        a -> (a["extensionsRequired"]=["unknown"])
    ]
    for change! in mutations
        a = make()
        change!(a.document)
        @test_throws ArgumentError check(a)
    end
    for index in (0x03,0xff)
        a = make()
        a.buffers[1][end] = index
        @test_throws ArgumentError check(a)
    end
    a = make()
    a.buffers[1][1:4] = UInt8[0x00,0,0xc0,0x7f] # quiet NaN
    @test_throws ArgumentError check(a)
    unindexed = make()
    delete!(unindexed.document["meshes"][1]["primitives"][1],"indices")
    @test check(unindexed) === unindexed
    cam = make()
    cam.document["cameras"] = [d("type"=>"perspective","perspective"=>d("yfov"=>0.8,"znear"=>0.1)),
                               d("type"=>"orthographic","orthographic"=>d("xmag"=>1,"ymag"=>2,"znear"=>0,"zfar"=>3))]
    cam.document["nodes"][1]["camera"] = 0
    @test check(cam) === cam
    cam.document["cameras"][1]["perspective"]["zfar"] = 0.05
    @test_throws ArgumentError check(cam)
    # Reflections and translations in column-major node matrices are valid.
    matnode = make()
    matnode.document["nodes"][1]["matrix"] = [-1,0,0,0,0,2,0,0,0,0,1,0,5,0,0,1]
    @test check(matnode) === matnode
    m = make()
    m.document["materials"] = [d("extensions"=>d("KHR_materials_unlit"=>d()))]
    m.document["extensionsUsed"] = ["KHR_materials_unlit"]
    m.document["extensionsRequired"] = ["KHR_materials_unlit"]
    m.document["meshes"][1]["primitives"][1]["material"] = 0
    @test check(m) === m
    texdoc = deepcopy(m.document)
    texdoc["images"] = [d("uri"=>"color.png")]
    texdoc["textures"] = [d("source"=>0)]
    texdoc["materials"][1]["pbrMetallicRoughness"] = d("baseColorTexture"=>d("index"=>0),
                                                        "baseColorFactor"=>[0.1,0.2,0.3,1.0])
    texture = GLTFAsset(texdoc,[main],[UInt8[0x89]],["image/png"])
    @test check(texture) === texture
    for change! in (d -> (d["textures"][1]["source"]=-1),
                    d -> (d["materials"][1]["pbrMetallicRoughness"]["baseColorTexture"]["texCoord"]=1),
                    d -> (d["materials"][1]["pbrMetallicRoughness"]["baseColorTexture"]["index"]=2),
                    d -> (d["materials"][1]["pbrMetallicRoughness"]["baseColorFactor"]=[1,2,1,1]))
        a = deepcopy(texture)
        change!(a.document)
        @test_throws ArgumentError check(a)
    end
    # Signed normalized sparse values patch two indices of the implicit zero array.
    sparse = d("asset"=>d("version"=>"2.0"),"buffers"=>[d("byteLength"=>4)],
               "bufferViews"=>[d("buffer"=>0,"byteLength"=>2),d("buffer"=>0,"byteOffset"=>2,"byteLength"=>2)],
               "accessors"=>[d("type"=>"SCALAR","componentType"=>5120,"count"=>5,"normalized"=>true,
                               "min"=>[-128],"max"=>[127],"sparse"=>d("count"=>2,
                               "indices"=>d("bufferView"=>0,"componentType"=>5121),"values"=>d("bufferView"=>1)))])
    patch = make(sparse,UInt8[1,4,0x80,0x7f])
    @test check(patch) === patch
    @test vals(patch,0) == [0,-1,0,0,1]
    patch.buffers[1][1] = 4
    @test_throws ArgumentError check(patch)
    patch.buffers[1][1:2] = UInt8[2,5]
    @test_throws ArgumentError check(patch)
    # Matrix column alignment with the last padding byte omitted, per glTF 2.0.
    matrix = d("asset"=>d("version"=>"2.0"),"buffers"=>[d("byteLength"=>11)],
               "bufferViews"=>[d("buffer"=>0,"byteLength"=>11)],
               "accessors"=>[d("type"=>"MAT3","componentType"=>5121,"count"=>1,"bufferView"=>0)])
    mat = make(matrix,UInt8[1,2,3,0,4,5,6,0,7,8,9])
    @test check(mat) === mat
    @test only(vals(mat,0)) == Tuple(1:9)
    # glTF reserves the largest unsigned index even when it fits the POSITION array.
    reserve = make()
    reserve.document["accessors"][1] = d("componentType"=>5126,"type"=>"VEC3","count"=>256,
                                        "min"=>[0,0,0],"max"=>[0,0,0])
    delete!(reserve.document["meshes"][1]["primitives"][1]["attributes"],"TEXCOORD_0")
    reserve.buffers[1][end] = 0xff
    @test_throws ArgumentError check(reserve)
    reserve.buffers[1][end] = 0xfe
    @test check(reserve) === reserve
end
