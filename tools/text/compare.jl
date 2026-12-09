using Cairo_jll: libcairo
using Fontconfig_jll: libfontconfig
import Skia

pushfirst!(LOAD_PATH, dirname(dirname(@__DIR__)))
using Vellum, Base64, SHA
include(joinpath(pkgdir(Vellum),"test","fixtures","text","corpus.jl"))
include("raster_fixtures.jl")

"""Glyph ID and baseline position in the layout expected by cairo_show_glyphs."""
struct CairoGlyph
    index::Culong
    x::Cdouble
    y::Cdouble
end

"""Fail with the API name when a renderer cannot allocate a handle."""
checked(pointer,name) = pointer == C_NULL ? error("$name returned null") : pointer

"""Open the exact face from each fixture and release the references after use."""
function with_reference_faces(callback,fonts)
    cairo_faces = Dict{Symbol,Ptr{Cvoid}}()
    skia_faces = Dict{Symbol,Ptr{Cvoid}}()
    manager = checked(Skia.sk_fontmgr_ref_default(),"Skia font manager")
    try
        for name in unique(name for case in TEXT_CASES for name in case.faces)
            font = fonts[name]
            pattern = checked(ccall((:FcFreeTypeQuery,libfontconfig),Ptr{Cvoid},
                (Cstring,Cuint,Ptr{Cvoid},Ref{Cint}),font.file,0,C_NULL,Ref{Cint}(0)),"FcFreeTypeQuery")
            try
                face = checked(ccall((:cairo_ft_font_face_create_for_pattern,libcairo),Ptr{Cvoid},
                    (Ptr{Cvoid},),pattern),"Cairo font face")
                cairo_faces[name] = face
                ccall((:cairo_font_face_status,libcairo),Cint,(Ptr{Cvoid},),face) == 0 ||
                    error("Cairo could not open $(font.file)")
            finally
                ccall((:FcPatternDestroy,libfontconfig),Cvoid,(Ptr{Cvoid},),pattern)
            end
            data = checked(Skia.sk_data_new_with_copy(font.bytes,Csize_t(length(font.bytes))),"Skia font bytes")
            try
                skia_faces[name] = checked(Skia.sk_fontmgr_create_from_data(manager,data,Cint(0)),"Skia typeface")
            finally
                Skia.sk_data_unref(data)
            end
        end
        return callback((;cairo=cairo_faces,skia=skia_faces))
    finally
        for face in values(cairo_faces)
            ccall((:cairo_font_face_destroy,libcairo),Cvoid,(Ptr{Cvoid},),face)
        end
        foreach(Skia.sk_typeface_unref,values(skia_faces))
    end
end

"""Preserve paint order while grouping adjacent glyphs that share a face."""
function glyph_runs(glyphs)
    runs = UnitRange{Int}[]
    start = 1
    for i in 2:length(glyphs)
        glyphs[i].face == glyphs[start].face && continue
        push!(runs,start:i-1)
        start = i
    end
    isempty(glyphs) || push!(runs,start:length(glyphs))
    return runs
end

"""Draw the supplied glyphs on a transparent Cairo surface with grayscale antialiasing."""
function cairo_image(faces,case,glyphs,width,height;batch=true)
    stride = ccall((:cairo_format_stride_for_width,libcairo),Cint,(Cint,Cint),0,width)
    stride >= 4width && stride % 4 == 0 || error("invalid Cairo ARGB32 stride")
    words = zeros(UInt32,(stride ÷ 4)*height)
    GC.@preserve words begin
        surface = checked(ccall((:cairo_image_surface_create_for_data,libcairo),Ptr{Cvoid},
            (Ptr{UInt8},Cint,Cint,Cint,Cint),pointer(words),0,width,height,stride),"Cairo image surface")
        cr = options = C_NULL
        try
            cr = checked(ccall((:cairo_create,libcairo),Ptr{Cvoid},(Ptr{Cvoid},),surface),"Cairo context")
            options = checked(ccall((:cairo_font_options_create,libcairo),Ptr{Cvoid},()),"Cairo font options")
            ccall((:cairo_font_options_set_antialias,libcairo),Cvoid,(Ptr{Cvoid},Cint),options,2)
            ccall((:cairo_font_options_set_hint_style,libcairo),Cvoid,(Ptr{Cvoid},Cint),options,1)
            ccall((:cairo_font_options_set_hint_metrics,libcairo),Cvoid,(Ptr{Cvoid},Cint),options,1)
            ccall((:cairo_set_font_options,libcairo),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),cr,options)
            ccall((:cairo_scale,libcairo),Cvoid,(Ptr{Cvoid},Cdouble,Cdouble),cr,case.density,case.density)
            x,y = case.origin
            ccall((:cairo_translate,libcairo),Cvoid,(Ptr{Cvoid},Cdouble,Cdouble),cr,x,y)
            ccall((:cairo_rotate,libcairo),Cvoid,(Ptr{Cvoid},Cdouble),cr,case.angle)
            ccall((:cairo_translate,libcairo),Cvoid,(Ptr{Cvoid},Cdouble,Cdouble),cr,-x,-y)
            red,green,blue = TEXT_INK ./ 255
            ccall((:cairo_set_source_rgb,libcairo),Cvoid,(Ptr{Cvoid},Cdouble,Cdouble,Cdouble),cr,red,green,blue)
            runs = batch ? glyph_runs(glyphs) : (i:i for i in eachindex(glyphs))
            for run in runs
                face = faces[glyphs[first(run)].face]
                native = [CairoGlyph(glyph.id,glyph.x,glyph.y) for glyph in @view glyphs[run]]
                ccall((:cairo_set_font_face,libcairo),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),cr,face)
                ccall((:cairo_set_font_size,libcairo),Cvoid,(Ptr{Cvoid},Cdouble),cr,case.size)
                ccall((:cairo_show_glyphs,libcairo),Cvoid,(Ptr{Cvoid},Ptr{CairoGlyph},Cint),cr,native,length(native))
            end
            ccall((:cairo_surface_flush,libcairo),Cvoid,(Ptr{Cvoid},),surface)
            ccall((:cairo_status,libcairo),Cint,(Ptr{Cvoid},),cr) == 0 || error("Cairo glyph drawing failed")
            ccall((:cairo_surface_status,libcairo),Cint,(Ptr{Cvoid},),surface) == 0 || error("Cairo image surface failed")
        finally
            cr == C_NULL || ccall((:cairo_destroy,libcairo),Cvoid,(Ptr{Cvoid},),cr)
            ccall((:cairo_surface_destroy,libcairo),Cvoid,(Ptr{Cvoid},),surface)
            options == C_NULL || ccall((:cairo_font_options_destroy,libcairo),Cvoid,(Ptr{Cvoid},),options)
        end
    end
    image = Image(width,height)
    # The native integer order is ARGB regardless of host memory byte order.
    for y in 1:height, x in 1:width
        value = words[(y-1)*(stride÷4)+x]
        image[y,x] = rgbx(Int((value>>16)&0xff),Int((value>>8)&0xff),Int(value&0xff),Int(value>>24))
    end
    return image
end

"""Draw the identical positions into a transparent premultiplied Skia surface."""
function skia_image(faces,case,glyphs,width,height)
    image = Image(width,height)
    pixels = image.data
    info = Ref(Skia.sk_image_info_t(C_NULL,Skia.SK_COLOR_TYPE_RGBA_8888,Skia.SK_ALPHA_TYPE_PREMUL,width,height))
    GC.@preserve pixels begin
        surface = checked(Skia.sk_surface_make_raster_direct(info,pixels,Csize_t(4width),C_NULL),"Skia surface")
        paint = C_NULL
        try
            canvas = checked(Skia.sk_surface_get_canvas(surface),"Skia canvas")
            paint = checked(Skia.sk_paint_new(),"Skia paint")
            r,g,b = UInt32.(TEXT_INK)
            Skia.sk_paint_set_color(paint,0xff000000|(r<<16)|(g<<8)|b)
            factor = Float32(case.density)
            Skia.sk_canvas_scale(canvas,factor,factor)
            x,y = Float32.(case.origin)
            Skia.sk_canvas_translate(canvas,x,y)
            Skia.sk_canvas_rotate_radians(canvas,Float32(case.angle))
            Skia.sk_canvas_translate(canvas,-x,-y)
            for run in glyph_runs(glyphs)
                face = faces[glyphs[first(run)].face]
                font = checked(Skia.sk_font_new_with_values(face,Float32(case.size),1f0,0f0),"Skia font")
                try
                    Skia.sk_font_set_hinting(font,Skia.SK_FONT_HINTING_NONE)
                    Skia.sk_font_set_subpixel(font,true)
                    for glyph in @view glyphs[run]
                        Skia.sk_canvas_draw_simple_text(canvas,Ref(UInt16(glyph.id)),Csize_t(2),
                            Skia.SK_TEXT_ENCODING_GLYPH_ID,Float32(glyph.x),Float32(glyph.y),font,paint)
                    end
                finally
                    Skia.sk_font_delete(font)
                end
            end
        finally
            paint == C_NULL || Skia.sk_paint_delete(paint)
            Skia.sk_surface_unref(surface)
        end
    end
    return image
end

"""Compute the inclusive, zero-based bounds of nonzero alpha in an image."""
function ink_bounds(image)
    left,top,right,bottom = image.width,image.height,-1,-1
    for y in 0:image.height-1, x in 0:image.width-1
        iszero(image.data[4*(y*image.width+x)+4]) && continue
        left,top = min(left,x),min(top,y)
        right,bottom = max(right,x),max(bottom,y)
    end
    return right < 0 ? "empty" : join((left,top,right,bottom),',')
end

"""Encode an alpha difference with white matching pixels and dark high-error pixels."""
function alpha_difference(image,reference)
    result = Image(image.width,image.height)
    for (i,channel) in enumerate(4:4:length(image.data))
        level = 255-abs(Int(image.data[channel])-Int(reference.data[channel]))
        result[i] = rgbx(level,level,level,255)
    end
    return result
end

png_uri(image) = "data:image/png;base64," * base64encode(encode_png(image))

"""Supply the same face, glyph IDs, positions, transform and ink to the three rasterizers."""
function comparison_images(frame,case,glyphs,faces,cpu)
    width,height = TEXT_EXTENT .* case.density
    return (Vellum=rasterize(frame;backend=cpu,size=(width,height)),
        Cairo=cairo_image(faces.cairo,case,glyphs,width,height),
        Skia=skia_image(faces.skia,case,glyphs,width,height))
end

function render_comparison(html,tsv,case,fonts,faces,cpu)
    frame,glyphs = comparison_frame(case,fonts)
    images = comparison_images(frame,case,glyphs,faces,cpu)
    println(html,"<section id='",case.id,"'><h2>",case.id,"</h2><p><bdi>",case.text,
        "</bdi> · ",case.size," px · ",case.density,"× density · ",case.angle,
        " rad · ",case.direction," · ",case.language," · ",case.script," · ",case.features,"</p><table>")
    for (name,image) in pairs(images)
        bounds = ink_bounds(image)
        bounds == "empty" && error("$name produced a blank frame for $(case.id)")
        png = png_uri(image)
        println(html,"<tr><th>",name,"<br>",bounds,"</th><td><img src='",png,
            "'></td><td><img width='",2image.width,"' src='",png,"'></td></tr>")
    end
    println(html,"</table>")
    for engine in (:Cairo,:Skia)
        reference = images[engine]
        stats = raster_error(images.Vellum,reference)
        println(html,"<p>Vellum / ",engine," · mean alpha error ",stats.mean_alpha,
            " / 255 · peak ",stats.peak_alpha," · mean premultiplied RGB error ",stats.mean_rgb,
            " / 255</p><img width='",2reference.width,"' src='",
            png_uri(alpha_difference(images.Vellum,reference)),"'>")
        println(tsv,join((case.id,"frame",engine,"","","","","",ink_bounds(images.Vellum),
            ink_bounds(reference),values(stats)...,bytes2hex(sha256(images.Vellum.data)),
            bytes2hex(sha256(reference.data))),'\t'))
    end
    println(html,"<details><summary>Per-glyph errors</summary><table><thead><tr><th>Face</th><th>ID</th>",
        "<th>UTF-8 byte</th><th>Baseline x, y</th><th>Reference</th><th>Vellum bounds</th>",
        "<th>Reference bounds</th><th>Alpha mean, peak</th><th>RGB mean, peak</th></tr></thead><tbody>")
    for (i,(glyph,isolated)) in enumerate(zip(glyphs,isolated_frames(frame)))
        pair = comparison_images(isolated,case,[glyph],faces,cpu)
        bounds = ink_bounds(pair.Vellum)
        for engine in (:Cairo,:Skia)
            reference = pair[engine]
            other = ink_bounds(reference)
            stats = raster_error(pair.Vellum,reference)
            println(html,"<tr><td>",glyph.face,"</td><td>",glyph.id,"</td><td>",glyph.cluster,
                "</td><td>",round(glyph.x;digits=4),", ",round(glyph.y;digits=4),"</td><td>",engine,
                "</td><td>",bounds,"</td><td>",other,"</td><td>",stats.mean_alpha,", ",stats.peak_alpha,
                "</td><td>",stats.mean_rgb,", ",stats.peak_rgb,"</td></tr>")
            println(tsv,join((case.id,i,engine,glyph.face,glyph.id,glyph.cluster,glyph.x,glyph.y,bounds,
                other,values(stats)...,bytes2hex(sha256(pair.Vellum.data)),
                bytes2hex(sha256(reference.data))),'\t'))
        end
    end
    println(html,"</tbody></table></details></section>")
end

"""Measure how the reference backends respond to one vertically shifted baseline."""
function compare_baselines(html,fonts,faces,cpu)
    control = first(TEXT_CASES)
    x,y = control.origin
    baselines = floor(y) .+ (0,0.25,0.5,0.75,1)
    hashes = String[]
    println(html,"<h2>Fractional baseline control</h2><table><tr><th>Baseline y</th>",
        "<th>Cairo mean alpha error</th><th>Skia mean alpha error</th><th>Skia pixel hash</th></tr>")
    for baseline in baselines
        case = merge(control,(;origin=(x,baseline)))
        frame,glyphs = comparison_frame(case,fonts)
        images = comparison_images(frame,case,glyphs,faces,cpu)
        cairo = raster_error(images.Vellum,images.Cairo)
        skia = raster_error(images.Vellum,images.Skia)
        digest = bytes2hex(sha256(images.Skia.data))
        push!(hashes,digest)
        println(html,"<tr><td>",baseline,"</td><td>",cairo.mean_alpha,"</td><td>",skia.mean_alpha,
            "</td><td><code>",digest,"</code></td></tr>")
    end
    println(html,"</table>")
    if hashes[1] == hashes[2] && hashes[3] == hashes[4] == hashes[5] && hashes[2] != hashes[3]
        println(html,"<p>For this horizontal run, Skia returned identical pixels within each side of the",
            " half-pixel boundary. Its vertical baseline snaps to integer pixels in this configuration.",
            " The table measures the resulting differences without shifting the supplied positions.</p>")
    end
end

"""Measure whether Cairo batches overlapping glyphs differently from individual draws."""
function compare_cairo_batching(html,fonts,faces,cpu)
    case = only(filter(case -> case.id == "devanagari",TEXT_CASES))
    frame,glyphs = comparison_frame(case,fonts)
    images = comparison_images(frame,case,glyphs,faces,cpu)
    individual = cairo_image(faces.cairo,case,glyphs,images.Vellum.width,images.Vellum.height;batch=false)
    current = raster_error(images.Vellum,images.Cairo)
    separate = raster_error(images.Vellum,individual)
    compositing = raster_error(images.Cairo,individual)
    println(html,"<h2>Cairo glyph batching control</h2><p>Devanagari, 2× density.",
        " Cairo with one call per glyph differs from the batched run by a peak of ",
        compositing.peak_alpha," alpha levels. Compared with Vellum, the batched and individual Cairo",
        " paths have peak alpha errors of ",current.peak_alpha," and ",separate.peak_alpha,
        " respectively.</p>")
end

"""Check that a fixture outside the portable outline profile raises the expected error."""
function fixture_rejection(case,fonts,expected)
    try
        comparison_frame(case,fonts)
    catch exception
        exception isa ArgumentError && occursin(expected,sprint(showerror,exception)) || rethrow()
        return nothing
    end
    error("$(case.id) did not produce its expected text admission error")
end

"""Measure pinned text fixtures and write self-contained HTML and a numeric TSV."""
function compare_fonts(output)
    fonts = comparison_fonts()
    html,tsv = IOBuffer(),IOBuffer()
    cairo_version = unsafe_string(ccall((:cairo_version_string,libcairo),Cstring,()))
    println(html,"<!doctype html><meta charset=utf-8><title>Vellum glyph comparisons</title>",
        "<style>body{font:16px system-ui;margin:2rem}td,th{padding:.4rem;text-align:left}",
        "img{image-rendering:pixelated;background:#f3f4f6}code{font-size:.8rem}</style>",
        "<h1>Positioned glyph comparisons</h1><p>Cairo ",cairo_version," · Skia.jl ",pkgversion(Skia),
        " · Julia ",VERSION," · ",Sys.KERNEL," ",Sys.ARCH,
        "</p><p>Grayscale antialiasing over transparent RGBA8 at the supplied physical size.",
        " Reference glyph positions come from the recorded frame. The variable face uses its default axis coordinates.",
        " Bounds are inclusive and zero-based. Alpha and premultiplied RGB errors use the union of both ink masks.</p>",
        "<details><summary>Exact fixture faces</summary><ul>")
    for (name,face) in pairs(fonts)
        println(html,"<li>",name," · ",face.family," · face 0 · <code>",face.sha,"</code></li>")
    end
    println(html,"</ul></details>")
    println(tsv,"case\tglyph\treference\tface\tgid\tcluster_utf8\tx\ty\tvellum_bounds\treference_bounds",
        "\tink_pixels\tmean_alpha\tpeak_alpha\tmean_rgb\tpeak_rgb\tvellum_sha256\treference_sha256")
    cpu = CPUBackend.Renderer()
    with_reference_faces(fonts) do faces
        for case in TEXT_CASES
            render_comparison(html,tsv,case,fonts,faces,cpu)
        end
        compare_baselines(html,fonts,faces,cpu)
        compare_cairo_batching(html,fonts,faces,cpu)
    end
    fixture_rejection(comparison_case("missing-glyph","\U0010ffff",16;faces=(:liberation,:variable)),
        fonts,"No font in the fallback chain covers grapheme")
    fixture_rejection(comparison_case("bitmap-color","😀",16;faces=(:emoji,)),
        fonts,"Unsupported font glyph outlines")
    println(html,"<h2>Admission checks</h2><ul><li>U+10FFFF was rejected after the declared fallback chain.",
        "</li><li>The pinned bitmap color emoji was rejected because it has no supported outline table.</li></ul>")
    publish_report(tsv,splitext(output)[1]*".tsv")
    publish_report(html,output)
    text_evidence(splitext(output)[1]*".metadata.toml",(output,splitext(output)[1]*".tsv");
        configuration="unhinted grayscale on transparent RGBA8",details=Dict("cairo"=>cairo_version,
            "skia_jl"=>string(pkgversion(Skia)),"pixel_units"=>"physical pixels","error_units"=>"RGBA8 levels"))
    println("Wrote ",output," and ",splitext(output)[1]*".tsv")
end

if abspath(PROGRAM_FILE) == @__FILE__
    compare_fonts(isempty(ARGS) ? joinpath(pkgdir(Vellum),"reports","fonts.html") : abspath(only(ARGS)))
end
