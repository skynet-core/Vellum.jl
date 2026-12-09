using CoverageTools
using LibGit2, SHA, TOML, UUIDs

"""
    COVERAGE_SCHEMA

Accounting format for bundles that distinguish Julia execution from browser scripts.
Version 3 includes qualified `Vellum.@browser` bodies in VellumUI and cannot
be merged with earlier denominators.
"""
const COVERAGE_SCHEMA = 3
"""
    CoverageSyntax

Julia parser used to locate authored `@browser` subexpressions without evaluating them.
"""
const CoverageSyntax = Base.JuliaSyntax
"""
    BROWSER_BINDING_PACKAGES

UUIDs of maintained packages whose `@browser` macro compiles its argument into a JavaScript string.
"""
const BROWSER_BINDING_PACKAGES = ("273bb84c-244c-4f17-9eb9-5a651004d3c7","92d28dbe-4475-44fc-a555-e0424a77ae63","c946e20c-62ba-45fc-8430-41a1d1684b29")

"""
    CoveragePackage

One maintained package whose `src` and `ext` files count toward coverage. `root`
is an absolute checkout path. `name` and `uuid` come from the project.
`revision` records the Git commit or the installed package version.
"""
struct CoveragePackage
    root::String
    name::String
    uuid::String
    revision::String
end

"""
    coverage_package(root)

Read a package's project and use its commit or package version as the coverage identity.
"""
function coverage_package(root)
    root = realpath(root)
    project = TOML.parsefile(joinpath(root,"Project.toml"))
    revision = if ispath(joinpath(root,".git"))
        repo = LibGit2.GitRepo(root)
        try
            string(LibGit2.head_oid(repo))
        finally
            close(repo)
        end
    else
        string("version:",get(project,"version","0.0.0"))
    end
    return CoveragePackage(root,project["name"],string(UUID(project["uuid"])),revision)
end

"""
    restore_browser_counts!(counts, runtime, node)

Replace coverage estimates wholly within a browser macro invocation by the original
runtime counts. Keep boundary lines where Julia code can share a source line.
"""
function restore_browser_counts!(counts,runtime,node)
    children = something(CoverageSyntax.children(node),())
    if string(CoverageSyntax.kind(node)) == "macrocall" &&
            (CoverageSyntax.sourcetext(first(children)) in ("@browser","Vellum.@browser") ||
             (CoverageSyntax.sourcetext(first(children)) == "browser" &&
              startswith(CoverageSyntax.sourcetext(node),"@browser")))
        first_line = first(CoverageSyntax.source_location(node))
        last_line = first_line + count(==('\n'),CoverageSyntax.sourcetext(node))
        # Keep boundary lines where Julia syntax can share the line with the macro.
        for line in first_line+1:min(last_line-1,length(counts))
            counts[line] = line <= length(runtime) ? runtime[line] : nothing
        end
        return nothing
    end
    for child in children
        restore_browser_counts!(counts,runtime,child)
    end
    return nothing
end

"""
    amend_package_coverage!(file, browser_bindings)

Fill in executable counters for unloaded Julia definitions. For a package with
Vellum browser bindings, retain raw Julia counts inside the script bodies.
"""
function amend_package_coverage!(file,browser_bindings)
    if browser_bindings && occursin("@browser",file.source)
        runtime = copy(file.coverage)
        CoverageTools.amend_coverage_from_src!(file)
        tree = CoverageSyntax.parseall(CoverageSyntax.SyntaxNode,file.source;filename=file.filename)
        restore_browser_counts!(file.coverage,runtime,tree)
    else
        CoverageTools.amend_coverage_from_src!(file)
    end
    return file
end

"""
    coverage_sources(root; measured=false)

List source coverage by package-relative paths. With `measured=true`, also read
the Julia counters saved beside each file. Throw if the package has no sources.
"""
function coverage_sources(root;measured=false)
    files = Dict{String,CoverageTools.FileCoverage}()
    browser_bindings = TOML.parsefile(joinpath(root,"Project.toml"))["uuid"] in BROWSER_BINDING_PACKAGES
    for (relative,path) in package_julia_sources(root)
        source = read(path,String)
        counts = measured ? CoverageTools.process_cov(path,dirname(path)) :
            fill!(Vector{CoverageTools.CovCount}(undef,countlines(IOBuffer(source))),nothing)
        file = CoverageTools.FileCoverage(path,source,counts)
        files[relative] = amend_package_coverage!(file,browser_bindings)
    end
    isempty(files) && throw(ArgumentError("no Julia package sources in $root"))
    return files
end

"""
    coverage_sha(source)

Return the lowercase SHA-256 digest of the bytes underlying the coverage line numbers.
"""
coverage_sha(source) = bytes2hex(sha256(source))

"""
    coverage_package_record(package, files)

Record source identity and portable line counts. A counter of `-1` marks a line
whose source cannot execute in Julia.
"""
function coverage_package_record(package,files)
    return Dict("name"=>package.name,"revision"=>package.revision,
                "files"=>Dict(path=>Dict("sha256"=>coverage_sha(file.source),
                    "counts"=>map(n->something(n,-1),file.coverage)) for (path,file) in files))
end

"""
    coverage_bundle(mode, packages, sources)

Start an empty run catalog for the supplied package identities and exact source bytes.
The first package is the root. Every package UUID must have an entry in `sources`.
"""
function coverage_bundle(mode,packages,sources)
    return Dict("schema"=>COVERAGE_SCHEMA,"mode"=>mode,"revision"=>first(packages).revision,"root_uuid"=>first(packages).uuid,
                "runs"=>Dict{String,Any}(),
                "packages"=>Dict(package.uuid=>coverage_package_record(package,sources[package.uuid])
                                 for package in packages))
end

"""
    merge_coverage_bundle!(output, input)

Add the input's line counters and run metadata to `output`. Reject duplicate runs,
incompatible identities, malformed counters and source changes.
"""
function merge_coverage_bundle!(output,input)
    for key in ("schema","mode","revision","root_uuid")
        input[key] == output[key] || throw(ArgumentError("coverage $key mismatch"))
    end
    haskey(input["packages"],input["root_uuid"]) || throw(ArgumentError("coverage bundle omits the root package"))
    isempty(input["runs"]) && throw(ArgumentError("coverage bundle has no recorded runs"))
    for id in keys(input["runs"])
        UUID(id)
        haskey(output["runs"],id) && throw(ArgumentError("duplicate coverage run $id"))
    end
    for (uuid,record) in input["packages"]
        target = get(output["packages"],uuid,nothing)
        target === nothing && throw(ArgumentError("include the coverage package $(record["name"]) with --package"))
        all(key->record[key]==target[key],("name","revision")) ||
            throw(ArgumentError("coverage package identity mismatch for $(record["name"])"))
        keys(record["files"]) == keys(target["files"]) ||
            throw(ArgumentError("coverage source inventory mismatch for $(record["name"])"))
        for (path,file) in record["files"]
            destination = target["files"][path]
            file["sha256"] == destination["sha256"] ||
                throw(ArgumentError("coverage source changed: $(record["name"])/$path"))
            counts = file["counts"]
            length(counts) == length(destination["counts"]) &&
                all(n->n isa Integer && !(n isa Bool) && -1<=n<=typemax(Int),counts) ||
                throw(ArgumentError("invalid line counts for $(record["name"])/$path"))
        end
    end
    for (uuid,record) in input["packages"], (path,file) in record["files"]
        counts = output["packages"][uuid]["files"][path]["counts"]
        for (line,n) in pairs(file["counts"])
            counts[line] = n < 0 ? counts[line] : Base.checked_add(max(0,counts[line]),Int(n))
        end
    end
    merge!(output["runs"],input["runs"])
    return output
end

"""
    coverage_display_path(package, relative, core)

Return the line report path. Prefix provider source paths with their package name.
"""
coverage_display_path(package,relative,core) = core ? relative : "$(package.name)/$relative"

"""
    write_coverage_reports(report, bundle, packages, sources)

Write the file totals to `report` and use its stem for the bundle, LCOV, source
HTML and package totals. Return the combined executable and covered line counts.
"""
function write_coverage_reports(report,bundle,packages,sources)
    stem = splitext(report)[1]
    mkpath(dirname(report))
    display = CoverageTools.FileCoverage[]
    lcov = CoverageTools.FileCoverage[]
    rows = NamedTuple[]
    for (index,package) in enumerate(packages)
        saved = bundle["packages"][package.uuid]["files"]
        first_file = length(display)+1
        for relative in sort!(collect(keys(saved)))
            original = sources[package.uuid][relative]
            counts = CoverageTools.CovCount[n < 0 ? nothing : n for n in saved[relative]["counts"]]
            label = coverage_display_path(package,relative,index==1)
            push!(display,CoverageTools.FileCoverage(label,original.source,counts))
            push!(lcov,CoverageTools.FileCoverage(index==1 ? relative : original.filename,original.source,counts))
        end
        covered,executable = CoverageTools.get_summary(display[first_file:end])
        push!(rows,(;package.name,package.uuid,package.revision,covered,executable))
    end
    covered,executable = CoverageTools.get_summary(display)
    coverage_html(stem*".html",display,rows,bundle)
    CoverageTools.LCOV.writefile(stem*".info",lcov)
    open(report,"w") do io
        println(io,"source\tcovered\texecutable")
        for file in display
            println(io,join((file.filename,CoverageTools.get_summary(file)...),'\t'))
        end
    end
    open(stem*"-packages.tsv","w") do io
        println(io,"package\tuuid\trevision\tcovered\texecutable")
        foreach(row->println(io,join(values(row),'\t')),rows)
        println(io,join(("TOTAL","",bundle["revision"],covered,executable),'\t'))
    end
    open(io->TOML.print(io,bundle;sorted=true),stem*".counts.toml","w")
    return (;covered,executable)
end
