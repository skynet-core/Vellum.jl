"""Vulkan storage, cached indexed geometry and copied-byte counters for a scene target."""
mutable struct SceneDevice
    target::Target
    overlay_background::UInt32
    overlay_upload_bytes::Int
    mesh::Vector{Tuple{UInt32,Scene.Mesh,Scene.Color8}}
    vertices::Int
    faces::Int
    sequence::UInt64
    mesh_upload_bytes::Int
    color_read_bytes::Int
    pick_read_bytes::Int
    queue_submit_ns::UInt64
    wait_ns::UInt64
    effect::Union{Nothing,Scene.SceneEffect}
    effect_compilations::Int
end

"""A fenced scene publication occupying one color, depth and object-ID slot."""
struct ScenePublication
    index::Int
    revision::UInt64
end

"""Publish all three scene planes under the same device generation."""
function publish_candidate!(t,c::ScenePublication,ticks,_buffer_driver=BUFFER_DRIVER)
    t.published,t.revision,t.ticks = c.index,c.revision,ticks
    return nothing
end

"""An abandoned scene can retire without invalidating its resident geometry."""
discard_candidate!(t,::ScenePublication) = nothing

"""Pack four sRGB channels in the same word order as a Vulkan color plane."""
function scene_color(color)
    r,g,b,a = UInt32.(color)
    return r|(g<<8)|(b<<16)|(a<<24)
end

"""Encode a Float64 coordinate as two shader words without lowering its precision."""
function append_scene_double!(words,value::Float64)
    bits = reinterpret(UInt64,value)
    push!(words,UInt32(bits & typemax(UInt32)),UInt32(bits>>32))
    return nothing
end

"""Pack validated indexed geometry, preserving scene order and distinct UInt32 IDs."""
function scene_geometry(objects)
    words,indices = UInt32[],UInt32[]
    vertices = 0
    for (id,mesh,color) in objects
        offset = vertices
        for point in mesh.positions
            for coordinate in point
                append_scene_double!(words,coordinate)
            end
            push!(words,scene_color(color),id)
        end
        vertices += length(mesh.positions)
        for triangle in mesh.triangles,vertex in triangle
            push!(indices,UInt32(offset+vertex-1))
        end
    end
    append!(words,indices)
    return words,vertices,length(indices)÷3
end

"""Pack annotation pixels and four immutable mask values per word."""
function scene_overlay_words(overlay)
    overlay === nothing && return UInt32[]
    n = prod(overlay.size)
    words = zeros(UInt32,n+cld(n,4))
    copyto!(words,1,reinterpret(UInt32,codeunits(overlay.annotations.bytes)),1,n)
    for i in 0:n-1
        words[n+i÷4+1] |= UInt32(overlay.coverage[i+1])<<(8(i%4))
    end
    return words
end

"""Vulkan device, pipeline and storage operations used to open a native scene."""
const SCENE_STARTUP = (;open_device=open_device!,setup_pipeline=setup_pipeline!,buffer=BUFFER_DRIVER,release=release!)

"""
    open_native_scene_target(backend, size, overlay, window; startup=SCENE_STARTUP)

Allocate the native scene buffers and optionally borrow a swapchain surface.
Release partial allocations if a startup operation fails.
"""
function open_native_scene_target(backend,size,overlay,window,effect=nothing;startup=SCENE_STARTUP)
    ENDIAN_BOM == 0x04030201 || throw(ArgumentError("Vulkan scene buffers require a little-endian host"))
    t = Target(;size)
    try
        startup.open_device(t,backend.device,window)
        effect_compilations = 0
        startup.setup_pipeline(t,scene_program(effect))
        effect === nothing || (effect_compilations += 1)
        storage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT
        vertex_words = SCENE_VERTEX_WORDS*Scene.MAX_VERTICES*Scene.scene_instance_limit(backend.faces)
        t.plan = alloc_buffer(t,4(SCENE_HEADER_WORDS+vertex_words+3backend.faces),storage,startup.buffer;host=true)
        t.atlas = alloc_buffer(t,8SCENE_POLYGON_WORDS*backend.faces,storage,startup.buffer)
        overlay_words = scene_overlay_words(overlay)
        t.offsets = alloc_buffer(t,max(4,sizeof(overlay_words)),storage,startup.buffer;host=true)
        isempty(overlay_words) || write_buffer!(t.offsets,0,overlay_words)
        output = storage|VK_BUFFER_USAGE_TRANSFER_SRC_BIT
        for i in eachindex(t.output)
            t.output = Base.setindex(t.output,alloc_buffer(t,16prod(size),output,startup.buffer;host=true),i)
        end
        return SceneDevice(t,isnothing(overlay) ? UInt32(0) : overlay.background,sizeof(overlay_words),
            Tuple{UInt32,Scene.Mesh,Scene.Color8}[],0,0,0,0,0,0,0,0,effect,effect_compilations)
    catch
        startup.release(t)
        rethrow()
    end
end

"""Check scene ownership and availability before touching the Vulkan target."""
function check_scene_open(scene)
    t = scene.target
    t.device != C_NULL && !t.device_lost || Scene.stale("Vulkan scene surface is unavailable")
    check_open(t)
    return t
end

"""
    dispatch_scene!(target, index, faces, driver=QUEUE_SUBMISSION_DRIVER)

Record projection and depth-tested raster passes for the candidate `index`.
Synchronize the shared polygon buffer between passes and the output before host reads.
"""
function dispatch_scene!(t,index,faces,driver=QUEUE_SUBMISSION_DRIVER;params=(UInt32(0),UInt32(0),UInt32(0),UInt32(0)))
    bind_output!(t,index,t.atlas,driver)
    begin_queue_commands!(t,driver)
    if t.queries != C_NULL
        driver.reset_queries(t.command,t.queries,0,2)
        driver.timestamp(t.command,VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,t.queries,0)
    end
    driver.bind_pipeline(t.command,VK_PIPELINE_BIND_POINT_COMPUTE,t.pipeline)
    driver.bind_descriptors(t.command,VK_PIPELINE_BIND_POINT_COMPUTE,t.layout,0,1,Ref(t.descriptor),0,C_NULL)
    w,h = t.size
    Pass = Backend.QueueKernel.DrawPass
    project = Pass(0,w,h,0,0,0,0,0,0,0,0,0)
    driver.push_constants(t.command,t.layout,VK_SHADER_STAGE_COMPUTE_BIT,0,sizeof(project),Ref(project))
    driver.dispatch(t.command,cld(faces,64),1,1)
    memory_barrier(t.command,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,VK_ACCESS_SHADER_WRITE_BIT,
        VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,VK_ACCESS_SHADER_READ_BIT,driver)
    p0,p1,p2,p3 = reinterpret.(Int32,params)
    draw = Pass(1,w,h,p0,p1,p2,p3,0,0,0,0,0)
    driver.push_constants(t.command,t.layout,VK_SHADER_STAGE_COMPUTE_BIT,0,sizeof(draw),Ref(draw))
    driver.dispatch(t.command,cld(w,8),cld(h,8),1)
    t.queries != C_NULL && driver.timestamp(t.command,VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT,t.queries,1)
    memory_barrier(t.command,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,VK_ACCESS_SHADER_WRITE_BIT,
        VK_PIPELINE_STAGE_HOST_BIT,VK_ACCESS_HOST_READ_BIT,driver)
    return nothing
end

"""
    submit_scene!(scene, camera, objects, background; driver=QUEUE_SUBMISSION_DRIVER, queue_submit=driver.submit)

Upload changed scene geometry, then enqueue both dispatches. Return the pending
fence, its generation and the host preparation timestamp. The published planes
remain available after a rejected submission.
"""
function submit_scene!(scene,camera,objects,background;driver=QUEUE_SUBMISSION_DRIVER,queue_submit=driver.submit)
    t = check_scene_open(scene)
    (t.recording || t.pending !== nothing) && Scene.stale("Vulkan scene already has a pending draw")
    scene.sequence < typemax(UInt64) || Scene.limit("scene generation exhausted")
    t.recording = true
    try
        changed = objects != scene.mesh
        geometry,vertices,faces = changed ? scene_geometry(objects) : (UInt32[],scene.vertices,scene.faces)
        header = UInt32[]
        for value in Scene.scene_camera(camera,t.size)
            append_scene_double!(header,value)
        end
        push!(header,scene_color(background),UInt32(faces),UInt32(vertices),scene.overlay_background)
        prepared = time_ns()
        retire!(t,driver.wait_fences,driver.buffer)
        write_buffer!(t.plan,0,header)
        if changed
            write_buffer!(t.plan,sizeof(header),geometry)
            scene.mesh,scene.vertices,scene.faces = objects,vertices,faces
            scene.mesh_upload_bytes += sizeof(geometry)
        end
        index = t.published==1 ? 2 : 1
        generation = scene.sequence+UInt64(1)
        token = Backend.QueueSubmission(t,ScenePublication(index,generation),:pending)
        if scene.effect === nothing
            dispatch_scene!(t,index,faces,driver)
        else
            dispatch_scene!(t,index,faces,driver;params=scene.effect.params)
        end
        enqueue_started = time_ns()
        enqueue_queue_commands!(t,queue_submit,driver.end_command,driver.reset_fences)
        scene.queue_submit_ns = time_ns()-enqueue_started
        t.pending = token
        scene.sequence = generation
        return token,generation,prepared
    catch error
        quarantine_device!(t,error)
        rethrow()
    finally
        t.recording = false
    end
end

"""
    wait_scene!(scene, token; timeout_ns, driver=QUEUE_SUBMISSION_DRIVER, wait_fences=driver.wait_fences)

Observe the scene fence for up to `timeout_ns` nanoseconds and record the host wait interval.
"""
function wait_scene!(scene,token;timeout_ns=UInt64(1_000_000_000),driver=QUEUE_SUBMISSION_DRIVER,wait_fences=driver.wait_fences)
    started = time_ns()
    try
        return advance!(token,timeout_ns;driver,wait_fences)
    finally
        scene.wait_ns = time_ns()-started
    end
end

"""Validate that a published scene slot is idle and still owned by the requested generation."""
function scene_slot(scene,generation)
    t = check_scene_open(scene)
    t.published>0 && !t.recording && t.pending === nothing && (isnothing(generation) || generation==t.revision) ||
        Scene.stale("Vulkan scene pixels require the current completed ticket and an idle target")
    return t
end

"""Copy the published RGBA bytes and charge the explicit host copy."""
function scene_capture(scene,generation)
    image = capture(scene_slot(scene,generation))
    scene.color_read_bytes += sizeof(image.data)
    return image
end

"""Copy the current ID and reciprocal-depth planes from coherent mapped Vulkan storage."""
function scene_shading_planes(scene,generation)
    t = scene_slot(scene,generation)
    n = prod(t.size)
    output = t.output[t.published]
    ids,depth = GC.@preserve output begin
        id_plane = unsafe_wrap(Vector{UInt32},Ptr{UInt32}(output.mapped+4n),n;own=false)
        depth_plane = unsafe_wrap(Vector{Float64},Ptr{Float64}(output.mapped+8n),n;own=false)
        copy(id_plane),copy(depth_plane)
    end
    scene.pick_read_bytes += sizeof(ids)+sizeof(depth)
    return t.size,ids,depth
end

"""Read one sample's ID and positive camera depth from the mapped planes."""
function scene_pick(scene,generation,x,y)
    t = scene_slot(scene,generation)
    w,h = t.size
    0<=x<w && 0<=y<h || return nothing
    n = w*h
    image = t.output[t.published].mapped
    i = Int(y)*w+Int(x)+1
    id = unsafe_load(Ptr{UInt32}(image+4n),i)
    reciprocal = unsafe_load(Ptr{Float64}(image+8n),i)
    scene.pick_read_bytes += 12
    return iszero(id) ? nothing : (id=id,depth=1/reciprocal)
end

"""Return requested Vulkan buffer sizes, transfer counters and device elapsed time."""
function scene_queue_statistics(scene)
    t = check_scene_open(scene)
    buffers = (t.plan,t.atlas,t.offsets,t.output...)
    return (;renders=t.frames,scene.mesh_upload_bytes,scene.overlay_upload_bytes,scene.color_read_bytes,
        scene.pick_read_bytes,effect_compilations=scene.effect_compilations,allocated_bytes=sum(b->b.bytes,buffers),gpu_ns=elapsed_ns(t,t.ticks),
        scene.queue_submit_ns,scene.wait_ns,renderer=t.renderer,pci=t.pci,pending=t.pending!==nothing)
end

"""Pass the scene color buffer to the existing owned-queue swapchain path."""
scene_present!(scene,extent,scale) = present_window!(check_scene_open(scene),extent,scale)
"""Read the scene target's swapchain counters without a pixel copy."""
scene_window_stats(scene) = window_stats(check_scene_open(scene))

"""
    close_scene_target!(scene, release=release!)

Release the shared Vulkan target before discarding the cached geometry.
"""
function close_scene_target!(scene,release=release!)
    release(scene.target)
    empty!(scene.mesh)
    return nothing
end

"""Replace only the effect parameter snapshot on an idle owned target."""
function set_scene_effect_params!(scene::SceneDevice,params)
    t = check_scene_open(scene)
    (t.recording || t.pending !== nothing) && Scene.stale("Vulkan scene already has a pending draw")
    effect = scene.effect
    effect === nothing && throw(ArgumentError("scene surface has no effect"))
    scene.effect = Scene.SceneEffect(;cpu=effect.cpu,vulkan_glsl=effect.vulkan_glsl,params)
    return nothing
end
