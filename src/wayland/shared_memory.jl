"""
    wl_argument(x::Ptr)

Represent the pointer in one `wl_argument` union without dereferencing it.
"""
wl_argument(x::Ptr) = UInt(x)

"""
    wl_argument(x::Integer)

Encode a signed C integer in the first four bytes of a pointer-sized Wayland
argument. Values outside the `Cint` range raise an `InexactError`.
"""
function wl_argument(x::Integer)
    word = UInt(reinterpret(UInt32,Cint(x)))
    ENDIAN_BOM == 0x04030201 ? word : word << (Sys.WORD_SIZE-32)
end

"""
    CLIENT_SYMBOLS

Wayland client entry points and protocol interfaces required by the SHM presenter.
"""
const CLIENT_SYMBOLS = (:wl_proxy_get_version, :wl_display_get_error, :wl_proxy_marshal_array_flags,
                        :wl_proxy_add_listener, :wl_shm_pool_interface, :wl_buffer_interface)

"""
    ClientSymbols

Native entry points and interface pointers with the exact names in `CLIENT_SYMBOLS`.
The supplying library must stay loaded while these pointers are in use.
"""
const ClientSymbols = NamedTuple{CLIENT_SYMBOLS,NTuple{length(CLIENT_SYMBOLS),Ptr{Cvoid}}}

"""
    client_table

Cached symbols for the packaged Wayland client, published under `shm_guard`.
"""
const client_table = Ref{Union{Nothing,ClientSymbols}}(nothing)

"""Core Wayland interface symbols used to match a borrowed proxy to its loaded client runtime."""
const PROXY_INTERFACES = (:wl_display_interface,:wl_registry_interface,:wl_compositor_interface,
                          :wl_shm_interface,:wl_shm_pool_interface,:wl_buffer_interface,:wl_surface_interface)

"""Cached entry-point tables keyed by Wayland interface symbol addresses, guarded by `shm_guard`."""
const proxy_client_tables = Dict{Ptr{Cvoid},ClientSymbols}()

"""Resolve `CLIENT_SYMBOLS` from an already-loaded library handle, or return `nothing`."""
function load_client_symbols(handle::Ptr{Cvoid})
    handle == C_NULL && return nothing
    ptrs = map(name -> Libdl.dlsym_e(handle,name),CLIENT_SYMBOLS)
    all(!=(C_NULL),ptrs) || return nothing
    return ClientSymbols(ptrs)
end

"""
    client_symbols()
    client_symbols(proxy::Ptr{Cvoid})

Load the optional Wayland client and return its symbol table. Cache the table
after all required symbols resolve. When given a live Wayland proxy, prefer the
already-loaded client library that owns the proxy's interface so caller-owned
host displays (such as system GTK/Wayland) do not mix ABI layouts with `Wayland_jll`.
"""
function client_symbols()
    lock(shm_guard) do
        if isnothing(client_table[])
            id = Base.PkgId(Base.UUID("a2964d1f-97da-50d4-b82a-358c7fce9d89"),"Wayland_jll")
            provider = Vellum._require_provider(id)
            handle = Base.invokelatest(getproperty,provider,:libwayland_client_handle)
            client_table[] = ClientSymbols(map(name->Libdl.dlsym(handle,name),CLIENT_SYMBOLS))
        end
        return client_table[]::ClientSymbols
    end
end

function client_symbols(proxy::Ptr{Cvoid})
    proxy == C_NULL && return client_symbols()
    iface = unsafe_load(Ptr{Ptr{Cvoid}}(proxy))
    iface == C_NULL && return client_symbols()
    matched = lock(shm_guard) do
        cached = get(proxy_client_tables,iface,nothing)
        isnothing(cached) || return cached
        for path in Libdl.dllist()
            startswith(basename(path),"libwayland-client") || continue
            handle = Libdl.dlopen(path,Libdl.RTLD_NOLOAD | Libdl.RTLD_LAZY;throw_error=false)
            handle == C_NULL && continue
            matched_iface = any(sym -> Libdl.dlsym_e(handle,sym) == iface,PROXY_INTERFACES)
            if matched_iface
                table = load_client_symbols(handle)
                if !isnothing(table)
                    for sym in PROXY_INTERFACES
                        addr = Libdl.dlsym_e(handle,sym)
                        addr == C_NULL || (proxy_client_tables[addr] = table)
                    end
                    return table
                end
            end
            Libdl.dlclose(handle)
        end
        return nothing
    end
    return isnothing(matched) ? client_symbols() : matched
end

"""
    wl_version(proxy, client=client_symbols(proxy))

Return the protocol version of a live proxy from its owning client.
"""
wl_version(proxy,client=client_symbols(proxy)) = ccall(client.wl_proxy_get_version,UInt32,(Ptr{Cvoid},),proxy)

"""
    wl_error(display, client=client_symbols(display))

Return the connection error code. Zero means the client's connection is live.
"""
wl_error(display,client=client_symbols(display)) = ccall(client.wl_display_get_error,Cint,(Ptr{Cvoid},),display)

"""
    wl_request(proxy, opcode, args...; interface=C_NULL, destroy=false, client=client_symbols(proxy))

Marshal `args` for a live proxy without dispatching events or flushing the client.
Pass a non-null `interface` for a constructor and `destroy=true` for a destructor.
The returned pointer is the newly constructed proxy or null.
"""
function wl_request(proxy, opcode, args...; interface=C_NULL, destroy=false, client=client_symbols(proxy))
    words = UInt[wl_argument(x) for x in args]
    ccall(client.wl_proxy_marshal_array_flags,Ptr{Cvoid},
          (Ptr{Cvoid},UInt32,Ptr{Cvoid},UInt32,UInt32,Ptr{UInt}),
          proxy,opcode,interface,wl_version(proxy,client),destroy,words)
end

"""
    ShmSlot

One slot's proxy, physical extent and last staged revision. A busy slot waits for
the compositor's release. `releases` counts validated events for this slot.
"""
mutable struct ShmSlot
    buffer::Ptr{Cvoid}
    size::NTuple{2,Int}
    revision::Union{UInt64,Nothing}
    busy::Bool
    releases::UInt64
end

"""
    ShmSlot()

Create an empty slot with no Wayland buffer or staged revision.
"""
ShmSlot() = ShmSlot(C_NULL,(0,0),nothing,false,0)

"""
    buffer_released(user::Ptr{Cvoid}, buffer::Ptr{Cvoid})

Retire a busy slot when the release identifies its current buffer.
`user` points to a slot rooted by the open presenter.
"""
function buffer_released(user::Ptr{Cvoid},buffer::Ptr{Cvoid})::Cvoid
    slot = unsafe_pointer_to_objref(user)::ShmSlot
    if slot.buffer == buffer && slot.busy
        slot.busy = false
        slot.releases += 1
    end
    return nothing
end

"""
    ShmPresenter

Own a mapped Wayland pool with two ARGB8888 slots. The display and surface are
borrowed. The listener and slots remain rooted until close. Damage and extents
use physical pixels. The owner thread performs all operations and dispatches
buffer releases.
"""
mutable struct ShmPresenter <: Presenter
    display::Ptr{Cvoid}
    surface::Ptr{Cvoid}
    pool::Ptr{Cvoid}
    client::ClientSymbols
    data::Vector{UInt32}
    limit::NTuple{2,Int}
    slots::NTuple{2,ShmSlot}
    listener::Base.RefValue{Ptr{Cvoid}}
    owner::Int
    detached::Bool
    last::Int
    commits::UInt64
    objects::UInt64
    copied::UInt64
    damage::NTuple{4,Int}
end

"""
    shm_bindings

Track the unique live presenter per borrowed surface and root its C listeners.
"""
const shm_bindings = Dict{Ptr{Cvoid},ShmPresenter}()

"""
    shm_guard

Protect surface reservations and initialization of the cached client symbols.
"""
const shm_guard = ReentrantLock()

"""
    Presenter(display::Ptr{Cvoid}, shm::Ptr{Cvoid}, surface::Ptr{Cvoid}; max_size::Tuple{Integer,Integer}) -> Presenter

Present CPU images on a configured Linux Wayland surface using the packaged
Wayland client and two shared-memory buffers. Supply live pointers from the
same display and keep them alive through close. Dispatch the host's Wayland
queue on the creating thread to retire buffers for reuse. Call `detach!`
before closing the presenter.
"""
function Presenter(display::Ptr{Cvoid}, shm::Ptr{Cvoid}, surface::Ptr{Cvoid}; max_size::Tuple{Integer,Integer})
    return open_shm_presenter(display,shm,surface,max_size,() -> client_symbols(display))
end

"""
    open_shm_presenter(display, shm, surface, max_size, resolve)

Reserve the surface and allocate two mapped slots. Use the client's entry points
from `resolve()` for the lifetime of the allocation. Unmap partial allocations
and leave the surface available for retry on failure.
"""
function open_shm_presenter(display,shm,surface,max_size,resolve)
    all(!=(C_NULL),(display,shm,surface)) || throw(ArgumentError("Wayland handles must be non-null"))
    all(1 .<= max_size .<= MAX_EXTENT) || throw(ArgumentError("Wayland SHM extent outside profile"))
    limit = Int.(max_size)
    bytes = 2prod(limit)*sizeof(UInt32)
    lock(shm_guard) do
        haskey(shm_bindings,surface) && throw(ArgumentError("Wayland surface already has a presenter"))
        client = resolve()
        wl_error(display,client)==0 || error("Wayland display connection has failed")
        mktemp() do _, io
            truncate(io,bytes)
            mapped = ccall(:mmap,Ptr{Cvoid},(Ptr{Cvoid},Csize_t,Cint,Cint,Cint,Int64),
                           C_NULL,bytes,3,1,fd(io),0) # PROT_READ|PROT_WRITE, MAP_SHARED
            mapped == Ptr{Cvoid}(typemax(UInt)) && Base.systemerror("mmap",true)
            pool = C_NULL
            try
                pool = wl_request(shm,0,C_NULL,Base.cconvert(Cint,fd(io)),bytes;
                    interface=client.wl_shm_pool_interface,client)
                pool == C_NULL && error("Wayland SHM pool allocation failed")
                data = unsafe_wrap(Vector{UInt32},Ptr{UInt32}(mapped),bytes÷4)
                listener = Ref(@cfunction(buffer_released,Cvoid,(Ptr{Cvoid},Ptr{Cvoid})))
                presenter = ShmPresenter(display,surface,pool,client,data,limit,(ShmSlot(),ShmSlot()),listener,
                                         Threads.threadid(),false,0,0,0,0,(0,0,0,0))
                shm_bindings[surface] = presenter
                return presenter
            catch
                pool == C_NULL || wl_request(pool,1;destroy=true,client)
                ccall(:munmap,Cint,(Ptr{Cvoid},Csize_t),mapped,bytes)
                rethrow()
            end
        end
    end
end

"""
    require_open(p::ShmPresenter)

Reject closed or wrong-thread calls before touching the client or mapping.
"""
function require_open(p::ShmPresenter)
    Threads.threadid()==p.owner || throw(ArgumentError("wrong Wayland SHM owner thread"))
    p.pool != C_NULL || throw(ArgumentError("Wayland SHM presenter is closed"))
end

"""
    prepare_buffer!(p::ShmPresenter, index, size)

Reuse an idle slot with the requested physical extent or create and register
its replacement before destroying the old proxy. Failure leaves the old slot intact.
"""
function prepare_buffer!(p::ShmPresenter, index, size)
    slot = p.slots[index]
    slot.size == size && return
    w,h = size
    client = p.client
    buffer = wl_request(p.pool,0,C_NULL,4(index-1)*prod(p.limit),w,h,4w,0;
                        interface=client.wl_buffer_interface,client)
    buffer == C_NULL && error("Wayland buffer allocation failed")
    status = ccall(client.wl_proxy_add_listener,Cint,
                   (Ptr{Cvoid},Ref{Ptr{Cvoid}},Ptr{Cvoid}),buffer,p.listener,pointer_from_objref(slot))
    if status != 0
        wl_request(buffer,0;destroy=true,client)
        error("Wayland buffer listener registration failed")
    end
    slot.buffer == C_NULL || wl_request(slot.buffer,0;destroy=true,client)
    slot.buffer,slot.size,slot.revision = buffer,size,nothing
    p.objects += 1
end

"""
    present!(p::ShmPresenter, source::CPUSurface, revision::Integer; damage=nothing)

Stage a completed CPU surface under a monotonic revision and queue its commit.
Damage is measured from the last accepted revision in physical pixels. Returns
`:busy` when both slots await release or `:unchanged` for the same revision and
extent. Invalid source, revision, geometry, or ownership raises `ArgumentError`.
"""
function present!(p::ShmPresenter,source::CPUSurface,revision::Integer;
                  damage::Union{Nothing,Tuple{Integer,Integer,Integer,Integer}}=nothing)
    require_open(p)
    p.detached && throw(ArgumentError("Wayland SHM presenter is detached"))
    0 <= revision <= typemax(UInt64) || throw(ArgumentError("invalid Wayland revision"))
    client = p.client
    wl_error(p.display,client)==0 || error("Wayland display connection has failed")
    lock(source.guard) do
        source.valid[] || throw(ArgumentError("source surface is invalid"))
        im = source.image
        w,h = im.width,im.height
        all((w,h) .<= p.limit) || throw(ArgumentError("image exceeds the mapped extent"))
        full = (0,0,w,h)
        x,y,dw,dh = isnothing(damage) ? full : damage
        0 <= x < w && 0 <= y < h && 0 < dw <= w-x && 0 < dh <= h-y ||
            throw(ArgumentError("invalid Wayland damage rectangle"))
        region = Int.((x,y,dw,dh))
        prev = p.last == 0 ? nothing : p.slots[p.last]
        if prev !== nothing
            revision == prev.revision && prev.size == (w,h) && return :unchanged
            revision > prev.revision || throw(ArgumentError("stale Wayland revision"))
        end
        # Prefer the last buffer after release so consecutive edits can copy only damage.
        index = prev !== nothing && !prev.busy ? p.last : findfirst(s->!s.busy,p.slots)
        isnothing(index) && return :busy
        incremental = prev !== nothing && revision-prev.revision == 1 && prev.size == (w,h)
        changed = incremental ? region : full
        staged = incremental && index == p.last ? changed : full
        prepare_buffer!(p,index,(w,h))
        slot = p.slots[index]
        x,y,dw,dh = staged
        base = (index-1)*prod(p.limit)
        for j in y:y+dh-1, i in x:x+dw-1
            c = im[j+1,i+1]
            p.data[base+j*w+i+1] = UInt32(c.a)<<24 | UInt32(c.r)<<16 | UInt32(c.g)<<8 | UInt32(c.b)
        end
        wl_request(p.surface,1,slot.buffer,0,0;client)
        if wl_version(p.surface,client) >= 4
            wl_request(p.surface,9,changed...;client)
        else
            wl_request(p.surface,2,0,0,typemax(Cint),typemax(Cint);client)
        end
        wl_request(p.surface,6;client)
        slot.busy,slot.revision = true,UInt64(revision)
        p.last,p.damage = index,changed
        p.commits += 1
        p.copied += dw*dh
        return :accepted
    end
end

"""
    detach!(p::ShmPresenter)

Queue a null buffer attachment once and disallow future presentations.
The host's event loop may still receive outstanding release events.
"""
function detach!(p::ShmPresenter)
    require_open(p)
    if !p.detached
        wl_request(p.surface,1,C_NULL,0,0;client=p.client)
        wl_request(p.surface,6;client=p.client)
        p.detached = true
    end
    return nothing
end

"""
    statistics(p::ShmPresenter)

Read accepted revisions, releases, mapped and staged bytes, and physical damage
without dispatching events or copying pixels.
"""
function statistics(p::ShmPresenter)
    require_open(p)
    slot = p.last == 0 ? nothing : p.slots[p.last]
    w,h = isnothing(slot) ? (0,0) : slot.size
    revision = isnothing(slot) ? 0 : slot.revision
    releases = sum(s->s.releases,p.slots)
    values = (revision,p.commits,4p.copied,releases,count(s->s.busy,p.slots),sizeof(p.data),
              p.objects,w,h,p.detached,p.damage...,p.copied,max(0,p.last-1),
              wl_error(p.display,p.client)!=0,wl_version(p.surface,p.client)>=4)
    return NamedTuple{STATS}(UInt64.(values))
end

"""
    capture(p::ShmPresenter)

Copy the last offered client buffer into an owned premultiplied RGBA image.
Throw before the first accepted offer or on invalid ownership.
"""
function capture(p::ShmPresenter)
    require_open(p)
    p.last > 0 || throw(ArgumentError("no Wayland SHM buffer has been offered"))
    w,h = p.slots[p.last].size
    image = Vellum.Image(w,h)
    offset = (p.last-1)*prod(p.limit)
    for i in 1:w*h
        pixel = p.data[offset+i]
        image[i] = Vellum.ColorRGBX((pixel>>16)%UInt8,(pixel>>8)%UInt8,pixel%UInt8,(pixel>>24)%UInt8)
    end
    return image
end

"""
    close(p::ShmPresenter)

Destroy the slot and pool proxies and unmap the owned storage. Detach first
while the connection is live. Any compositor mapping keeps the backing file
alive, and the presenter discards its mapping without reusing the storage.
Repeated close on the owner thread is harmless.
"""
function Base.close(p::ShmPresenter)
    Threads.threadid()==p.owner || throw(ArgumentError("wrong Wayland SHM owner thread"))
    p.pool == C_NULL && return nothing
    client = p.client
    if wl_error(p.display,client)==0 && !p.detached
        throw(ArgumentError("detach the Wayland SHM presenter before close"))
    end
    for slot in p.slots
        slot.buffer == C_NULL || wl_request(slot.buffer,0;destroy=true,client)
        slot.buffer = C_NULL
    end
    wl_request(p.pool,1;destroy=true,client)
    ccall(:munmap,Cint,(Ptr{Cvoid},Csize_t),p.data,sizeof(p.data))
    p.pool,p.data = C_NULL,UInt32[]
    lock(shm_guard) do
        delete!(shm_bindings,p.surface)
    end
    return nothing
end
