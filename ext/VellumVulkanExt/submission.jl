"""
    QUEUE_SUBMISSION_DRIVER

Vulkan entry points for recording, submitting and retiring a 2D queue draw.
"""
const QUEUE_SUBMISSION_DRIVER = (;buffer=BUFFER_DRIVER,update_descriptors=vkUpdateDescriptorSets,
    barrier=vkCmdPipelineBarrier,copy_buffer=vkCmdCopyBuffer,create_queries=vkCreateQueryPool,
    destroy_queries=vkDestroyQueryPool,reset_queries=vkCmdResetQueryPool,timestamp=vkCmdWriteTimestamp,
    wait_fences=vkWaitForFences,reset_pool=vkResetCommandPool,begin_command=vkBeginCommandBuffer,
    end_command=vkEndCommandBuffer,reset_fences=vkResetFences,submit=vkQueueSubmit,
    bind_pipeline=vkCmdBindPipeline,bind_descriptors=vkCmdBindDescriptorSets,
    push_constants=vkCmdPushConstants,dispatch=vkCmdDispatch,query_results=vkGetQueryPoolResults)

"""
    write_buffer!(buffer,offset,data,source_offset=0,bytes=sizeof(data))

Copy Julia-owned bytes into a bounded, mapped Vulkan allocation.
"""
function write_buffer!(buffer,offset,data,source_offset=0,n=sizeof(data))
    0 <= source_offset <= sizeof(data)-n && 0 <= offset <= buffer.bytes-n && n >= 0 ||
        throw(ArgumentError("Vulkan mapped write exceeds allocation"))
    GC.@preserve data unsafe_copyto!(buffer.mapped+offset,Ptr{UInt8}(pointer(data))+source_offset,n)
    return nothing
end

"""
    bind_output!(t,index,atlas,driver=QUEUE_SUBMISSION_DRIVER)

Bind the draw packet, resident sources, physical slot offsets and unpublished output.
"""
function bind_output!(t,index,atlas,driver=QUEUE_SUBMISSION_DRIVER)
    p1 = t.atlas_layout.streamed ? t.page_buffers[1].handle : C_NULL
    p2 = t.atlas_layout.streamed ? t.page_buffers[2].handle : C_NULL
    key = (t.plan.handle,atlas.handle,t.offsets.handle,t.output[index].handle,p1,p2)
    t.bound_handles == key && t.queue_slots !== nothing && return nothing
    buffers = (t.plan,atlas,t.offsets,t.output[index])
    t.atlas_layout.streamed && (buffers = (buffers...,t.page_buffers...))
    info = t.desc_info
    resize!(info,length(buffers))
    for (i,b) in pairs(buffers)
        info[i] = VkDescriptorBufferInfo(b.handle,0,b.bytes)
    end
    writes = t.desc_writes
    resize!(writes,length(info))
    GC.@preserve info begin
        for i in eachindex(info)
            writes[i] = VkWriteDescriptorSet(VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,C_NULL,t.descriptor,i-1,0,1,
                VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,C_NULL,pointer(info,i),C_NULL)
        end
        driver.update_descriptors(t.device,length(writes),writes,0,C_NULL)
    end
    t.bound_handles = key
    if t.queue_slots !== nothing
        t.queue_slots[t.active_slot].bound_handles = key
    end
    return nothing
end

"""
    memory_barrier(command,src_stage,src_access,dst_stage,dst_access,driver=QUEUE_SUBMISSION_DRIVER)

Synchronize earlier commands' writes with the next pipeline or mapped-memory reader.
"""
function memory_barrier(command,src_stage,src_access,dst_stage,dst_access,driver=QUEUE_SUBMISSION_DRIVER)
    barrier = VkMemoryBarrier(VK_STRUCTURE_TYPE_MEMORY_BARRIER,C_NULL,src_access,dst_access)
    driver.barrier(command,src_stage,dst_stage,0,1,Ref(barrier),0,C_NULL,0,C_NULL)
end

"""
    copy_source_regions!(t,buffers,regions,driver=QUEUE_SUBMISSION_DRIVER)

Record each destination buffer's copies from the shared mapped staging allocation.
"""
function copy_source_regions!(t,buffers,regions,driver=QUEUE_SUBMISSION_DRIVER)
    for (buffer,copies) in zip(buffers,regions)
        isempty(copies) || driver.copy_buffer(t.command,t.staging.handle,buffer.handle,length(copies),copies)
    end
end

"""
    reserve_draw_queries!(t,count,driver=QUEUE_SUBMISSION_DRIVER)

Reserve at least `count` timestamp slots on an idle target. Retain the old
pool if allocating its replacement fails.
"""
function reserve_draw_queries!(t,count,driver=QUEUE_SUBMISSION_DRIVER; slot=nothing)
    cap = slot === nothing ? t.query_capacity : slot.query_capacity
    cur = slot === nothing ? t.queries : slot.queries
    count <= cap && return cur
    info = VkQueryPoolCreateInfo(VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO,C_NULL,0,VK_QUERY_TYPE_TIMESTAMP,count,0)
    pool = create_handle(VkQueryPool,driver.create_queries,t.device,Ref(info))
    cur == C_NULL || driver.destroy_queries(t.device,cur,C_NULL)
    if slot === nothing
        t.queries,t.query_capacity = pool,count
    else
        slot.queries,slot.query_capacity = pool,count
    end
    return pool
end

"""
    begin_draw_timestamps!(t,count,driver=QUEUE_SUBMISSION_DRIVER,pool=t.queries)

Reset `count` slots in the idle query pool and record the submission start in slot zero.
"""
function begin_draw_timestamps!(t,count,driver=QUEUE_SUBMISSION_DRIVER,pool=t.queries)
    driver.reset_queries(t.command,pool,0,count)
    driver.timestamp(t.command,VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,pool,0)
end

"""
    end_profile_interval!(t,query,driver=QUEUE_SUBMISSION_DRIVER,pool=t.queries)

Finish earlier device work with an execution barrier before sampling the counter.
Use the same top-of-pipe operation for both endpoints of profiled intervals.
"""
function end_profile_interval!(t,query,driver=QUEUE_SUBMISSION_DRIVER,pool=t.queries)
    driver.barrier(t.command,VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
        0,0,C_NULL,0,C_NULL,0,C_NULL)
    driver.timestamp(t.command,VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,pool,query)
end

"""
    begin_draw_phase!(t,phases,stage,driver=QUEUE_SUBMISSION_DRIVER,pool=t.queries)

Append the stage label and record its start after the draw's start timestamp.
Pass `nothing` for `phases` to skip recording.
"""
function begin_draw_phase!(t,phases,stage,driver=QUEUE_SUBMISSION_DRIVER,pool=t.queries)
    isnothing(phases) && return
    push!(phases,stage)
    driver.timestamp(t.command,VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,pool,2length(phases)-1)
end

"""
    end_draw_phase!(t,phases,driver=QUEUE_SUBMISSION_DRIVER,pool=t.queries)

Record when the most recently opened phase reaches the end of the pipeline.
"""
function end_draw_phase!(t,phases,driver=QUEUE_SUBMISSION_DRIVER,pool=t.queries)
    isnothing(phases) && return
    end_profile_interval!(t,2length(phases),driver,pool)
end

"""
    queue_dispatch_stage(pass)

Identify the dispatch's work, including fused vertical blur and blending.
"""
function queue_dispatch_stage(pass)
    pass.mode == 2 && return :horizontal_blur
    pass.mode == 3 && return pass.ry > 0 ? :vertical_blur_composite : :group_composite
    pass.mode == 4 && return :encode_output
    return :geometry
end

"""
    stage_queue_uploads!(t,plan,assets,buffers,layout,queue_submit,cancelled,request,overwritten, driver=QUEUE_SUBMISSION_DRIVER)

Stage changed dense images and visit changed pages one at a time. Small updates
stay in mapped staging for the draw. Larger updates copy to unpublished banks
and wait for each batch before reusing the staging buffer. For streamed pages,
`overwritten` records accepted writes to slots outside the published frame.
"""
const EMPTY_COPY_REGIONS = Vector{VkBufferCopy}[]
const EMPTY_BITSET = BitSet()

function stage_queue_uploads!(t,plan,assets,buffers,layout,queue_submit,cancelled,request,overwritten,
                              driver=QUEUE_SUBMISSION_DRIVER)
    pages = Packed.RasterPages
    limit = pages.STREAM_BATCH_BYTES
    dense = Packed.RasterAssets.uploads(t.sources.dense,assets.dense)
    dense_bytes = sum(upload -> sizeof(upload.bytes),dense;init=0)
    route = Packed.source_upload_route(t.sources,assets,limit-dense_bytes)
    split_timings = t.profile_passes && t.queries != C_NULL ? QueuePassTiming[] : nothing
    # Steady-state resident frames upload nothing: return before cloning banks or resetting scratch.
    route === :resident && isempty(dense) &&
        return (;banks=t.banks,regions=EMPTY_COPY_REGIONS,writes=EMPTY_BITSET,staged=0,transferred=0,split_timings)
    banks = copy(t.banks)
    regions = t.upload_regions
    resize!(regions,length(buffers))
    for i in eachindex(regions)
        isassigned(regions,i) || (regions[i] = VkBufferCopy[])
    end
    foreach(empty!,regions)
    writes = BitSet()
    split = route === :stream || dense_bytes > limit
    if t.staging.handle == C_NULL
        t.staging = alloc_buffer(t,limit,VK_BUFFER_USAGE_TRANSFER_SRC_BIT,driver.buffer;host=true)
        _save_slot!(t)
    end
    used, transferred = 0, 0
    function transfer!()
        pages.check_cancelled(cancelled)
        begin_queue_commands!(t,driver)
        isnothing(split_timings) || begin_draw_timestamps!(t,2,driver)
        copy_source_regions!(t,buffers,regions,driver)
        isnothing(split_timings) || end_profile_interval!(t,1,driver)
        Backend.accept_queue_request!(request;final=false) do
            enqueue_queue_commands!(t,queue_submit,driver.end_command,driver.reset_fences)
        end
        union!(overwritten,writes)
        t.uploaded += used
        t.split_transfers += 1
        transferred += used
        wait_fence_checked(t.device,t.fence,driver.wait_fences)
        t.transfer_waits += 1
        if t.queue_slots !== nothing
            t.queue_slots[t.active_slot].in_flight = false
            t.in_flight = any(s -> s.in_flight, t.queue_slots)
        else
            t.in_flight = false
        end
        if !isnothing(split_timings)
            push!(split_timings,(stage=:split_upload,gpu_ns=elapsed_ns(t,query_ticks(t,t.queries,driver))))
        end
        used = 0
        foreach(empty!,regions)
        empty!(writes)
    end
    function stage!(upload)
        pages.check_cancelled(cancelled)
        i = upload.slot+1
        page_slot = layout.streamed && i > length(layout.capacities)
        page_slot || (banks[i] ⊻= UInt32(1))
        buffer,dest = Backend.atlas_location(Backend.atlas_offset(layout,upload.slot,Int(banks[i])))
        pos = 0
        while pos < sizeof(upload.bytes)
            n = min(limit-used,sizeof(upload.bytes)-pos)
            write_buffer!(t.staging,used,upload.bytes,pos,n)
            push!(regions[buffer],VkBufferCopy(used,dest+pos,n))
            page_slot && push!(writes,upload.slot)
            pos += n
            used += n
            t.staging_peak = max(t.staging_peak,used)
            split && used == limit && transfer!()
        end
    end
    foreach(stage!,dense)
    pages.visit_uploads(stage!,plan,t.sources,assets,plan.backend.raster_registry;cancelled)
    split && used > 0 && transfer!()
    return (;banks,regions,writes,staged=used,transferred,split_timings)
end

"""
    relocate_sources!(t,layout,assets,phases=nothing,driver=QUEUE_SUBMISSION_DRIVER)

Record and optionally time relocations into a candidate atlas, returning copied bytes.
"""
function relocate_sources!(t,layout,assets,phases=nothing,driver=QUEUE_SUBMISSION_DRIVER,pool=t.queries)
    copies = VkBufferCopy[]
    page_bytes = 4Packed.RasterPages.SIDE^2
    if !layout.streamed
        for slot in values(t.sources.cached)
            pos = 4Backend.atlas_offset(t.atlas_layout,slot,Int(t.banks[slot+1]))
            push!(copies,VkBufferCopy(pos,pos,page_bytes))
        end
    end
    for (i,image) in pairs(assets.dense)
        isnothing(image) && continue
        image === t.sources.dense[i] || continue
        bank = Int(t.banks[i])
        src = 4Backend.atlas_offset(t.atlas_layout,i-1,bank)
        dst = 4Backend.atlas_offset(layout,i-1,bank)
        push!(copies,VkBufferCopy(src,dst,sizeof(image.pixels.bytes)))
    end
    isempty(copies) && return 0
    memory_barrier(t.command,VK_PIPELINE_STAGE_TRANSFER_BIT,VK_ACCESS_TRANSFER_WRITE_BIT,
        VK_PIPELINE_STAGE_TRANSFER_BIT,VK_ACCESS_TRANSFER_READ_BIT,driver)
    begin_draw_phase!(t,phases,:atlas_relocation,driver,pool)
    driver.copy_buffer(t.command,t.atlas.handle,t.replacement_atlas.handle,length(copies),copies)
    end_draw_phase!(t,phases,driver,pool)
    return sum(copy -> Int(copy.size),copies)
end

"""
    discard_atlas!(t,buffer_driver=BUFFER_DRIVER)

Release an unused candidate atlas once its submission no longer uses it.
"""
function discard_atlas!(t,buffer_driver=BUFFER_DRIVER)
    free_buffer(t.device,t.replacement_atlas,buffer_driver)
    t.replacement_atlas = EMPTY_BUFFER
end

"""
    retire!(t)

Wait until abandoned work releases the single command buffer and staging allocation.
"""
retire!(t) = retire!(t,vkWaitForFences)

"""
    retire!(t,wait_fences,buffer_driver=BUFFER_DRIVER)

Retire an in-flight command buffer through a supplied fence wait.
"""
function retire_slot!(t,slot_idx,wait_fences,buffer_driver=BUFFER_DRIVER)
    slots = t.queue_slots
    slots === nothing && return retire!(t,wait_fences,buffer_driver)
    slot = slots[slot_idx]
    if slot.in_flight
        wait_fence_checked(t.device,slot.fence,wait_fences)
        slot.in_flight = false
        t.in_flight = any(s -> s.in_flight, slots)
    end
    t.in_flight || discard_atlas!(t,buffer_driver)
end

function retire!(t,wait_fences,buffer_driver=BUFFER_DRIVER)
    slots = t.queue_slots
    if slots === nothing
        t.in_flight || return
        wait_fence_checked(t.device,t.fence,wait_fences)
        t.in_flight = false
        discard_atlas!(t,buffer_driver)
        return
    end
    for slot in slots
        if slot.in_flight
            wait_fence_checked(t.device,slot.fence,wait_fences)
            slot.in_flight = false
        end
    end
    t.in_flight = false
    discard_atlas!(t,buffer_driver)
end

"""
    begin_queue_commands!(t,driver=QUEUE_SUBMISSION_DRIVER)

Reset the idle queue command pool and open its command buffer for one submission.
"""
function begin_queue_commands!(t,driver=QUEUE_SUBMISSION_DRIVER)
    checked(driver.reset_pool(t.device,t.pool,0),:vkResetCommandPool)
    info = VkCommandBufferBeginInfo(VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,C_NULL,VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,C_NULL)
    checked(driver.begin_command(t.command,Ref(info)),:vkBeginCommandBuffer)
end

"""
    enqueue_queue_commands!(t,queue_submit)

Close recording and set in-flight ownership only when Vulkan accepts the submission.
"""
enqueue_queue_commands!(t,queue_submit) =
    enqueue_queue_commands!(t,queue_submit,vkEndCommandBuffer,vkResetFences)

"""
    enqueue_queue_commands!(t,queue_submit,end_command,reset_fences)

Seal recording and mark the command buffer busy only after submission succeeds.
"""
function enqueue_queue_commands!(t,queue_submit,end_command,reset_fences)
    checked(end_command(t.command),:vkEndCommandBuffer)
    cmds = [t.command]
    GC.@preserve cmds begin
        info = VkSubmitInfo(VK_STRUCTURE_TYPE_SUBMIT_INFO,C_NULL,0,C_NULL,C_NULL,1,pointer(cmds),0,C_NULL)
        checked(reset_fences(t.device,1,Ref(t.fence)),:vkResetFences)
        checked(queue_submit(t.queue,1,Ref(info),t.fence),:vkQueueSubmit)
    end
    if t.queue_slots !== nothing
        t.queue_slots[t.active_slot].in_flight = true
    end
    t.in_flight = true
end

"""
    scoped_damage(t, plan, passes)

Damage rectangle for a scoped mode-0 dispatch, or `nothing` for a full redraw.
Only unfiltered single-pass frames of the default program qualify; `:unchanged`
and `:full` both keep the full dispatch, so resubmitted frames never skip work.
"""
function scoped_damage(t,plan,passes,cached_damage=nothing)
    t.scope_damage || return nothing
    length(passes) == 1 && passes[1].mode == 0 || return nothing
    isnothing(t.last_frame) && return nothing
    damage = cached_damage === nothing ? Vellum.CPUBackend.frame_damage(t.last_frame,plan.frame,t.size,8) : cached_damage
    damage isa NTuple{4,Int} || return nothing
    return damage
end

"""
    queue_move_mirror(t,plan,move,scoped)

Physical decomposition of a rigid window move inside the damage rectangle,
mirroring `VellumGLXExt.repair_translation_gl!`: the damage/shift intersection
and every statics-disjoint strip carry published pixels translated by the move
through buffer copies, and each remaining strip rasterizes as its own mode-0
damage pass. The moved window's lowered geometry is never re-dispatched into a
strip it does not touch, because strips are disjoint from the damage/shift
intersection where the window now sits. Returns `nothing` when the hint is not
a whole-pixel translation of the same window, so the caller falls back to the
ordinary scoped damage pass.
"""
function queue_move_mirror(t,plan,move,scoped)
    (isnothing(t.last_move) || isnothing(move)) && return nothing
    hint = Vellum.translation_hint(t.last_move,move,t.size,plan.frame.size)
    isnothing(hint) && return nothing
    x,y,w,h = scoped
    sx,sy,sw,sh,dx,dy = hint
    width,height = t.size
    left = max(x,sx+dx,dx)
    top = max(y,sy+dy,dy)
    right = min(x+w,sx+sw+dx,width+dx)
    bottom = min(y+h,sy+sh+dy,height+dy)
    (left >= right || top >= bottom) && return nothing
    strips = ((x,y,w,top-y),(x,bottom,w,y+h-bottom),(x,top,left-x,bottom-top),(right,top,x+w-right,bottom-top))
    scale = (width/plan.frame.size[1],height/plan.frame.size[2])
    statics = [(floor(Int,r[1]*scale[1]),floor(Int,r[2]*scale[2]),
                ceil(Int,(r[1]+r[3])*scale[1])-floor(Int,r[1]*scale[1]),
                ceil(Int,(r[2]+r[4])*scale[2])-floor(Int,r[2]*scale[2])) for r in move.statics]
    copies = [(left,top,right-left,bottom-top)]
    raster = Tuple{Int,Int,Int,Int}[]
    reusable = !isempty(statics)
    for i in eachindex(strips)
        strip = strips[i]
        strip[3] > 0 && strip[4] > 0 || continue
        ox,oy = strip[1]-dx,strip[2]-dy
        if reusable && ox >= 0 && oy >= 0 && ox+strip[3] <= width && oy+strip[4] <= height &&
           Vellum.CPUBackend.rects_disjoint_from_statics((ox,oy,strip[3],strip[4]),strip,statics)
            push!(copies,strip)
        else
            push!(raster,strip)
        end
    end
    return (;copies,raster,dx,dy)
end

"""Node ids whose painted pixels lie entirely inside the physical copy rectangle. The move
mirror carries those pixels through buffer copies, so their lowering is omitted from the
pack; filter-effect bounds are untrustworthy and are never skipped. Mirrors
`VellumGLXExt.move_skip_ids` for the queue backend."""
function queue_move_skip_ids(frame,left,top,right,bottom,scale)
    skip = UInt64[]
    sx,sy = scale
    Vellum.foreach_node(frame.nodes) do node
        op = node.operation
        if op isa Vellum.CompositeGroup && isempty(op.nodes)
            push!(skip,node.id)
        else
            # painted_bounds is logical (model space) while the copy rectangle is physical,
            # so scale before testing containment. Unpadded and exact: a source whose painted
            # pixels fit entirely inside the copied rectangle contributes nothing to a strip.
            b = Vellum.CPUBackend.painted_bounds(op)
            if !isnothing(b) && b[1]*sx >= left && b[2]*sy >= top && b[3]*sx <= right && b[4]*sy <= bottom
                push!(skip,node.id)
            end
        end
    end
    return skip
end

"""Pre-pack skip ids for a rigid move: nodes entirely inside the mirror copy rectangle.
Computed from the same `frame_damage` + hint inputs `queue_move_mirror` consumes, so the
region matches the post-pack mirror exactly. Returns `nothing` unless a mirror will engage,
so the pack is trimmed only when its pixels are carried by buffer copies rather than a
dispatch that reads the packed words."""
function queue_move_skip_ids_for(t,plan,move)
    t.scope_damage && !isnothing(t.last_frame) && !isnothing(t.last_move) && !isnothing(move) || return nothing,nothing
    damage = Vellum.CPUBackend.frame_damage(t.last_frame,plan.frame,t.size,8)
    damage isa NTuple{4,Int} || return nothing,damage
    mirror = queue_move_mirror(t,plan,move,damage)
    isnothing(mirror) && return nothing,damage
    left,top,w,h = mirror.copies[1]
    scale = (t.size[1]/plan.frame.size[1],t.size[2]/plan.frame.size[2])
    return queue_move_skip_ids(plan.frame,left,top,left+w,top+h,scale),damage
end

"""Pack the frame (optionally omitting `skip_ids`) and derive the dispatch passes, scoped
damage and move mirror exactly as `submit_draw!` would, so a fallback can repack cleanly."""
function pack_with_move_skip(t,plan,move,skip_ids,cached_damage=nothing)
    packet = Packed.pack_frame(plan,t.size,t.sources;shapes=t.shapes,
        text_cache=t.text_cache,node_cache=t.outline_cache,
        blur_radius=Backend.box_blur_radius(plan.backend),workspace=t.workspace,
        streamed=t.atlas_layout.streamed,layered=t.source_pool === :streamed_layers,
        skip_ids=skip_ids)
    passes,output_bytes = Backend.queue_dispatches(packet.words,t.size)
    scoped = scoped_damage(t,plan,passes,cached_damage)
    mirror = scoped === nothing ? nothing : queue_move_mirror(t,plan,move,scoped)
    return packet,passes,output_bytes,scoped,mirror
end

"""
    submit_draw!(t,plan; cancelled, request=nothing)

Pack the frame and stage bounded source transfers. The draw fence owns publication.
Cancellation is checked between page reads, transfer batches and final submission.
"""
function submit_draw!(t,plan; driver=QUEUE_SUBMISSION_DRIVER,queue_submit=driver.submit,
                      cancelled=Returns(false),request=nothing,move=nothing)
    check_open(t)
    (t.recording || t.pending !== nothing) && throw(ArgumentError("Vulkan surface already has a pending draw"))
    t.recording = true
    overwritten = BitSet()
    try
        Packed.RasterPages.check_cancelled(cancelled)
        # P2(a): when a rigid move mirror will carry the moved window's pixels, omit its nodes
        # from the pack. The copy region derives from the same frame_damage + hint inputs
        # queue_move_mirror consumes, so it matches the post-pack mirror exactly.
        skip_ids,cached_damage = queue_move_skip_ids_for(t,plan,move)
        packet,passes,output_bytes,scoped,mirror = pack_with_move_skip(t,plan,move,skip_ids,cached_damage)
        if skip_ids !== nothing && mirror === nothing
            # The single-pass gate did not hold (filtered/tiled frame): the omitted nodes would
            # be missing from a full redraw, so repack the complete frame.
            packet,passes,output_bytes,scoped,mirror = pack_with_move_skip(t,plan,move,nothing,cached_damage)
        end
        if mirror !== nothing
            passes = [Backend.queue_damage_pass(packet.words,strip,t.size[1]) for strip in mirror.raster]
        elseif scoped !== nothing
            passes = [Backend.queue_damage_pass(packet.words,scoped,t.size[1])]
        end
        Backend.append_queue_edge_rows!(packet.words,passes,t.max_storage_bytes)
        layout = Backend.atlas_for_sources(t.atlas_layout,packet.assets.dense)
        query_slot = nothing
        if t.queue_slots !== nothing
            next_slot = t.active_slot == 1 ? 2 : 1
            _sync_slot!(t,next_slot)
            retire_slot!(t,next_slot,driver.wait_fences,driver.buffer)
            if t.replacement_atlas.handle != C_NULL
                # An abandoned draw on the other slot grew the atlas; drain it and drop its
                # candidate buffer so this frame never publishes an unrelated atlas/layout.
                retire!(t,driver.wait_fences,driver.buffer)
            end
            other_slot = t.queue_slots[3 - next_slot]
            other_slot.in_flight && (query_slot = t.queue_slots[next_slot])
        else
            retire!(t,driver.wait_fences,driver.buffer)
        end
        phases = t.profile_passes && t.queries != C_NULL ? Symbol[] : nothing
        query_count = isnothing(phases) ? 2 : 1+2*(length(passes)+2)
        draw_queries = if t.queries == C_NULL
            C_NULL
        elseif query_slot !== nothing
            reserve_draw_queries!(t,query_count,driver;slot=query_slot)
        elseif !isnothing(phases)
            reserve_draw_queries!(t,query_count,driver)
        else
            t.queries
        end
        index = t.published==1 ? 2 : 1
        if output_bytes > t.output[index].bytes
            wait_blit_fences!(t)
            usage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_SRC_BIT |
                    VK_BUFFER_USAGE_TRANSFER_DST_BIT
            buffer = alloc_buffer(t,output_bytes,usage,driver.buffer;host=true)
            free_buffer(t.device,t.output[index],driver.buffer)
            t.output = Base.setindex(t.output,buffer,index)
        end
        if sizeof(packet.words) > t.plan.bytes
            buffer = alloc_buffer(t,sizeof(packet.words),VK_BUFFER_USAGE_STORAGE_BUFFER_BIT,driver.buffer;host=true)
            free_buffer(t.device,t.plan,driver.buffer)
            t.plan = buffer
            _save_slot!(t)
        end
        atlas = t.atlas
        if layout !== t.atlas_layout
            t.replacement_atlas = alloc_buffer(t,max(4,4layout.words),ATLAS_USAGE,driver.buffer)
            atlas = t.replacement_atlas
        end
        buffers = (atlas,t.page_buffers...)
        uploads = stage_queue_uploads!(t,plan,packet.assets,buffers,layout,queue_submit,cancelled,request,overwritten,driver)
        _save_slot!(t)
        bind_output!(t,index,atlas,driver)
        write_buffer!(t.plan,0,packet.words)
        offsets = t.offset_words
        resize!(offsets,length(uploads.banks))
        for (i,bank) in pairs(uploads.banks)
            offsets[i] = UInt32(Backend.atlas_offset(layout,i-1,Int(bank)))
        end
        write_buffer!(t.offsets,0,offsets)
        begin_queue_commands!(t,driver)
        draw_queries == C_NULL || begin_draw_timestamps!(t,query_count,driver,draw_queries)
        atlas_copy_bytes = layout === t.atlas_layout ? 0 : relocate_sources!(t,layout,packet.assets,phases,driver,draw_queries)
        if uploads.staged > 0
            begin_draw_phase!(t,phases,:combined_upload,driver,draw_queries)
            copy_source_regions!(t,buffers,uploads.regions,driver)
            end_draw_phase!(t,phases,driver,draw_queries)
        end
        if scoped !== nothing
            # The candidate buffer still holds the frame published two revisions
            # ago. Carry the published pixels into it so undamaged tiles keep
            # identical content while the scoped dispatch rewrites the damage.
            copies = t.carry_copies
            empty!(copies)
            push!(copies,VkBufferCopy(0,0,4prod(t.size)))
            driver.copy_buffer(t.command,t.output[t.published].handle,t.output[index].handle,length(copies),copies)
            if mirror !== nothing
                # The move's copied rectangles additionally carry the published
                # pixels translated by the move delta. VkBufferCopy regions are
                # linear byte spans, so each rectangle copies one region per row;
                # their destinations overlap the full carry with a different
                # source buffer, where a single command's region order is
                # undefined, so a barrier orders this second copy after it.
                width = t.size[1]
                shifted = t.shift_copies
                empty!(shifted)
                for (x,y,w,h) in mirror.copies
                    for row in 0:h-1
                        push!(shifted,VkBufferCopy(4*((y+row-mirror.dy)*width+(x-mirror.dx)),
                                                   4*((y+row)*width+x),4w))
                    end
                end
                memory_barrier(t.command,VK_PIPELINE_STAGE_TRANSFER_BIT,VK_ACCESS_TRANSFER_WRITE_BIT,
                    VK_PIPELINE_STAGE_TRANSFER_BIT,VK_ACCESS_TRANSFER_WRITE_BIT|VK_ACCESS_TRANSFER_READ_BIT,driver)
                driver.copy_buffer(t.command,t.output[t.published].handle,t.output[index].handle,length(shifted),shifted)
            end
            memory_barrier(t.command,VK_PIPELINE_STAGE_TRANSFER_BIT,VK_ACCESS_TRANSFER_WRITE_BIT,
                VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                VK_ACCESS_SHADER_WRITE_BIT|VK_ACCESS_SHADER_READ_BIT,driver)
        end
        memory_barrier(t.command,VK_PIPELINE_STAGE_TRANSFER_BIT,VK_ACCESS_TRANSFER_WRITE_BIT,
            VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,VK_ACCESS_SHADER_READ_BIT,driver)
        driver.bind_pipeline(t.command,VK_PIPELINE_BIND_POINT_COMPUTE,t.pipeline)
        driver.bind_descriptors(t.command,VK_PIPELINE_BIND_POINT_COMPUTE,t.layout,0,1,Ref(t.descriptor),0,C_NULL)
        for (i,pass) in pairs(passes)
            if i > 1
                memory_barrier(t.command,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,VK_ACCESS_SHADER_WRITE_BIT,
                    VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,VK_ACCESS_SHADER_READ_BIT|VK_ACCESS_SHADER_WRITE_BIT,driver)
            end
            driver.push_constants(t.command,t.layout,VK_SHADER_STAGE_COMPUTE_BIT,0,sizeof(pass),Ref(pass))
            isnothing(phases) || begin_draw_phase!(t,phases,queue_dispatch_stage(pass),driver,draw_queries)
            driver.dispatch(t.command,cld(pass.width,8),cld(pass.height,8),1)
            end_draw_phase!(t,phases,driver,draw_queries)
        end
        draw_queries != C_NULL && isnothing(phases) &&
            driver.timestamp(t.command,VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT,draw_queries,1)
        memory_barrier(t.command,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,VK_ACCESS_SHADER_WRITE_BIT,
            VK_PIPELINE_STAGE_HOST_BIT,VK_ACCESS_HOST_READ_BIT,driver)
        bytes = uploads.transferred+uploads.staged
        slot_id = t.active_slot
        relocated = atlas === t.replacement_atlas && t.replacement_atlas.handle != C_NULL
        candidate = (;index,slot=slot_id,query_pool=draw_queries,relocated,uploads.banks,layout,packet.assets,packet.shapes,bytes,plan.frame.revision,
                     frame=plan.frame,move,overwritten,phases,uploads.split_timings)
        token = Backend.QueueSubmission(t,candidate,:pending)
        Packed.RasterPages.check_cancelled(cancelled)
        started = time_ns()
        Backend.accept_queue_request!(request) do
            enqueue_queue_commands!(t,queue_submit,driver.end_command,driver.reset_fences)
        end
        t.submit_ns = time_ns()-started
        union!(overwritten,uploads.writes)
        t.pending = token
        t.uploaded += uploads.staged
        t.atlas_copy_bytes += atlas_copy_bytes
        t.combined_uploads += uploads.staged > 0
        scoped === nothing || (t.scoped_draws += 1)
        mirror === nothing || (t.move_draws += 1)
        return token
    catch err
        # A failed submission can leave the candidate buffer partially written,
        # so the next frame must not trust pixel reuse.
        t.last_frame = nothing
        t.last_move = nothing
        quarantine_device!(t, err)
        rethrow()
    finally
        t.pending === nothing && (t.sources = Packed.RasterPages.forget_slots(t.sources,overwritten))
        t.in_flight || t.device_lost || discard_atlas!(t,driver.buffer)
        t.recording = false
    end
end

"""
    submit_request!(t, backend, ticket)

Claim one frame on the Vulkan owner, pin its exact source revisions and stage
with cooperative withdrawal checks. Always release the execution pins and the
owner's staging slot, including when a source raises or the request is replaced.
"""
function submit_request!(t,backend,ticket;driver=QUEUE_SUBMISSION_DRIVER)
    check_open(t)
    return Packed.submit_queue_request!(backend,ticket,t.recording || t.pending !== nothing) do plan,cancelled,request
        # The hint was requested with this frame; a superseded ticket reads `nothing`, and its
        # draw is withdrawn when the driver accepts it.
        submit_draw!(t,plan;cancelled,request,driver,move=Packed.request_move(request))
    end
end

"""
    advance!(token,timeout)

Publish the completed buffer and page identities together after the Vulkan fence has signaled.
"""
function advance!(token,timeout; driver=QUEUE_SUBMISSION_DRIVER,wait_fences=driver.wait_fences)
    t = token.native
    t.owner == Threads.threadid() || throw(ArgumentError("Vulkan submission belongs to another thread"))
    token.state === :pending || return token.state === :complete
    check_open(t)
    slot_id = hasproperty(token.candidate,:slot) ? token.candidate.slot : 1
    fence = t.queue_slots !== nothing ? t.queue_slots[slot_id].fence : t.fence
    ticks,pass_timings = try
        result = wait_fences(t.device,1,Ref(fence),1,timeout)
        result == VK_TIMEOUT && return false
        checked(result,:vkWaitForFences)
        query_draw_timings(t,token.candidate,driver)
    catch err
        quarantine_device!(t, err)
        rethrow()
    end
    publish_candidate!(t,token.candidate,ticks,driver.buffer)
    t.pass_timings = pass_timings
    t.frames += 1
    if t.queue_slots !== nothing
        t.queue_slots[slot_id].in_flight = false
        t.in_flight = any(s -> s.in_flight, t.queue_slots)
    else
        t.in_flight = false
    end
    t.pending = nothing
    token.candidate = nothing
    token.state = :complete
    return true
end

"""
    publish_candidate!(t,c,ticks,buffer_driver=BUFFER_DRIVER)

Commit the 2D draw's output and the cache and atlas it references.
"""
function publish_candidate!(t,c,ticks,buffer_driver=BUFFER_DRIVER)
    relocated = hasproperty(c,:relocated) ? c.relocated : (t.replacement_atlas.handle != C_NULL)
    if relocated && t.replacement_atlas.handle != C_NULL
        free_buffer(t.device,t.atlas,buffer_driver)
        t.atlas,t.replacement_atlas,t.atlas_layout = t.replacement_atlas,EMPTY_BUFFER,c.layout
        empty_handles = (C_NULL,C_NULL,C_NULL,C_NULL,C_NULL,C_NULL)
        t.bound_handles = empty_handles
        if t.queue_slots !== nothing
            for s in t.queue_slots
                s.bound_handles = empty_handles
            end
        end
    end
    t.published,t.banks,t.sources,t.shapes,t.ticks = c.index,c.banks,c.assets,c.shapes,ticks
    t.revision = c.revision
    t.last_frame = c.frame
    t.last_move = c.move
    t.committed += c.bytes
    return nothing
end

"""
    queue_pass_timings(t)

Copy the last published pass measurements from an open target on its owner thread.
"""
function queue_pass_timings(t)
    check_open(t)
    return isnothing(t.pass_timings) ? nothing : copy(t.pass_timings)
end

"""
    discard_candidate!(t,c)

Release the 2D cache entries whose inactive storage was overwritten.
"""
discard_candidate!(t,c) = (t.sources = Packed.RasterPages.forget_slots(t.sources,c.overwritten); nothing)

"""
    cancel_draw!(token)

Withdraw publication immediately. Earlier committed storage remains valid while the GPU finishes.
"""
function cancel_draw!(token)
    t = token.native
    t.owner == Threads.threadid() || throw(ArgumentError("Vulkan submission belongs to another thread"))
    token.state === :pending || return nothing
    discard_candidate!(t,token.candidate)
    t.pending = nothing
    token.candidate = nothing
    token.state = :cancelled
    return nothing
end

"""
    capture(t)

Read only the published mapped output buffer after its shader-to-host memory barrier.
"""
function capture(t)
    check_open(t)
    t.published>0 || throw(ArgumentError("Vulkan surface has no completed frame"))
    image = Vellum.Image(t.size...)
    dest = image.data
    GC.@preserve dest unsafe_copyto!(pointer(dest),t.output[t.published].mapped,sizeof(dest))
    return image
end

"""
    device_statistics(t)

Describe device timings with queue tick wraparound and transfer counts for the last publication.
"""
function device_statistics(t)
    check_open(t)
    duration = elapsed_ns(t,t.ticks)
    dense = count(!isnothing,t.sources.dense)
    page_capacity = t.atlas_layout.pages
    active_page_capacity = t.source_pool === :streamed_layers ? Packed.RasterPages.LAYER_ACTIVE :
                           t.source_pool === :streamed_8k ? Packed.RasterPages.STREAM_ACTIVE : page_capacity
    return (;t.renderer,t.pci,t.driver_version,queue_family=t.family,t.frames,pending=t.pending!==nothing,t.revision,
        uploaded_bytes=t.uploaded,committed_upload_bytes=t.committed,resident_images=dense+length(t.sources.pages),
        active_pages=length(t.sources.pages),cached_pages=length(t.sources.cached),page_capacity,active_page_capacity,
        staging_bytes=t.staging.bytes,t.combined_uploads,t.split_transfers,
        gpu_ns=duration,device_ticks=t.ticks,timestamp_period_ns=t.period_ns,
        timestamp_valid_bits=t.valid_bits)
end

"""
    queue_device_limits(t)

Read the device limits captured during queue creation.
"""
function queue_device_limits(t)
    check_open(t)
    extent = min.(t.dispatch_extent,Backend.QUEUE_MAX_EXTENT)
    return (;extent,t.dispatch_extent,t.max_storage_bytes,t.storage_bindings)
end

"""
    queue_raster_statistics(t)

Read bytes copied to the device and source pages in the last completed frame.
"""
function queue_raster_statistics(t)
    check_open(t)
    return (uploaded_bytes=t.uploaded,resident_pages=length(t.sources.pages))
end

"""
    queue_page_cache_statistics(t)

Read active and inactive pages and their physical slot limit.
"""
function queue_page_cache_statistics(t)
    check_open(t)
    active,cached = length(t.sources.pages),length(t.sources.cached)
    return (;active,cached,inactive=cached-active,capacity=t.atlas_layout.pages,
            retains_inactive=t.sources.retain_inactive)
end

"""
    queue_upload_staging_statistics(t)

Read mapped source staging usage and batches accepted by the driver.
"""
function queue_upload_staging_statistics(t)
    check_open(t)
    capacity = t.queue_slots !== nothing ? sum(s -> s.staging.bytes,t.queue_slots) : t.staging.bytes
    return (capacity_bytes=capacity,peak_bytes=t.staging_peak,
            source_batches=t.combined_uploads+t.split_transfers)
end

"""
    queue_transfer_statistics(t)

Read source copies, completed upload waits and final enqueue time from the live target.
"""
function queue_transfer_statistics(t)
    check_open(t)
    return (;source_copy_bytes=t.uploaded,t.atlas_copy_bytes,t.transfer_waits,t.submit_ns,
            gpu_ns=elapsed_ns(t,t.ticks))
end

"""
    queue_allocation_statistics(t)

Read Vellum's bound Vulkan buffer allocations without visiting the device.
"""
function queue_allocation_statistics(t)
    check_open(t)
    buffers = t.queue_slots !== nothing ?
        (t.queue_slots[1].plan,t.queue_slots[1].offsets,t.queue_slots[1].staging,
         t.queue_slots[2].plan,t.queue_slots[2].offsets,t.queue_slots[2].staging,
         t.atlas,t.replacement_atlas,t.page_buffers...,t.output...) :
        (t.plan,t.offsets,t.atlas,t.replacement_atlas,t.page_buffers...,t.output...,t.staging)
    staging = t.queue_slots !== nothing ? sum(s -> s.staging.bytes,t.queue_slots) : t.staging.bytes
    return (allocated_buffer_bytes=sum(b->b.allocation_bytes,buffers),
            logical_buffer_bytes=sum(b->b.bytes,buffers),atlas_bytes=t.atlas.bytes,
            replacement_atlas_bytes=t.replacement_atlas.bytes,
            streamed_page_bytes=sum(b->b.bytes,t.page_buffers),staging_bytes=staging)
end

"""
    query_ticks(t,pool,driver=QUEUE_SUBMISSION_DRIVER)

Read the start and end ticks after the corresponding draw or transfer fence has signaled.
"""
function query_ticks(t,pool,driver=QUEUE_SUBMISSION_DRIVER)
    pool == C_NULL && return nothing
    return Tuple(read_timestamp_queries(t,pool,2,driver))
end

"""
    read_timestamp_queries(t,pool,count,driver=QUEUE_SUBMISSION_DRIVER)

Read `count` device timestamp values after the owning submission fence completes.
"""
function read_timestamp_queries(t,pool,count,driver=QUEUE_SUBMISSION_DRIVER; first::Integer=0)
    data = Vector{UInt64}(undef,count)
    checked(driver.query_results(t.device,pool,first,count,sizeof(data),data,sizeof(UInt64),VK_QUERY_RESULT_64_BIT),:vkGetQueryPoolResults)
    return data
end

"""
    query_draw_timings(t,candidate,driver=QUEUE_SUBMISSION_DRIVER)

Resolve the final draw envelope and append phase intervals to the completed split uploads.
"""
function query_draw_timings(t,candidate,driver=QUEUE_SUBMISSION_DRIVER)
    pool = hasproperty(candidate,:query_pool) ? candidate.query_pool : t.queries
    if !t.profile_passes || pool == C_NULL
        return query_ticks(t,pool,driver),nothing
    end
    data = read_timestamp_queries(t,pool,1+2length(candidate.phases),driver)
    rows = copy(candidate.split_timings)
    for (i,stage) in pairs(candidate.phases)
        ticks = (data[2i],data[2i+1])
        push!(rows,(;stage,gpu_ns=elapsed_ns(t,ticks)))
    end
    return (first(data),last(data)),rows
end

"""
    elapsed_ns(t,ticks)

Convert the queue's wrapping timestamp counter into elapsed device nanoseconds.
"""
function elapsed_ns(t,ticks)
    isnothing(ticks) && return nothing
    mask = typemax(UInt64) >> (64-Int(t.valid_bits))
    return ((ticks[2]-ticks[1]) & mask)*t.period_ns
end
