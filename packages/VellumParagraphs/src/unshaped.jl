"""
    TypesetBox

Preserve the bounds, wrapping flag and alignment of a legacy unshaped
arrangement. Positive box widths enable wrapping when requested.
"""
struct TypesetBox
    bounds::Vec2
    hAlign::HorizontalAlignment
    vAlign::VerticalAlignment
    wrap::Bool
end

"""Lay out unshaped spans with the consumer's box options."""
_typesetBox(spans,bounds,hAlign,vAlign,wrap) = _typesetSpans(spans,TypesetBox(bounds,hAlign,vAlign,wrap))

"""
    _wrapTypeset!(box::TypesetBox, arrangement, at, font, runeIndex, advance, prevCanWrap)

Move an overflowing unshaped glyph and its partial word to the next line.
Return the new pen position and index of the latest break opportunity.
"""
function _wrapTypeset!(box::TypesetBox,arrangement,at,font,runeIndex,advance,prevCanWrap)
    bounds,wrap = box.bounds,box.wrap
    runes = arrangement.runes
    rune = runes[runeIndex]
    if wrap && rune != _SP_RUNE && bounds.x > 0 &&
        at.x + advance > bounds.x
        # Wrap to a new line.
        at = Vec2(0f0, at.y + 1)
        lineStart = runeIndex
        if prevCanWrap > 0 && prevCanWrap != runeIndex
            for i in (prevCanWrap + 1):(runeIndex - 1)
                arrangement.positions[i] = at
                sr = arrangement.selectionRects[i]
                arrangement.selectionRects[i] =
                    Rect(at.x, at.y, sr.w, sr.h)
                at = Vec2(at.x + _otAdvance(font, runes, i),
                    at.y)
                lineStart -= 1
            end
            prevCanWrap = 0
        end
        (ls, _) = arrangement.lines[end]
        arrangement.lines[end] = (ls, lineStart - 1)
        push!(arrangement.lines, (lineStart, 0))
    end
    if _canWrap(rune)
        prevCanWrap = runeIndex
    end
    return at,prevCanWrap
end

"""Shift each unshaped line within the horizontal box and move its hit geometry."""
function _alignTypesetX!(box::TypesetBox,arrangement)
    bounds,hAlign = box.bounds,box.hAlign
    runes = arrangement.runes
    if hAlign !== LeftAlign
        for (start, stop) in arrangement.lines
            furthestX = Float32(0)
            for i in stop:-1:start
                if runes[i] != _SP_RUNE && runes[i] != _LF_RUNE
                    furthestX = arrangement.selectionRects[i].x +
                        arrangement.selectionRects[i].w
                    break
                end
            end
            xAdj = hAlign === CenterAlign ?
                (bounds.x - furthestX) / Float32(2) :
                (bounds.x - furthestX)
            if xAdj != 0
                for i in start:stop
                    pos = arrangement.positions[i]
                    arrangement.positions[i] = Vec2(pos.x + xAdj, pos.y)
                    sr = arrangement.selectionRects[i]
                    arrangement.selectionRects[i] =
                        Rect(sr.x + xAdj, sr.y, sr.w, sr.h)
                end
            end
        end
    end
    return nothing
end

"""Shift the unshaped block and its hit geometry within the vertical box."""
function _alignTypesetY!(box::TypesetBox,arrangement)
    bounds,vAlign = box.bounds,box.vAlign
    n = length(arrangement.runes)
    if vAlign !== TopAlign
        finalRect = arrangement.selectionRects[end]
        furthestY = finalRect.y + finalRect.h
        yAdj = vAlign === MiddleAlign ?
            Float32(roundHalfAway((bounds.y - furthestY) / Float32(2))) :
            (bounds.y - furthestY)
        if yAdj != 0
            for i in 1:n
                pos = arrangement.positions[i]
                arrangement.positions[i] = Vec2(pos.x, pos.y + yAdj)
                sr = arrangement.selectionRects[i]
                arrangement.selectionRects[i] = Rect(sr.x, sr.y + yAdj, sr.w, sr.h)
            end
        end
    end
    return nothing
end
