using Vellum, Test

"""Capture shared indices, an exact depth tie, and triangles crossing the near and far planes."""
function vulkan_scene_fixture()
    S = Scene3D
    size = (59,37)
    canvas = Canvas(;size)
    camera,orbit,instances = transaction!(canvas) do e
        lens = resource!(e,:camera,S.Camera((0,0,0),(0,0,1),(0,1,0);near=0.25,far=5))
        turned = resource!(e,:camera,S.Camera((0.08,0.1,0),(0,0,2),(0,1,0);near=0.25,far=5))
        material(color) = resource!(e,:material,S.Material(color...))
        mesh(positions,faces) = resource!(e,:mesh,S.Mesh(positions,faces))
        square = mesh(((-1.7,-1.0,3.5),(1.7,-1.0,3.5),(1.7,1.0,3.5),(-1.7,1.0,3.5)),
                      ((1,2,3),(1,3,4)))
        foreground = mesh(((-0.66,-0.52,1.4),(0.55,-0.63,2.1),(0.15,0.75,1.7)),((1,2,3),))
        near = mesh(((-2.1,0.4,2.8),(-0.5,0.72,1.55),(-0.23,0.12,0.11)),((1,2,3),))
        far = mesh(((1.3,-0.7,2.3),(3.6,0.8,6.8),(1.8,0.95,3.0)),((1,3,2),))
        return lens,turned,(S.Instance(16,square,material((34,88,154))),
            S.Instance(typemax(UInt32),foreground,material((210,33,37))),
            S.Instance(2,foreground,material((70,145,40))),
            S.Instance(39,near,material((180,96,57))),S.Instance(405,far,material((41,177,185))))
    end
    assets = snapshot(canvas)
    return (;size,scene=S.Scene(assets,camera,instances),turned=S.Scene(assets,orbit,instances))
end

"""Compare every visible ID and depth with the CPU, including masked and uncovered pixels."""
function compare_vulkan_scene_ids(cpu,gpu,size;mask=Returns(255))
    S = Scene3D
    seen = Set{UInt32}()
    mismatched = Tuple{Int,Int,Any,Any}[]
    for y in 0:size[2]-1, x in 0:size[1]-1
        expected = iszero(mask(x,y)) ? nothing : S.pick(cpu,x,y)
        actual = S.pick(gpu,x,y)
        equal = expected === nothing ? actual === nothing :
            actual !== nothing && actual.id==expected.id && isapprox(actual.depth,expected.depth;rtol=2e-13,atol=1e-13)
        equal || push!(mismatched,(x,y,expected,actual))
        actual === nothing || push!(seen,actual.id)
    end
    @test isempty(mismatched)
    return seen
end

"""Prove Vulkan color, positive depth, picking, overlay and publication against the CPU reference."""
function test_first_party_vulkan_scene()
    S,VK = Scene3D,Vellum.VulkanBackend
    (;size,scene,turned) = vulkan_scene_fixture()
    cpu = S.SceneCPU()
    gpu = S.SceneVulkan()
    @test_throws ModelError S.SceneVulkan(faces=S.MAX_FRAME_FACES+1)
    @test_throws ArgumentError S.SceneVulkan(device=:unknown)
    reference = make_surface(cpu,size)
    surface = nothing
    decorated = nothing
    shade = (world,id) -> rgbx(clamp(round(Int,120+17world[1]),0,255),
                              clamp(round(Int,120+17world[2]),0,255),Int(id%256),255)
    try
        surface = make_surface(gpu,size)
        baseline = wait(submit!(cpu,reference,scene))
        saved = S.detached_image(baseline)
        token = submit!(gpu,surface,scene)
        @test !completed(token)
        @test_throws ModelError S.detached_image(token)
        @test_throws ModelError S.shade_image(shade,token)
        @test_throws ModelError submit!(gpu,surface,turned)
        @test_throws ArgumentError wait(token;timeout=-1)
        @test !completed(token)
        @test wait(token;timeout=120) === token && completed(token)
        detached = S.detached_image(token)
        @test detached.pixels.bytes == saved.pixels.bytes
        @test isnothing(S.pick(token,-1,0)) && isnothing(S.pick(token,size[1],0))
        @test compare_vulkan_scene_ids(baseline,token,size) == Set(UInt32[2,16,39,405])

        stats = S.vulkan_statistics(surface)
        @test stats.renders == 1 && stats.mesh_upload_bytes == 32*16+4*3*6
        @test stats.color_read_bytes == 4prod(size) && stats.pick_read_bytes == 12prod(size)
        @test S.timings(token).gpu_ns === stats.gpu_ns
        isnothing(stats.gpu_ns) || @test stats.gpu_ns > 0
        shaded = S.shade_image(shade,baseline)
        @test S.shade_image(shade,token).data == shaded.data
        @test S.vulkan_statistics(surface).pick_read_bytes == stats.pick_read_bytes+12prod(size)

        newer = submit!(gpu,surface,turned)
        @test_throws ModelError S.pick(token,20,20)
        @test_throws ModelError S.shade_image(shade,token)
        cancel!(newer)
        @test !completed(newer)
        @test_throws ModelError wait(newer)
        @test S.detached_image(token).pixels.bytes == saved.pixels.bytes
        error_status = Base.invokelatest(getproperty,VK.queue_extension(),:VK_ERROR_OUT_OF_HOST_MEMORY)
        camera,objects = S.resolve_scene(turned,gpu.faces)
        @test_throws "VK_ERROR_OUT_OF_HOST_MEMORY" VK.queue_call(:submit_scene!,surface.native,camera,objects,turned.background;
            queue_submit=Returns(error_status))
        @test S.detached_image(token).pixels.bytes == saved.pixels.bytes
        @test S.shade_image(shade,token).data == shaded.data
        winner = wait(submit!(gpu,surface,turned);timeout=120)
        turned_cpu = wait(submit!(cpu,reference,turned))
        @test S.detached_image(winner).pixels.bytes == S.detached_image(turned_cpu).pixels.bytes
        @test S.shade_image(shade,winner).data == S.shade_image(shade,turned_cpu).data
        @test !isempty(compare_vulkan_scene_ids(turned_cpu,winner,size))
        @test S.vulkan_statistics(surface).mesh_upload_bytes == stats.mesh_upload_bytes
        @test_throws ModelError S.detached_image(token)
        @test_throws ModelError S.shade_image(shade,token)
        @test detached.pixels.bytes == saved.pixels.bytes

        mask = (x,y) -> x<9 ? 0 : x<32 ? 128 : 255
        mask_image,annotations = Image(size...),Image(size...)
        annotation = (30,5,19,64)
        for y in 0:size[2]-1, x in 0:size[1]-1
            mask_image[y+1,x+1] = rgbx(0,0,0,mask(x,y))
            annotations[y+1,x+1] = rgbx(annotation...)
        end
        bg = (6,35,97)
        overlay = S.SceneOverlay(ImageData(mask_image),ImageData(annotations);background=S.Material(bg...))
        decorated = make_surface(gpu,size;overlay)
        over = wait(submit!(gpu,decorated,scene);timeout=120)
        before_overlay = codeunits(saved.pixels.bytes)
        decorated_pixels = S.detached_image(over).pixels.bytes
        predicted = Vector{UInt8}(undef,4prod(size))
        for y in 0:size[2]-1, x in 0:size[1]-1
            alpha = mask(x,y)/255
            i = 4(y*size[1]+x)
            for c in 1:3
                clipped = round(Int,alpha*before_overlay[i+c]+(1-alpha)*bg[c])
                predicted[i+c] = annotation[c]+round(Int,clipped*(1-annotation[4]/255))
            end
            predicted[i+4] = 255
        end
        @test codeunits(decorated_pixels) == predicted
        baseline = wait(submit!(cpu,reference,scene))
        @test !isempty(compare_vulkan_scene_ids(baseline,over,size;mask))
        @test S.vulkan_statistics(decorated).overlay_upload_bytes == 4(prod(size)+cld(prod(size),4))
        again = submit!(gpu,decorated,scene)
        close(decorated)
        @test !completed(again)
        @test_throws ModelError wait(again)
        @test_throws ModelError S.shade_image(shade,over)
    finally
        decorated === nothing || close(decorated)
        surface === nothing || close(surface)
        close(reference)
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    @testset "First-party Vulkan scene planes" test_first_party_vulkan_scene()
end
