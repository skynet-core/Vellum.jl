"""
    SceneBridgeTests

Drive the compatibility renderer through the legacy scene C ABI without a device.
"""
module SceneBridgeTests

using Libdl, Test, Vellum
using VellumScene3D: Engine

"""
    Scenes

Stable public scene API used for the end-to-end assertions.
"""
const Scenes = Scene3D

"""
    BridgeFixture

Script native outcomes at the C boundary. Calls copy the incoming data before
returning. `color` is the published pixel value and `candidate` is its replacement.
"""
mutable struct BridgeFixture
    calls::Vector{Tuple}
    status::Dict{Symbol,Cint}
    color::UInt8
    candidate::UInt8
end

"""
    ACTIVE

Root the current serial test fixture for C allocation calls without caller context.
"""
const ACTIVE = Ref{BridgeFixture}()

"""
    state(handle)

Recover the fixture rooted in `ACTIVE` by the matching successful open call.
"""
state(handle) = unsafe_pointer_to_objref(handle)::BridgeFixture

"""
    record(fixture, operation, args...)

Append an ABI observation and return the configured C status or zero.
"""
function record(fixture,operation,args...)
    push!(fixture.calls,(operation,args...))
    return get(fixture.status,operation,Cint(0))
end

"""
    open_plain(w, h, vendor, device)

Record the plain target dimensions in physical pixels and its selected PCI IDs.
Return a rooted fixture handle or a null pointer on a scripted failure.
"""
function open_plain(w,h,vendor,device)
    fixture = ACTIVE[]
    record(fixture,:open,w,h,vendor,device) == 0 || return C_NULL
    return pointer_from_objref(fixture)
end

"""
    open_configured(w, h, vendor, device, display, surface, coverage, annotations, n, background)

Record the borrowed Wayland handles and copy the optional layer of `n` pixels.
Return a rooted fixture handle or a null pointer on a scripted failure.
"""
function open_configured(w,h,vendor,device,display,surface,coverage,annotations,n,background)
    fixture = ACTIVE[]
    mask = iszero(n) ? UInt8[] : copy(unsafe_wrap(Vector{UInt8},coverage,Int(n)))
    pixels = iszero(n) ? UInt8[] : copy(unsafe_wrap(Vector{UInt8},annotations,4Int(n)))
    record(fixture,:configured,w,h,vendor,device,display,surface,mask,pixels,background) == 0 || return C_NULL
    return pointer_from_objref(fixture)
end

"""
    submit_scene(handle, lens, background, verts, nvertices, idx, nindices)

Copy the camera, background, vertices and zero-based indices received by the ABI.
The vertex and index buffers may be empty when the renderer reuses geometry.
"""
function submit_scene(handle,lens,background,verts,nvertices,idx,nindices)
    vertices = iszero(nvertices) ? Scenes.VulkanVertex[] : copy(unsafe_wrap(Vector{Scenes.VulkanVertex},verts,Int(nvertices)))
    indices = iszero(nindices) ? UInt32[] : copy(unsafe_wrap(Vector{UInt32},idx,Int(nindices)))
    return record(state(handle),:submit,unsafe_load(lens),unsafe_load(background),vertices,indices)
end

"""
    finish_scene(handle, publish)

Switch the fixture's published color only on successful completion with `publish=1`.
"""
function finish_scene(handle,publish)
    fixture = state(handle)
    status = record(fixture,:finish,publish)
    status == 0 && publish == 1 && (fixture.color = fixture.candidate)
    return status
end

"""
    read_scene(handle, data, n)

Write the fixture's published RGBA image to `n` caller-owned bytes.
"""
function read_scene(handle,data,n)
    fixture = state(handle)
    for i in 1:Int(n)
        unsafe_store!(data,i%4 == 0 ? 0xff : fixture.color,i)
    end
    return record(fixture,:read,n)
end

"""
    pick_scene(handle, x, y, id, depth)

Write the fixture's object ID at column 1 and return the far-plane depth code.
Record both zero-based input coordinates for mask handling assertions.
"""
function pick_scene(handle,x,y,id,depth)
    unsafe_store!(id,x==1 ? UInt32(17) : UInt32(0))
    unsafe_store!(depth,0f0)
    return record(state(handle),:pick,x,y)
end

"""
    stats(handle, dest, n)

Write `n` distinct `UInt64` counter values to check that Julia decodes their order.
"""
function stats(handle,dest,n)
    for i in 1:Int(n)
        unsafe_store!(dest,UInt64(10i),i)
    end
    return record(state(handle),:stats,n)
end

"""
    present_scene(handle, w, h)

Record the extent offered to the bridge in physical pixels.
"""
present_scene(handle,w,h) = record(state(handle),:present,w,h)

"""
    close_scene(handle)

Record a close attempt and return the configured teardown status.
"""
close_scene(handle) = record(state(handle),:close)

"""
    FUNCTIONS

Julia callbacks with the byte-for-byte signatures of the legacy scene entry points.
"""
const FUNCTIONS = (;
    open=@cfunction(open_plain,Ptr{Cvoid},(UInt32,UInt32,UInt32,UInt32)),
    open_configured=@cfunction(open_configured,Ptr{Cvoid},
        (UInt32,UInt32,UInt32,UInt32,Ptr{Cvoid},Ptr{Cvoid},Ptr{UInt8},Ptr{UInt8},Csize_t,UInt32)),
    submit=@cfunction(submit_scene,Cint,(Ptr{Cvoid},Ptr{NTuple{20,Float32}},Ptr{Scenes.Color8},
        Ptr{Scenes.VulkanVertex},Csize_t,Ptr{UInt32},Csize_t)),
    finish=@cfunction(finish_scene,Cint,(Ptr{Cvoid},UInt32)),
    read=@cfunction(read_scene,Cint,(Ptr{Cvoid},Ptr{UInt8},Csize_t)),
    pick=@cfunction(pick_scene,Cint,(Ptr{Cvoid},UInt32,UInt32,Ptr{UInt32},Ptr{Float32})),
    stats=@cfunction(stats,Cint,(Ptr{Cvoid},Ptr{UInt64},Csize_t)),
    present=@cfunction(present_scene,Cint,(Ptr{Cvoid},UInt32,UInt32)),
    close=@cfunction(close_scene,Cint,(Ptr{Cvoid},)))

"""
    lookup(library, name)

Supply a callback for an ABI name while checking the target holds a loaded library.
"""
function lookup(library,name)
    @test library != C_NULL
    return getproperty(FUNCTIONS,name === :window_stats ? :stats : name)
end

"""
    check_bridge(backend, scene)

Verify legacy ABI argument packing and drive the surface through timeout,
cancellation, replacement, driver rejection, and retryable close.
"""
function check_bridge(backend,scene)
    extent = Int.(scene.assets.size)
    fixture = BridgeFixture(Tuple[],Dict{Symbol,Cint}(),0,27)
    ACTIVE[] = fixture
    @test_throws "rebuild the Vulkan bridge with scene open support" make_surface(backend,extent)
    @test_throws ModelError make_surface(backend,(0,8))
    @test_throws ArgumentError Scenes.window_surface(backend,extent,VulkanBackend.X11Window(Ptr{Cvoid}(1),2))
    fixture.status[:open] = 3
    @test_throws "could not be opened" Engine.open_surface(backend,extent,nothing,nothing;resolve=lookup)
    delete!(fixture.status,:open)
    surface = Engine.open_surface(backend,extent,nothing,nothing;resolve=lookup)
    try
        @test last(fixture.calls) == (:open,extent...,backend.vendor,backend.product)
        @test_throws ArgumentError VulkanBackend.present!(surface,extent)
        @test_throws ArgumentError VulkanBackend.window_statistics(surface)
        @test_throws ModelError submit!(Scenes.SceneVulkan(),surface,scene)
        close_planes = Scenes.Camera((0,0,0),(0,0,1),(0,1,0);near=1.0,far=nextfloat(1.0))
        @test_throws ModelError Engine.native_camera(close_planes,extent)
        fixture.status[:submit] = 4
        @test_throws "native owner thread" submit!(backend,surface,scene)
        @test isempty(surface.mesh) && surface.pending == surface.sequence == 0
        delete!(fixture.status,:submit)

        ticket = submit!(backend,surface,scene)
        _,lens,background,vertices,indices = last(fixture.calls)
        @test lens[19:20] == (0.25f0,128f0) && background == scene.background
        @test all(vertex->vertex.id==7,vertices) && indices == UInt32[0,1,2]
        @test !completed(ticket)
        @test_throws ModelError submit!(backend,surface,scene)
        @test_throws ModelError Scenes.detached_image(ticket)
        fixture.status[:finish] = 1
        @test_throws "fence timed out" wait(ticket)
        @test !completed(ticket) && surface.pending == ticket.generation && surface.published == 0
        delete!(fixture.status,:finish)
        @test wait(ticket) === ticket && completed(ticket)
        @test wait(ticket) === ticket
        @test Scenes.timings(ticket).gpu_ns == Scenes.vulkan_statistics(surface).gpu_ns == 60
        saved = Scenes.detached_image(ticket)
        @test codeunits(saved.pixels.bytes) == repeat(UInt8[27,27,27,255],prod(extent))
        @test Scenes.pick(ticket,1,0) == (id=UInt32(17),depth=128.0)
        @test Scenes.pick(ticket,0,0) === nothing
        @test Scenes.pick(ticket,-1,0) === nothing

        fixture.candidate = 93
        pending = submit!(backend,surface,scene)
        @test all(isempty,last(fixture.calls)[4:5])
        @test_throws ModelError Scenes.pick(ticket,1,0)
        cancel!(pending)
        @test last(fixture.calls) == (:finish,0)
        @test_throws ModelError wait(pending)
        @test Scenes.detached_image(ticket).pixels.bytes == saved.pixels.bytes
        replacement = wait(submit!(backend,surface,scene))
        @test_throws ModelError Scenes.detached_image(ticket)
        @test codeunits(Scenes.detached_image(replacement).pixels.bytes) == repeat(UInt8[93,93,93,255],prod(extent))

        fixture.status[:submit] = 3
        @test_throws "submission failed" submit!(backend,surface,scene)
        @test_throws ModelError Scenes.detached_image(replacement)
        fixture.status[:close] = 1
        @test_throws "close timed out" close(surface)
        @test surface.handle != C_NULL && surface.library != C_NULL
    finally
        empty!(fixture.status)
        close(surface)
    end
    @test surface.handle == surface.library == C_NULL && isempty(surface.mesh)
    @test close(surface) === nothing
end

"""
    check_configured_bridge(backend, scene)

Check overlay transfer, masked picking, and the presentation statuses on the
borrowed-window interface using the bridge's exact C signatures.
"""
function check_configured_bridge(backend,scene)
    extent = Int.(scene.assets.size)
    fixture = BridgeFixture(Tuple[],Dict{Symbol,Cint}(),0,19)
    ACTIVE[] = fixture
    mask = Image(extent...)
    fill!(mask,rgbx(0,0,0,255))
    mask[1,2] = rgbx(0,0,0,0)
    annotations = Image(extent...)
    fill!(annotations,rgbx(2,4,8,16))
    overlay = Scenes.SceneOverlay(ImageData(mask),ImageData(annotations);background=Scenes.Material(7,8,9))
    host = VulkanBackend.WaylandWindow(Ptr{Cvoid}(11),Ptr{Cvoid}(13))
    @test_throws ModelError make_surface(backend,(2,2);overlay)
    @test_throws "rebuild the Vulkan bridge" Scenes.window_surface(backend,extent,host;overlay)
    surface = Engine.open_surface(backend,extent,overlay,host;resolve=lookup)
    try
        @test last(fixture.calls) == (:configured,extent...,backend.vendor,backend.product,host.display,host.surface,
                                      mask.data[4:4:end],annotations.data,0xff090807)
        @test Scenes.vulkan_statistics(surface).overlay_upload_bytes == 90
        ticket = wait(submit!(backend,surface,scene))
        calls = length(fixture.calls)
        @test Scenes.pick(ticket,1,0) === nothing && length(fixture.calls) == calls
        for (status,result) in ((0,:accepted),(1,:busy),(5,:unchanged),(6,:resize),(7,:suspended))
            fixture.status[:present] = status
            @test VulkanBackend.present!(surface,extent) === result
        end
        @test_throws ArgumentError VulkanBackend.present!(surface,(-1,8))
        stats = VulkanBackend.window_statistics(surface)
        @test keys(stats) == VulkanBackend.WINDOW_KEYS && first(values(stats)) == 10
    finally
        close(surface)
    end
end

"""
    run(scene)

Run bridge tests with a loaded Julia library as the opaque library handle and
Julia-defined C callbacks for the scene ABI.
"""
function run(scene)
    backend = Scenes.SceneVulkan(Libdl.dlpath("libjulia"),0x1234,0x4321)
    @testset "Legacy Vulkan scene ABI and recovery" check_bridge(backend,scene)
    @testset "Legacy Vulkan scene window and overlay ABI" check_configured_bridge(backend,scene)
end

end
