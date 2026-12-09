using Test, VellumMeshIO
import Vellum
import VellumScene3D as Scenes

@testset "Polygon triangulation preserves oriented corner attributes" begin
    # A U-shaped polygon whose concavity defeats a triangle fan.
    outline = [(0,0), (4,0), (4,4), (3,4), (3,1), (1,1), (1,4), (0,4)]
    for axis in 1:3, forward in (false,true)
        points = [ntuple(k -> k == axis ? 1 : k == mod1(axis+1,3) ? u : v, 3) for (u,v) in outline]
        ids = forward ? eachindex(points) : reverse(eachindex(points))
        face = MeshFace([MeshCorner(i,length(points)+1-i) for i in ids])
        asset = MeshAsset(points,[face];texcoords=outline)
        triangles = VellumMeshIO.triangulate(asset,face)
        @test length(triangles) == length(points)-2
        areas = map(triangles) do t
            a,b,c = map(i -> outline[face.corners[i].position],t)
            ((b[1]-a[1])*(c[2]-a[2])-(b[2]-a[2])*(c[1]-a[1])) / 2
        end
        @test all(a -> sign(a) == (forward ? 1 : -1),areas)
        @test abs(sum(areas)) == 10
    end
    for positions in (
        [(0,0,0),(2,0,0),(0,2,0),(3,2,0)],  # crossing with nonzero signed area
        [(0,0,0),(2,0,0),(2,2,1),(0,2,0)],  # nonplanar
        [(0,0,0),(2,0,0),(1,0,0),(0,2,0)],  # backtracking on an edge
        [(0,0,0),(1,1,1),(2,2,2)],           # collinear
        [(0,0,0),(1,0,0),(0,0,0),(0,1,0)],  # repeated vertex
    )
        face = MeshFace(MeshCorner.(eachindex(positions)))
        @test_throws ArgumentError VellumMeshIO.triangulate(MeshAsset(positions,[face]),face)
    end
    # A straight boundary contains a distinct source corner with its own attributes.
    collinear = MeshFace(MeshCorner.(1:5))
    positions = [(0,0,0),(1,0,0),(2,0,0),(2,1,0),(0,1,0)]
    result = VellumMeshIO.triangulate(MeshAsset(positions,[collinear]),collinear)
    @test length(result) == 3
    @test Set(Iterators.flatten(result)) == Set(1:5)
    extreme = floatmax(Float64)
    positions = [(-extreme,-extreme,0),(extreme,-extreme,0),(extreme,extreme,0),(-extreme,extreme,0)]
    quad = MeshFace(MeshCorner.(1:4))
    @test length(VellumMeshIO.triangulate(MeshAsset(positions,[quad]),quad)) == 2
end

@testset "Transactional scene insertion" begin
    renderer = Scenes.SceneCPU()
    camera = Scenes.Camera((0,0,0),(0,0,2),(0,1,0))
    canvas = Vellum.Canvas(size=(32,32))
    positions = [(-1,-1,2),(1,-1,2),(0,1,2)]
    face = MeshFace(MeshCorner.(1:3);material="red")
    asset = MeshAsset(positions,[face];materials=Dict("red" => (1,0,0)))
    @test !applicable(addmesh!,canvas,Vellum.CPUBackend.Renderer(),asset,camera)
    first = addmesh!(canvas,renderer,asset,camera)
    @test first.assets === Vellum.snapshot(canvas)
    next = addmesh!(canvas,renderer,asset,first)
    @test next.camera == first.camera
    @test next.instances[1] == first.instances[1]
    @test map(i->i.id,next.instances) == (1,2)
    @test first.assets !== next.assets
    @test length(next.assets.resources) == length(first.assets.resources)+1
    @test_throws Vellum.ModelError addmesh!(canvas,renderer,asset,first)
    another_canvas = Vellum.Canvas(size=(32,32))
    @test_throws Vellum.ModelError addmesh!(another_canvas,renderer,asset,next)
    @test Vellum.snapshot(another_canvas).revision == 0

    target = Vellum.make_surface(renderer,(32,32))
    try
        ticket = wait(Vellum.submit!(renderer,target,next))
        @test Scenes.pick(ticket,16,16) == (id=1,depth=2.0)
        image = Scenes.detached_image(ticket)
        offset = 4*(16*image.width+16)
        @test codeunits(image.pixels.bytes)[offset+1:offset+4] == UInt8[255,0,0,255]
    finally
        close(target)
    end

    for extra in (
        MeshFace([MeshCorner(1,0,1),MeshCorner(2),MeshCorner(3)]),
        MeshFace([MeshCorner(1,1),MeshCorner(2),MeshCorner(3)]),
        MeshFace(MeshCorner.(1:3);smoothing="1"),
    )
        shaded = MeshAsset(positions,[extra];normals=[(0,0,1)],texcoords=[(0,0)])
        @test_throws Vellum.ModelError addmesh!(canvas,renderer,shaded,next)
        @test Vellum.snapshot(canvas) === next.assets
        next = addmesh!(canvas,renderer,shaded,next;allow_loss=true)
    end
    @test_throws Vellum.ModelError addmesh!(canvas,Scenes.SceneCPU(faces=5),asset,next)
    huge = MeshAsset(positions,fill(face,513);materials=asset.materials)
    @test_throws Vellum.ModelError addmesh!(canvas,renderer,huge,next)
    invalid = MeshAsset([(1e4,1,0),(2,1,0),(0,2,0)],[MeshFace(MeshCorner.(1:3))])
    @test_throws Vellum.ModelError addmesh!(canvas,renderer,invalid,next)
    @test Vellum.snapshot(canvas) === next.assets

    packed_canvas = Vellum.Canvas(size=(16,16))
    Vellum.transaction!(packed_canvas) do edit
        for _ in 1:511
            Vellum.resource!(edit,:material,Scenes.Material(0,0,0))
        end
    end
    full = Vellum.snapshot(packed_canvas)
    @test_throws Vellum.ModelError addmesh!(packed_canvas,renderer,asset,camera)
    @test Vellum.snapshot(packed_canvas) === full

    # Both appends target the same starting revision. Exactly one owns its successor.
    start = next
    appenders = map(1:2) do _
        Threads.@spawn try
            addmesh!(canvas,renderer,asset,start)
        catch err
            err
        end
    end
    results = fetch.(appenders)
    winner = only(filter(x -> x isa Scenes.Scene,results))
    @test count(x -> x isa Vellum.ModelError && x.category === :invalid_state,results) == 1
    @test winner.assets === Vellum.snapshot(canvas)
    @test winner.assets.revision == start.assets.revision+1
end

@testset "Partition within per-mesh caps while preserving scene budgets" begin
    camera = Scenes.Camera((0,0,0),(0,0,2),(0,1,0))
    positions = NTuple{3,Float64}[]
    faces = MeshFace[]
    for i in 1:44
        start = length(positions)+1
        append!(positions,[(2i,0,2),(2i+1,0,2),(2i,1,2)])
        push!(faces,MeshFace(MeshCorner.(start:start+2)))
    end
    canvas = Vellum.Canvas(size=(8,8))
    scene = addmesh!(canvas,Scenes.SceneCPU(),MeshAsset(positions,faces),camera)
    meshes = [Vellum.resource(scene.assets,i.mesh) for i in scene.instances]
    @test map(x->length(x.triangles),meshes) == [42,2]
    @test map(x->length(x.positions),meshes) == [126,6]
    repeated = MeshAsset(positions,fill(first(faces),193))
    scene = addmesh!(canvas,Scenes.SceneCPU(),repeated,scene)
    @test length(scene.instances) == 4
    for (i,count) in zip(scene.instances[3:4],(192,1))
        @test length(Vellum.resource(scene.assets,i.mesh).triangles) == count
    end
    distinct = [MeshFace(first(faces).corners;object="object$i") for i in 1:25]
    @test_throws Vellum.ModelError addmesh!(canvas,Scenes.SceneCPU(),MeshAsset(positions,distinct),scene)
    @test Vellum.snapshot(canvas) === scene.assets
end

@testset "Expanded mesh preview and independent export" begin
    camera = Scenes.Camera((0,0,0),(0,0,2),(0,1,0))
    size = (32,32)
    # Adjacent quads share coordinates. Each strip has its own picking identity.
    n = 32
    points = [(x/n*2-1,y/n*2-1,2) for y in 0:n for x in 0:n]
    faces = MeshFace[]
    for y in 0:n-1, x in 0:n-1
        i = y*(n+1)+x+1
        push!(faces,MeshFace(MeshCorner.([i,i+1,i+n+2,i+n+1]);object="row-$y"))
    end
    asset = MeshAsset(points,faces)
    stream = IOBuffer()
    writemesh(stream,asset;format=:obj)
    imported = readmesh(seekstart(stream);format=:obj)
    @test length(imported.faces) == n^2
    canvas = Vellum.Canvas(;size)
    revision = Vellum.snapshot(canvas)
    failed = try
        addmesh!(canvas,Scenes.SceneCPU(),imported,camera)
    catch e
        e
    end
    @test failed isa Vellum.ModelError && failed.category === :resource_limit
    @test occursin("2048 triangles with 256 available",sprint(showerror,failed))
    @test Vellum.snapshot(canvas) === revision
    @test_throws Vellum.ModelError Scenes.SceneCPU(faces=16_385)
    cpu = Scenes.SceneCPU(faces=2n^2)
    scene = addmesh!(canvas,cpu,imported,camera)
    @test length(scene.instances) == n
    @test map(x -> x.id,scene.instances) == Tuple(1:n)
    @test_throws Vellum.ModelError addmesh!(canvas,cpu,imported,scene)
    @test Vellum.snapshot(canvas) === scene.assets
    function render(backend)
        surface = Vellum.make_surface(backend,size)
        try
            ticket = Vellum.submit!(backend,surface,scene)
            backend isa Scenes.SceneVulkan ? wait(ticket;timeout=120) : wait(ticket)
            return Scenes.detached_image(ticket).pixels.bytes, Scenes.pick(ticket,16,16)
        finally
            close(surface)
        end
    end
    pixels,hit = render(cpu)
    @test hit !== nothing && hit.depth ≈ 2 && hit.id in 1:n
    @test length(unique(codeunits(pixels))) > 3
    if get(ENV,"VELLUM_TEST_VULKAN","") == "required"
        @test render(Scenes.SceneVulkan(faces=2n^2)) == (pixels,hit)
    end
end

# Run from the repository root with a Vulkan driver (Mesa lavapipe is supported):
# VELLUM_TEST_VULKAN=required julia --project=. tools/ci.jl --mesh-io
if get(ENV,"VELLUM_TEST_VULKAN","") == "required"
    @testset "Imported OBJ and STL through native Vulkan" begin
        obj = readmesh(IOBuffer("""
            mtllib colors.mtl
            v -1.4 -1.4 3
            v  1.4 -1.4 3
            v  1.4  1.4 3
            v -1.4  1.4 3
            v -0.5 -0.5 2
            v  0.5 -0.5 2
            v  0.0  0.5 2
            usemtl blue
            f 1 2 3 4
            usemtl red
            f -3 -2 -1
            """);format=:obj,resolver=_ -> IOBuffer("newmtl blue\nKd 0 0 1\nnewmtl red\nKd 1 0 0\n"))
        stl = readmesh(IOBuffer("""
            solid plate
            facet normal 0 0 1
            outer loop
            vertex -1 -1 2
            vertex 1 -1 2
            vertex 0 1 2
            endloop
            endfacet
            endsolid plate
            """);format=:stl)
        camera = Scenes.Camera((0,0,0),(0,0,2),(0,1,0))
        size = (32,32)
        for (asset,allow_loss,visible,center_color) in
            ((obj,false,Set([1,2]),[255,0,0,255]),(stl,true,Set([1]),[204,204,204,255]))
            function capture(backend)
                scene = addmesh!(Vellum.Canvas(;size),backend,asset,camera;allow_loss)
                target = Vellum.make_surface(backend,size)
                try
                    ticket = Vellum.submit!(backend,target,scene)
                    backend isa Scenes.SceneVulkan ? wait(ticket;timeout=120) : wait(ticket)
                    pixels = Scenes.detached_image(ticket).pixels.bytes
                    hits = [Scenes.pick(ticket,x,y) for x in 0:size[1]-1, y in 0:size[2]-1]
                    if backend isa Scenes.SceneVulkan
                        stats = Scenes.vulkan_statistics(target)
                        @test stats.renders == 1 && stats.mesh_upload_bytes > 0
                        @info "Imported mesh Vulkan device" renderer=stats.renderer
                    end
                    return pixels,hits
                finally
                    close(target)
                end
            end
            expected,reference = capture(Scenes.SceneCPU())
            actual,hits = capture(Scenes.SceneVulkan())
            @test actual == expected
            offset = 4*(16*size[1]+16)
            @test codeunits(actual)[offset+1:offset+4] == center_color
            @test Set(h.id for h in hits if !isnothing(h)) == visible
            @test isnothing(hits[1,1])
            @test all(zip(reference,hits)) do (cpu,gpu)
                isnothing(cpu) && return isnothing(gpu)
                !isnothing(gpu) && cpu.id == gpu.id && isapprox(cpu.depth,gpu.depth;rtol=2e-13)
            end
        end
    end
end

include("gltf_scene.jl")
