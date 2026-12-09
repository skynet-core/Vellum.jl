using Test, Vellum, FreeType2_jll

"""
    freetype_layouts()

List the C records and members that Vellum reads or passes to FreeType.
The face record uses a prefix ending at the borrowed glyph slot.
"""
function freetype_layouts()
    fit = Vellum.GridFitting
    return (
        (fit.Vec,"FT_Vector",(:x,:y)),
        (fit.Generic,"FT_Generic",(:data,:finalizer)),
        (fit.BBox,"FT_BBox",(:xMin,:yMin,:xMax,:yMax)),
        (fit.FacePrefix,"FT_FaceRec",(:num_faces,:face_index,:face_flags,:style_flags,:num_glyphs,
            :family_name,:style_name,:num_fixed_sizes,:available_sizes,:num_charmaps,:charmaps,:generic,
            :bbox,:units_per_EM,:ascender,:descender,:height,:max_advance_width,:max_advance_height,
            :underline_position,:underline_thickness,:glyph)),
        (fit.GlyphRec,"FT_GlyphRec",(:library,:clazz,:format,:advance)),
        (fit.Outline,"FT_Outline",(:n_contours,:n_points,:points,:tags,:contours,:flags)),
        (fit.OutlineGlyph,"FT_OutlineGlyphRec",(:root,:outline)),
        (fit.OutlineFuncs,"FT_Outline_Funcs",(:move_to,:line_to,:conic_to,:cubic_to,:shift,:delta)),
        (fit.LCDNativeBitmap,"FT_Bitmap",(:rows,:width,:pitch,:buffer,:num_grays,:pixel_mode,:palette_mode,:palette)),
        (fit.LCDNativeGlyph,"FT_BitmapGlyphRec",(:root,:left,:top,:bitmap)),
    )
end

"""
    write_layout_probe(io, layouts)

Emit a C program that prints native alignment, byte size and member offsets and sizes.
"""
function write_layout_probe(io,layouts)
    println(io,"""
        #include <stddef.h>
        #include <stdio.h>
        #include <ft2build.h>
        #include FT_FREETYPE_H
        #include FT_GLYPH_H
        #define MEMBER_SIZE(T, M) sizeof(((T *)0)->M)
        int main(void) {
        """)
    for (_,cname,members) in layouts
        bytes = cname == "FT_FaceRec" ? "offsetof($cname, glyph) + MEMBER_SIZE($cname, glyph)" : "sizeof($cname)"
        println(io,"printf(\"%zu %zu\\n\", _Alignof($cname), $bytes);")
        for member in members
            println(io,"printf(\"%zu %zu\\n\", offsetof($cname, $member), MEMBER_SIZE($cname, $member));")
        end
    end
    println(io,"return 0;\n}")
end

"""
    check_freetype_layout(compiler)

Compile and run the probe against the exact bundled FreeType headers on this ABI.
Compare every reported layout property with the corresponding Julia record.
"""
function check_freetype_layout(compiler)
    layouts = freetype_layouts()
    headers = joinpath(FreeType2_jll.artifact_dir,"include","freetype2")
    @info "FreeType layout probe" version=Base.pkgversion(FreeType2_jll) kernel=Sys.KERNEL arch=Sys.ARCH julia=VERSION
    mktempdir() do dir
        source,program = joinpath(dir,"layout.c"),joinpath(dir,Sys.iswindows() ? "layout.exe" : "layout")
        open(io -> write_layout_probe(io,layouts),source,"w")
        run(`$compiler -std=c11 -I $headers -o $program $source`)
        native = Iterators.Stateful(eachsplit(chomp(read(`$program`,String)),'\n'))
        @testset "FreeType C layouts" begin
            for (jtype,cname,members) in layouts
                @testset "$cname" begin
                    @test parse.(Int,split(popfirst!(native))) == [Base.datatype_alignment(jtype),sizeof(jtype)]
                    @test fieldcount(jtype) == length(members)
                    for i in eachindex(members)
                        @test parse.(Int,split(popfirst!(native))) == [fieldoffset(jtype,i),sizeof(fieldtype(jtype,i))]
                    end
                end
            end
            @test isempty(native)
        end
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    check_freetype_layout(Cmd(Base.shell_split(get(ENV,"CC","cc"))))
end
