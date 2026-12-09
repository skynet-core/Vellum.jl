"""
    scene_startup_fixture()

Supply host-backed Vulkan buffers and record scene initialization and cleanup.
The command driver shares the fixture handles with the target created at startup.
The startup callbacks check the device, validate the generated shader, inject a
selected allocation failure and release the scene's buffer handles.
"""
function scene_startup_fixture()
    fixture = submission_fixture(;size=(3,2),profile_passes=false)
    template,driver = fixture.t,fixture.driver
    baseline = Set(keys(fixture.extents))
    allocations,fail_at = Ref(0),Ref(0)
    function open_device(target,device,window)
        @test device === :auto && window === nothing
        for field in (:device,:queue,:pool,:command,:fence,:descriptor,:layout,:pipeline,
                      :queries,:valid_bits,:period_ns,:memory_types,:max_storage_bytes)
            setproperty!(target,field,getproperty(template,field))
        end
        target.renderer = "Scene fixture"
    end
    function setup_pipeline(target,source)
        @test target.device == template.device
        @test occursin("buffer SceneOutputs",source)
    end
    function create(args...)
        allocations[] += 1
        allocations[] == fail_at[] && return VK_ERROR_OUT_OF_HOST_MEMORY
        return driver.buffer.create(args...)
    end
    function release(target)
        for buffer in (target.plan,target.atlas,target.offsets,target.output...)
            Ext.free_buffer(target.device,buffer,driver.buffer)
        end
        target.device = C_NULL
    end
    startup = (;open_device,setup_pipeline,buffer=merge(driver.buffer,(;create)),release)
    return (;fixture,startup,allocations,fail_at,baseline)
end

"""
    check_native_scene_publication()

Exercise geometry packing, both queue passes and fenced publication with device
failures supplied at the native driver boundary.
"""
function check_native_scene_publication()
    S = Scene3D
    (;fixture,startup,allocations,fail_at,baseline) = scene_startup_fixture()
    (;driver,events,faults,bytes,color,extents) = fixture
    backend = S.SceneVulkan(;faces=4)
    size = fixture.t.size
    n = prod(size)
    for step in 1:5
        allocations[] = 0
        fail_at[] = step
        @test_throws "VK_ERROR_OUT_OF_HOST_MEMORY" Ext.open_native_scene_target(backend,size,nothing,nothing;startup)
        @test Set(keys(extents)) == baseline
    end
    fail_at[] = 0

    annotations = Image(size...)
    fill!(annotations,rgbx(12,19,24,32))
    mask = Image(size...)
    for (i,alpha) in pairs((0,255,128,12,255,1))
        mask[i] = rgbx(0,0,0,alpha)
    end
    overlay = S.SceneOverlay(ImageData(mask),ImageData(annotations);background=S.Material(3,5,7))
    scene = Ext.open_native_scene_target(backend,size,overlay,nothing;startup)
    t = scene.target
    try
        @test t.output[1].handle != t.output[2].handle
        @test all(buffer->buffer.bytes == 16n,t.output)
        @test reinterpret(UInt32,bytes(t.offsets.handle)) == [fill(0x2018130c,n);0x0c80ff00;0x000001ff]
        @test scene.overlay_upload_bytes == 4(n+2)
        @test scene.overlay_background == 0xff070503
        @test_throws ModelError Ext.scene_capture(scene,nothing)

        camera = S.Camera((0,0,0),(0,0,1),(0,1,0))
        mesh = S.Mesh(((1.0000000000001,-1,2),(1,1,2),(0,0,2)),((1,2,3),))
        bg = (0x15,0x23,0x43,0xff)
        objects = [(UInt32(3),mesh,(0xf1,0x32,0x54,0xff)),(UInt32(7),mesh,(0x12,0x34,0x56,0xff))]
        first_draw,first_id,_ = Ext.submit_scene!(scene,camera,objects,bg;driver)
        @test first_id == 1 && t.pending === first_draw && t.published == 0
        @test_throws ModelError Ext.submit_scene!(scene,camera,objects,bg;driver)
        @test (:submit,:draw,[0,1]) in events
        @test (:barrier,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
               (VK_ACCESS_SHADER_WRITE_BIT,VK_ACCESS_SHADER_READ_BIT)) in events
        @test (:barrier,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,VK_PIPELINE_STAGE_HOST_BIT,
               (VK_ACCESS_SHADER_WRITE_BIT,VK_ACCESS_HOST_READ_BIT)) in events
        input = reinterpret(UInt32,bytes(t.plan.handle))
        @test input[41:44] == [0xff432315,2,6,0xff070503]
        @test reinterpret(Float64,input[45:46]) == [1.0000000000001]
        @test input[51:52] == [0xff5432f1,3]
        @test input[75:76] == [0xff563412,7]
        @test input[93:98] == UInt32[0,1,2,3,4,5]
        @test scene.mesh_upload_bytes == 216

        initial = bytes(t.output[1].handle)
        ids = UInt32[3,7,0,7,3,0]
        depths = Float64[0.5,0.25,0,0.5,0.125,0]
        reinterpret(UInt32,@view(initial[4n+1:8n])) .= ids
        reinterpret(Float64,@view(initial[8n+1:16n])) .= depths
        faults[:wait] = VK_TIMEOUT
        @test !Ext.wait_scene!(scene,first_draw;timeout_ns=UInt64(13),driver)
        @test (:wait,UInt64(13)) in events
        @test t.published == 0 && t.pending === first_draw && first_draw.state === :pending
        delete!(faults,:wait)
        @test Ext.wait_scene!(scene,first_draw;driver)
        @test first_draw.state === :complete && t.published == 1 && t.pending === nothing

        saved = Ext.scene_capture(scene,first_id)
        @test saved.data == repeat(color,n)
        @test Ext.scene_pick(scene,first_id,1,0) == (id=UInt32(7),depth=4.0)
        @test Ext.scene_pick(scene,first_id,2,0) === nothing
        @test Ext.scene_pick(scene,first_id,-1,0) === nothing
        @test Ext.scene_shading_planes(scene,first_id) == (size,ids,depths)
        stats = Ext.scene_queue_statistics(scene)
        @test stats.renders == 1 && stats.gpu_ns == 10 && !stats.pending
        @test stats.color_read_bytes == 4n && stats.pick_read_bytes == 12(n+2)
        @test stats.allocated_bytes == sum(buffer->buffer.bytes,(t.plan,t.atlas,t.offsets,t.output...))

        abandoned,next_id,_ = Ext.submit_scene!(scene,camera,objects,bg;driver)
        @test next_id == 2 && Ext.scene_queue_statistics(scene).pending
        @test_throws ModelError Ext.scene_pick(scene,first_id,0,0)
        Ext.cancel_draw!(abandoned)
        @test abandoned.state === :cancelled && t.in_flight
        @test Ext.scene_capture(scene,first_id).data == saved.data
        copyto!(color,UInt8[17,27,37,255])
        faults[:draw] = VK_ERROR_OUT_OF_HOST_MEMORY
        @test_throws "VK_ERROR_OUT_OF_HOST_MEMORY" Ext.submit_scene!(scene,camera,objects,bg;driver)
        @test !t.in_flight && !t.recording && t.pending === nothing && scene.sequence == next_id
        @test Ext.scene_capture(scene,first_id).data == saved.data
        delete!(faults,:draw)

        retry,retry_id,_ = Ext.submit_scene!(scene,camera,objects,bg;driver)
        @test retry_id == 3
        @test Ext.wait_scene!(scene,retry;driver)
        @test t.published == 2 && Ext.scene_capture(scene,nothing).data == repeat(color,n)
        @test_throws ModelError Ext.scene_capture(scene,first_id)
        @test saved.data != repeat(color,n)
        @test Ext.scene_queue_statistics(scene).mesh_upload_bytes == stats.mesh_upload_bytes

        pending,_,_ = Ext.submit_scene!(scene,camera,objects,bg;driver)
        faults[:wait] = VK_ERROR_DEVICE_LOST
        @test_throws Ext.VulkanLoss Ext.wait_scene!(scene,pending;driver)
        @test pending.state === :failed && t.device_lost && t.pending === nothing
        @test_throws ModelError Ext.scene_queue_statistics(scene)
    finally
        Ext.close_scene_target!(scene,startup.release)
    end
    @test isempty(scene.mesh) && Set(keys(extents)) == baseline
end
