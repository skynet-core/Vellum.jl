using TOML
isdefined(@__MODULE__,:profile_revision) || include("../report_html.jl")

"""Bind a text report to its input corpus, fonts and exact emitted files."""
function text_evidence(path,files;configuration,details=Dict{String,Any}())
    root = pkgdir(Vellum)
    corpus = "test/fixtures/text/corpus.jl"
    metadata = Dict("revision"=>profile_revision(),"julia"=>string(VERSION),
        "os"=>string(Sys.KERNEL),"arch"=>string(Sys.ARCH),"configuration"=>configuration,
        "case_count"=>length(TEXT_CASES),"source_sha256"=>Dict(corpus=>bytes2hex(sha256(read(joinpath(root,corpus))))),
        "fixture_sha256"=>Dict(string(name)=>font.sha for (name,font) in pairs(TEXT_FONTS)),
        "artifact_sha256"=>Dict(basename(file)=>bytes2hex(sha256(read(file))) for file in files))
    merge!(metadata,details)
    write(path,sprint(io->TOML.print(io,metadata;sorted=true)))
end
