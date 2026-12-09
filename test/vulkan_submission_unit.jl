"""Record actual descriptors, command copies, fence waits and queries against owned host buffers."""
function submission_fixture(;size=(8,8),source_pool=:standard,profile_passes=true)
    t = Ext.Target(;size,source_pool,profile_passes,device=VkDevice(UInt(0x81)),queue=VkQueue(UInt(0x82)),
        pool=VkCommandPool(UInt(0x83)),command=VkCommandBuffer(UInt(0x84)),fence=VkFence(UInt(0x85)),
        descriptor=VkDescriptorSet(UInt(0x86)),valid_bits=8,period_ns=2.0,
        max_storage_bytes=Backend.MAX_ATLAS_BYTES,memory_types=UInt32[
            VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT,VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT|VK_MEMORY_PROPERTY_HOST_COHERENT_BIT])
    serial = Ref(UInt(0x100))
    identifier() = (serial[] += 1)
    extents = Dict{VkBuffer,Int}()
    memory = Dict{VkDeviceMemory,Vector{UInt8}}()
    bindings = Dict{VkBuffer,VkDeviceMemory}()
    bytes(buffer) = memory[bindings[buffer]]
    faults = Dict{Symbol,VkResult}()
    result(operation) = get(faults,operation,VK_SUCCESS)
    events = Tuple[]
    recorded_copies = Tuple{VkBuffer,VkBuffer,Vector{VkBufferCopy}}[]
    queries = Dict{VkQueryPool,Vector{UInt64}}()
    descriptors = VkBuffer[]
    dispatch_modes = Int[]
    color = UInt8[255,0,0,255]
    tick = Ref(UInt64(250))
    fence_complete = Ref(false)

    function create_buffer(_,info,_,out)
        buffer = VkBuffer(identifier())
        extents[buffer] = info[].size
        out[] = buffer
        push!(events,(:create_buffer,buffer,extents[buffer]))
        return VK_SUCCESS
    end
    requirements(_,buffer,out) = (out[] = VkMemoryRequirements(extents[buffer],4,0x03))
    function allocate(_,info,_,out)
        allocation = VkDeviceMemory(identifier())
        memory[allocation] = zeros(UInt8,info[].allocationSize)
        out[] = allocation
        return VK_SUCCESS
    end
    function bind(_,buffer,allocation,offset)
        @test offset == 0 && length(memory[allocation]) >= extents[buffer]
        bindings[buffer] = allocation
        return VK_SUCCESS
    end
    function map_buffer(_,allocation,offset,count,_,out)
        @test offset == 0 && count == length(memory[allocation])
        out[] = pointer(memory[allocation])
        return VK_SUCCESS
    end
    unmap(_,allocation) = push!(events,(:unmap,allocation))
    function destroy_buffer(_,buffer,_)
        push!(events,(:destroy_buffer,buffer))
        delete!(bindings,buffer)
        delete!(extents,buffer)
    end
    free_memory(_,allocation,_) = delete!(memory,allocation)
    buffer = (;create=create_buffer,requirements,allocate,bind,map=map_buffer,
        unmap,destroy=destroy_buffer,free=free_memory)

    function update_descriptors(device,count,writes,copy_count,copy_ptr)
        @test device == t.device && copy_count == 0 && copy_ptr == C_NULL
        @test count == length(writes)
        empty!(descriptors)
        for (i,write) in enumerate(writes)
            @test write.dstSet == t.descriptor && write.dstBinding == i-1
            info = unsafe_load(write.pBufferInfo)
            push!(descriptors,info.buffer)
            @test info.offset == 0 && info.range == extents[info.buffer]
        end
        push!(events,(:descriptors,copy(descriptors)))
    end
    function barrier(command,source,destination,flags,count,memory,buffer_count,_,image_count,_)
        @test command == t.command && flags == buffer_count == image_count == 0
        access = count == 0 ? nothing : (memory[].srcAccessMask,memory[].dstAccessMask)
        push!(events,(:barrier,source,destination,access))
    end
    function copy_buffer(command,source,destination,count,regions)
        @test command == t.command && count == length(regions)
        copies = copy(regions)
        push!(recorded_copies,(source,destination,copies))
        push!(events,(:copy,source,destination,copies))
    end
    function create_queries(_,info,_,out)
        result(:create_queries) == VK_SUCCESS || return result(:create_queries)
        pool = VkQueryPool(identifier())
        queries[pool] = zeros(UInt64,info[].queryCount)
        out[] = pool
        push!(events,(:create_queries,pool,info[].queryCount))
        return VK_SUCCESS
    end
    function destroy_queries(_,pool,_)
        delete!(queries,pool)
        push!(events,(:destroy_queries,pool))
    end
    function reset_queries(command,pool,first,count)
        @test command == t.command && first == 0 && 0 < count <= length(queries[pool])
        fill!(@view(queries[pool][1:count]),0)
    end
    function timestamp(command,stage,pool,index)
        @test command == t.command && stage in (VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT)
        queries[pool][index+1] = tick[]
        tick[] = (tick[]+5) & 0xff
    end
    function wait_fences(device,count,fences,all,timeout)
        @test device == t.device && count == all == 1 && fences[] == t.fence
        push!(events,(:wait,timeout))
        status = result(:wait)
        fence_complete[] = status == VK_SUCCESS
        return status
    end
    function reset_pool(device,pool,flags)
        @test device == t.device && pool == t.pool && flags == 0
        empty!(recorded_copies)
        empty!(dispatch_modes)
        return result(:reset_pool)
    end
    function begin_command(command,info)
        @test command == t.command && info[].flags == VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT
        return result(:begin)
    end
    end_command(command) = (@test command == t.command; result(:end))
    function reset_fences(device,count,fences)
        @test device == t.device && count == 1 && fences[] == t.fence
        fence_complete[] = false
        return result(:reset_fences)
    end
    function submit(queue,count,info,fence)
        @test queue == t.queue && count == 1 && fence == t.fence
        @test info[].commandBufferCount == 1 && unsafe_load(info[].pCommandBuffers) == t.command
        kind = isempty(dispatch_modes) ? :transfer : :draw
        push!(events,(:submit,kind,copy(dispatch_modes)))
        result(kind) == VK_SUCCESS || return result(kind)
        for (source,destination,regions) in recorded_copies
            for region in regions
                copyto!(bytes(destination),Int(region.dstOffset)+1,bytes(source),Int(region.srcOffset)+1,Int(region.size))
            end
        end
        if kind === :draw
            # Dispatch leaves a sentinel in the bound output. Publication is still controlled by the real fence path.
            output = bytes(descriptors[4])
            copyto!(output,repeat(color,prod(t.size)))
        end
        return VK_SUCCESS
    end
    function bind_pipeline(command,point,pipeline)
        @test command == t.command && point == VK_PIPELINE_BIND_POINT_COMPUTE && pipeline == t.pipeline
    end
    function bind_descriptors(command,point,layout,start,count,sets,dynamic,offsets)
        @test command == t.command && point == VK_PIPELINE_BIND_POINT_COMPUTE && layout == t.layout
        @test start == dynamic == 0 && count == 1 && sets[] == t.descriptor && offsets == C_NULL
    end
    function push_constants(command,layout,shader,offset,count,pass)
        @test command == t.command && layout == t.layout && shader == VK_SHADER_STAGE_COMPUTE_BIT
        @test offset == 0 && count == sizeof(pass[])
        push!(dispatch_modes,Int(pass[].mode))
    end
    dispatch(command,x,y,z) = (@test command == t.command && x > 0 && y > 0 && z == 1)
    function query_results(device,pool,first,count,byte_count,out,stride,flags)
        @test fence_complete[] && device == t.device && first == 0
        @test byte_count == 8count && stride == 8 && flags == VK_QUERY_RESULT_64_BIT
        result(:query) == VK_SUCCESS || return result(:query)
        copyto!(out,1,queries[pool],1,count)
        push!(events,(:query,pool,count))
        return VK_SUCCESS
    end
    driver = (;buffer,update_descriptors,barrier,copy_buffer,create_queries,destroy_queries,reset_queries,timestamp,
        wait_fences,reset_pool,begin_command,end_command,reset_fences,submit,bind_pipeline,bind_descriptors,
        push_constants,dispatch,query_results)
    t.atlas = Ext.alloc_buffer(t,max(4,4t.atlas_layout.words),Ext.ATLAS_USAGE,driver.buffer)
    t.offsets = Ext.alloc_buffer(t,4length(t.banks),VK_BUFFER_USAGE_STORAGE_BUFFER_BIT,driver.buffer;host=true)
    if t.atlas_layout.streamed
        # This fixture draws a single page near the beginning of the first page bank.
        page_bytes = 4GL.RasterPages.SIDE^2
        t.page_buffers = ntuple(_ -> Ext.alloc_buffer(t,2page_bytes,Ext.ATLAS_USAGE,driver.buffer),2)
    end
    Ext.reserve_draw_queries!(t,2,driver)
    return (;t,driver,extents,bytes,events,faults,color,queries)
end

"""Retire accepted split copies after failure without publishing their atlas or page identities."""
function check_split_submission()
    fixture = submission_fixture(;source_pool=:streamed_8k)
    (;t,driver,extents,bytes,events,faults,color) = fixture
    pages,tiles = GL.RasterPages,Vellum.ImageTiles
    side = pages.SIDE
    page = repeat(UInt8[15,30,45,255],side^2)
    tile = tiles.RgbaTile(side,side,page)
    source = tiles.OwnedTileRevision(side,side,(((0,0),tile),);tile_size=side)
    registry = tiles.RasterRegistry(namespace=39,source_bytes=tiles.retained_bytes(source),
                                    max_assets=1,max_revisions=1,max_leases=8)
    descriptor,publication = tiles.publish_revision!(registry,source)
    backend = Backend.QueueBackend(;source_pool=:streamed_8k,raster_registry=registry,profile_passes=true)
    surface = Backend.QueueSurface(backend,t)
    canvas = Canvas(;size=t.size)
    transaction!(canvas) do edit
        rectangle!(edit,0,0,t.size...;fill=Solid(1,0,0))
    end
    first = snapshot(canvas)
    initial = prepare(backend,first)
    try
        token = Ext.submit_draw!(t,initial;driver)
        @test Ext.advance!(token,UInt64(0);driver)
    finally
        close(initial)
    end
    published = readback(surface)
    old_atlas = t.atlas.handle
    batch = pages.STREAM_BATCH_BYTES
    dense = Image(1024,batch÷4096,repeat(UInt8[20,40,80,255],batch÷4))
    transaction!(canvas) do edit
        configure!(edit;sampling=:nearest)
        draw_image!(edit,resource!(edit,dense),(0,0,t.size...))
        draw_image!(edit,resource!(edit,:image,descriptor),(0,0,t.size...))
    end
    replacement = snapshot(canvas)
    try
        plan = prepare(backend,replacement)
        try
            faults[:wait] = VK_ERROR_OUT_OF_DEVICE_MEMORY
            @test_throws "vkWaitForFences" Ext.submit_draw!(t,plan;driver)
            abandoned = t.replacement_atlas.handle
            @test abandoned != C_NULL && haskey(extents,abandoned)
            @test t.in_flight && !t.recording && t.pending === nothing
            @test t.revision == first.revision && readback(surface).data == published.data
            @test t.split_transfers == 1 && t.transfer_waits == 0 && t.uploaded == batch && t.committed == 0
            @test registry.leases == 2

            delete!(faults,:wait)
            faults[:draw] = VK_ERROR_OUT_OF_DEVICE_MEMORY
            @test_throws "vkQueueSubmit" Ext.submit_draw!(t,plan;driver)
            @test !haskey(extents,abandoned) && t.replacement_atlas.handle == C_NULL && t.atlas.handle == old_atlas
            @test !t.in_flight && t.pending === nothing && isempty(t.sources.cached)
            @test readback(surface).data == published.data && t.frames == 1 && t.revision == first.revision
            @test t.uploaded == 2batch+length(page) && t.committed == 0
            @test t.split_transfers == 3 && t.transfer_waits == 2 && t.combined_uploads == 0
            @test registry.leases == 2

            delete!(faults,:draw)
            color .= UInt8[0,255,0,255]
            token = Ext.submit_draw!(t,plan;driver)
            @test t.pending === token && readback(surface).data == published.data
            @test Ext.advance!(token,UInt64(0);driver)
            @test t.revision == replacement.revision && readback(surface).data == repeat(color,prod(t.size))
            @test t.uploaded == 3batch+2length(page) && t.committed == batch+length(page)
            @test t.split_transfers == 5 && t.transfer_waits == 4 && t.staging_peak == batch
            @test getproperty.(Ext.queue_pass_timings(t),:stage) == [:split_upload,:split_upload,:geometry]
            slot = only(values(t.sources.pages))
            bank,offset = Backend.atlas_location(Backend.atlas_offset(t.atlas_layout,slot,0))
            @test bytes(t.page_buffers[bank-1].handle)[offset+1:offset+length(page)] == page
            @test length(last(filter(event -> event[1] === :descriptors,events))[2]) == 6

            t.profile_passes = false
            resident = Ext.submit_draw!(t,plan;driver)
            @test Ext.advance!(resident,UInt64(0);driver)
            @test Ext.queue_pass_timings(t) === nothing && Backend.statistics(surface).gpu_ns == 10.0
            @test t.split_transfers == 5 && t.committed == batch+length(page) && registry.leases == 2
        finally
            close(plan)
        end
        @test registry.leases == 1
    finally
        close(publication)
        close(registry)
    end
end

"""Keep the published RGBA and atlas until a complete draw and its profile have been accepted."""
function check_draw_submission()
    fixture = submission_fixture()
    (;t,driver,extents,bytes,events,faults,color,queries) = fixture
    backend = Backend.QueueBackend(;profile_passes=true)
    surface = Backend.QueueSurface(backend,t)
    canvas = Canvas(;size=t.size)
    image = Image(2,2,repeat(UInt8[30,60,90,255],4))
    transaction!(canvas) do edit
        draw_image!(edit,resource!(edit,image),(0,0,4,4))
    end
    first = snapshot(canvas)
    plan = prepare(backend,first)
    try
        initial = Ext.submit_draw!(t,plan;driver)
        @test Ext.advance!(initial,UInt64(0);driver)
    finally
        close(plan)
    end
    published = readback(surface)
    @test published.data == repeat(color,prod(t.size))
    old_atlas = t.atlas.handle
    old_banks = copy(t.banks)
    old_tick = t.ticks
    old_pool = t.queries
    @test first.revision == t.revision && t.uploaded == t.committed == length(image.data)
    @test Ext.queue_pass_timings(t) == [(stage=:combined_upload,gpu_ns=10.0),(stage=:geometry,gpu_ns=10.0)]
    @test old_tick[2] < old_tick[1] && Backend.statistics(surface).gpu_ns == 40.0

    added = Image(3,2,repeat(UInt8[100,110,120,255],6))
    transaction!(canvas) do edit
        with_group(edit;effect=BoxBlur(2,1)) do group
            draw_image!(group,resource!(group,added),(2,2,4,4))
        end
    end
    second = snapshot(canvas)
    plan = prepare(backend,second)
    try
        faults[:create_queries] = VK_ERROR_OUT_OF_HOST_MEMORY
        @test_throws "VK_ERROR_OUT_OF_HOST_MEMORY" Ext.submit_draw!(t,plan;driver)
        @test t.queries == old_pool && haskey(queries,old_pool) && !t.recording
        delete!(faults,:create_queries)
        faults[:draw] = VK_ERROR_OUT_OF_DEVICE_MEMORY
        @test_throws "vkQueueSubmit" Ext.submit_draw!(t,plan;driver)
        @test t.atlas.handle == old_atlas && t.replacement_atlas.handle == C_NULL
        @test t.banks == old_banks && t.ticks == old_tick && !t.in_flight && t.pending === nothing
        @test readback(surface).data == published.data
        @test t.uploaded == t.committed == length(image.data) && t.atlas_copy_bytes == 0
        @test !haskey(queries,old_pool)
    finally
        close(plan)
    end

    delete!(faults,:draw)
    color .= UInt8[0,0,255,255]
    ticket = Backend.request_frame!(surface,second)
    token = Ext.submit_request!(t,backend,ticket;driver)
    @test Backend.preparation_status(ticket) === :submitted
    candidate_atlas = t.replacement_atlas.handle
    @test candidate_atlas != C_NULL && haskey(extents,old_atlas)
    @test token.candidate.phases == [:atlas_relocation,:combined_upload,:geometry,:geometry,
        :horizontal_blur,:vertical_blur_composite,:encode_output]
    draws = filter(event -> event[1] === :submit,events)
    @test last(draws)[3] == [1,1,2,3,4]
    @test readback(surface).data == published.data && t.committed == length(image.data)
    faults[:wait] = VK_TIMEOUT
    @test !Ext.advance!(token,UInt64(0);driver)
    @test t.pending === token && t.in_flight
    delete!(faults,:wait)
    faults[:query] = VK_NOT_READY
    @test_throws "vkGetQueryPoolResults" Ext.advance!(token,UInt64(0);driver)
    @test t.pending === token && t.revision == first.revision && haskey(extents,old_atlas)
    delete!(faults,:query)
    @test Ext.advance!(token,UInt64(0);driver) && completed(token)
    @test t.atlas.handle == candidate_atlas && !haskey(extents,old_atlas) && t.revision == second.revision
    @test readback(surface).data == repeat(color,prod(t.size)) && t.frames == 2
    @test t.atlas_copy_bytes == length(image.data) && t.uploaded == t.committed == length(image.data)+length(added.data)
    for (i,expected) in enumerate((image,added))
        offset = 4Backend.atlas_offset(t.atlas_layout,i-1,Int(t.banks[i]))
        @test bytes(t.atlas.handle)[offset+1:offset+length(expected.data)] == expected.data
    end
    timings = Ext.queue_pass_timings(t)
    @test getproperty.(timings,:gpu_ns) == fill(10.0,length(timings))
    @test Backend.statistics(surface).gpu_ns == 20.0length(timings)
    empty!(timings)
    @test length(Ext.queue_pass_timings(t)) == 7
end

"""Verify double-buffered queue slots overlap cancelled work without waiting and reuse descriptors."""
function check_double_buffered_slots()
    t = Ext.Target(;size=(8,8),source_pool=:standard,profile_passes=false,
        device=VkDevice(UInt(0x81)),queue=VkQueue(UInt(0x82)),valid_bits=8,period_ns=2.0,
        max_storage_bytes=Backend.MAX_ATLAS_BYTES,memory_types=UInt32[
            VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT,VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT|VK_MEMORY_PROPERTY_HOST_COHERENT_BIT])
    slots = (
        Ext.QueueSlot(;pool=VkCommandPool(UInt(0x101)),command=VkCommandBuffer(UInt(0x102)),
            fence=VkFence(UInt(0x103)),descriptor=VkDescriptorSet(UInt(0x104))),
        Ext.QueueSlot(;pool=VkCommandPool(UInt(0x201)),command=VkCommandBuffer(UInt(0x202)),
            fence=VkFence(UInt(0x203)),descriptor=VkDescriptorSet(UInt(0x204))),
    )
    t.queue_slots = slots
    extents = Dict{VkBuffer,Int}()
    memory = Dict{VkDeviceMemory,Vector{UInt8}}()
    bindings = Dict{VkBuffer,VkDeviceMemory}()
    serial = Ref(UInt(0x300))
    id() = (serial[] += 1)
    descriptor_updates = VkDescriptorSet[]
    submitted_commands = Tuple{VkCommandBuffer,VkFence}[]
    waited_fences = VkFence[]
    buffer_driver = (
        create=(_,info,_,out)->(b=VkBuffer(id()); extents[b]=info[].size; out[]=b; VK_SUCCESS),
        requirements=(_,b,out)->(out[]=VkMemoryRequirements(extents[b],4,0x03)),
        allocate=(_,info,_,out)->(m=VkDeviceMemory(id()); memory[m]=zeros(UInt8,info[].allocationSize); out[]=m; VK_SUCCESS),
        bind=(_,b,m,_)->(bindings[b]=m; VK_SUCCESS),
        map=(_,m,_,_,_,out)->(out[]=pointer(memory[m]); VK_SUCCESS),
        unmap=(_,_)->nothing,
        destroy=(_,b,_)->(delete!(bindings,b); delete!(extents,b)),
        free=(_,m,_)->delete!(memory,m),
    )
    for s in slots
        s.plan = Ext.alloc_buffer(t,GL.RECORD_BYTES,VK_BUFFER_USAGE_STORAGE_BUFFER_BIT,buffer_driver;host=true)
        s.offsets = Ext.alloc_buffer(t,sizeof(t.banks),VK_BUFFER_USAGE_STORAGE_BUFFER_BIT,buffer_driver;host=true)
    end
    t.atlas = Ext.alloc_buffer(t,max(4,4t.atlas_layout.words),Ext.ATLAS_USAGE,buffer_driver)
    t.output = ntuple(_->Ext.alloc_buffer(t,4prod(t.size),
        VK_BUFFER_USAGE_STORAGE_BUFFER_BIT|VK_BUFFER_USAGE_TRANSFER_SRC_BIT|VK_BUFFER_USAGE_TRANSFER_DST_BIT,
        buffer_driver;host=true),2)
    t.queries = VkQueryPool(UInt(0x901))
    Ext._sync_slot!(t,1)
    driver = (
        buffer=buffer_driver,
        update_descriptors=(_,cnt,writes,_,_)->(cnt>0 && push!(descriptor_updates,writes[1].dstSet); VK_SUCCESS),
        barrier=(args...)->nothing, copy_buffer=(args...)->nothing,
        create_queries=(_,info,_,out)->(out[]=VkQueryPool(id()); VK_SUCCESS),
        destroy_queries=(_,p,_)->nothing,
        reset_queries=(args...)->nothing, timestamp=(args...)->nothing,
        wait_fences=(_,c,f,_,_)->(push!(waited_fences,f[]); VK_SUCCESS),
        reset_pool=(d,p,_)->VK_SUCCESS,
        begin_command=(c,i)->VK_SUCCESS, end_command=c->VK_SUCCESS,
        reset_fences=(d,c,f)->VK_SUCCESS,
        submit=(q,c,info,f)->(push!(submitted_commands,(unsafe_load(info[].pCommandBuffers),f)); VK_SUCCESS),
        bind_pipeline=(args...)->nothing, bind_descriptors=(args...)->nothing,
        push_constants=(args...)->nothing, dispatch=(args...)->nothing,
        query_results=(d,p,f,c,bs,out,st,fl)->(fill!(@view(out[1:c]),10); VK_SUCCESS),
    )
    backend = Backend.QueueBackend()
    canvas = Canvas(;size=t.size)
    transaction!(canvas) do e; rectangle!(e,0,0,4,4;fill=Solid(1,0,0)); end
    plan = prepare(backend,snapshot(canvas))
    try
        # Frame 1 -> switches active_slot 1 -> 2, uses output[2]
        tok1 = Ext.submit_draw!(t,plan;driver)
        @test t.active_slot == 2 && last(submitted_commands) == (slots[2].command,slots[2].fence)
        @test slots[2].in_flight && isempty(waited_fences)
        # Cancel without retiring slot 2: next submit moves to slot 1 WITHOUT waiting on slot 2!
        cancel!(tok1)
        @test slots[2].in_flight && t.pending === nothing
        tok2 = Ext.submit_draw!(t,plan;driver)
        @test t.active_slot == 1 && last(submitted_commands) == (slots[1].command,slots[1].fence)
        @test isempty(waited_fences) && slots[1].in_flight && slots[2].in_flight
        @test tok2.candidate.query_pool == slots[1].queries && slots[1].queries != C_NULL && slots[1].queries != t.queries
        # Now finish tok2 (publishes index=2 -> t.published=2) and submit frame 3 (switches to slot 2, waits ONLY on slots[2].fence)
        @test Ext.advance!(tok2,UInt64(0);driver)
        @test length(waited_fences) == 1 && waited_fences[1] == slots[1].fence
        @test !slots[1].in_flight && slots[2].in_flight
        tok3 = Ext.submit_draw!(t,plan;driver)
        @test t.active_slot == 2 && length(waited_fences) == 2 && waited_fences[2] == slots[2].fence
        @test !slots[1].in_flight && slots[2].in_flight
        # Reuse steady descriptor bindings on alternating slots: after slot 1 and slot 2 each bind once for their index,
        # slot 1 repeating index=2 skips update_descriptors!
        @test Ext.advance!(tok3,UInt64(0);driver) # published becomes 1
        updates_before = length(descriptor_updates)
        tok4 = Ext.submit_draw!(t,plan;driver) # slot 1, index 2 (new output index vs tok2's index=2! Already bound on slot 1!)
        @test length(descriptor_updates) == updates_before
        @test Ext.advance!(tok4,UInt64(0);driver)
    finally
        close(plan)
    end
end
