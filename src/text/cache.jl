"""Renderer-owned parsed-face/outline/layout cache; no native handles in values."""
mutable struct _CapturedTextCache
    entries::Dict{Any,Any}
    order::Vector{Any}
    budget::Int
    bytes::Int
    hits::Int
    misses::Int
    evictions::Int
end
_CapturedTextCache(budget::Int) = _CapturedTextCache(Dict{Any,Any}(),Any[],budget,0,0,0,0)

"""Fixed per-entry slack standing in for dictionary capacity in `bytes`."""
const _CACHE_ENTRY_SLACK = 64

function _releaseTextValue!(value)
    if value isa Typeface
        _hbRetireFont!(value.opentype)
    elseif value isa ParagraphLayout
        for font in value.shapedFonts
            _hbRetireFont!(font.typeface.opentype)
        end
    elseif value isa Tuple{ParagraphLayout,Vector{Typeface}}
        _releaseTextValue!(value[1])
    end
end

function _captured_cached!(build, cache::_CapturedTextCache, key)
    if haskey(cache.entries,key)
        cache.hits += 1
        return cache.entries[key]
    end
    cache.misses += 1
    if cache.budget === typemax(Int)
        # An unbounded owner cache (per-panel layout caches) skips accounting
        # entirely: nothing can evict, so no size walk is ever needed.
        value = build()
        cache.entries[key] = value
        push!(cache.order,key)
        return value
    end
    Base.summarysize(key) <= cache.budget ||
        throw(ArgumentError("Text cache key exceeds text_cache_bytes before construction"))
    value = build()
    entry_bytes = Base.summarysize((key,value))
    if entry_bytes > cache.budget
        _releaseTextValue!(value)
        throw(ArgumentError("Captured text cache entry exceeds text_cache_bytes"))
    end
    cache.entries[key] = value
    push!(cache.order,key)
    # Incremental accounting: walking the whole cache on every miss dominated
    # new text strings (a fresh IdDict as large as the cached graph). Charge
    # the new pair plus a fixed slack for dictionary capacity, and subtract
    # evicted pairs; the budget is a policy limit, so approximate bytes are
    # acceptable.
    cache.bytes += entry_bytes + _CACHE_ENTRY_SLACK
    while cache.bytes > cache.budget && !isempty(cache.order)
        oldest = popfirst!(cache.order)
        evicted = pop!(cache.entries,oldest)
        cache.bytes -= Base.summarysize((oldest,evicted)) + _CACHE_ENTRY_SLACK
        _releaseTextValue!(evicted)
        cache.evictions += 1
    end
    # Empty dictionaries keep their grown capacity; release it when necessary.
    if isempty(cache.entries)
        empty!(cache.order)
        cache.entries = Dict{Any,Any}()
        cache.bytes = 0
    end
    return value
end

"""Key space reserved for content-keyed text outlines in backend node caches."""
const _CONTENT_KEY_BASE = UInt64(1) << 63

"""Maximum content-keyed text outlines kept per cache generation before resetting."""
const _CONTENT_PATH_LIMIT = 4096

function _text_tuple_hash(@nospecialize(items::Tuple), h::UInt)
    h = hash(length(items), h)
    for item in items
        h = hash(item, h)
    end
    return h
end

function _text_tuple_equal(@nospecialize(a::Tuple), @nospecialize(b::Tuple))
    length(a) == length(b) || return false
    for i in 1:length(a)
        a[i] == b[i] || return false
    end
    return true
end

function _text_content_hash(run::TextRun, outline_limit::Integer)
    state = run.state
    h = hash(outline_limit, hash(run.text))
    h = hash(run.position, h)
    h = _text_tuple_hash(run.glyphs, h)
    h = hash(run.language, h)
    h = hash(run.script, h)
    h = _text_tuple_hash(run.features, h)
    h = _text_tuple_hash(run.fallback_fonts, h)
    h = hash(state.font, h)
    h = hash(state.font_size, h)
    return hash(state.fill, h)
end

function _same_text_content(a::TextRun, b::TextRun)
    a.text == b.text && a.position == b.position && a.language == b.language && a.script == b.script &&
        a.state.font == b.state.font && a.state.font_size == b.state.font_size &&
        a.state.fill == b.state.fill && _text_tuple_equal(a.glyphs, b.glyphs) &&
        _text_tuple_equal(a.features, b.features) && _text_tuple_equal(a.fallback_fonts, b.fallback_fonts)
end

@inline function _font_resource_payload(resources, reference::ResourceRef)
    for record in resources
        if record.reference == reference
            return record.payload isa FontData ? record.payload : nothing
        end
    end
    return nothing
end

function _same_font_resources(a_run::TextRun, a_resources, b_run::TextRun, b_resources)
    a_resources === b_resources && return true
    p1 = _font_resource_payload(a_resources, a_run.state.font)
    p2 = _font_resource_payload(b_resources, b_run.state.font)
    (p1 !== nothing && p1 === p2) || return false
    return _same_fallback_fonts(a_run.fallback_fonts, a_resources, b_run.fallback_fonts, b_resources)
end

function _same_fallback_fonts(@nospecialize(a_fallbacks::Tuple), a_resources,
                              @nospecialize(b_fallbacks::Tuple), b_resources)
    n = length(a_fallbacks)
    n == length(b_fallbacks) || return false
    for i in 1:n
        f1 = _font_resource_payload(a_resources, a_fallbacks[i])
        f2 = _font_resource_payload(b_resources, b_fallbacks[i])
        (f1 !== nothing && f1 === f2) || return false
    end
    return true
end

"""
    _content_text_path(run, source, node, outline_limit, cache, outline_cache) -> PathData

Outline a captured text run and memoize its `PathData` by content and font identity inside
`outline_cache` so translated or reconstructed runs reuse the existing outline path.
"""
function _content_text_path(run::TextRun, source::Frame, node::UInt64, outline_limit::Integer,
                            cache, outline_cache; key_base::UInt64=_CONTENT_KEY_BASE,
                            path_limit::Int=_CONTENT_PATH_LIMIT, preparation=nothing)
    if outline_cache === nothing
        return preparation === nothing ?
            _portable_text_path(run, source, node; max_commands=outline_limit, cache) :
            _portable_text_path(run, source, node; max_commands=outline_limit, cache, preparation)
    end
    slot = key_base + 1 + _text_content_hash(run, outline_limit) % (key_base - 1)
    entry = get(outline_cache, slot, nothing)
    if entry !== nothing && entry[4] == outline_limit &&
       _same_text_content(entry[1], run) &&
       _same_font_resources(entry[1], entry[3], run, source.resources)
        return entry[2]
    end
    path = preparation === nothing ?
        _portable_text_path(run, source, node; max_commands=outline_limit, cache) :
        _portable_text_path(run, source, node; max_commands=outline_limit, cache, preparation)
    count = get!(() -> Ref(0), outline_cache, key_base)::Base.RefValue{Int}
    if count[] >= path_limit
        for k in collect(keys(outline_cache))
            k > key_base && delete!(outline_cache, k)
        end
        count[] = 0
    end
    count[] += 1
    outline_cache[slot] = (run, path, source.resources, outline_limit)
    return path
end
