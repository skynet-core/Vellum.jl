"""
    ParagraphBox

Apply a paragraph's width, height and alignment to the shared text shaper.
Coordinates and advances are in logical pixels.
"""
struct ParagraphBox
    paragraph::Paragraph
end

"""
    _textLines(policy::ParagraphBox, entries, entryAdv)

Break at explicit newlines and wrap at the most recent whitespace where
possible. Use advances from the full shaping context to choose line breaks.
"""
function _textLines(policy::ParagraphBox,entries,entryAdv)
    p = policy.paragraph
    n = length(entries)
    lines = Vector{Vector{Int}}()
    cur = Int[]
    pen = Float32(0)
    lastWS = 0
    for idx in 1:n
        if _isNL(entries[idx])
            push!(cur, idx)
            push!(lines, cur)
            cur = Int[]
            pen = Float32(0)
            lastWS = 0
            continue
        end
        adv = entryAdv[idx]
        allWS = all(c -> _canWrap(c), entries[idx].cps)
        spOnly = allWS && all(c -> c == 0x20, entries[idx].cps)
        if p.width > 0 && !spOnly && pen + adv > p.width && !isempty(cur)
            if lastWS > 0
                push!(lines, cur[1:lastWS])
                keep = cur[lastWS + 1:end]
                pen = Float32(0)
                for k in keep
                    pen += entryAdv[k]
                end
                cur = keep
            else
                push!(lines, cur)
                cur = Int[]
                pen = Float32(0)
            end
            lastWS = 0
        end
        push!(cur, idx)
        pen += adv
        if allWS
            lastWS = length(cur)
        end
    end
    push!(lines, cur)
    return lines
end

"""
    _textBlockY(policy::ParagraphBox, lines, entries, fonts, baselines)

Return the vertical shift between the natural text block and its box.
Trailing hard breaks contribute no last visible line.
"""
function _textBlockY(policy::ParagraphBox,lines,entries,fonts,baselines)
    p = policy.paragraph
    yAdj = Float32(0)
    if p.height > 0
        lastLine = lines[end]
        lastIdx = isempty(lastLine) ? 0 : lastLine[end]
        while lastIdx > 0 && _isNL(entries[lastIdx])
            lastIdx -= 1
        end
        if lastIdx > 0
            f = fonts[entries[lastIdx].font]
            offset = Float32(roundHalfAway((ascent(f.typeface) +
                lineGap(f) / Float32(2)) * scale(f)))
            lh = f.lineHeight >= 0 ? f.lineHeight : defaultLineHeight(f)
            furthestY = baselines[end] - offset + lh
            if p.vAlign === MiddleAlign
                yAdj = Float32(roundHalfAway((p.height - furthestY) /
                    Float32(2)))
            elseif p.vAlign === BottomAlign
                yAdj = p.height - furthestY
            end
        end
    end
    return yAdj
end

"""
    _textLineX(policy::ParagraphBox, cw)

Return the horizontal shift for a line of content width `cw` inside the box.
"""
function _textLineX(policy::ParagraphBox,cw)
    p = policy.paragraph
    return p.width <= 0 ? 0f0 :
        p.hAlign === CenterAlign ? (p.width-cw)/2f0 :
        p.hAlign === RightAlign ? p.width-cw : 0f0
end

"""Shape with the box policy and retry unsupported graphemes through fallback faces."""
_shapedLayout(p::Paragraph) = _shapeTextLines(p,ParagraphBox(p))

"""Run one layout attempt with the provided rejected-face map."""
_shapedLayoutKernel(p::Paragraph,rejected) = _shapeTextLinesKernel(p,rejected,ParagraphBox(p))
