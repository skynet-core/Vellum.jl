using SHA

"""Font files for the text corpus, keyed by the face used in the glyph transcript."""
const TEXT_FONTS = (
    liberation=(file="../LiberationSans-Regular.ttf",family="Liberation Sans",
        sha="76d04c18ea243f426b7de1f3ad208e927008f961dc5945e5aad352d0dfde8ee8"),
    arabic=(file="NotoSansArabic-Regular.ttf",family="Noto Sans Arabic",
        sha="bdff3e5659d67e67def05b33f749683b9376ae819d65d3dd62ac4640b3aaef48"),
    hebrew=(file="NotoSansHebrew-Regular.ttf",family="Noto Sans Hebrew",
        sha="cdefaf8efd47045f6820928eba84db5bed7557539328952b5f828315485e02ee"),
    devanagari=(file="NotoSansDevanagari-Regular.ttf",family="Noto Sans Devanagari",
        sha="4e3c66638958c3e2ab5d37f47a8deb89fffeb7be9985c665a519bbc7ba762313"),
    cjk=(file="CJKFallbackSubset.ttf",family="M+1 Nerd Font",
        sha="28a3da4c200b98b8c6a248cf810623bfb0e2cd4faabb7d2361efb968dbb8e552"),
    variable=(file="AdwaitaSansVariableSubset.ttf",family="Adwaita Sans",
        sha="9da78822ca6eb48a7b411663c2c313266dea9264f34366bd1d45078c28df3cf3"),
    ligatures=(file="DejaVuSerifLigatureSubset.ttf",family="DejaVu Serif",
        sha="259ba7c9d072b38006a4cb2bdba05c3470a55acca718c7ce647a9e443eb8ad40"),
    emoji=(file="NotoColorEmojiSubset.ttf",family="Noto Color Emoji",
        sha="f11a4d951d857645346121f7947649a46e5cc26814ac70d84f451bf805252fb5"))

"""Record the shaping input and the raster geometry shared by all renderers."""
function comparison_case(id,text,size;faces=(:liberation,),direction=:ltr,script=:auto,
                         language="en",features=(),origin=(12.25,34.5),density=1,angle=0.0)
    return (;id,text,size,faces,direction,script,language,features,origin,density,angle)
end

const TEXT_EXTENT = (220,64)
const TEXT_INK = (39,105,189)
const TEXT_CASES = (
    comparison_case("kerning","AVATAR",9;script=:Latn,features=((:kern,1),)),
    comparison_case("kerning-disabled","AVATAR",9;script=:Latn,features=((:kern,0),)),
    comparison_case("combining-marks","x́ q̣",10;faces=(:variable,),script=:Latn),
    comparison_case("rotated-marks","x́ q̣",11;faces=(:variable,),script=:Latn,density=2,angle=-0.16),
    comparison_case("ligature","office ffi",12;faces=(:ligatures,),script=:Latn,features=((:liga,1),)),
    comparison_case("ligature-disabled","office ffi",12;faces=(:ligatures,),script=:Latn,features=((:liga,0),)),
    comparison_case("devanagari","नमस्ते क्षि",13;faces=(:devanagari,),script=:Deva,language="hi",density=2),
    comparison_case("devanagari-hindi","शाला",14;faces=(:devanagari,),script=:Deva,language="hi"),
    comparison_case("devanagari-marathi","शाला",14;faces=(:devanagari,),script=:Deva,language="mr"),
    comparison_case("arabic","سَلَام",14;faces=(:arabic,),direction=:rtl,script=:Arab,language="ar"),
    comparison_case("hebrew","שָׁלוֹם",14;faces=(:hebrew,),direction=:rtl,script=:Hebr,language="he"),
    comparison_case("cjk-fallback","AV 漢字かな",15;faces=(:liberation,:cjk),language="ja"),
    comparison_case("mixed-ltr","AV سَلَام שָׁלוֹם 42",16;faces=(:variable,:arabic,:hebrew),language="ar"),
    comparison_case("mixed-rtl","AV سَلَام שָׁלוֹם 42",16;faces=(:variable,:arabic,:hebrew),direction=:rtl,language="ar"))

"""Verify the exact bytes before giving any renderer a fixture face."""
function comparison_fonts()
    return map(TEXT_FONTS) do face
        file = normpath(joinpath(@__DIR__,face.file))
        bytes = read(file)
        bytes2hex(sha256(bytes)) == face.sha || error("text fixture hash mismatch for $file")
        (;face...,file,bytes)
    end
end

"""Capture one line and return its positioned glyphs in visual drawing order."""
function comparison_frame(case,fonts)
    origin = case.origin
    sine,cosine = sincos(case.angle)
    cx,cy = origin
    transform = Transform2D(cosine,sine,-sine,cosine,
        cx-cosine*cx+sine*cy,cy-sine*cx-cosine*cy)
    by_reference = Dict{ResourceRef,Symbol}()
    frame = drawing(size=TEXT_EXTENT) do edit
        refs = map(case.faces) do name
            face = fonts[name]
            ref = resource!(edit,:font,FontData(face.family,face.bytes))
            by_reference[ref] = name
            ref
        end
        configure!(edit;font=first(refs),font_size=case.size,fill=Solid((TEXT_INK./255)...),
            direction=case.direction,transform)
        Vellum.capture_text!(edit,case.text,origin;fallback_fonts=Base.tail(refs),case.language,
            case.script,case.features)
    end
    glyphs = [(face=by_reference[run.state.font],id=id,cluster=cluster,
               x=run.position[1]+x,y=run.position[2]+y)
              for node in only(frame.nodes).operation.nodes
              for run in (node.operation,) for (id,x,y,cluster) in run.glyphs]
    return frame,glyphs
end

"""Keep each glyph's exact state and source frame but remove the surrounding glyphs."""
function isolated_frames(frame)
    return (Frame(frame.schema_version,frame.canvas,frame.revision,frame.size,
        (Vellum.SemanticNode(node.id,node.revision,
            Vellum.TextRun(run.text,run.position,run.state,(glyph,),run.language,run.script,run.features)),),
        frame.resources)
        for node in only(frame.nodes).operation.nodes
        for run in (node.operation,) for glyph in run.glyphs)
end
