using Dates, SHA, TOML
import JSON
include("report_html.jl")
include("check_docstrings.jl")
include("release_documentation.jl")

const RELEASE_ROOT = dirname(@__DIR__)

"""Resolve a relative evidence or source path inside its owning directory."""
function release_path(root,path)
    isabspath(path) && throw(ArgumentError("absolute report path: $path"))
    target = normpath(joinpath(root,path))
    first(splitpath(relpath(target,root))) == ".." && throw(ArgumentError("report path escapes its directory: $path"))
    return target
end

"""Copy an available evidence file by its logical name."""
function copy_evidence(bundle,input,relative)
    isfile(input) || return nothing
    target = release_path(bundle,relative)
    mkpath(dirname(target))
    cp(input,target)
    return relative
end

"""Read the native producer's own provenance paragraph when it exists."""
function producer_description(file)
    isfile(file) || return ""
    paragraphs = eachmatch(r"<p>([^<]+)</p>",read(file,String))
    return join((unescape_report_link(only(entry.captures)) for entry in Iterators.take(paragraphs,2))," ")
end

"""Record available files and the producer metadata without filling unknown fields."""
function evidence!(catalog,id,title,files;metadata=Dict{String,Any}())
    paths = String[path for path in files if path !== nothing]
    catalog[id] = Dict("title"=>title,"files"=>paths,"metadata"=>metadata)
    return paths
end

"""Parse the producers' tabular format, preserving comment metadata and blank cells."""
function read_evidence_table(file)
    lines = readlines(file)
    comments = [chopprefix(line,"# ") for line in lines if startswith(line,"#")]
    data = filter(line -> !isempty(line) && !startswith(line,"#"),lines)
    isempty(data) && error("No table header in $file")
    header = String.(split(first(data),'\t'))
    allunique(header) || error("Duplicate columns in $file")
    rows = map(data[2:end]) do line
        values = String.(split(line,'\t';keepempty=true))
        length(values) == length(header) || error("Malformed evidence row in $file")
        Dict(zip(header,values))
    end
    return (;comments,header,rows)
end

"""Use one committed source snapshot per revision and fingerprint-checked working files."""
function archived_source(bundle,root,revision,source,hashes)
    any(prefix -> startswith(source,prefix),("src/","ext/","packages/","test/","tools/","docs/","tutorials/")) || return nothing
    checkout = release_path(root,source)
    digest = get(hashes,source,nothing)
    if digest !== nothing && isfile(checkout) && bytes2hex(sha256(read(checkout))) == digest
        component = "working-tree"
        bytes = read(checkout)
    elseif occursin(r"^[0-9a-f]{40}$",revision)
        component = revision
        bytes = try
            read(pipeline(`git -C $root show $(revision*":"*source)`;stderr=devnull))
        catch exception
            exception isa ProcessFailedException || rethrow()
            return nothing
        end
        digest !== nothing && bytes2hex(sha256(bytes)) != digest && return nothing
    else
        return nothing
    end
    relative = "sources/$component/$source"
    target = release_path(bundle,relative)
    isfile(target) && return relative
    mkpath(dirname(target))
    write(target,bytes)
    open(target*".html","w") do io
        report_header(io,source)
        println(io,"<p>",html_escape(component)," · <code>SHA-256 ",bytes2hex(sha256(bytes)),"</code></p><pre>")
        for (line,value) in enumerate(eachline(IOBuffer(bytes)))
            println(io,"<span class=line id=\"L",line,"\">",line,"  ",html_escape(value),"</span>")
        end
        println(io,"</pre></html>")
    end
    return relative
end

"""Reuse one source snapshot lookup for every reference to the same evidence location."""
function release_source!(cache,bundle,root,revision,source,hashes)
    key = (revision,source,get(hashes,source,""))
    return get!(cache,key) do
        archived_source(bundle,root,revision,source,hashes)
    end
end

"""Link a source row only when the corresponding line exists in the archived bytes."""
function source_cell(cache,bundle,root,revision,source,line,hashes)
    text = html_escape(source*":"*line)
    index = tryparse(Int,line)
    index === nothing && return text
    file = release_source!(cache,bundle,root,revision,source,hashes)
    file === nothing && return text
    0 < index <= countlines(joinpath(bundle,file)) || return text
    return "<a href=\""*html_escape(file*".html#L"*line)*"\">"*text*"</a>"
end

"""
    release_line_totals(files)

Validate each file's line counter array and return `(covered, executable)`.
An entry of `-1` does not contribute to either total.
"""
function release_line_totals(files)
    covered = executable = 0
    for file in values(files)
        counts = file["counts"]
        counts isa AbstractVector && all(n->n isa Integer && !(n isa Bool) && n >= -1,counts) ||
            error("Invalid line counters in release coverage")
        covered += count(>(0),counts)
        executable += count(>=(0),counts)
    end
    return covered,executable
end

"""
    release_coverage(root, stem)

Read `stem.counts.toml` and check the source inventory and digests for every
maintained package in `root`. Return their coverage totals and provenance gaps.
"""
function release_coverage(root,stem)
    bundle = TOML.parsefile(stem*".counts.toml")
    packages = bundle["packages"]
    expected = [root;local_package_roots(root)]
    projects = map(path -> TOML.parsefile(joinpath(path,"Project.toml")),expected)
    changed,missing,mismatches = String[],String[],String[]
    covered = executable = 0
    for (path,project) in zip(expected,projects)
        name,uuid = project["name"],project["uuid"]
        if !haskey(packages,uuid)
            push!(missing,name)
            continue
        end
        record = packages[uuid]
        core = path == root
        revision = core ? bundle["revision"] : "version:"*get(project,"version","0.0.0")
        if record["name"] != name || record["revision"] != revision || core && uuid != bundle["root_uuid"]
            push!(mismatches,name)
        end
        inventory = package_julia_sources(path)
        files = record["files"]
        for relative in union(keys(inventory),keys(files))
            if haskey(inventory,relative) && haskey(files,relative)
                content,file = read(inventory[relative]),files[relative]
                bytes2hex(sha256(content)) == file["sha256"] &&
                    countlines(IOBuffer(content)) == length(file["counts"]) && continue
            end
            push!(changed,core ? relative : "$name/$relative")
        end
        part_covered,part_executable = release_line_totals(files)
        covered += part_covered
        executable += part_executable
    end
    unknown = setdiff(keys(packages),[project["uuid"] for project in projects])
    return Dict("revision"=>bundle["revision"],"mode"=>bundle["mode"],"covered"=>covered,
        "executable"=>executable,"runs"=>collect(values(bundle["runs"])),
        "changed_sources"=>sort!(changed),"missing_packages"=>sort!(missing),
        "package_identity_mismatches"=>sort!(mismatches),"unlisted_packages"=>sort!(collect(unknown)),
        "coverage_schema"=>get(bundle,"schema",1),"expected_packages"=>sort!([p["name"] for p in projects]))
end

function package_coverage!(catalog,bundle,root,stem,id,title)
    stem = replace(stem,r"\.(?:tsv|html|counts\.toml)$"=>"")
    files = [copy_evidence(bundle,stem*ext,"data/"*id*ext)
        for ext in (".html",".info",".tsv","-packages.tsv",".counts.toml")]
    metadata = isfile(stem*".counts.toml") ? release_coverage(root,stem) : Dict{String,Any}()
    if get(metadata,"mode","") == "unit"
        total = metadata["executable"]
        metadata["line_coverage_percent"] = total == 0 ? 0.0 : 100*metadata["covered"]/total
        metadata["required_percent"] = 95
        metadata["line_total_status"] = total > 0 && 100*metadata["covered"] >= 95total ? "meets 95%" : "below 95%"
    end
    evidence!(catalog,id,title,files;metadata)
end

"""
    release_coverage_issues(manifest)

Return the unmet requirements for unit coverage at the assembled release revision.
An empty vector means the recorded coverage qualifies.
"""
function release_coverage_issues(manifest)
    issues = String[]
    get(manifest,"working_tree",true) && push!(issues,"The report was assembled from a working tree with changes.")
    unit = get(get(manifest,"evidence",Dict()),"coverage-unit",Dict())
    metadata = get(unit,"metadata",Dict())
    if !("data/coverage-unit.counts.toml" in get(unit,"files",[])) || get(metadata,"mode","") != "unit"
        push!(issues,"Unit line counters are unavailable.")
        return issues
    end
    get(metadata,"coverage_schema",1) == 3 || push!(issues,"Coverage uses an earlier accounting format.")
    get(metadata,"revision","") == manifest["revision"] || push!(issues,"Coverage was recorded at a different revision.")
    runs = get(metadata,"runs",[])
    if isempty(runs)
        push!(issues,"Coverage has no recorded test runs.")
    elseif any(run -> !clean_coverage_run(run,manifest["revision"]),runs)
        push!(issues,"Some coverage runs lack clean release-revision provenance.")
    end
    for (key,message) in (("changed_sources","Coverage source digests or line counts differ from the checkout"),
                          ("missing_packages","Maintained packages are missing from coverage"),
                          ("package_identity_mismatches","Coverage package identities differ from the checkout"))
        haskey(metadata,key) || push!(issues,"Coverage lacks $(replace(key,'_'=>' ')) metadata.")
        values = get(metadata,key,[])
        isempty(values) || push!(issues,"$message ($(length(values))).")
    end
    covered,executable = get(metadata,"covered",0),get(metadata,"executable",0)
    executable > 0 && 0 <= covered <= executable && 100covered >= 95executable ||
        push!(issues,"Unit coverage is below 95% ($covered of $executable lines).")
    return issues
end

"""
    clean_coverage_run(run, revision)

Return whether a run records a clean working tree at the specified revision.
"""
clean_coverage_run(run,revision) = get(run,"revision",nothing) == revision && get(run,"working_tree",true) === false

"""
    verify_release_unit_counts(bundle, manifest)

Validate the revision, accounting format and maintained-package line totals
against the raw unit counters stored in `bundle`. Throw on any discrepancy.
"""
function verify_release_unit_counts(bundle,manifest)
    path = "data/coverage-unit.counts.toml"
    haskey(manifest["artifacts"],path) || error("Unit coverage line counters are absent from the artifact manifest.")
    counts = TOML.parsefile(release_path(bundle,path))
    metadata = manifest["evidence"]["coverage-unit"]["metadata"]
    counts["schema"] == metadata["coverage_schema"] && counts["mode"] == "unit" &&
        counts["revision"] == manifest["revision"] || error("Unit coverage provenance differs from the raw counters.")
    runs = values(counts["runs"])
    !isempty(runs) && all(run -> clean_coverage_run(run,manifest["revision"]),runs) ||
        error("Unit coverage run provenance differs from the raw counters.")
    packages = [record for record in values(counts["packages"]) if record["name"] in metadata["expected_packages"]]
    sort!([record["name"] for record in packages]) == metadata["expected_packages"] ||
        error("Maintained coverage packages differ from the raw counters.")
    totals = map(record -> release_line_totals(record["files"]),packages)
    (sum(first,totals),sum(last,totals)) == (metadata["covered"],metadata["executable"]) ||
        error("Unit coverage totals differ from the raw counters.")
    return nothing
end

"""
    host_timing_inventory(stack_rows, timed_rows)

Count loaded host methods and those without a direct timing for the same
signature and source location. A sampled stack alone provides no timing.
"""
function host_timing_inventory(stack_rows,timed_rows)
    key(row) = (row["method"],row["source"],row["line"])
    measured = Set(key(row) for row in timed_rows)
    return length(stack_rows),count(row->key(row) ∉ measured,stack_rows)
end

"""
    release_host_timing_issues(manifest)

Report missing host-run inputs, release provenance and direct measurements
for the loaded host inventory captured by the profiler.
"""
function release_host_timing_issues(manifest)
    issues = String[]
    get(manifest,"working_tree",true) && push!(issues,"The report was assembled from a working tree with changes.")
    evidence = get(manifest,"evidence",Dict())
    stacks = get(evidence,"cpu-stacks",Dict())
    timings = get(evidence,"cpu-methods",Dict())
    metadata = get(stacks,"metadata",Dict())
    if !issubset(("data/cpu.tsv","data/cpu.cpuprofile"),get(stacks,"files",[])) ||
            "data/cpu-methods.tsv" ∉ get(timings,"files",[])
        push!(issues,"The loaded host inventory and direct timings are required.")
        return issues
    end
    get(metadata,"revision",nothing) == manifest["revision"] ||
        push!(issues,"The host run lacks clean release-revision provenance.")
    issubset(("cpu.tsv","cpu-methods.tsv"),get(metadata,"verified_run_inputs",[])) ||
        push!(issues,"The host inventory and direct timings lack verified input hashes.")
    inventory = get(metadata,"inventoried_methods",0)
    missing = get(metadata,"methods_without_direct_timing",-1)
    if !(inventory isa Integer && missing isa Integer && inventory > 0 && 0 <= missing <= inventory)
        push!(issues,"The host run has invalid or missing inventory totals.")
    elseif missing > 0
        push!(issues,"$missing of $inventory loaded host methods lack a direct timing.")
    end
    return issues
end

"""
    verify_release_host_timings(bundle, manifest)

Check the producer's table hashes, row measurements and release revision,
and recalculate direct timing coverage from the archived method keys.
"""
function verify_release_host_timings(bundle,manifest)
    path(name) = release_path(bundle,"data/"*name)
    for name in ("cpu.cpuprofile","cpu.tsv","cpu-methods.tsv")
        haskey(manifest["artifacts"],"data/"*name) ||
            error("Host timing artifact $name is absent from the manifest.")
    end
    profile = JSON.parsefile(path("cpu.cpuprofile"))["metadata"]
    revision = manifest["revision"]
    profile["revision"] == revision || error("Host timing revision differs from the archived profile.")
    for name in ("cpu.tsv","cpu-methods.tsv")
        bytes2hex(sha256(read(path(name)))) == profile["artifact_sha256"][name] ||
            error("Host timing table hash differs from the archived profile for $name.")
    end
    stack_rows = read_evidence_table(path("cpu.tsv")).rows
    timings = read_evidence_table(path("cpu-methods.tsv"))
    timed_rows = timings.rows
    gc_columns = filter(in(timings.header),("gc_collections","gc_time_ns"))
    length(gc_columns) == 1 && error("Incomplete host GC measurement columns.")
    inventory,missing = host_timing_inventory(stack_rows,timed_rows)
    stacks = manifest["evidence"]["cpu-stacks"]["metadata"]
    (inventory,missing) == (stacks["inventoried_methods"],stacks["methods_without_direct_timing"]) ||
        error("Host timing inventory totals differ from the raw tables.")
    for row in timed_rows
        row["revision"] == revision && all(!isempty,(row["name"],row["method"],row["source"],row["julia"],row["cpu"])) ||
            error("Host timing row lacks release provenance or workload identity.")
        median,p95 = parse(Float64,row["median_ns"]),parse(Float64,row["p95_ns"])
        isfinite(p95) && 0 < median <= p95 && all(key->parse(Int,row[key])>0,("line","inputs","samples")) &&
            all(key->parse(Int,row[key])>=0,("allocations","bytes")) ||
            error("Invalid host measurement for $(row["name"]).")
        all(key->parse(Int64,row[key])>=0,gc_columns) || error("Invalid GC measurement for $(row["name"]).")
    end
    return nothing
end

"""Read CPU provenance, preserve the stack formats, and rebase verified source URLs."""
function package_cpu!(catalog,bundle,root,dir,cache)
    profile = joinpath(dir,"cpu.cpuprofile")
    metadata = Dict{String,Any}()
    paths = Union{Nothing,String}[copy_evidence(bundle,joinpath(dir,"cpu.tsv"),"data/cpu.tsv")]
    hashes = Dict{String,String}()
    verified_inputs = Set{String}()
    if isfile(profile)
        doc = JSON.parsefile(profile)
        recorded = get(doc,"metadata",nothing)
        if recorded isa AbstractDict
            for (key,value) in recorded
                value === nothing || key in ("source_sha256","artifact_sha256") || (metadata[key] = value)
            end
            merge!(hashes,get(recorded,"source_sha256",Dict()))
            for name in ("cpu.tsv","cpu-methods.tsv","cpu.speedscope.json")
                source = joinpath(dir,name)
                digest = get(get(recorded,"artifact_sha256",Dict()),name,nothing)
                digest === nothing && continue
                isfile(source) && bytes2hex(sha256(read(source))) == digest ||
                    error("CPU profile input hash differs for $name")
                push!(verified_inputs,name)
            end
        end
        metadata["measured_stacks"] = length(doc["samples"])
        revision = get(metadata,"revision","")
        linked = 0
        for node in doc["nodes"]
            frame = node["callFrame"]
            (isempty(frame["url"]) || frame["lineNumber"] < 0) && continue
            archived = release_source!(cache,bundle,root,revision,frame["url"],hashes)
            archived === nothing && continue
            frame["lineNumber"] < countlines(release_path(bundle,archived)) || continue
            frame["url"] = "../"*archived
            linked += 1
        end
        metadata["source_linked_frames"] = linked
        open(io->JSON.print(io,doc),joinpath(bundle,"data","cpu.cpuprofile"),"w")
        push!(paths,"data/cpu.cpuprofile")
    end
    speedscope = joinpath(dir,"cpu.speedscope.json")
    if isfile(speedscope)
        doc = JSON.parsefile(speedscope)
        revision = get(metadata,"revision","")
        if "cpu.speedscope.json" in verified_inputs
            for frame in doc["shared"]["frames"]
                frame["line"] > 0 || continue
                archived = release_source!(cache,bundle,root,revision,frame["file"],hashes)
                archived === nothing && continue
                frame["line"] <= countlines(release_path(bundle,archived)) || continue
                frame["file"] = "../"*archived
            end
        end
        open(io->JSON.print(io,doc),joinpath(bundle,"data","cpu.speedscope.json"),"w")
        push!(paths,"data/cpu.speedscope.json")
    end
    stack_table = joinpath(dir,"cpu.tsv")
    if isfile(stack_table)
        rows = read_evidence_table(stack_table).rows
        metadata["inventoried_methods"] = length(rows)
        metadata["sampled_methods"] = count(row->parse(Int,row["inclusive_samples"])>0,rows)
        timed = joinpath(dir,"cpu-methods.tsv")
        if isfile(timed)
            _,metadata["methods_without_direct_timing"] = host_timing_inventory(rows,read_evidence_table(timed).rows)
        end
    end
    description = producer_description(joinpath(dir,"cpu.html"))
    isempty(description) || (metadata["producer_description"] = description)
    metadata["verified_run_inputs"] = sort!(collect(verified_inputs))
    evidence!(catalog,"cpu-stacks","Sampled CPU stacks and VS Code profile",paths;metadata)
    return (;hashes,revision=get(metadata,"revision",""),verified_inputs)
end

"""
    timing_table(io, catalog, bundle, root, dir, cache, provenance, id, title)

Write a source-linked timing table. When a producer supplies metadata, verify
its sample table hash and use its recorded source digests for the row links.
"""
function timing_table(io,catalog,bundle,root,dir,cache,provenance,id,title)
    input = joinpath(dir,id*".tsv")
    path = copy_evidence(bundle,input,"data/$id.tsv")
    metadata = Dict{String,Any}()
    if path === nothing
        evidence!(catalog,id,title,[];metadata)
        println(io,"<h2 id=\"",id,"\">",html_escape(title),"</h2><p>Measurements unavailable.</p>")
        return
    end
    table = read_evidence_table(input)
    raw_samples = nothing
    metadata_input = joinpath(dir,id*".metadata.toml")
    metadata_path = if isfile(metadata_input)
        merge!(metadata,TOML.parsefile(metadata_input))
        bytes2hex(sha256(read(input))) == metadata["sample_table_sha256"] ||
            error("Sample table hash differs from the $id timing metadata")
        if haskey(metadata,"raw_samples_sha256")
            raw_input = joinpath(dir,id*".samples.tsv")
            isfile(raw_input) && bytes2hex(sha256(read(raw_input))) == metadata["raw_samples_sha256"] ||
                error("Raw sample table missing or changed for $id")
            raw = read_evidence_table(raw_input)
            length(raw.rows) == metadata["sample_count"] ||
                error("Raw sample count differs from the $id timing metadata")
            raw_samples = copy_evidence(bundle,raw_input,"data/$id.samples.tsv")
        end
        provenance = (;revision=metadata["revision"],hashes=metadata["source_sha256"],
            verified_inputs=Set([id*".tsv"]))
        copy_evidence(bundle,metadata_input,"data/$id.metadata.toml")
    else
        nothing
    end
    metadata["rows"] = length(table.rows)
    metadata["producer_notes"] = table.comments
    description = producer_description(joinpath(dir,id*".html"))
    isempty(description) || (metadata["producer_description"] = description)
    fields = filter(column->column!="line",table.header)
    metadata["columns"] = fields
    println(io,"<section><h2 id=\"",id,"\">",html_escape(title),"</h2>",
        "<p><a href=\"",path,"\">Download measurements</a></p>")
    if raw_samples !== nothing
        println(io,"<p><a href=\"",raw_samples,"\">Download raw frame samples</a></p>")
    end
    for comment in table.comments
        println(io,"<p>",html_escape(comment),"</p>")
    end
    println(io,"<table><tr>",join("<th>"*html_escape(col)*"</th>" for col in fields),"</tr>")
    note = join(table.comments,' ')
    matched_revision = match(r"\b[0-9a-f]{40}\b",note)
    default_revision = get(metadata,"revision",matched_revision === nothing ? "" : matched_revision.match)
    revision_keys = Set{String}()
    for row in table.rows
        revision = get(row,"revision",default_revision)
        isempty(revision) || push!(revision_keys,revision)
        hashes = revision == provenance.revision && id*".tsv" in provenance.verified_inputs ?
            provenance.hashes : Dict{String,String}()
        print(io,"<tr>")
        for column in fields
            value = column == "source" ? source_cell(cache,bundle,root,revision,row[column],row["line"],hashes) :
                html_escape(row[column])
            print(io,"<td>",value,"</td>")
        end
        println(io,"</tr>")
    end
    println(io,"</table></section>")
    metadata["revisions"] = sort!(collect(revision_keys))
    for column in ("renderer","cpu","driver_version","julia","warmups","samples")
        all(row->haskey(row,column),table.rows) && !isempty(table.rows) &&
            (metadata[column] = unique(row[column] for row in table.rows))
    end
    files = Union{Nothing,String}[path,metadata_path,raw_samples]
    if metadata_path !== nothing
        for source in sort!(collect(keys(provenance.hashes)))
            archived = release_source!(cache,bundle,root,provenance.revision,source,provenance.hashes)
            archived === nothing || push!(files,archived*".html")
        end
    end
    evidence!(catalog,id,title,files;metadata)
end

"""Show sampled methods with the source snapshot verified against the stack profile."""
function sampled_stack_table(io,bundle,root,cpu,cache,provenance)
    isfile(joinpath(cpu,"cpu.tsv")) || return
    rows = read_evidence_table(joinpath(cpu,"cpu.tsv")).rows
    println(io,"<h2 id=\"sampled-stacks\">Sampled CPU stacks</h2>",
        "<p><a href=\"data/cpu.tsv\">Complete inclusive sample counts</a></p>",
        "<table><tr><th>Method</th><th>Definition</th><th>Inclusive samples</th></tr>")
    for row in Iterators.take(sort!(rows;by=row->-parse(Int,row["inclusive_samples"])),40)
        verified = "cpu.tsv" in provenance.verified_inputs
        link = source_cell(cache,bundle,root,verified ? provenance.revision : "",row["source"],row["line"],
            verified ? provenance.hashes : Dict{String,String}())
        println(io,"<tr><td>",html_escape(row["method"]),"</td><td>",link,
            "</td><td>",html_escape(row["inclusive_samples"]),"</td></tr>")
    end
    println(io,"</table>")
end

"""Reconstruct GPU timeline lanes in independent host and device clock domains."""
function write_timeline(io,id,table)
    isempty(table.rows) && return
    rows = [Dict(field=>parse(UInt64,row[field]) for field in
        ("start","stop","read_start","read_stop","first_gpu","last_gpu")) for row in table.rows]
    println(io,"<svg viewBox=\"0 0 1000 116\" role=\"img\" aria-label=\"",
        html_escape(id)," host submission, readback and device timestamp intervals\">")
    for (y,label,start,stop,color) in (
        (15,"Host submit","start","stop","#276599"),(47,"Host readback","read_start","read_stop","#27764d"),
        (79,"GPU commands","first_gpu","last_gpu","#a25821"))
        domain_start = start == "first_gpu" ? first(rows)[start] : first(rows)["start"]
        domain_stop = start == "first_gpu" ? maximum(row[stop] for row in rows) : maximum(row["read_stop"] for row in rows)
        duration = max(1,domain_stop-domain_start)
        println(io,"<text x=\"2\" y=\"",y+11,"\">",label,"</text>")
        for (i,row) in pairs(rows)
            row[start] <= row[stop] && domain_start <= row[start] || error("Invalid clock order in $id frame $i")
            x = 129 + 866*(row[start]-domain_start)/duration
            w = max(0.5,866*(row[stop]-row[start])/duration)
            println(io,"<rect x=\"",x,"\" y=\"",y,"\" width=\"",w,"\" height=\"14\" fill=\"",color,
                "\"><title>Frame ",i," · ",round((row[stop]-row[start])/1000;digits=2)," µs</title></rect>")
        end
    end
    println(io,"</svg>")
end

"""
    package_timelines!(catalog, bundle, root, dir, cache)

Package device samples and timelines and verify producer hashes when present.
"""
function package_timelines!(catalog,bundle,root,dir,cache)
    open(joinpath(bundle,"timelines.html"),"w") do io
        report_header(io,"GPU and browser frame timelines")
        println(io,"<p><a href=\"index.html\">Release evidence</a></p>",
            "<p>Each host lane shares a clock origin. GPU commands use the device clock. Compare durations within each clock domain.</p>")
        for id in ("opengl","vulkan","webgl2","webgpu","canvas")
            title = uppercase(id)*" frame samples"
            println(io,"<h2 id=\"",id,"\">",title,"</h2>")
            tsv = copy_evidence(bundle,joinpath(dir,id*".tsv"),"data/$id.tsv")
            trace = copy_evidence(bundle,joinpath(dir,id*".trace.json"),"data/$id.trace.json")
            metadata = Dict{String,Any}()
            recorded = producer_description(joinpath(dir,id*".html"))
            isempty(recorded) || (metadata["producer_description"] = recorded)
            if trace !== nothing
                merge!(metadata,get(JSON.parsefile(joinpath(bundle,trace)),"metadata",Dict()))
                metadata["trace_units"] = "µs"
            end
            expected_table = get(metadata,"sample_table_sha256",nothing)
            if expected_table !== nothing
                tsv !== nothing && bytes2hex(sha256(read(joinpath(bundle,tsv)))) == expected_table ||
                    error("Sample table hash differs from the $id trace")
            end
            if tsv !== nothing
                table = read_evidence_table(joinpath(bundle,tsv))
                get(metadata,"samples",length(table.rows)) == length(table.rows) ||
                    error("Sample count differs from the $id trace")
                metadata["samples"] = length(table.rows)
                metadata["columns"] = table.header
                metadata["producer_notes"] = table.comments
                if !haskey(metadata,"revision")
                    revision = match(r"\b[0-9a-f]{40}\b(?: \(working tree\))?",join(table.comments,' '))
                    revision === nothing || (metadata["revision"] = revision.match)
                end
                println(io,"<p><a href=\"",tsv,"\">Raw samples</a></p>")
                for message in table.comments
                    println(io,"<p>",html_escape(message),"</p>")
                end
                isempty(recorded) || println(io,"<p>",html_escape(recorded),"</p>")
                trace === nothing || write_timeline(io,id,table)
            end
            trace === nothing || println(io,"<p><a href=\"",trace,"\">Open Trace Event data in Perfetto</a></p>")
            tsv === nothing && trace === nothing && println(io,"<p>Measurements unavailable.</p>")
            paths = Union{Nothing,String}[tsv,trace]
            hashes = get(metadata,"source_sha256",Dict())
            for source in sort!(collect(keys(hashes)))
                archived = release_source!(cache,bundle,root,get(metadata,"revision",""),source,hashes)
                if archived !== nothing
                    push!(paths,archived*".html")
                    println(io,"<p><a href=\"",html_escape(archived*".html"),"\">",html_escape(source),"</a></p>")
                end
            end
            evidence!(catalog,id,title,paths;metadata)
        end
        println(io,"</html>")
    end
end

"""Verify rebased VS Code and Speedscope frame paths and zero/one-based line numbers."""
function verify_stack_sources(bundle,paths)
    checked = 0
    for (path,chrome) in (("data/cpu.cpuprofile",true),("data/cpu.speedscope.json",false))
        path in paths || continue
        file = release_path(bundle,path)
        doc = JSON.parsefile(file)
        frames = chrome ? (node["callFrame"] for node in doc["nodes"]) : doc["shared"]["frames"]
        for frame in frames
            source = frame[chrome ? "url" : "file"]
            startswith(source,"../sources/") || continue
            relative = replace(normpath(joinpath("data",source)),'\\'=>'/')
            line = chrome ? frame["lineNumber"]+1 : frame["line"]
            relative in paths && 0 < line <= countlines(release_path(bundle,relative)) ||
                error("Invalid archived CPU stack source $source:$line")
            checked += 1
        end
    end
    return checked
end

"""Inventory the present checkout's exact fixture bytes for release reproduction."""
function package_fixtures(bundle,root)
    path = "data/fixture-hashes.tsv"
    open(joinpath(bundle,path),"w") do io
        println(io,"fixture\tsha256")
        for (dir,_,files) in walkdir(joinpath(root,"test","fixtures")), file in sort(files)
            source = joinpath(dir,file)
            println(io,replace(relpath(source,root),'\\'=>'/'),'\t',bytes2hex(sha256(read(source))))
        end
    end
    return path
end

"""Keep inventory runtime metadata and test its recorded file digests against the checkout."""
function package_inventory!(catalog,bundle,root,profiles)
    input = joinpath(profiles,"inventory")
    metadata = Dict{String,Any}()
    environment = joinpath(input,"environment.tsv")
    if isfile(environment)
        rows = read_evidence_table(environment).rows
        length(rows) == 1 && merge!(metadata,only(rows))
    end
    source_table = joinpath(input,"sources.tsv")
    if isfile(source_table)
        changed = String[]
        for row in read_evidence_table(source_table).rows
            source = release_path(root,row["file"])
            isfile(source) && bytes2hex(sha256(read(source))) == row["sha256"] || push!(changed,row["file"])
        end
        metadata["changed_sources"] = sort!(changed)
    end
    evidence!(catalog,"inventory","Authored method inventory",
        [copy_evidence(bundle,joinpath(input,name),"data/inventory/"*name)
         for name in ("environment.tsv","sources.tsv","definitions.tsv","methods.tsv")];metadata)
end

"""Verify every text report named by its producer and archive the exact corpus source."""
function package_text!(catalog,bundle,root,dir,cache)
    for (id,title,stem,files) in (
        ("text-raster","Cairo and Skia text comparisons","fonts",("fonts.html","fonts.tsv")),
        ("text-shaping","Independent Pango and HarfBuzz shaping","shaping",
         ("shaping-summary.tsv","shaping-glyphs.tsv","shaping-runs.tsv","shaping-reference.sha256","shaping-reference-glyphs.tsv")),
        ("text-gates","Text raster regression gates","raster-gate",("raster-gate.tsv",)))
        metadata_file = joinpath(dir,stem*".metadata.toml")
        metadata = isfile(metadata_file) ? TOML.parsefile(metadata_file) : Dict{String,Any}()
        for (file,digest) in get(metadata,"artifact_sha256",Dict())
            file in files || error("Unexpected text report artifact $file")
            input = release_path(dir,file)
            isfile(input) && bytes2hex(sha256(read(input))) == digest || error("Text report hash differs for $file")
        end
        paths = Union{Nothing,String}[copy_evidence(bundle,joinpath(dir,file),"data/"*file) for file in files]
        push!(paths,copy_evidence(bundle,metadata_file,"data/"*basename(metadata_file)))
        hashes = get(metadata,"source_sha256",Dict())
        for source in keys(hashes)
            archived = release_source!(cache,bundle,root,get(metadata,"revision",""),source,hashes)
            archived === nothing || push!(paths,archived*".html")
        end
        evidence!(catalog,id,title,paths;metadata)
    end
end

"""Decode the HTML entities used by the local report writers."""
unescape_report_link(link) = replace(link,"&amp;"=>"&","&quot;"=>"\"","&#39;"=>"'")

"""
    verify_release_report(bundle; check_coverage=false, check_documentation=false, check_host_timings=false)

Verify artifact hashes, local HTML links and archived stack locations offline.
Optional checks enforce unit coverage, the automated docstring audit and
timing of the recorded host inventory for the release revision.
Return the verified manifest.
"""
function verify_release_report(bundle;check_coverage=false,check_documentation=false,check_host_timings=false)
    manifest = TOML.parsefile(joinpath(bundle,"manifest.toml"))
    manifest["schema"] == 1 || error("Unsupported release evidence schema")
    for (path,info) in manifest["artifacts"]
        file = release_path(bundle,path)
        isfile(file) && filesize(file) == info["bytes"] && bytes2hex(sha256(read(file))) == info["sha256"] ||
            error("Release evidence is missing or changed: $path")
    end
    anchors = Dict{String,Set{String}}()
    ids(file) = get!(anchors,file) do
        Set(unescape_report_link(m.captures[1]) for m in eachmatch(r"\bid=[\"']([^\"']+)[\"']",read(file,String)))
    end
    checked = 0
    for path in keys(manifest["artifacts"])
        endswith(path,".html") || continue
        file = release_path(bundle,path)
        for m in eachmatch(r"(?i)<(?:a|img|script|link)\b[^>]*?\b(?:href|src)=[\"']([^\"']+)[\"']",read(file,String))
            link = unescape_report_link(only(m.captures))
            startswith(link,"data:image/png;base64,") && continue
            occursin(r"^(?:\w+:|/)",link) && error("Non-local URL $link in $path")
            location = split(link,'#';limit=2)
            target = isempty(first(location)) ? file : normpath(joinpath(dirname(file),first(location)))
            relative = replace(relpath(target,bundle),'\\'=>'/')
            (haskey(manifest["artifacts"],relative) || relative == "manifest.toml" && isfile(target)) ||
                error("Missing local link $link in $path")
            length(location) == 1 || location[2] in ids(target) || error("Missing anchor $link in $path")
            checked += 1
        end
    end
    stacks = verify_stack_sources(bundle,keys(manifest["artifacts"]))
    println("Verified ",length(manifest["artifacts"])," artifact hashes, ",checked,
        " local links and ",stacks," archived stack locations")
    if check_coverage
        issues = release_coverage_issues(manifest)
        isempty(issues) || error("Unit coverage release gate failed.\n"*join(issues,'\n'))
        verify_release_unit_counts(bundle,manifest)
        println("Unit coverage release gate passed for ",manifest["revision"])
    end
    if check_documentation
        issues = release_documentation_issues(manifest)
        isempty(issues) || error("Docstring release gate failed.\n"*join(issues,'\n'))
        verify_release_documentation(bundle,manifest)
        println("Automated docstring release gate passed for ",manifest["revision"])
    end
    if check_host_timings
        issues = release_host_timing_issues(manifest)
        isempty(issues) || error("Loaded host timing release gate failed.\n"*join(issues,'\n'))
        verify_release_host_timings(bundle,manifest)
        println("Loaded host timing release gate passed for ",manifest["revision"])
    end
    return manifest
end

function release_artifact_manifest(bundle)
    return Dict(replace(relpath(joinpath(dir,file),bundle),'\\'=>'/')=>
        Dict("bytes"=>filesize(joinpath(dir,file)),"sha256"=>bytes2hex(sha256(read(joinpath(dir,file)))))
        for (dir,_,files) in walkdir(bundle) for file in sort(files))
end

"""Describe source provenance from the producer's revision and any recorded source hashes."""
function evidence_revision(entry,revision,working_tree)
    isempty(entry["files"]) && return "unavailable"
    metadata = entry["metadata"]
    !isempty(get(metadata,"changed_sources",[])) && return "source hashes differ from checkout"
    !isempty(get(metadata,"missing_packages",[])) && return "maintained packages missing from coverage"
    !isempty(get(metadata,"package_identity_mismatches",[])) && return "package identities differ from checkout"
    revisions = get(metadata,"revisions",String[])
    haskey(metadata,"revision") && (revisions = [metadata["revision"]])
    isempty(revisions) && return "revision unrecorded"
    all(==(revision),revisions) && return working_tree ? "commit recorded, current checkout has changes" : "current commit"
    all(==(revision*" (working tree)"),revisions) && return "working-tree measurement"
    return "different recorded revision"
end

"""Summarize provenance and link the portable evidence files."""
function release_index(bundle,manifest)
    open(joinpath(bundle,"index.html"),"w") do io
        report_header(io,"Vellum release evidence")
        println(io,"<p>Checkout <code>",html_escape(manifest["revision"]),"</code> · ",
            manifest["working_tree"] ? "working tree changes present" : "clean checkout"," · assembled with Julia ",
            manifest["julia"]," on ",manifest["os"]," ",manifest["arch"],"</p>",
            "<p><a href=\"methods.html\">CPU and GPU methods</a> · ",
            "<a href=\"timelines.html\">GPU timelines</a> · ",
            "<a href=\"data/fixture-hashes.tsv\">Checkout fixture hashes</a> · ",
            "<a href=\"manifest.toml\">Evidence manifest</a></p>")
        for (title,issues) in (("Unit coverage release gate",release_coverage_issues(manifest)),
                               ("Automated docstring release gate",release_documentation_issues(manifest)),
                               ("Loaded host timing release gate",release_host_timing_issues(manifest)))
            println(io,"<h2>",title,"</h2>")
            if isempty(issues)
                println(io,"<p>Passed.</p>")
            else
                println(io,"<ul>")
                foreach(issue -> println(io,"<li>",html_escape(issue),"</li>"),issues)
                println(io,"</ul>")
            end
        end
        println(io,"<h2>Recorded evidence</h2>")
        for (id,entry) in sort!(collect(manifest["evidence"]);by=first)
            println(io,"<section><h3>",html_escape(entry["title"]),"</h3><p>",
                html_escape(entry["provenance"]),"</p>")
            metadata = entry["metadata"]
            if isempty(entry["files"])
                println(io,"<p>Measurements unavailable.</p>")
            elseif isempty(metadata)
                println(io,"<p>Run revision and metadata unavailable.</p>")
            else
                for (key,value) in sort!(collect(metadata);by=first)
                    value isa Union{AbstractString,AbstractVector} && isempty(value) && continue
                    value isa AbstractDict && continue
                    label = replace(key,'_'=>' ')
                    if key == "runs"
                        println(io,"<p>Coverage runs</p><ul>")
                        for run in value
                            fields = [run[k] for k in ("package","configuration","julia","os","arch") if haskey(run,k)]
                            println(io,"<li>",html_escape(join(fields," · ")),"</li>")
                        end
                        println(io,"</ul>")
                    else
                        display = value isa AbstractVector ? join(value,", ") : value
                        println(io,"<p>",html_escape(label)," · ",html_escape(display),"</p>")
                    end
                end
                changed = get(metadata,"changed_sources",String[])
                isempty(changed) || println(io,"<p>Recorded source hashes differ from the checkout in ",length(changed)," files.</p>")
            end
            isempty(entry["files"]) || println(io,"<ul>")
            for relative in entry["files"]
                println(io,"<li><a href=\"",html_escape(relative),"\">",html_escape(basename(relative)),"</a></li>")
            end
            isempty(entry["files"]) || println(io,"</ul>")
            println(io,"</section>")
        end
        println(io,"</html>")
    end
end

"""Assemble a relocatable release report from already measured evidence."""
function build_release_report(output;root=RELEASE_ROOT,coverage=joinpath(root,"reports","coverage"),
                              integration=joinpath(root,"reports","coverage-integration"),
                              profiles=joinpath(root,"profiles"),cpu=profiles,
                              text=joinpath(root,"reports","text-qualification"),
                              documentation=joinpath(root,"reports","docstrings"))
    ispath(output) && throw(ArgumentError("Report destination already exists: $output"))
    mkpath(dirname(output))
    mktempdir(dirname(output)) do bundle
        mkpath(joinpath(bundle,"data"))
        catalog = Dict{String,Any}()
        cache = Dict{Tuple{String,String,String},Union{Nothing,String}}()
        revision = strip(read(`git -C $root rev-parse HEAD`,String))
        dirty = !isempty(strip(read(`git -C $root status --porcelain`,String)))
        package_coverage!(catalog,bundle,root,coverage,"coverage-unit","Unit line coverage")
        package_coverage!(catalog,bundle,root,integration,"coverage-driver","Driver integration coverage")
        provenance = package_cpu!(catalog,bundle,root,cpu,cache)
        open(joinpath(bundle,"methods.html"),"w") do io
            report_header(io,"CPU and GPU method timings")
            println(io,"<p><a href=\"index.html\">Release evidence</a></p>")
            empty_provenance = (revision="",hashes=Dict{String,String}(),verified_inputs=Set{String}())
            for (id,title,dir,known) in (
                ("cpu-methods","Direct host method timings",cpu,provenance),
                ("gpu","CUDA device method timings",profiles,empty_provenance),
                ("vulkan-methods","Vulkan device method timings",profiles,empty_provenance),
                ("vulkan-window-x11","X11 Vulkan window timings",profiles,empty_provenance),
                ("vulkan-window-wayland","Wayland Vulkan window timings",profiles,empty_provenance))
                timing_table(io,catalog,bundle,root,dir,cache,known,id,title)
            end
            sampled_stack_table(io,bundle,root,cpu,cache,provenance)
            println(io,"</html>")
        end
        package_timelines!(catalog,bundle,root,profiles,cache)
        package_text!(catalog,bundle,root,text,cache)
        package_inventory!(catalog,bundle,root,profiles)
        package_documentation!(catalog,bundle,root,documentation)
        package_fixtures(bundle,root)
        manifest = Dict("schema"=>1,"revision"=>revision,"working_tree"=>dirty,
            "assembled_utc"=>string(now(UTC))*"Z","julia"=>string(VERSION),"os"=>string(Sys.KERNEL),
            "arch"=>string(Sys.ARCH),"evidence"=>catalog)
        for entry in values(catalog)
            entry["provenance"] = evidence_revision(entry,revision,dirty)
        end
        release_index(bundle,manifest)
        manifest["artifacts"] = release_artifact_manifest(bundle)
        open(io->TOML.print(io,manifest;sorted=true),joinpath(bundle,"manifest.toml"),"w")
        verify_release_report(bundle)
        mv(bundle,output)
    end
    println("Wrote ",joinpath(output,"index.html"))
    return output
end

function release_report_main(args)
    if !isempty(args) && first(args) in ("--verify","--check-coverage","--check-documentation","--check-host-timings")
        length(args) == 2 || throw(ArgumentError("pass one report directory to $(first(args))"))
        return verify_release_report(abspath(last(args));check_coverage=first(args) == "--check-coverage",
            check_documentation=first(args) == "--check-documentation",
            check_host_timings=first(args) == "--check-host-timings")
    end
    iseven(length(args)) || throw(ArgumentError("release report options require a path"))
    options = Dict{Symbol,String}()
    output = joinpath(RELEASE_ROOT,"reports","release")
    for i in 1:2:length(args)
        flag,value = args[i],abspath(args[i+1])
        flag in ("--output","--coverage","--integration","--profiles","--cpu","--text","--documentation") ||
            throw(ArgumentError("unknown release report option $flag"))
        if flag == "--output"
            output = value
        else
            options[Symbol(flag[3:end])] = value
        end
    end
    return build_release_report(output;options...)
end

if abspath(PROGRAM_FILE) == @__FILE__
    release_report_main(ARGS)
end
