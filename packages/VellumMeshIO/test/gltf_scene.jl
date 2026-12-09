using Test, VellumMeshIO

"""Build two independently pickable nodes that share one triangle, with a translated matrix parent."""
function gltf_pair_fixture(;surface_attributes=false,indexed=true)
    data = IOBuffer()
    views,accessors = Dict{String,Any}[],Dict{String,Any}[]
    function attribute(values,type,kind;bounds=false)
        offset = position(data)
        for value in values, component in value
            if kind == 5126
                write(data,htol(reinterpret(UInt32,Float32(component))))
            else
                write(data,htol(UInt16(component)))
            end
        end
        push!(views,Dict("buffer"=>0,"byteOffset"=>offset,"byteLength"=>position(data)-offset))
        accessor = Dict{String,Any}("bufferView"=>length(views)-1,"count"=>length(values),"type"=>type,"componentType"=>kind)
        if bounds
            accessor["min"] = [minimum(v -> v[i],values) for i in 1:3]
            accessor["max"] = [maximum(v -> v[i],values) for i in 1:3]
        end
        push!(accessors,accessor)
        return length(accessors)-1
    end
    z = surface_attributes ? 0.5 : 0.
    attrs = Dict("POSITION"=>attribute([(-0.5,-0.5,z),(0.5,-0.5,z),(0.,0.5,-z)],"VEC3",5126;bounds=true))
    if surface_attributes
        attrs["NORMAL"] = attribute(fill((0.,sqrt(0.5),sqrt(0.5)),3),"VEC3",5126)
        attrs["TEXCOORD_0"] = attribute([(0.,0.25),(1.,0.25),(0.5,0.75)],"VEC2",5126)
    end
    primitive = Dict{String,Any}("attributes"=>attrs,"material"=>0)
    if indexed
        primitive["indices"] = attribute([(0,),(1,),(2,)],"SCALAR",5123)
    end
    bytes = take!(data)
    nodes = [Dict{String,Any}("matrix"=>[1,0,0,0,0,1,0,0,0,0,1,0,0,0,3,1],"children"=>[1,2]),
             Dict{String,Any}("mesh"=>0,"name"=>"same","translation"=>[-0.75,0,0]),
             Dict{String,Any}("mesh"=>0,"name"=>"same","translation"=>[0.75,0,0],"scale"=>[-1,1,1])]
    material = Dict{String,Any}("name"=>"green","pbrMetallicRoughness"=>Dict{String,Any}(
        "baseColorFactor"=>[0.,0.25,0.,1.],"metallicFactor"=>0.,"roughnessFactor"=>1.))
    doc = Dict{String,Any}("asset"=>Dict("version"=>"2.0"),"buffers"=>[Dict("byteLength"=>length(bytes))],
        "bufferViews"=>views,"accessors"=>accessors,"meshes"=>[Dict("primitives"=>[primitive])],
        "materials"=>[material],"nodes"=>nodes,"scenes"=>[Dict("nodes"=>[0])],"scene"=>0)
    return GLTFAsset(doc,[bytes],Vector{UInt8}[],String[])
end

@testset "Static glTF world geometry and flattening limits" begin
    asset = gltf_pair_fixture(;surface_attributes=true)
    asset.document["nodes"][3]["scale"] = [-2,3,1]
    result = meshgeometry(asset)
    function decimal(value)
        value isa AbstractDict && return Dict{String,Any}(k=>decimal(v) for (k,v) in value)
        value isa AbstractVector && return map(decimal,value)
        return value isa Integer && !(value isa Bool) ? Float64(value) : value
    end
    decimal_asset = GLTFAsset(decimal(asset.document),asset.buffers,asset.images,asset.image_mimes)
    as_text = IOBuffer()
    writemesh(as_text,decimal_asset;format=:gltf)
    @test meshgeometry(readmesh(seekstart(as_text);format=:gltf)).positions == result.positions
    @test length(result.faces) == 2
    @test result.positions[1] == (-1.25,-0.5,3.5)
    @test result.positions[4] == (1.75,-1.5,3.5)
    @test result.faces[1].object != result.faces[2].object
    @test [c.position for c in result.faces[2].corners] == [4,6,5]
    @test [c.normal for c in result.faces[2].corners] == [4,6,5]
    @test [c.texcoord for c in result.faces[2].corners] == [4,6,5]
    @test result.texcoords[1:3] == [(0,0.75),(1,0.75),(0.5,0.25)]
    @test all(isapprox.(result.normals[4],(0.,1/sqrt(10),3/sqrt(10));atol=1e-7))
    @test only(values(result.materials))[2] ≈ 0.5370987304831942
    @test length(asset.document["meshes"]) == 1
    @test asset.document["nodes"][2]["mesh"] == asset.document["nodes"][3]["mesh"] == 0
    @test_throws ArgumentError meshgeometry(asset;limits=MeshLimits(max_vertices=5))
    @test_throws ArgumentError meshgeometry(asset;limits=MeshLimits(max_faces=1))
    @test_throws ArgumentError meshgeometry(asset;limits=MeshLimits(max_corners=5))
    @test_throws ArgumentError meshgeometry(asset;scene=0)
    node = asset.document["nodes"][2]
    node["rotation"] = [0.,0.,sqrt(0.5),sqrt(0.5)]
    node["scale"] = [2,1,1]
    @test all(isapprox.(meshgeometry(asset).positions[1],(-0.25,-1.0,3.5);atol=1e-12))
    asset.document["nodes"][3]["scale"] = [0,1,1]
    @test_throws ArgumentError meshgeometry(asset)
    @test all(c -> iszero(c.normal),meshgeometry(asset;allow_loss=true).faces[2].corners)
    @test haskey(asset.document["meshes"][1]["primitives"][1]["attributes"],"NORMAL")
end

@testset "glTF scene selection and material projection" begin
    asset = gltf_pair_fixture(;indexed=false)
    asset.document["scenes"] = [Dict("nodes"=>[0]),Dict{String,Any}()]
    asset.document["scene"] = 1
    @test isempty(meshgeometry(asset).faces)
    @test length(meshgeometry(asset;scene=1).faces) == 2
    delete!(asset.document,"scene")
    @test_throws ArgumentError meshgeometry(asset)
    asset.document["scene"] = 0
    mat = asset.document["materials"][1]
    pbr = mat["pbrMetallicRoughness"]
    for (key,value) in (("metallicFactor",0.2),("roughnessFactor",0.2),("baseColorFactor",[1.,1.,1.,0.5]))
        old = pbr[key]
        pbr[key] = value
        @test_throws ArgumentError meshgeometry(asset)
        @test length(meshgeometry(asset;allow_loss=true).faces) == 2
        pbr[key] = old
    end
    mat["alphaMode"] = "BLEND"
    @test_throws ArgumentError meshgeometry(asset)
    delete!(mat,"alphaMode")
    delete!(pbr,"metallicFactor")
    @test_throws ArgumentError meshgeometry(asset)
    asset.document["extensionsUsed"] = ["KHR_materials_unlit"]
    mat["extensions"] = Dict("KHR_materials_unlit"=>Dict{String,Any}())
    @test length(meshgeometry(asset).faces) == 2
    delete!(asset.document["meshes"][1]["primitives"][1],"material")
    @test_throws ArgumentError meshgeometry(asset)
    @test only(values(meshgeometry(asset;allow_loss=true).materials)) == (1.,1.,1.)
end

if !isnothing(Base.get_extension(VellumMeshIO,:VellumMeshSceneExt))
    import Vellum
    import VellumScene3D as Scenes

    @testset "Pick both glTF nodes sharing an imported mesh" begin
        asset = gltf_pair_fixture()
        camera = Scenes.Camera((0,0,0),(0,0,3),(0,1,0))
        single_canvas = Vellum.Canvas(size=(32,32))
        @test_throws ArgumentError addmesh!(single_canvas,Scenes.SceneCPU(),asset,camera)
        @test Vellum.snapshot(single_canvas).revision == 0
        @test length(addmesh!(single_canvas,Scenes.SceneCPU(),asset,camera;allow_loss=true).instances) == 2
        asset.document["materials"][1]["doubleSided"] = true
        @test_throws ArgumentError meshgeometry(asset)
        # Exercise an actual self-contained export and import before submitting the scene.
        io = IOBuffer()
        writemesh(io,asset;format=:glb)
        imported = readmesh(seekstart(io);format=:glb)
        function render_pair(renderer)
            size = (32,32)
            canvas = Vellum.Canvas(;size)
            scene = addmesh!(canvas,renderer,imported,camera)
            @test map(x->x.id,scene.instances) == (1,2)
            appended = addmesh!(canvas,renderer,imported,scene)
            @test map(x->x.id,appended.instances) == (1,2,3,4)
            @test_throws Vellum.ModelError addmesh!(canvas,Scenes.SceneCPU(faces=5),imported,appended)
            @test Vellum.snapshot(canvas) === appended.assets
            surface = Vellum.make_surface(renderer,size)
            try
                ticket = Vellum.submit!(renderer,surface,scene)
                renderer isa Scenes.SceneCPU ? wait(ticket) : wait(ticket;timeout=120)
                hits = [Scenes.pick(ticket,x,y) for x in 0:31,y in 0:31]
                @test Set(h.id for h in hits if !isnothing(h)) == Set([1,2])
                @test all(h -> isnothing(h) || isapprox(h.depth,3.0;atol=1e-12),hits)
                pixels = Scenes.detached_image(ticket).pixels.bytes
                for id in (1,2)
                    i = findfirst(h -> !isnothing(h) && h.id == id,hits)
                    pos = 4*((i[2]-1)*size[1]+i[1]-1)
                    @test codeunits(pixels)[pos+1:pos+4] == UInt8[0,137,0,255]
                end
                return pixels,map(h -> isnothing(h) ? 0 : h.id,hits)
            finally
                close(surface)
            end
        end
        reference = render_pair(Scenes.SceneCPU())
        if get(ENV,"VELLUM_TEST_VULKAN","") == "required"
            @test render_pair(Scenes.SceneVulkan()) == reference
        end
    end
end
