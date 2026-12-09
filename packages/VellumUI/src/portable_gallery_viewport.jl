"""Vertical scrolling for the standalone Gallery. Scene has its own camera."""
module PortableGalleryViewport
using ..BrowserWire
import ..PortableProperties as P

const THUMB = Int32(35)
@inline offset() = P.number_at(P.GALLERY_SCROLL)
@inline limit() = P.number_at(P.GALLERY_SCROLL_MAX)

@inline function arrange!(content_height, viewport_height)
    maximum = max(0.0, content_height - max(0.0, viewport_height))
    position = clamp(offset(), 0.0, maximum)
    maximum != limit() && P.set_number!(P.GALLERY_SCROLL_MAX, maximum)
    position != offset() && P.set_number!(P.GALLERY_SCROLL, position)
    return position
end

@inline function scroll_to!(requested)
    isfinite(requested) || return false
    position = clamp(requested, 0.0, limit())
    position == offset() && return false
    P.set_number!(P.GALLERY_SCROLL, position)
    return true
end

@inline function scrollbar!(p, right, top, height, z, color)
    maximum = limit()
    (maximum > 0.0 && height > 0.0) || return nothing
    thumb = min(height, max(24z, height * height / (height + maximum)))
    y = top + (height - thumb) * offset() / maximum
    call_method(p, :round, right - 8z, y, 5z, thumb, 2.5z, color)
    call_method(p, :hit, Val(:gallery_thumb), Val(:button), Val(Symbol("")), Val(Symbol("Scroll Widget Gallery")),
                right - 11z, y, 9z, thumb)
    return nothing
end
end
