using LibGit2, Tar, TOML
include("lessons.jl")

"""
    stage_wiki(destination; source_ref=nothing)

Prepare the guides, tutorial downloads and built HTML reference for the
skynet-core/Vellum.jl wiki in a fresh directory. Repository links use
`source_ref` or the checkout's commit. A source archive without Git
metadata uses the main branch unless a ref is supplied. Return the directory.
"""
function stage_wiki(destination;source_ref=nothing)
    root = dirname(@__DIR__)
    build = joinpath(@__DIR__,"build")
    isfile(joinpath(build,"index.html")) || error("build the HTML reference with docs/make.jl first")
    pages = joinpath(@__DIR__,"wiki")
    version = TOML.parsefile(joinpath(root,"Project.toml"))["version"]
    base = "https://github.com/skynet-core/Vellum.jl/wiki"
    raw = "https://raw.githubusercontent.com/wiki/skynet-core/Vellum.jl/assets"
    blob = "https://github.com/skynet-core/Vellum.jl/blob"
    if isnothing(source_ref) && ispath(joinpath(root,".git"))
        repo = LibGit2.GitRepo(root)
        try
            source_ref = string(LibGit2.head_oid(repo))
        finally
            close(repo)
        end
    end
    source = "$blob/$(something(source_ref,"main"))"
    mkpath(destination)
    isempty(readdir(destination)) || throw(ArgumentError("wiki staging directory must be empty"))
    assets = mkdir(joinpath(destination,"assets"))
    for name in ("LICENSE","NOTICE")
        cp(joinpath(root,name),joinpath(destination,name))
    end
    archive = "vellum-reference-$version.tar"
    Tar.create(build,joinpath(assets,archive))
    rewrites = ["$blob/main/"=>"$source/"]
    for name in tutorial_names(root), suffix in (".jl",".ipynb")
        file = name*suffix
        cp(joinpath(root,"tutorials",file),joinpath(assets,file))
        push!(rewrites,"](../../tutorials/$file)"=>"]($raw/$file)")
    end
    guides = sort(filter(name -> endswith(name,".md"), readdir(pages)))
    for name in guides
        page = "$base/$(first(splitext(name)))"
        push!(rewrites,"]($name)"=>"]($page)","]($name#"=>"]($page#")
    end
    for name in guides
        page = replace(read(joinpath(pages,name),String),rewrites...)
        page = replace(page,r"\]\(\.\./\.\./[^\s)]+\)"=>
            (link->replace(link,"](../../"=>"]($source/";count=1)))
        if name == "API-reference.md"
            page *= "\nDownload the [HTML reference for Vellum $version]($raw/$archive). Extract the archive and open `index.html` in your browser.\n"
        end
        write(joinpath(destination,name),page)
    end
    return destination
end

if abspath(PROGRAM_FILE) == @__FILE__
    length(ARGS) in (1,2) || throw(ArgumentError("usage: stage_wiki.jl DESTINATION [SOURCE_REF]"))
    println(stage_wiki(abspath(first(ARGS));source_ref=get(ARGS,2,nothing)))
end
