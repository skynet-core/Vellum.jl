"""Load the gallery host on the first gallery or control export in Vellum 0.1."""
module LegacyGalleryEngine
import ..Vellum
end

"""Selected gallery host. Standalone single-drawing replay does not access it."""
const GALLERY_ENGINE = Ref{Union{Nothing,Module}}(nothing)

"""Protect first-use loading and registration of the gallery host."""
const GALLERY_ENGINE_LOCK = ReentrantLock()

"""
    _register_gallery_engine!(engine)

Select the packaged host for subsequent gallery exports.
"""
function _register_gallery_engine!(engine::Module)
    lock(GALLERY_ENGINE_LOCK) do
        GALLERY_ENGINE[] = engine
    end
    nothing
end

"""
    _gallery_engine() -> Module

Return the selected host or load the shared gallery source for existing callers.
"""
function _gallery_engine()
    lock(GALLERY_ENGINE_LOCK) do
        if GALLERY_ENGINE[] === nothing
            source = joinpath(@__DIR__,"..","..","packages","VellumGallery","src","engine.jl")
            Base.include(LegacyGalleryEngine,source)
            GALLERY_ENGINE[] = LegacyGalleryEngine
        end
        GALLERY_ENGINE[]::Module
    end
end

"""
    _gallery_call(entry, args...; kwargs...)

Forward a gallery operation in the selected engine's current method world.
"""
function _gallery_call(entry::Symbol,args...;kwargs...)
    engine = _gallery_engine()
    Base.invokelatest(() -> getproperty(engine,entry)(args...;kwargs...))
end
