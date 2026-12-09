using Cairo_jll: libcairo
using Fontconfig_jll: libfontconfig
using Glib_jll: libglib, libgobject
using HarfBuzz_jll: libharfbuzz
import Pango_jll

const libpango = Pango_jll.libpango
const libpangocairo = Pango_jll.libpangocairo
const libpangoft = Pango_jll.libpangoft

const PANGO_SCALE = 1024

"""A glyph in visual order. Clusters are zero-based UTF-8 byte offsets."""
struct ReferenceGlyph
    face::Symbol
    id::UInt32
    cluster::Int
    advance::Float64
    dx::Float64
    dy::Float64
    x::Float64
    y::Float64
end

"""Analysis fields at the public PangoItem ABI, including the selected font."""
struct PangoAnalysis
    shape_engine::Ptr{Cvoid}
    lang_engine::Ptr{Cvoid}
    font::Ptr{Cvoid}
    level::UInt8
    gravity::UInt8
    flags::UInt8
    script::UInt8
    language::Ptr{Cvoid}
    attributes::Ptr{Cvoid}
end

struct PangoItem
    offset::Cint
    length::Cint
    chars::Cint
    analysis::PangoAnalysis
end

struct PangoGlyphInfo
    glyph::UInt32
    width::Cint
    x_offset::Cint
    y_offset::Cint
    attributes::Cuint
end

struct PangoGlyphString
    count::Cint
    glyphs::Ptr{PangoGlyphInfo}
    clusters::Ptr{Cint}
    capacity::Cint
end

struct PangoGlyphItem
    item::Ptr{PangoItem}
    glyphs::Ptr{PangoGlyphString}
    y_offset::Cint
    start_x_offset::Cint
    end_x_offset::Cint
end

struct PangoRunLink
    run::Ptr{PangoGlyphItem}
    next::Ptr{Cvoid}
end

struct PangoLayoutLine
    layout::Ptr{Cvoid}
    start::Cint
    length::Cint
    visual_runs::Ptr{PangoRunLink}
    flags::Cuint
end

struct HBInfo
    id::UInt32
    mask::UInt32
    cluster::UInt32
    first_private::UInt32
    second_private::UInt32
end

struct HBPosition
    x_advance::Int32
    y_advance::Int32
    x_offset::Int32
    y_offset::Int32
    private::UInt32
end

struct HBFeature
    tag::UInt32
    value::UInt32
    start::UInt32
    stop::UInt32
end

"""Fail before accessing a missing native shape object."""
shape_handle(pointer,operation) = pointer != C_NULL ? pointer : error("$operation returned null")

"""Read the actual Fontconfig file used by Pango, without a family-name guess."""
function pango_font_file(font)
    pattern = shape_handle(ccall((:pango_fc_font_get_pattern,libpangoft),Ptr{Cvoid},(Ptr{Cvoid},),font),
        "pango_fc_font_get_pattern")
    result = Ref{Cstring}(C_NULL)
    ccall((:FcPatternGetString,libfontconfig),Cint,(Ptr{Cvoid},Cstring,Cint,Ref{Cstring}),
        pattern,"file",0,result) == 0 || error("Pango selected a font without a file")
    return realpath(unsafe_string(result[]))
end

"""Record the actual base face and normalized axis coordinates of a native font."""
function hb_font_identity(font)
    face = ccall((:hb_font_get_face,libharfbuzz),Ptr{Cvoid},(Ptr{Cvoid},),font)
    index = ccall((:hb_face_get_index,libharfbuzz),Cuint,(Ptr{Cvoid},),face)
    count = Ref{Cuint}(0)
    coords = ccall((:hb_font_get_var_coords_normalized,libharfbuzz),Ptr{Cint},
        (Ptr{Cvoid},Ref{Cuint}),font,count)
    return (index=Int(index & 0xffff),axes=Tuple(unsafe_load(coords,i) for i in 1:Int(count[])))
end

"""Extract native Pango runs from a single line in their visual order."""
function pango_glyphs(layout,case,files)
    count = ccall((:pango_layout_get_line_count,libpango),Cint,(Ptr{Cvoid},),layout)
    count == 1 || error("$(case.id) produced $count Pango lines")
    line = unsafe_load(shape_handle(ccall((:pango_layout_get_line_readonly,libpango),Ptr{PangoLayoutLine},
        (Ptr{Cvoid},Cint),layout,0),"pango_layout_get_line_readonly"))
    next = line.visual_runs
    glyphs = ReferenceGlyph[]
    runs = NamedTuple[]
    pen = 0
    while next != C_NULL
        link = unsafe_load(next)
        next = Ptr{PangoRunLink}(link.next)
        run = unsafe_load(link.run)
        item = unsafe_load(run.item)
        analysis = item.analysis
        native = unsafe_load(run.glyphs)
        font = analysis.font
        file = pango_font_file(font)
        face = get(files,file,nothing)
        face !== nothing || error("Pango selected a font outside the fixture set: $file")
        hb = shape_handle(ccall((:pango_font_get_hb_font,libpango),Ptr{Cvoid},(Ptr{Cvoid},),font),
            "pango_font_get_hb_font")
        identity = hb_font_identity(hb)
        language = unsafe_string(ccall((:pango_language_to_string,libpango),Cstring,(Ptr{Cvoid},),analysis.language))
        script = ccall((:g_unicode_script_to_iso15924,libglib),UInt32,(Cint,),analysis.script)
        direction = isodd(analysis.level) ? :rtl : :ltr
        push!(runs,(;face,offset=Int(item.offset),size=Int(item.length),script,language,direction,identity...))
        pen += run.start_x_offset
        for i in 1:native.count
            g = unsafe_load(native.glyphs,i)
            cluster = Int(item.offset)+Int(unsafe_load(native.clusters,i))
            advance = g.width/PANGO_SCALE
            dx,dy = g.x_offset/PANGO_SCALE,(g.y_offset-run.y_offset)/PANGO_SCALE
            push!(glyphs,ReferenceGlyph(face,g.glyph,cluster,advance,dx,dy,pen/PANGO_SCALE+dx,dy))
            pen += g.width
        end
        pen += run.end_x_offset
    end
    return (;glyphs,runs,width=pen/PANGO_SCALE)
end

"""Shape a case in a private Fontconfig map with only the declared fixture faces."""
function pango_reference(case,fonts)
    config = shape_handle(ccall((:FcConfigCreate,libfontconfig),Ptr{Cvoid},()),"FcConfigCreate")
    fontmap = context = layout = description = options = attributes = C_NULL
    try
        files = Dict{String,Symbol}()
        for name in case.faces
            file = realpath(fonts[name].file)
            ccall((:FcConfigAppFontAddFile,libfontconfig),Cint,(Ptr{Cvoid},Cstring),config,file) != 0 ||
                error("Fontconfig could not open $file")
            files[file] = name
        end
        fontmap = shape_handle(ccall((:pango_cairo_font_map_new_for_font_type,libpangocairo),Ptr{Cvoid},
            (Cint,),1),"pango_cairo_font_map_new_for_font_type")
        ccall((:pango_fc_font_map_set_config,libpangoft),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),fontmap,config)
        context = shape_handle(ccall((:pango_font_map_create_context,libpango),Ptr{Cvoid},
            (Ptr{Cvoid},),fontmap),"pango_font_map_create_context")
        options = shape_handle(ccall((:cairo_font_options_create,libcairo),Ptr{Cvoid},()),"cairo_font_options_create")
        ccall((:cairo_font_options_set_hint_style,libcairo),Cvoid,(Ptr{Cvoid},Cint),options,1)
        ccall((:cairo_font_options_set_hint_metrics,libcairo),Cvoid,(Ptr{Cvoid},Cint),options,1)
        ccall((:pango_cairo_context_set_font_options,libpangocairo),Cvoid,
            (Ptr{Cvoid},Ptr{Cvoid}),context,options)
        ccall((:pango_context_set_round_glyph_positions,libpango),Cvoid,(Ptr{Cvoid},Cint),context,0)
        ccall((:pango_context_set_base_dir,libpango),Cvoid,(Ptr{Cvoid},Cint),
            context,case.direction === :rtl ? 1 : 0)
        if !isempty(case.language)
            language = ccall((:pango_language_from_string,libpango),Ptr{Cvoid},(Cstring,),case.language)
            ccall((:pango_context_set_language,libpango),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),context,language)
        end
        layout = shape_handle(ccall((:pango_layout_new,libpango),Ptr{Cvoid},(Ptr{Cvoid},),context),"pango_layout_new")
        ccall((:pango_layout_set_auto_dir,libpango),Cvoid,(Ptr{Cvoid},Cint),layout,0)
        description = shape_handle(ccall((:pango_font_description_new,libpango),Ptr{Cvoid},()),
            "pango_font_description_new")
        family = join((fonts[name].family for name in case.faces),',')
        ccall((:pango_font_description_set_family,libpango),Cvoid,(Ptr{Cvoid},Cstring),description,family)
        ccall((:pango_font_description_set_absolute_size,libpango),Cvoid,(Ptr{Cvoid},Cdouble),
            description,case.size*PANGO_SCALE)
        ccall((:pango_layout_set_font_description,libpango),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),layout,description)
        if !isempty(case.features)
            feature_list = join(("$tag=$value" for (tag,value) in case.features),',')
            attributes = shape_handle(ccall((:pango_attr_list_new,libpango),Ptr{Cvoid},()),"pango_attr_list_new")
            attribute = shape_handle(ccall((:pango_attr_font_features_new,libpango),Ptr{Cvoid},(Cstring,),feature_list),
                "pango_attr_font_features_new")
            ccall((:pango_attr_list_insert,libpango),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),attributes,attribute)
            ccall((:pango_layout_set_attributes,libpango),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),layout,attributes)
        end
        ccall((:pango_layout_set_text,libpango),Cvoid,(Ptr{Cvoid},Cstring,Cint),
            layout,case.text,ncodeunits(case.text))
        return pango_glyphs(layout,case,files)
    finally
        attributes == C_NULL || ccall((:pango_attr_list_unref,libpango),Cvoid,(Ptr{Cvoid},),attributes)
        description == C_NULL || ccall((:pango_font_description_free,libpango),Cvoid,(Ptr{Cvoid},),description)
        for object in (layout,context,fontmap)
            object == C_NULL || ccall((:g_object_unref,libgobject),Cvoid,(Ptr{Cvoid},),object)
        end
        options == C_NULL || ccall((:cairo_font_options_destroy,libcairo),Cvoid,(Ptr{Cvoid},),options)
        ccall((:FcConfigDestroy,libfontconfig),Cvoid,(Ptr{Cvoid},),config)
    end
end

"""Convert a four-letter script or feature name to its OpenType tag."""
script_tag(name) = foldl((tag,byte)->(tag<<8)|UInt32(byte),codeunits(String(name));init=UInt32(0))

"""Shape a Pango item directly with HarfBuzz and use unhinted design-unit metrics."""
function harfbuzz_run!(glyphs,pen,run,case,file,language_tag)
    blob = shape_handle(ccall((:hb_blob_create_from_file_or_fail,libharfbuzz),Ptr{Cvoid},(Cstring,),file),
        "hb_blob_create_from_file_or_fail")
    face = font = buffer = C_NULL
    try
        face = shape_handle(ccall((:hb_face_create,libharfbuzz),Ptr{Cvoid},(Ptr{Cvoid},Cuint),blob,run.index),
            "hb_face_create")
        font = shape_handle(ccall((:hb_font_create,libharfbuzz),Ptr{Cvoid},(Ptr{Cvoid},),face),"hb_font_create")
        ccall((:hb_ot_font_set_funcs,libharfbuzz),Cvoid,(Ptr{Cvoid},),font)
        upem = ccall((:hb_face_get_upem,libharfbuzz),Cuint,(Ptr{Cvoid},),face)
        upem > 0 || error("zero HarfBuzz units per em")
        factor = case.size/upem
        identity = hb_font_identity(font)
        any(!iszero,identity.axes) && error("HarfBuzz did not select the default axis coordinates")
        buffer = shape_handle(ccall((:hb_buffer_create,libharfbuzz),Ptr{Cvoid},()),"hb_buffer_create")
        ccall((:hb_buffer_add_utf8,libharfbuzz),Cvoid,(Ptr{Cvoid},Cstring,Cint,Cuint,Cint),
            buffer,case.text,ncodeunits(case.text),run.offset,run.size)
        ccall((:hb_buffer_set_direction,libharfbuzz),Cvoid,(Ptr{Cvoid},UInt32),
            buffer,run.direction === :rtl ? 5 : 4)
        script = case.script === :auto ? run.script : script_tag(case.script)
        ccall((:hb_buffer_set_script,libharfbuzz),Cvoid,(Ptr{Cvoid},UInt32),buffer,script)
        language = ccall((:hb_language_from_string,libharfbuzz),Ptr{Cvoid},(Cstring,Cint),language_tag,-1)
        ccall((:hb_buffer_set_language,libharfbuzz),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),buffer,language)
        features = HBFeature[HBFeature(script_tag(tag),value,0,typemax(UInt32)) for (tag,value) in case.features]
        ccall((:hb_shape,libharfbuzz),Cvoid,(Ptr{Cvoid},Ptr{Cvoid},Ptr{HBFeature},Cuint),
            font,buffer,features,length(features))
        count = Ref{Cuint}(0)
        infos = ccall((:hb_buffer_get_glyph_infos,libharfbuzz),Ptr{HBInfo},(Ptr{Cvoid},Ref{Cuint}),buffer,count)
        metrics = ccall((:hb_buffer_get_glyph_positions,libharfbuzz),Ptr{HBPosition},
            (Ptr{Cvoid},Ref{Cuint}),buffer,count)
        for i in 1:Int(count[])
            info = unsafe_load(infos,i)
            g = unsafe_load(metrics,i)
            advance,dx,dy = g.x_advance*factor,g.x_offset*factor,-g.y_offset*factor
            push!(glyphs,ReferenceGlyph(run.face,info.id,info.cluster,advance,dx,dy,pen+dx,dy))
            pen += advance
        end
        return pen
    finally
        buffer == C_NULL || ccall((:hb_buffer_destroy,libharfbuzz),Cvoid,(Ptr{Cvoid},),buffer)
        font == C_NULL || ccall((:hb_font_destroy,libharfbuzz),Cvoid,(Ptr{Cvoid},),font)
        face == C_NULL || ccall((:hb_face_destroy,libharfbuzz),Cvoid,(Ptr{Cvoid},),face)
        ccall((:hb_blob_destroy,libharfbuzz),Cvoid,(Ptr{Cvoid},),blob)
    end
end

"""Shape the independently itemized visual runs from the pinned font files."""
function harfbuzz_reference(case,fonts,runs;use_pango_language=false)
    glyphs = ReferenceGlyph[]
    pen = 0.0
    for run in runs
        language = use_pango_language || isempty(case.language) ? run.language : case.language
        pen = harfbuzz_run!(glyphs,pen,run,case,fonts[run.face].file,language)
    end
    return (;glyphs,width=pen)
end
