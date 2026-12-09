"""
    _takeCodepoints(text::String, k::Int)

Return a UTF-8 prefix of the requested codepoint length. A nonpositive count returns an empty string.
"""
function _takeCodepoints(text::String, k::Int)
    k <= 0 && return ""
    starts = _charStarts(text)
    return text[1:starts[k]]
end

"""
    _truncateTrailing(spans, clusters, k::Int)

Copy the span vector, replace the last `k` clusters with an ellipsis styled by the first omitted cluster, and keep the original spans unchanged.
"""
function _truncateTrailing(spans, clusters, k::Int)
    out = copy(spans)
    cut = clusters[length(clusters) - k + 1]
    for (s, sp) in enumerate(spans)
        if s < cut.span
            continue
        elseif s == cut.span
            kept = _takeCodepoints(sp.text, cut.first - 1)
            out[s] = Span(kept * "\u2026", sp.font)
        else
            out[s] = Span("", sp.font)
        end
    end
    return out
end

"""
    layoutParagraph(p::Paragraph)

Shape a bidirectional paragraph and apply its box and overflow constraints. Source cluster offsets count codepoints. Missing providers or uncovered graphemes raise errors.
"""
function layoutParagraph(p::Paragraph)
    _checkTextPresentation(span.text for span in p.spans)
    _requireHarfBuzz()
    layout = Base.invokelatest(_shapedLayout, p)
    metrics = paragraphMetrics(layout)
    if p.overflow === EllipsisOverflow && !isempty(layout.clusters) &&
        ((p.width > 0 && metrics.width > p.width) ||
         (p.height > 0 && metrics.height > p.height))
        return Base.invokelatest(_shapedEllipsis,p)
    end
    return layout
end

"""
    _fittingEllipsisPrefix(trial, count::Int)

Return the first fitting prefix and its length. Try descending grapheme counts and bound the search at 64 layouts. Raise `ArgumentError` when the fit remains undetermined or the marker cannot fit.
"""
function _fittingEllipsisPrefix(trial, count::Int)
    for (attempt,keep) in enumerate(count-1:-1:0)
        attempt <= 64 || throw(ArgumentError(
            "Ellipsis search limit (64 candidate layouts) reached; fit is undetermined"))
        result = trial(keep)
        result === nothing || return (result,keep)
    end
    throw(ArgumentError("Paragraph box cannot fit its ellipsis"))
end

"""
    _shapedEllipsis(p::Paragraph)

Shape a bounded prefix with a styled ellipsis and map the marker to the first omitted source grapheme. Preserve the original paragraph and source spans.
"""
function _shapedEllipsis(p::Paragraph)
    clusters = _clusters(p.spans)
    best,bestKeep = _fittingEllipsisPrefix(length(clusters)) do keep
        spans = _truncateTrailing(p.spans,clusters,length(clusters)-keep)
        trial = _shapedLayout(Paragraph(spans,p.width,p.height,p.lineHeight,
            p.hAlign,p.vAlign,ClipOverflow,p.dir,p.script,p.language,p.features))
        metrics = paragraphMetrics(trial)
        if (p.width == 0 || metrics.width <= p.width) &&
            (p.height == 0 || metrics.height <= p.height)
            return trial
        end
        return nothing
    end
    # The marker replaces the first omitted source grapheme, never part of one.
    mapped = copy(best.clusters)
    mapped[end] = clusters[bestKeep+1]
    return ParagraphLayout(p,mapped,best.lines,best.arrangement,best.clusterRunes,
        best.shaped,best.shapedPos,best.shapedFonts)
end

"""
    paragraphMetrics(l::ParagraphLayout)

Return the maximum line width, total line height and largest font metrics, in pixels, before clipping. Also return the line count.
"""
function paragraphMetrics(l::ParagraphLayout)
    w = Float32(0)
    h = Float32(0)
    a = Float32(0)
    d = Float32(0)
    for ln in l.lines
        w = max(w, ln.width)
        h += ln.ascent + ln.descent
        a = max(a, ln.ascent)
        d = max(d, ln.descent)
    end
    return ParagraphMetrics(w, h, length(l.lines), a, d)
end

# ---------- rendering ----------

"""
    _paragraphDraw(targetCtx::Context, l::ParagraphLayout, x::Real, y::Real, stroke::Bool; strokeWidth, lineCap, lineJoin, miterLimit, dashes)

Rasterize the layout into a scratch image and composite it at the canvas position through the context transform, clip and opacity.
A constrained axis clips at its box. An open axis includes one line-box margin and the stroke allowance. Custom outlines beyond that margin can clip.
"""
function _paragraphDraw(targetCtx::Context, l::ParagraphLayout, x::Real,
    y::Real, stroke::Bool; strokeWidth::Real = 1, lineCap::LineCap = ButtCap,
    lineJoin::LineJoin = MiterJoin, miterLimit::Real = defaultMiterLimit,
    dashes::Vector{Float32} = Vector{Float32}())
    p = l.paragraph
    m = paragraphMetrics(l)
    boxW = p.width > 0
    boxH = p.height > 0
    margin = m.maxAscent + m.minDescent +
        (stroke ? Float32(strokeWidth) / Float32(2) : Float32(0))
    w = boxW ? Int(ceil(p.width)) : Int(ceil(m.width + margin))
    h = boxH ? Int(ceil(p.height)) : Int(ceil(m.height + margin))
    if w <= 0 || h <= 0
        return nothing
    end
    scratch = newImage(w, h)
    if !isempty(l.shapedPos)
        # shaped text (T029): GID placement, not the typeset arrangement
        if stroke
            _shapedUber(scratch, l, mat3(), true;
                strokeWidth = Float32(strokeWidth), lineCap = lineCap,
                lineJoin = lineJoin, miterLimit = Float32(miterLimit),
                dashes = dashes)
        else
            _shapedUber(scratch, l, mat3(), false)
        end
    elseif stroke
        _textUber(scratch, l.arrangement, mat3(), true;
            strokeWidth = Float32(strokeWidth), lineCap = lineCap,
            lineJoin = lineJoin, miterLimit = Float32(miterLimit),
            dashes = dashes)
    else
        _textUber(scratch, l.arrangement, mat3(), false)
    end
    drawImage(targetCtx, scratch, Float32(x), Float32(y))
    return nothing
end

"""
    fillParagraph(ctx::Context, l::ParagraphLayout, x::Real, y::Real)

Fill the laid-out glyphs at the canvas position through the context's transform, clipping and opacity.
"""
function fillParagraph(ctx::Context, l::ParagraphLayout, x::Real, y::Real)
    return _paragraphDraw(ctx, l, x, y, false)
end

"""
    fillParagraph(image::Image, l::ParagraphLayout, x::Real, y::Real)

Composite the filled glyphs onto existing image pixels at the supplied pixel position.
"""
function fillParagraph(image::Image, l::ParagraphLayout, x::Real, y::Real)
    return fillParagraph(Context(image), l, x, y)
end

"""
    strokeParagraph(ctx::Context, l::ParagraphLayout, x::Real, y::Real; strokeWidth, lineCap, lineJoin, miterLimit, dashes)

Stroke the layout at the canvas position using the supplied outline parameters. The context applies its transform, clip and opacity.
"""
function strokeParagraph(ctx::Context, l::ParagraphLayout, x::Real, y::Real;
    strokeWidth::Real = 1, lineCap::LineCap = ButtCap,
    lineJoin::LineJoin = MiterJoin, miterLimit::Real = defaultMiterLimit,
    dashes::Vector{Float32} = Vector{Float32}())
    return _paragraphDraw(ctx, l, x, y, true; strokeWidth = strokeWidth,
        lineCap = lineCap, lineJoin = lineJoin, miterLimit = miterLimit,
        dashes = dashes)
end

"""
    strokeParagraph(image::Image, l::ParagraphLayout, x::Real, y::Real; strokeWidth, lineCap, lineJoin, miterLimit, dashes)

Composite stroked glyph outlines onto the existing image at the supplied pixel position.
"""
function strokeParagraph(image::Image, l::ParagraphLayout, x::Real, y::Real;
    strokeWidth::Real = 1, lineCap::LineCap = ButtCap,
    lineJoin::LineJoin = MiterJoin, miterLimit::Real = defaultMiterLimit,
    dashes::Vector{Float32} = Vector{Float32}())
    return strokeParagraph(Context(image), l, x, y; strokeWidth = strokeWidth,
        lineCap = lineCap, lineJoin = lineJoin, miterLimit = miterLimit,
        dashes = dashes)
end
