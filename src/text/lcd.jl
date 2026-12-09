"""FreeType's native bitmap format tag, `bits`."""
const BITMAP_FORMAT = UInt32(0x62697473)
"""FreeType glyph bounds rounded outward to whole pixels."""
const BBOX_PIXELS = Cuint(3)
"""FreeType render mode for horizontally ordered subpixels."""
const RENDER_LCD = Cint(3)
"""FreeType render mode for vertically ordered subpixels."""
const RENDER_LCD_V = Cint(4)
"""FreeType bitmap pixel mode for horizontally ordered subpixels."""
const PIXEL_LCD = UInt8(5)
"""FreeType bitmap pixel mode for vertically ordered subpixels."""
const PIXEL_LCD_V = UInt8(6)
"""Physical RGB byte positions for supported horizontal and vertical stripe orders."""
const LCD_GEOMETRIES = (:rgb, :bgr, :vrgb, :vbgr)
"""Maximum number of LCD samples admitted during one composition."""
const MAX_LCD_SAMPLES = 64*1024*1024

"""Borrowed FreeType `FT_Bitmap` rows and pitch, with byte samples in LCD mode."""
struct LCDNativeBitmap
    """Number of stored rows, including vertical subdivisions."""
    rows::Cuint
    """Number of stored samples per row, including horizontal subdivisions."""
    width::Cuint
    """Byte distance between rows."""
    pitch::Cint
    """Borrowed first byte, owned by the native glyph."""
    buffer::Ptr{UInt8}
    """Number of distinct coverage values in the bitmap."""
    gray_levels::Cushort
    """Identifies horizontal or vertical subpixel layout."""
    pixel_mode::UInt8
    """Reserved palette format byte, included for the native ABI."""
    palette_mode::UInt8
    """Reserved palette pointer, included for the native ABI."""
    palette::Ptr{Cvoid}
end

"""FreeType `FT_BitmapGlyphRec` with integer-pixel bearings from the glyph origin."""
struct LCDNativeGlyph
    """FreeType glyph header with bitmap format."""
    root::GlyphRec
    """Horizontal bitmap bearing in whole pixels."""
    left::Cint
    """Vertical bitmap bearing in whole pixels, positive upwards."""
    top::Cint
    """Subpixel coverage data owned by the glyph."""
    bitmap::LCDNativeBitmap
end

"""Split a physical origin into whole pixels and a 26.6 offset within its pixel."""
function lcd_origin(pos)
    n = pos*SUBPIXELS
    isfinite(n) && abs(n) <= typemax(Int)÷2 || throw(ArgumentError("invalid physical glyph origin"))
    return fldmod(round(Int,n),SUBPIXELS)
end

"""Blend one LCD coverage sample in linear light and quantize the opaque sRGB result."""
function blend_lcd_channel(background,foreground,coverage)
    iszero(coverage) && return background
    linear = Vellum.ImageStorage.decode_srgb(Float64(background)/255)
    result = Vellum.ImageStorage.encode_srgb(muladd(coverage,foreground-linear,linear))
    return round(UInt8,255*clamp(result,0,1))
end

"""Composite a validated bitmap with one color-channel coverage per display stripe."""
function composite_lcd_bitmap!(image,bitmap,origin,geometry,color,opacity,remaining)
    w,h,pitch = Int(bitmap.width),Int(bitmap.rows),Int(bitmap.pitch)
    (iszero(w) || iszero(h)) && return
    vertical = geometry in (:vrgb,:vbgr)
    reverse = geometry in (:bgr,:vbgr)
    bitmap.pixel_mode == (vertical ? PIXEL_LCD_V : PIXEL_LCD) && bitmap.gray_levels == 256 &&
        bitmap.buffer != C_NULL && w <= pitch && iszero(rem(vertical ? h : w,3)) ||
        throw(ArgumentError("unexpected FreeType LCD bitmap layout"))
    samples = Int128(pitch)*h
    samples <= remaining[] || throw(ArgumentError("LCD bitmap budget exceeded"))
    remaining[] -= Int(samples)
    width,height = vertical ? (w,h÷3) : (w÷3,h)
    left,top = origin
    for y in max(0,-top):min(height,image.height-top)-1
        for x in max(0,-left):min(width,image.width-left)-1
            pixel = 4*((top+y)*image.width+left+x)+1
            row,col,stride = vertical ? (3y,x,pitch) : (y,3x,1)
            offset = row*pitch+col+1
            for c in 0:2
                subpixel = reverse ? 2-c : c
                alpha = opacity*(unsafe_load(bitmap.buffer,offset+subpixel*stride)/255)
                image.data[pixel+c] = blend_lcd_channel(image.data[pixel+c],color[c+1],alpha)
            end
        end
    end
end

"""Rasterize one fitted outline, preserving the captured origin and bitmap bearings."""
function lcd_glyph!(image,slot,origin,geometry,color,opacity,remaining)
    return with_outline_glyph(slot) do glyph,outline
        iszero(outline[].points_count) && return
        bounds = Ref{BBox}()
        ccall((:FT_Glyph_Get_CBox,FT),Cvoid,(Ptr{Cvoid},Cuint,Ref{BBox}),glyph[],BBOX_PIXELS,bounds)
        bbox = bounds[]
        # Allow the fractional origin, the reconstruction filter and native row padding.
        width = Int128(bbox.xmax)-bbox.xmin+4
        height = Int128(bbox.ymax)-bbox.ymin+4
        4 <= width <= MAX_LCD_SAMPLES && 4 <= height <= MAX_LCD_SAMPLES &&
            3*(width+3)*height <= remaining[] || throw(ArgumentError("LCD bitmap budget exceeded"))

        (px,dx),(py,dy) = lcd_origin.(origin)
        delta = Ref(Vec(dx,-dy))
        mode = geometry in (:vrgb,:vbgr) ? RENDER_LCD_V : RENDER_LCD
        check(ccall((:FT_Glyph_To_Bitmap,FT),Cint,(Ref{Ptr{Cvoid}},Cint,Ref{Vec},UInt8),
            glyph,mode,delta,1),"FT_Glyph_To_Bitmap")
        glyph[] != C_NULL && unsafe_load(Ptr{GlyphRec}(glyph[])).format == BITMAP_FORMAT ||
            throw(ArgumentError("FreeType did not return a bitmap glyph"))
        record = unsafe_load(Ptr{LCDNativeGlyph}(glyph[]))
        composite_lcd_bitmap!(image,record.bitmap,(px+record.left,py-record.top),geometry,color,opacity,remaining)
    end
end

"""Compose solid captured text and neutral groups in scene order into the opaque destination."""
function lcd_nodes!(image,p,frame,nodes,scale,geometry,remaining,depth=0,offset=(0.0,0.0))
    depth <= 64 || throw(ArgumentError("group depth exceeded"))
    length(nodes) <= MAX_NODES-p.nodes || throw(ArgumentError("node budget exceeded"))
    for node in nodes
        p.nodes += 1
        p.nodes <= MAX_NODES || throw(ArgumentError("node budget exceeded"))
        op = node.operation
        if op isa Vellum.CompositeGroup
            op.opacity == 1 && op.blend === :source_over && op.effect === nothing && isempty(op.clips) ||
                throw(ArgumentError("LCD text requires unit-opacity source-over groups without effects or clips"))
            child_offset = (offset[1] + op.offset[1], offset[2] + op.offset[2])
            lcd_nodes!(image,p,frame,op.nodes,scale,geometry,remaining,depth+1,child_offset)
        elseif op isa Vellum.TextRun
            state = op.state
            fill = state.fill
            fill isa Vellum.Solid && isempty(state.clips) && state.blend === :source_over ||
                throw(ArgumentError("LCD text requires a solid source-over fill without a clip"))
            r,g,b,a = fill.color.channels
            color = fill.color.space === :srgb ? Vellum.ImageStorage.decode_srgb.((r,g,b)) : (r,g,b)
            tx,ty = (state.transform.coefficients[5] + offset[1], state.transform.coefficients[6] + offset[2]) .* scale
            visit_glyphs(p,frame,op,scale) do bytes,sx,sy,gid,ox,oy,xscale,yscale
                slot = load_glyph!(p,state.font,bytes,sx,sy,gid)
                origin = (muladd(xscale,ox,tx),muladd(yscale,oy,ty))
                lcd_glyph!(image,slot,origin,geometry,color,a*state.opacity,remaining)
            end
        else
            throw(ArgumentError("LCD overlay requires captured text operations"))
        end
    end
end

"""
    rasterize_lcd(frame::Frame, background::Image; geometry, hinting=TextHinting(mode=:light)) -> Image

Composite captured text into a new opaque sRGB image with the dimensions of
`background`. Specify the destination's physical stripe order as `:rgb`,
`:bgr`, `:vrgb`, or `:vbgr`. The first two specify left-to-right channel order
and the latter two specify top-to-bottom order. Display the
result at its native size and orientation on a matching display.

The text frame supports axis-aligned solid source-over runs and unit-opacity
groups without clips or effects. Rasterize other content as `background` before
the text overlay. Every background pixel must have alpha 255. FreeType rounds
glyph origins to 1/64 physical pixel, and Vellum blends the three coverage
channels separately in linear light. Supported on Linux amd64 and arm64, and FreeBSD amd64.
The source frame and background remain unmodified if admission or rendering fails.
"""
function rasterize_lcd(frame::Vellum.Frame, background::Vellum.Image;
                       geometry, hinting::TextHinting=TextHinting(mode=:light))
    geometry isa Symbol && geometry in LCD_GEOMETRIES ||
        throw(ArgumentError("expected :rgb, :bgr, :vrgb, or :vbgr geometry"))
    image = copy(background)
    all(==(0xff),@view image.data[4:4:end]) || throw(ArgumentError("LCD background must be opaque"))
    return with_preparation(frame,(background.width,background.height),hinting) do p,scale
        lcd_nodes!(image,p,frame,frame.nodes,scale,geometry,Ref(MAX_LCD_SAMPLES))
        return image
    end
end
