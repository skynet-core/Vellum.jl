"""Load paragraph box policy lazily for existing Vellum 0.1 callers."""
module LegacyParagraphEngine
import ..Vellum
end

"""Engine used by the existing paragraph API after its first layout or draw call."""
const PARAGRAPH_ENGINE = Ref{Union{Nothing,Module}}(nothing)

"""Serialize loading and selection of the paragraph engine."""
const PARAGRAPH_ENGINE_LOCK = ReentrantLock()

"""
    _registerParagraphEngine!(engine)

Use the installed paragraph engine for subsequent calls. Existing paragraph
and layout objects keep their original types.
"""
function _registerParagraphEngine!(engine::Module)
    lock(PARAGRAPH_ENGINE_LOCK) do
        PARAGRAPH_ENGINE[] = engine
    end
    nothing
end

"""
    _paragraphEngine() -> Module

Return the configured engine or load the shared source on the first use of
the compatibility API.
"""
function _paragraphEngine()
    lock(PARAGRAPH_ENGINE_LOCK) do
        if PARAGRAPH_ENGINE[] === nothing
            source = joinpath(@__DIR__,"..","..","packages","VellumParagraphs","src","engine.jl")
            Base.include(LegacyParagraphEngine,source)
            PARAGRAPH_ENGINE[] = LegacyParagraphEngine
        end
        PARAGRAPH_ENGINE[]::Module
    end
end

"""
    _paragraphCall(entry, args...; kwargs...)

Run a paragraph operation in the selected engine's current method world.
"""
function _paragraphCall(entry::Symbol,args...;kwargs...)
    engine = _paragraphEngine()
    Base.invokelatest(() -> getproperty(engine,entry)(args...;kwargs...))
end

"""
    layoutParagraph(p)

Shape the styled spans of a paragraph, wrap to its logical pixel bounds,
and apply alignment and overflow policy. Source cluster indices are
one-based codepoint ranges. Missing providers or glyphs raise errors.
"""
layoutParagraph(p::Paragraph) = _paragraphCall(:layoutParagraph,p)

"""
    paragraphMetrics(layout)

Return the width, height, line count and ascent and descent extrema
of the layout before clipping, in logical pixels.
"""
paragraphMetrics(l::ParagraphLayout) = _paragraphCall(:paragraphMetrics,l)

"""
    fillParagraph(ctx, layout, x, y)

Fill a positioned paragraph at `(x,y)` in the context's logical coordinate
system. Apply its transform, clip, mask and alpha.
"""
fillParagraph(ctx::Context,l::ParagraphLayout,x::Real,y::Real) =
    _paragraphCall(:fillParagraph,ctx,l,x,y)

"""
    fillParagraph(image, layout, x, y)

Fill the paragraph over the existing image through a fresh drawing context.
"""
fillParagraph(image::Image,l::ParagraphLayout,x::Real,y::Real) =
    _paragraphCall(:fillParagraph,image,l,x,y)

"""
    strokeParagraph(ctx, layout, x, y; strokeWidth=1, lineCap=ButtCap,
                    lineJoin=MiterJoin, miterLimit=defaultMiterLimit, dashes=Float32[])

Stroke the glyph outlines at the logical origin `(x,y)`. Stroke width and
dashes use logical pixels. Apply the context's transform, clip, mask and alpha.
"""
function strokeParagraph(ctx::Context,l::ParagraphLayout,x::Real,y::Real;
                         strokeWidth::Real=1,lineCap::LineCap=ButtCap,
                         lineJoin::LineJoin=MiterJoin,miterLimit::Real=defaultMiterLimit,
                         dashes::Vector{Float32}=Float32[])
    _paragraphCall(:strokeParagraph,ctx,l,x,y;strokeWidth,lineCap,lineJoin,miterLimit,dashes)
end

"""
    strokeParagraph(image, layout, x, y; strokeWidth=1, lineCap=ButtCap,
                    lineJoin=MiterJoin, miterLimit=defaultMiterLimit, dashes=Float32[])

Stroke the paragraph over the existing image through a fresh drawing context.
"""
function strokeParagraph(image::Image,l::ParagraphLayout,x::Real,y::Real;
                         strokeWidth::Real=1,lineCap::LineCap=ButtCap,
                         lineJoin::LineJoin=MiterJoin,miterLimit::Real=defaultMiterLimit,
                         dashes::Vector{Float32}=Float32[])
    _paragraphCall(:strokeParagraph,image,l,x,y;strokeWidth,lineCap,lineJoin,miterLimit,dashes)
end

# Preserve existing internal dispatches during migration.
_takeCodepoints(text::String,k::Int) = _paragraphCall(:_takeCodepoints,text,k)
_truncateTrailing(spans,clusters,k::Int) = _paragraphCall(:_truncateTrailing,spans,clusters,k)
_fittingEllipsisPrefix(trial,count::Int) = _paragraphCall(:_fittingEllipsisPrefix,trial,count)
_shapedEllipsis(p::Paragraph) = _paragraphCall(:_shapedEllipsis,p)
_shapedLayout(p::Paragraph) = _paragraphCall(:_shapedLayout,p)
_shapedLayoutKernel(p::Paragraph,rejected) = _paragraphCall(:_shapedLayoutKernel,p,rejected)

function _paragraphDraw(targetCtx::Context,l::ParagraphLayout,x::Real,y::Real,
                        stroke::Bool;strokeWidth::Real=1,lineCap::LineCap=ButtCap,
                        lineJoin::LineJoin=MiterJoin,miterLimit::Real=defaultMiterLimit,
                        dashes::Vector{Float32}=Float32[])
    _paragraphCall(:_paragraphDraw,targetCtx,l,x,y,stroke;strokeWidth,lineCap,lineJoin,miterLimit,dashes)
end
