pushfirst!(LOAD_PATH,dirname(dirname(@__DIR__)))
using Vellum, Printf, SHA, Unicode
include(joinpath(pkgdir(Vellum),"test","fixtures","text","corpus.jl"))
include("metadata.jl")
include("shaping_reference.jl")

"""Maximum accepted difference in unhinted logical advances and offsets, in pixels."""
const SHAPING_TOLERANCE = 1/64

"""Collect logical advances, relative offsets and visual positions from Vellum's layout."""
function vellum_reference(case,fonts)
    parsed = map(name -> parseTtf(fonts[name].bytes),case.faces)
    face_names = IdDict(face.opentype=>name for (face,name) in zip(parsed,case.faces))
    font = newFont(withFallback(first(parsed),Vellum.Typeface[Base.tail(parsed)...]))
    font.size = case.size
    direction = case.direction === :rtl ? RightToLeft : LeftToRight
    lang = isempty(case.language) ? nothing : case.language
    script = case.script === :auto ? nothing : script_tag(case.script)
    starts = collect(eachindex(case.text))
    glyphs = ReferenceGlyph[]
    pen = 0.0
    try
        layout = layoutParagraph(newParagraph(case.text,font;dir=direction,language=lang,script,case.features))
        line = only(layout.shapedPos)
        for (slot,entry) in enumerate(line.pos)
            native = layout.shapedFonts[line.spans[slot]].typeface.opentype
            face = face_names[native]
            cluster = starts[layout.clusters[line.order[slot]].first]-1
            for (id,x,y,advance) in entry.glyphs
                push!(glyphs,ReferenceGlyph(face,id,cluster,advance,Float64(x)-pen,y,x,y))
                pen += advance
            end
        end
    finally
        foreach(face -> Vellum._hbRetireFont!(face.opentype),parsed)
    end
    _,captured = comparison_frame(case,fonts)
    length(captured) == length(glyphs) || error("capture changed the glyph count for $(case.id)")
    for (g,c) in zip(glyphs,captured)
        (g.face,g.id,g.cluster,g.x+case.origin[1],g.y+case.origin[2]) ==
            (c.face,c.id,c.cluster,c.x,c.y) || error("capture changed the positioned glyphs for $(case.id)")
    end
    return (;glyphs,width=pen)
end

"""Map each raw cluster byte to the start of its Unicode extended grapheme."""
function grapheme_starts(text)
    starts = Int[]
    offset = 0
    for cluster in graphemes(text)
        push!(starts,offset)
        offset += ncodeunits(cluster)
    end
    return starts
end

function normalized_cluster(text,starts,byte)
    0 <= byte < ncodeunits(text) && isvalid(text,byte+1) ||
        error("native glyph cluster $byte is outside a UTF-8 character boundary")
    return starts[searchsortedlast(starts,byte)]
end

"""Compare face and glyph order, grapheme clusters, advances, offsets and origins."""
function shaping_error(case,actual,reference)
    starts = grapheme_starts(case.text)
    key(g) = (g.face,g.id,normalized_cluster(case.text,starts,g.cluster))
    order = key.(actual.glyphs) == key.(reference.glyphs)
    scan(field) = maximum((abs(getproperty(a,field)-getproperty(b,field))
        for (a,b) in zip(actual.glyphs,reference.glyphs));init=0.0)
    advance = scan(:advance)
    offset = max(scan(:dx),scan(:dy))
    position = max(scan(:x),scan(:y))
    width = abs(actual.width-reference.width)
    pass = order && max(advance,offset,position,width) <= SHAPING_TOLERANCE
    return (;order,advance,offset,position,width,pass)
end

fixed(x) = @sprintf("%.9f",iszero(x) ? 0.0 : x)

"""Record raw cluster offsets as well as the grapheme-normalized comparison key."""
function write_glyphs(io,case,engine,reference)
    starts = grapheme_starts(case.text)
    for (index,glyph) in enumerate(reference.glyphs)
        cluster = normalized_cluster(case.text,starts,glyph.cluster)
        println(io,join((case.id,engine,index,glyph.face,glyph.id,glyph.cluster,cluster,
            fixed(glyph.advance),fixed(glyph.dx),fixed(glyph.dy),fixed(glyph.x),fixed(glyph.y)),'\t'))
    end
end

function write_runs(io,case,runs,fonts)
    features = join(("$tag=$value" for (tag,value) in case.features),',')
    for (index,run) in enumerate(runs)
        script = String(UInt8[(run.script>>shift)&0xff for shift in (24,16,8,0)])
        println(io,join((case.id,index,run.offset,run.size,run.face,fonts[run.face].sha,
            run.index,join(run.axes,','),case.direction,run.direction,case.language,run.language,
            script,features,case.size),'\t'))
    end
end

"""Write a complete shaping transcript and fail if any declared case exceeds the gate."""
function check_shaping(directory;verify_reference=false)
    mkpath(directory)
    fonts = comparison_fonts()
    glyphs,runs,summary = IOBuffer(),IOBuffer(),IOBuffer()
    pango_version = unsafe_string(ccall((:pango_version_string,libpango),Cstring,()))
    harfbuzz_version = unsafe_string(ccall((:hb_version_string,libharfbuzz),Cstring,()))
    println(glyphs,"# Pango ",pango_version," · HarfBuzz ",harfbuzz_version)
    println(glyphs,"case\tengine\tglyph_order\tface\tgid\tcluster_utf8\tgrapheme_utf8\tadvance\tdx\tdy\tx\ty")
    println(runs,"case\tvisual_run\tstart_utf8\tbytes\tface\tfont_sha256\tface_index\tnormalized_axes",
        "\tbase_dir\trun_dir\trequested_language\tpango_language\tscript\tfeatures\tfont_pixels")
    println(summary,"case\tcomparison\tvisual_order_and_clusters\tmax_advance_px\tmax_offset_px",
        "\tmax_position_px\twidth_px\tpass")
    passed = true
    for case in TEXT_CASES
        vellum = vellum_reference(case,fonts)
        pango = pango_reference(case,fonts)
        for run in pango.runs
            run.index == 0 && all(iszero,run.axes) || error("unexpected face or axis coordinates in $(case.id)")
            case.script === :auto || run.script == script_tag(case.script) ||
                error("Pango itemized $(case.id) with another script")
        end
        hb = harfbuzz_reference(case,fonts,pango.runs)
        hb_pango_lang = harfbuzz_reference(case,fonts,pango.runs;use_pango_language=true)
        write_runs(runs,case,pango.runs,fonts)
        for (engine,reference) in (("Vellum",vellum),("Pango",pango),("HarfBuzz",hb))
            write_glyphs(glyphs,case,engine,reference)
        end
        for (label,actual,reference) in (("Vellum/Pango",vellum,pango),("Vellum/HarfBuzz",vellum,hb),
                                        ("requested/Pango language",hb,hb_pango_lang))
            error_stats = shaping_error(case,actual,reference)
            passed &= error_stats.pass
            println(summary,join((case.id,label,error_stats.order,
                fixed(error_stats.advance),fixed(error_stats.offset),fixed(error_stats.position),
                fixed(error_stats.width),error_stats.pass),'\t'))
        end
    end
    glyph_report = String(take!(glyphs))
    run_report = String(take!(runs))
    native_glyphs = join(filter(line -> !occursin("\tVellum\t",line),split(glyph_report,'\n')),'\n')
    references = ("shaping-reference-glyphs.tsv"=>native_glyphs,"shaping-runs.tsv"=>run_report)
    reports = ("shaping-glyphs.tsv"=>glyph_report,"shaping-summary.tsv"=>take!(summary),references...)
    for (file,contents) in reports
        write(joinpath(directory,file),contents)
    end
    fingerprints = join((bytes2hex(sha256(contents))*"  "*file*"\n" for (file,contents) in references))
    write(joinpath(directory,"shaping-reference.sha256"),fingerprints)
    files = [joinpath(directory,name) for name in (first.(reports)...,"shaping-reference.sha256")]
    text_evidence(joinpath(directory,"shaping.metadata.toml"),files;configuration="unhinted shaping",
        details=Dict("pango"=>pango_version,"harfbuzz"=>harfbuzz_version,"units"=>"logical pixels",
            "tolerance_px"=>SHAPING_TOLERANCE))
    if verify_reference
        fixture = joinpath(pkgdir(Vellum),"test","fixtures","text","shaping-reference.sha256")
        read(fixture,String) == fingerprints || error("native shaping transcript differs from the pinned reference")
    end
    println("Wrote shaping results to ",directory)
    passed || error("shaping differs from the references, see shaping-summary.tsv")
end

if abspath(PROGRAM_FILE) == @__FILE__
    verify_reference = !isempty(ARGS) && first(ARGS) == "--check"
    arguments = verify_reference ? ARGS[2:end] : ARGS
    output = isempty(arguments) ? joinpath(pkgdir(Vellum),"reports","text-qualification") : abspath(only(arguments))
    check_shaping(output;verify_reference)
end
