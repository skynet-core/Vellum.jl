"""
    VellumParagraphs

Lay out styled paragraph boxes with wrapping, alignment, clipping and
ellipsis. Draw the result through Vellum's positioned glyph renderer.
"""
module VellumParagraphs

import Vellum
using Vellum: Paragraph, ParagraphLayout, ParagraphLine, ParagraphMetrics, Cluster,
    OverflowPolicy, ClipOverflow, EllipsisOverflow, TextDirection, LeftToRight, RightToLeft,
    new_paragraph, layout_paragraph, paragraph_metrics, fill_paragraph!, stroke_paragraph!, typeset

export Paragraph, ParagraphLayout, ParagraphLine, ParagraphMetrics, Cluster,
    OverflowPolicy, ClipOverflow, EllipsisOverflow, TextDirection, LeftToRight, RightToLeft,
    new_paragraph, layout_paragraph, paragraph_metrics, fill_paragraph!, stroke_paragraph!, typeset

"""Paragraph box policy and drawing implementation shared by both entry points."""
module Engine
import ..Vellum
include("engine.jl")
end

"""
    __init__()

Select the packaged paragraph engine for paragraph operations.
"""
__init__() = Vellum._registerParagraphEngine!(Engine)

end
