# Paragraph layout: source spans, Unicode graphemes, shaped glyphs and boxes.
# HarfBuzz handles glyph shaping; Julia supplies grapheme boundaries.
# `typeset` remains the explicitly unshaped compatibility API.
#
# NOTE on this build's String semantics: `length(s)` and iteration are
# codepoint-based, while `s[i]` and `s[a:b]` are
# byte-based with character-boundary checks. Cluster indices are
# codepoints; `_charStarts` provides the byte conversion for slicing.

# ---------- enums and types ----------

"""
    OverflowPolicy

Select clipping or an ellipsis for overflowing paragraph boxes. The public constructor validates the tags.
"""
struct OverflowPolicy
    kind::Int
end
"""
    ClipOverflow

Clip drawn glyphs to constrained paragraph box axes.
"""
const ClipOverflow = OverflowPolicy(0)
"""
    EllipsisOverflow

Replace trailing complete graphemes with an ellipsis when the box overflows.
"""
const EllipsisOverflow = OverflowPolicy(1)

"""
    TextDirection

Paragraph base direction used for bidirectional shaping and visual ordering.
"""
struct TextDirection
    kind::Int
end
"""
    LeftToRight

Use left-to-right as the paragraph's base direction.
"""
const LeftToRight = TextDirection(0)
"""
    RightToLeft

Use right-to-left as the paragraph's base direction.
"""
const RightToLeft = TextDirection(1)

"""
    Paragraph

Styled source spans with box limits, alignment and shaping options. Width, height and line height use pixels. A zero box axis is unconstrained.
"""
struct Paragraph
    spans::Vector{Span}
    width::Float32
    height::Float32
    lineHeight::Float32
    hAlign::HorizontalAlignment
    vAlign::VerticalAlignment
    overflow::OverflowPolicy
    dir::TextDirection
    script::Union{UInt32,Nothing}
    language::Union{String,Nothing}
    features::Tuple
end
"""
    Paragraph(spans, width, height, lineHeight, hAlign, vAlign, overflow, dir)

Construct a paragraph with default script, language and font features. Box dimensions and line height use pixels.
"""
Paragraph(spans,width,height,lineHeight,hAlign,vAlign,overflow,dir) =
    Paragraph(spans,width,height,lineHeight,hAlign,vAlign,overflow,dir,nothing,nothing,())
"""
    Paragraph(spans, width, height, lineHeight, hAlign, vAlign, overflow, dir, script, language)

Construct a paragraph with the supplied script and language and default font features.
"""
Paragraph(spans,width,height,lineHeight,hAlign,vAlign,overflow,dir,script,language) =
    Paragraph(spans,width,height,lineHeight,hAlign,vAlign,overflow,dir,script,language,())

"""
    Cluster

The one-based source span and half-open codepoint interval for one complete grapheme.
"""
struct Cluster
    span::Int
    first::Int
    last::Int
end

"""
    ParagraphLine

Source cluster range and font metrics for a laid-out line. Content width is in pixels and excludes trailing spaces.
"""
struct ParagraphLine
    clusters::UnitRange{Int}
    ascent::Float32
    descent::Float32
    width::Float32
end

"""
    ParagraphMetrics

Unclipped text extent and maximum font line metrics in pixels, plus the line count.
"""
struct ParagraphMetrics
    width::Float32
    height::Float32
    lineCount::Int
    maxAscent::Float32
    minDescent::Float32
end

# T029 shaped-placement records (the shaping logic lives in
# formats/shaping.jl, included after this file — the types precede
# `ParagraphLayout`, which references them).

"""
    _ShapedEntryPos

Placed glyphs in cluster buffer order. Positions use pixels relative to the line and baseline. A positive glyph Y offset points up. The whitespace flag controls line-end decoration.
"""
struct _ShapedEntryPos
    glyphs::Vector{Tuple{Int, Float32, Float32, Float32}} # (gid, x, y, adv)
    rectX0::Float32
    rectX1::Float32
    ws::Bool
end

"""
    _ShapedLinePos

One line's logical cluster indices in left-to-right visual order. Pair each visual slot with a span and placed glyphs. The baseline is in physical scratch pixels after vertical alignment.
"""
struct _ShapedLinePos
    order::Vector{Int}
    pos::Vector{_ShapedEntryPos}
    spans::Vector{Int}
    baselineY::Float32
end

"""
    ParagraphLayout

Completed paragraph geometry, source graphemes, line boxes and the drawing arrangement. The `shaped` field stores each line's cluster permutation. Legacy arrangements can leave `shapedPos` and `shapedFonts` empty.
"""
struct ParagraphLayout
    paragraph::Paragraph
    clusters::Vector{Cluster}
    lines::Vector{ParagraphLine}
    arrangement::Arrangement
    # per cluster: (rune range in arrangement.runes, anchor rune for line
    # assignment); the range is 1:0 when the cluster maps to no runes.
    clusterRunes::Vector{Tuple{UnitRange{Int}, Int}}
    shaped::Vector{Vector{Int}}
    shapedPos::Vector{_ShapedLinePos}
    shapedFonts::Vector{Font}
end

# ---------- construction ----------

"""
    _checkTextPresentation(texts)

Check validity and conflicting adjacent presentation selectors across span boundaries. Raise `ArgumentError` for invalid text.
"""
function _checkTextPresentation(texts)
    previous = UInt32(0)
    for text in texts
        text isa AbstractString && !isvalid(text) &&
            throw(ArgumentError("Text must be valid UTF-8"))
        for char in text
            current = UInt32(char)
            ((previous == 0xfe0e && current == 0xfe0f) ||
             (previous == 0xfe0f && current == 0xfe0e)) &&
                throw(ArgumentError("Conflicting adjacent FE0E/FE0F presentation selectors"))
            previous = current
        end
    end
    nothing
end

"""
    newParagraph(text::String, font::Font; width, height, lineHeight, hAlign, vAlign, overflow, dir, script, language, features)

Build and validate a single styled span. Box limits and line height use pixels. Zero width and height leave those axes unconstrained.
"""
function newParagraph(text::String, font::Font;
    width::Real = 0, height::Real = 0,
    lineHeight::Real = autoLineHeight,
    hAlign::HorizontalAlignment = LeftAlign,
    vAlign::VerticalAlignment = TopAlign,
    overflow::OverflowPolicy = ClipOverflow,
    dir::TextDirection = LeftToRight,
    script::Union{UInt32,Nothing} = nothing,
    language::Union{String,Nothing} = nothing, features::Tuple=())
    return newParagraph([newSpan(text, font)]; width = width,
        height = height, lineHeight = lineHeight, hAlign = hAlign,
        vAlign = vAlign, overflow = overflow, dir = dir, script = script, language = language,features)
end

"""
    newParagraph(spans::Vector{Span}; width, height, lineHeight, hAlign, vAlign, overflow, dir, script, language, features)

Validate text, styling, box geometry and shaping options. Reject style changes inside a grapheme. Retain the supplied span vector for layout.
"""
function newParagraph(spans::Vector{Span};
    width::Real = 0, height::Real = 0,
    lineHeight::Real = autoLineHeight,
    hAlign::HorizontalAlignment = LeftAlign,
    vAlign::VerticalAlignment = TopAlign,
    overflow::OverflowPolicy = ClipOverflow,
    dir::TextDirection = LeftToRight,
    script::Union{UInt32,Nothing} = nothing,
    language::Union{String,Nothing} = nothing, features::Tuple=())
    _checkTextPresentation(span.text for span in spans)
    for (label,value) in ((:width,width),(:height,height))
        isfinite(value) && 0 <= value <= floatmax(Float32) ||
            throw(ArgumentError("$label must be finite, nonnegative and representable"))
    end
    (lineHeight == autoLineHeight || isfinite(lineHeight) &&
        0 <= lineHeight <= floatmax(Float32)) ||
        throw(ArgumentError("lineHeight must be autoLineHeight or finite and nonnegative"))
    hAlign.kind in 0:2 && vAlign.kind in 0:2 && overflow.kind in 0:1 && dir.kind in 0:1 ||
        throw(ArgumentError("Invalid paragraph alignment, direction or overflow"))
    language === nothing || (!isempty(language) && all(c -> 0 < Int(c) <= 0x7f,language)) ||
        throw(ArgumentError("Language must be a nonempty ASCII tag without NUL"))
    for span in spans
        isvalid(span.text) || throw(ArgumentError("Paragraph text must be valid UTF-8"))
        all(c -> !(Int(c) < 0x20 && !(c in ('\t','\r','\n'))) &&
            !(0x7f <= Int(c) <= 0x9f && Int(c) != 0x85),span.text) ||
            throw(ArgumentError("Unsupported paragraph control character"))
        all(c -> !(0xe0100 <= Int(c) <= 0xe01ef),span.text) ||
            throw(ArgumentError("Ideographic variation presentation is unsupported"))
        isfinite(span.font.size) && span.font.size > 0 ||
            throw(ArgumentError("Font size must be finite and positive"))
        lh = lineHeight >= 0 ? lineHeight : span.font.lineHeight
        (lh == autoLineHeight || isfinite(lh) && lh >= 0) ||
            throw(ArgumentError("Font line height must be autoLineHeight or finite and nonnegative"))
    end
    boundaries = Set{Int}([0])
    cursor = 0
    for grapheme in Base.Unicode.graphemes(join(span.text for span in spans))
        cursor += length(grapheme)
        push!(boundaries,cursor)
    end
    cursor = 0
    for span in spans
        cursor += length(span.text)
        cursor in boundaries ||
            throw(ArgumentError("Style spans must end at a grapheme boundary"))
    end
    _hbFeatures(features)
    return Paragraph(spans, Float32(width), Float32(height),
        Float32(lineHeight), hAlign, vAlign, overflow, dir, script, language,features)
end

# ---------- grapheme clusters (UAX#29 subset, D031 §3) ----------

# Generated tables — do not edit by hand.
# Provenance: Unicode 16.0.0 (https://www.unicode.org/Public/16.0.0/ucd/).
#   _CLUSTER_EXTEND: derived property Grapheme_Extend
#     (DerivedCoreProperties-16.0.0.txt; = Me + Mn + Other_Grapheme_Extend),
#     BMP subset (220 ranges) plus U+200D (ZWJ is category Cf and therefore
#     absent from the derived property; UAX#29 GB9a/GB9d needs it in the
#     Extend class — U+200C already appears in the derived property).
#   _CLUSTER_MC: general category Mc (spacing combining marks),
#     from UnicodeData-16.0.0.txt, BMP subset (112 ranges).
# Regenerated from Unicode 16.0.0 on 2026-11-09;
# the original T028 generation had range misalignment (base letters such
# as Devanagari 0905/0915/0936 and Myanmar 1000..100B were inside both
# tables; round-trip verified codepoint-exact against the UCD sources).
# Used by _canBreakCluster.
"""
    _CLUSTER_EXTEND

Inclusive BMP ranges for the legacy Extend table, with the joiner included.
"""
const _CLUSTER_EXTEND = [
    0x0300, 0x036f, 0x0483, 0x0489, 0x0591, 0x05bd,
    0x05bf, 0x05bf, 0x05c1, 0x05c2, 0x05c4, 0x05c5,
    0x05c7, 0x05c7, 0x0610, 0x061a, 0x064b, 0x065f,
    0x0670, 0x0670, 0x06d6, 0x06dc, 0x06df, 0x06e4,
    0x06e7, 0x06e8, 0x06ea, 0x06ed, 0x0711, 0x0711,
    0x0730, 0x074a, 0x07a6, 0x07b0, 0x07eb, 0x07f3,
    0x07fd, 0x07fd, 0x0816, 0x0819, 0x081b, 0x0823,
    0x0825, 0x0827, 0x0829, 0x082d, 0x0859, 0x085b,
    0x0897, 0x089f, 0x08ca, 0x08e1, 0x08e3, 0x0902,
    0x093a, 0x093a, 0x093c, 0x093c, 0x0941, 0x0948,
    0x094d, 0x094d, 0x0951, 0x0957, 0x0962, 0x0963,
    0x0981, 0x0981, 0x09bc, 0x09bc, 0x09be, 0x09be,
    0x09c1, 0x09c4, 0x09cd, 0x09cd, 0x09d7, 0x09d7,
    0x09e2, 0x09e3, 0x09fe, 0x09fe, 0x0a01, 0x0a02,
    0x0a3c, 0x0a3c, 0x0a41, 0x0a42, 0x0a47, 0x0a48,
    0x0a4b, 0x0a4d, 0x0a51, 0x0a51, 0x0a70, 0x0a71,
    0x0a75, 0x0a75, 0x0a81, 0x0a82, 0x0abc, 0x0abc,
    0x0ac1, 0x0ac5, 0x0ac7, 0x0ac8, 0x0acd, 0x0acd,
    0x0ae2, 0x0ae3, 0x0afa, 0x0aff, 0x0b01, 0x0b01,
    0x0b3c, 0x0b3c, 0x0b3e, 0x0b3f, 0x0b41, 0x0b44,
    0x0b4d, 0x0b4d, 0x0b55, 0x0b57, 0x0b62, 0x0b63,
    0x0b82, 0x0b82, 0x0bbe, 0x0bbe, 0x0bc0, 0x0bc0,
    0x0bcd, 0x0bcd, 0x0bd7, 0x0bd7, 0x0c00, 0x0c00,
    0x0c04, 0x0c04, 0x0c3c, 0x0c3c, 0x0c3e, 0x0c40,
    0x0c46, 0x0c48, 0x0c4a, 0x0c4d, 0x0c55, 0x0c56,
    0x0c62, 0x0c63, 0x0c81, 0x0c81, 0x0cbc, 0x0cbc,
    0x0cbf, 0x0cc0, 0x0cc2, 0x0cc2, 0x0cc6, 0x0cc8,
    0x0cca, 0x0ccd, 0x0cd5, 0x0cd6, 0x0ce2, 0x0ce3,
    0x0d00, 0x0d01, 0x0d3b, 0x0d3c, 0x0d3e, 0x0d3e,
    0x0d41, 0x0d44, 0x0d4d, 0x0d4d, 0x0d57, 0x0d57,
    0x0d62, 0x0d63, 0x0d81, 0x0d81, 0x0dca, 0x0dca,
    0x0dcf, 0x0dcf, 0x0dd2, 0x0dd4, 0x0dd6, 0x0dd6,
    0x0ddf, 0x0ddf, 0x0e31, 0x0e31, 0x0e34, 0x0e3a,
    0x0e47, 0x0e4e, 0x0eb1, 0x0eb1, 0x0eb4, 0x0ebc,
    0x0ec8, 0x0ece, 0x0f18, 0x0f19, 0x0f35, 0x0f35,
    0x0f37, 0x0f37, 0x0f39, 0x0f39, 0x0f71, 0x0f7e,
    0x0f80, 0x0f84, 0x0f86, 0x0f87, 0x0f8d, 0x0f97,
    0x0f99, 0x0fbc, 0x0fc6, 0x0fc6, 0x102d, 0x1030,
    0x1032, 0x1037, 0x1039, 0x103a, 0x103d, 0x103e,
    0x1058, 0x1059, 0x105e, 0x1060, 0x1071, 0x1074,
    0x1082, 0x1082, 0x1085, 0x1086, 0x108d, 0x108d,
    0x109d, 0x109d, 0x135d, 0x135f, 0x1712, 0x1715,
    0x1732, 0x1734, 0x1752, 0x1753, 0x1772, 0x1773,
    0x17b4, 0x17b5, 0x17b7, 0x17bd, 0x17c6, 0x17c6,
    0x17c9, 0x17d3, 0x17dd, 0x17dd, 0x180b, 0x180d,
    0x180f, 0x180f, 0x1885, 0x1886, 0x18a9, 0x18a9,
    0x1920, 0x1922, 0x1927, 0x1928, 0x1932, 0x1932,
    0x1939, 0x193b, 0x1a17, 0x1a18, 0x1a1b, 0x1a1b,
    0x1a56, 0x1a56, 0x1a58, 0x1a5e, 0x1a60, 0x1a60,
    0x1a62, 0x1a62, 0x1a65, 0x1a6c, 0x1a73, 0x1a7c,
    0x1a7f, 0x1a7f, 0x1ab0, 0x1ace, 0x1b00, 0x1b03,
    0x1b34, 0x1b3d, 0x1b42, 0x1b44, 0x1b6b, 0x1b73,
    0x1b80, 0x1b81, 0x1ba2, 0x1ba5, 0x1ba8, 0x1bad,
    0x1be6, 0x1be6, 0x1be8, 0x1be9, 0x1bed, 0x1bed,
    0x1bef, 0x1bf3, 0x1c2c, 0x1c33, 0x1c36, 0x1c37,
    0x1cd0, 0x1cd2, 0x1cd4, 0x1ce0, 0x1ce2, 0x1ce8,
    0x1ced, 0x1ced, 0x1cf4, 0x1cf4, 0x1cf8, 0x1cf9,
    0x1dc0, 0x1dff, 0x200c, 0x200d, 0x20d0, 0x20f0,
    0x2cef, 0x2cf1, 0x2d7f, 0x2d7f, 0x2de0, 0x2dff,
    0x302a, 0x302f, 0x3099, 0x309a, 0xa66f, 0xa672,
    0xa674, 0xa67d, 0xa69e, 0xa69f, 0xa6f0, 0xa6f1,
    0xa802, 0xa802, 0xa806, 0xa806, 0xa80b, 0xa80b,
    0xa825, 0xa826, 0xa82c, 0xa82c, 0xa8c4, 0xa8c5,
    0xa8e0, 0xa8f1, 0xa8ff, 0xa8ff, 0xa926, 0xa92d,
    0xa947, 0xa951, 0xa953, 0xa953, 0xa980, 0xa982,
    0xa9b3, 0xa9b3, 0xa9b6, 0xa9b9, 0xa9bc, 0xa9bd,
    0xa9c0, 0xa9c0, 0xa9e5, 0xa9e5, 0xaa29, 0xaa2e,
    0xaa31, 0xaa32, 0xaa35, 0xaa36, 0xaa43, 0xaa43,
    0xaa4c, 0xaa4c, 0xaa7c, 0xaa7c, 0xaab0, 0xaab0,
    0xaab2, 0xaab4, 0xaab7, 0xaab8, 0xaabe, 0xaabf,
    0xaac1, 0xaac1, 0xaaec, 0xaaed, 0xaaf6, 0xaaf6,
    0xabe5, 0xabe5, 0xabe8, 0xabe8, 0xabed, 0xabed,
    0xfb1e, 0xfb1e, 0xfe00, 0xfe0f, 0xfe20, 0xfe2f,
    0xff9e, 0xff9f,
]

"""
    _CLUSTER_MC

Inclusive BMP ranges for the legacy spacing combining mark table.
"""
const _CLUSTER_MC = [
    0x0903, 0x0903, 0x093b, 0x093b, 0x093e, 0x0940,
    0x0949, 0x094c, 0x094e, 0x094f, 0x0982, 0x0983,
    0x09be, 0x09c0, 0x09c7, 0x09c8, 0x09cb, 0x09cc,
    0x09d7, 0x09d7, 0x0a03, 0x0a03, 0x0a3e, 0x0a40,
    0x0a83, 0x0a83, 0x0abe, 0x0ac0, 0x0ac9, 0x0ac9,
    0x0acb, 0x0acc, 0x0b02, 0x0b03, 0x0b3e, 0x0b3e,
    0x0b40, 0x0b40, 0x0b47, 0x0b48, 0x0b4b, 0x0b4c,
    0x0b57, 0x0b57, 0x0bbe, 0x0bbf, 0x0bc1, 0x0bc2,
    0x0bc6, 0x0bc8, 0x0bca, 0x0bcc, 0x0bd7, 0x0bd7,
    0x0c01, 0x0c03, 0x0c41, 0x0c44, 0x0c82, 0x0c83,
    0x0cbe, 0x0cbe, 0x0cc0, 0x0cc4, 0x0cc7, 0x0cc8,
    0x0cca, 0x0ccb, 0x0cd5, 0x0cd6, 0x0cf3, 0x0cf3,
    0x0d02, 0x0d03, 0x0d3e, 0x0d40, 0x0d46, 0x0d48,
    0x0d4a, 0x0d4c, 0x0d57, 0x0d57, 0x0d82, 0x0d83,
    0x0dcf, 0x0dd1, 0x0dd8, 0x0ddf, 0x0df2, 0x0df3,
    0x0f3e, 0x0f3f, 0x0f7f, 0x0f7f, 0x102b, 0x102c,
    0x1031, 0x1031, 0x1038, 0x1038, 0x103b, 0x103c,
    0x1056, 0x1057, 0x1062, 0x1064, 0x1067, 0x106d,
    0x1083, 0x1084, 0x1087, 0x108c, 0x108f, 0x108f,
    0x109a, 0x109c, 0x1715, 0x1715, 0x1734, 0x1734,
    0x17b6, 0x17b6, 0x17be, 0x17c5, 0x17c7, 0x17c8,
    0x1923, 0x1926, 0x1929, 0x192b, 0x1930, 0x1931,
    0x1933, 0x1938, 0x1a19, 0x1a1a, 0x1a55, 0x1a55,
    0x1a57, 0x1a57, 0x1a61, 0x1a61, 0x1a63, 0x1a64,
    0x1a6d, 0x1a72, 0x1b04, 0x1b04, 0x1b35, 0x1b35,
    0x1b3b, 0x1b3b, 0x1b3d, 0x1b41, 0x1b43, 0x1b44,
    0x1b82, 0x1b82, 0x1ba1, 0x1ba1, 0x1ba6, 0x1ba7,
    0x1baa, 0x1baa, 0x1be7, 0x1be7, 0x1bea, 0x1bec,
    0x1bee, 0x1bee, 0x1bf2, 0x1bf3, 0x1c24, 0x1c2b,
    0x1c34, 0x1c35, 0x1ce1, 0x1ce1, 0x1cf7, 0x1cf7,
    0x302e, 0x302f, 0xa823, 0xa824, 0xa827, 0xa827,
    0xa880, 0xa881, 0xa8b4, 0xa8c3, 0xa952, 0xa953,
    0xa983, 0xa983, 0xa9b4, 0xa9b5, 0xa9ba, 0xa9bb,
    0xa9be, 0xa9c0, 0xaa2f, 0xaa30, 0xaa33, 0xaa34,
    0xaa4d, 0xaa4d, 0xaa7b, 0xaa7b, 0xaa7d, 0xaa7d,
    0xaaeb, 0xaaeb, 0xaaee, 0xaaef, 0xaaf5, 0xaaf5,
    0xabe3, 0xabe4, 0xabe6, 0xabe7, 0xabe9, 0xabea,
    0xabec, 0xabec,
]

"""
    _inRanges(x::UInt32, ranges::Vector{UInt32})

Test membership in a sorted, flat vector of inclusive codepoint intervals.
"""
function _inRanges(x::UInt32, ranges::Vector{UInt32})
    lo = 1
    hi = length(ranges) ÷ 2
    while lo <= hi
        mid = lo + (hi - lo) ÷ 2
        rlo = ranges[2 * mid - 1]
        rhi = ranges[2 * mid]
        if x < rlo
            hi = mid - 1
        elseif x > rhi
            lo = mid + 1
        else
            return true
        end
    end
    return false
end

"""
    _CLUSTER_EXTEND32

Extend table expanded to the lookup's UInt32 element type.
"""
const _CLUSTER_EXTEND32 = UInt32[x for x in _CLUSTER_EXTEND]
"""
    _CLUSTER_MC32

Spacing combining mark table expanded to the lookup's UInt32 element type.
"""
const _CLUSTER_MC32 = UInt32[x for x in _CLUSTER_MC]

"""
    _isCC(cp::UInt32)

Return whether the codepoint is in the bundled C0 or C1 control range.
"""
function _isCC(cp::UInt32)
    return cp <= UInt32(0x1f) || (UInt32(0x7f) <= cp <= UInt32(0x9f))
end

"""
    _isExtendOrMc(cp::UInt32)

Check the legacy Grapheme_Extend and spacing combining mark tables.
"""
function _isExtendOrMc(cp::UInt32)
    return _inRanges(cp, _CLUSTER_EXTEND32) || _inRanges(cp, _CLUSTER_MC32)
end

"""
    _hangulClass(cp::UInt32)

Return the legacy class for a leading, vowel or trailing Jamo as 1, 2 or 3. Use 4 for a precomposed syllable and 0 for all other codepoints.
"""
function _hangulClass(cp::UInt32)
    if UInt32(0x1100) <= cp <= UInt32(0x115f)
        return 1
    end
    if UInt32(0x1160) <= cp <= UInt32(0x11a7)
        return 2
    end
    if UInt32(0x11a8) <= cp <= UInt32(0x11ff)
        return 3
    end
    if UInt32(0xac00) <= cp <= UInt32(0xd7a3)
        return 4
    end
    return 0
end

"""
    _hangulNoBreak(a::UInt32, b::UInt32)

Check adjacent Hangul classes in the legacy pairwise boundary approximation.
"""
function _hangulNoBreak(a::UInt32, b::UInt32)
    ca = _hangulClass(a)
    cb = _hangulClass(b)
    return (ca == 1 || ca == 4) && (cb == 2 || cb == 3) ||
        (ca == 1 && cb == 1) ||
        (ca == 2 && cb == 3)
end

"""
    _canBreakCluster(a::UInt32, b::UInt32)

Return the legacy pairwise boundary result for adjacent codepoints, including controls, combining marks, joiners and Hangul. Paragraph layout uses full graphemes from Julia.
"""
function _canBreakCluster(a::UInt32, b::UInt32)
    if _isCC(a) && _isCC(b)
        return false
    end
    if _isExtendOrMc(b)
        return false
    end
    if a == UInt32(0x200d)
        return false
    end
    if _hangulNoBreak(a, b)
        return false
    end
    return true
end

"""
    _clustersInSpan(spanIdx::Int, text::String)

Return one cluster per Julia grapheme, indexed by one-based codepoint offsets within the supplied source span.
"""
function _clustersInSpan(spanIdx::Int, text::String)
    out = Vector{Cluster}()
    start = 1
    for grapheme in Base.Unicode.graphemes(text)
        stop = start + length(grapheme)
        push!(out, Cluster(spanIdx, start, stop))
        start = stop
    end
    return out
end

"""
    _clusters(spans)

Collect source graphemes across spans in source order while retaining each span-local range.
"""
function _clusters(spans)
    out = Vector{Cluster}()
    for (s, span) in enumerate(spans)
        append!(out, _clustersInSpan(s, span.text))
    end
    return out
end

"""
    _charStarts(text::String)

Return the one-based UTF-8 byte starts for valid text and a final sentinel one byte past its end.
"""
function _charStarts(text::String)
    bytes = Vector{UInt8}(text)
    starts = Vector{Int}(undef, length(text) + 1)
    k = 1
    for i in 1:length(bytes)
        b = bytes[i]
        if b < UInt8(0x80) || b > UInt8(0xbf)
            starts[k] = i
            k += 1
        end
    end
    starts[length(text) + 1] = length(bytes) + 1
    return starts
end

# ---------- layout ----------

"""
    _layoutSpans(p::Paragraph)

Copy each span's font settings and apply the paragraph's line height when it supplies an explicit pixel value.
"""
function _layoutSpans(p::Paragraph)
    spans = Vector{Span}(undef, length(p.spans))
    for (i, s) in enumerate(p.spans)
        f = copy(s.font)
        if p.lineHeight >= 0
            f.lineHeight = p.lineHeight
        end
        spans[i] = Span(s.text, f)
    end
    return spans
end

"""
    _lineBoxOfFont(f::Font)

Return the baseline offset and remaining height of the font's line box in pixels.
"""
function _lineBoxOfFont(f::Font)
    offset = Float32(roundHalfAway((ascent(f.typeface) +
        lineGap(f) / Float32(2)) * scale(f)))
    lh = f.lineHeight >= 0 ? f.lineHeight : defaultLineHeight(f)
    return offset, lh - offset
end

include("../text/paragraph_api.jl")
