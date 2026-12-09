"""Maximum concurrent dense image identities in the owned Vulkan sampler."""
const QUEUE_DENSE_SLOTS = 64
"""Maximum bytes in one Vulkan source atlas, including both banks of every slot."""
const MAX_ATLAS_BYTES = 128*1024*1024
"""Number of RGBA8 words in each of the two fixed streamed page buffers."""
const STREAM_BUFFER_WORDS = OpenGLBackend.RasterPages.STREAM_ACTIVE*OpenGLBackend.RasterPages.SIDE^2

"""Word offsets for dense banks and either compact banked pages or separate streamed page buffers."""
struct QueueAtlas
    pages::Int
    capacities::Vector{Int}
    starts::Vector{Int}
    words::Int
    streamed::Bool
end

"""Size the dense banks and the embedded compact pages, in RGBA8 words."""
function QueueAtlas(pages,capacities;streamed=false)
    offset = streamed ? 0 : 2*pages*OpenGLBackend.RasterPages.SIDE^2
    starts = Vector{Int}(undef,length(capacities))
    for (i,capacity) in pairs(capacities)
        starts[i] = offset
        offset += 2capacity
    end
    offset <= MAX_ATLAS_BYTES÷4 || throw(ArgumentError("Vulkan resident sources exceed 128 MiB"))
    return QueueAtlas(pages,capacities,starts,offset,streamed)
end

"""Keep the current atlas when its banks fit. Compact unused high-water allocations when growing."""
function atlas_for_sources(current::QueueAtlas,sources)
    required = [isnothing(image) ? 0 : image.width*image.height for image in sources]
    all(required .<= current.capacities) && return current
    limits = max.(required,current.capacities)
    if current.words+2(sum(limits)-sum(current.capacities)) > MAX_ATLAS_BYTES÷4
        limits = required
    end
    return QueueAtlas(current.pages,limits;current.streamed)
end

"""Return the texel offset for a logical source slot and its selected physical bank."""
function atlas_offset(layout::QueueAtlas,slot,bank)
    dense = length(layout.capacities)
    slot < dense && return layout.starts[slot+1] + bank*layout.capacities[slot+1]
    if layout.streamed
        return MAX_ATLAS_BYTES÷4+(slot-dense)*OpenGLBackend.RasterPages.SIDE^2
    end
    return (2*(slot-dense)+bank)*OpenGLBackend.RasterPages.SIDE^2
end

"""Map a virtual source word to its descriptor's buffer index and byte offset."""
function atlas_location(word)
    page_word = word-MAX_ATLAS_BYTES÷4
    page_word < 0 && return (1,4word)
    buffer,offset = divrem(page_word,STREAM_BUFFER_WORDS)
    return (2+buffer,4offset)
end

"""Start a queue with empty dense identities and a cache of reusable source pages."""
function empty_queue_sources()
    slots = Union{Nothing,Vellum.ImageData}[nothing for _ in 1:QUEUE_DENSE_SLOTS]
    pages = OpenGLBackend.RasterPages
    return pages.Resident(slots,Dict{pages.TileKey,Int}(),Dict{pages.TileKey,Int}(),UInt16[],true)
end
