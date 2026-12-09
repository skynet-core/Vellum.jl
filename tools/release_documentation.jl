"""
    RELEASE_DOCSTRING_STEM

Relative output stem for the bundled documentation audit and its metadata.
"""
const RELEASE_DOCSTRING_STEM = "data/documentation/docstrings"

"""
    documentation_totals(stem)

Count every audit row and check that the saved summary agrees. Return the
number of definitions, definite gaps and manual review candidates.
"""
function documentation_totals(stem)
    counts = Dict{String,Int}()
    for row in read_evidence_table(stem*DOCSTRING_TABLES.audit).rows
        status = row["status"]
        counts[status] = get(counts,status,0)+1
    end
    summary = Dict{String,Int}()
    for row in read_evidence_table(stem*DOCSTRING_TABLES.summary).rows
        haskey(summary,row["status"]) && error("Duplicate docstring summary status $(row["status"])")
        summary[row["status"]] = parse(Int,row["definitions"])
    end
    counts == summary || error("Docstring summary differs from the audit rows")
    definitions = sum(values(counts);init=0)
    manual_review = sum(get(counts,String(status),0) for status in DOC_REVIEW_STATES)
    definite_gaps = definitions-get(counts,"matched",0)-manual_review
    return (;definitions,definite_gaps,manual_review)
end

"""
    verify_docstring_tables(stem, metadata)

Compare every audit table with its digest. Throw if a declared table is
missing or came from a different audit.
"""
function verify_docstring_tables(stem,metadata)
    hashes = metadata["artifact_sha256"]
    for (kind,suffix) in pairs(DOCSTRING_TABLES)
        path = stem*suffix
        isfile(path) && bytes2hex(sha256(read(path))) == get(hashes,String(kind),nothing) ||
            error("Docstring $kind table differs from its recorded digest")
    end
    return nothing
end

"""
    package_documentation!(catalog, bundle, root, stem)

Bundle the audited signatures and summaries and compare the source digest
index with every authored Julia source in the checkout.
"""
function package_documentation!(catalog,bundle,root,stem)
    stem = replace(stem,r"(?:\.tsv|\.metadata\.toml)$"=>"")
    metadata_path = stem*".metadata.toml"
    metadata = isfile(metadata_path) ? TOML.parsefile(metadata_path) : Dict{String,Any}()
    haskey(metadata,"artifact_sha256") && verify_docstring_tables(stem,metadata)
    if all(suffix -> isfile(stem*suffix),values(DOCSTRING_TABLES))
        for (key,value) in pairs(documentation_totals(stem))
            metadata[String(key)] = value
        end
        recorded = Dict{String,String}()
        for row in read_evidence_table(stem*DOCSTRING_TABLES.sources).rows
            file = row["file"]
            haskey(recorded,file) && error("Duplicate source in docstring audit: $file")
            recorded[file] = row["sha256"]
        end
        expected = inventory_source_files(root)
        changed = [file for file in expected if get(recorded,file,nothing) != bytes2hex(sha256(read(joinpath(root,file))))]
        append!(changed,setdiff(keys(recorded),expected))
        metadata["source_files"] = length(expected)
        metadata["changed_sources"] = sort!(changed)
    end
    files = [copy_evidence(bundle,stem*suffix,RELEASE_DOCSTRING_STEM*suffix)
             for suffix in (values(DOCSTRING_TABLES)...,".metadata.toml")]
    evidence!(catalog,"documentation","Authored documentation audit",files;metadata)
end

"""
    release_documentation_issues(manifest)

List the unmet automated audit requirements for the release revision.
The audit also reports definitions whose prose still needs manual review.
"""
function release_documentation_issues(manifest)
    issues = String[]
    get(manifest,"working_tree",true) && push!(issues,"The report was assembled from a working tree with changes.")
    entry = get(get(manifest,"evidence",Dict()),"documentation",Dict())
    metadata = get(entry,"metadata",Dict())
    files = get(entry,"files",String[])
    if !all(suffix -> RELEASE_DOCSTRING_STEM*suffix in files,(values(DOCSTRING_TABLES)...,".metadata.toml")) ||
            get(metadata,"schema",0) != 1 || !haskey(metadata,"artifact_sha256")
        push!(issues,"A complete docstring audit with provenance is unavailable.")
        return issues
    end
    if get(metadata,"revision",nothing) != manifest["revision"] || get(metadata,"working_tree",true)
        push!(issues,"The docstring audit lacks clean release-revision provenance.")
    end
    changed = get(metadata,"changed_sources",nothing)
    if changed === nothing || !isempty(changed) || get(metadata,"source_files",0) <= 0
        push!(issues,"The docstring audit does not match the authored source inventory.")
    end
    get(metadata,"definitions",0) > 0 || push!(issues,"The docstring audit contains no definitions.")
    gaps = get(metadata,"definite_gaps",nothing)
    if gaps === nothing
        push!(issues,"Documented definition totals are unavailable.")
    elseif gaps != 0
        push!(issues,"$gaps definite docstring gaps remain.")
    end
    return issues
end

"""
    verify_release_documentation(bundle, manifest)

Recheck the raw docstring evidence and its clean revision and totals before
accepting the automated release gate.
"""
function verify_release_documentation(bundle,manifest)
    for suffix in (values(DOCSTRING_TABLES)...,".metadata.toml")
        haskey(manifest["artifacts"],RELEASE_DOCSTRING_STEM*suffix) ||
            error("Docstring evidence is absent from the artifact manifest")
    end
    stem = release_path(bundle,RELEASE_DOCSTRING_STEM)
    recorded = TOML.parsefile(stem*".metadata.toml")
    recorded["schema"] == 1 && recorded["revision"] == manifest["revision"] && !recorded["working_tree"] ||
        error("Docstring audit provenance differs from the packaged report")
    verify_docstring_tables(stem,recorded)
    expected = manifest["evidence"]["documentation"]["metadata"]
    all(pair -> get(expected,String(first(pair)),nothing)==last(pair),pairs(documentation_totals(stem))) ||
        error("Docstring totals differ from the packaged audit rows")
    return nothing
end
