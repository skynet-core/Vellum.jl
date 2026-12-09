pushfirst!(LOAD_PATH, dirname(dirname(@__DIR__)))
using Vellum, SHA
include(joinpath(pkgdir(Vellum),"test","fixtures","text","corpus.jl"))
include("raster_fixtures.jl")

"""Compare opaque LCD text with the pinned native FreeType reference bytes."""
function check_lcd(output)
    font = comparison_fonts().liberation
    frame = drawing(size=(64,48)) do edit
        ref = resource!(edit,:font,FontData(font.family,font.bytes))
        configure!(edit;font=ref,font_size=24,fill=Solid(0,0,0,0.5))
        Vellum.capture_text!(edit,"H",(12.25,34.5))
    end
    background = Image(64,48)
    fill!(background,rgbx(255,255,255,255))
    report = IOBuffer()
    println(report,"geometry\texpected_sha256\tactual_sha256\tpassed")
    geometries = Symbol[]
    failures = 0
    reference = joinpath(RASTER_FIXTURES,"lcd-reference.sha256")
    for line in eachline(reference)
        expected,name = split(line)
        geometry = Symbol(name)
        push!(geometries,geometry)
        image = rasterize_lcd(frame,background;geometry)
        actual = bytes2hex(sha256(image.data))
        pass = actual == expected
        println(report,join((geometry,expected,actual,pass),'\t'))
        failures += !pass
    end
    geometries == [:rgb,:bgr,:vrgb,:vbgr] || error("missing LCD geometry reference")
    publish_report(report,output)
    text_evidence(splitext(output)[1]*".metadata.toml",(output,);configuration="opaque LCD text with four stripe orders",
        details=Dict("reference_sha256"=>bytes2hex(sha256(read(reference))),"reference_freetype"=>"2.15.0"))
    println("Measured ",length(geometries)," LCD geometries against the pinned native FreeType reference")
    println("Wrote ",output)
    iszero(failures) || error("$failures LCD reference comparisons failed")
end

if abspath(PROGRAM_FILE) == @__FILE__
    output = isempty(ARGS) ? joinpath(pkgdir(Vellum),"reports","text-qualification","lcd-gate.tsv") : abspath(only(ARGS))
    check_lcd(output)
end
