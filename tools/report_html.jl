import LibGit2

"""Identify installed sources by revision, marking uncommitted changes or a package-only installation."""
function profile_revision()
    root = pkgdir(Vellum)
    ispath(joinpath(root,".git")) || return string("package ",pkgversion(Vellum))
    repo = LibGit2.GitRepo(root)
    try
        return string(LibGit2.head_oid(repo),LibGit2.isdirty(repo) ? " (working tree)" : "")
    finally
        close(repo)
    end
end

html_escape(s) = replace(string(s), '&'=>"&amp;", '<'=>"&lt;", '>'=>"&gt;", '"'=>"&quot;")

"""Link a method location to the highlighted line in the local unit-coverage report."""
function profile_source_link(dir,source,line)
    root = pkgdir(Vellum)
    coverage = joinpath(root,"reports","coverage.html")
    location = replace(string(source), '\\'=>'/')
    path = if isfile(coverage) && (startswith(location,"src/") || startswith(location,"ext/"))
        relpath(coverage,dir)*"#"*location*":"*string(line)
    else
        relpath(joinpath(root,source),dir)
    end
    return "<a href=\""*html_escape(replace(path,'\\'=>'/'))*"\">"*html_escape(location)*":"*string(line)*"</a>"
end

function report_header(io, title)
    println(io, """<!doctype html><html lang="en"><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1"><title>$(html_escape(title))</title>
    <style>
    body{font:16px system-ui,sans-serif;max-width:90rem;margin:auto;padding:2rem;color:#19242a}
    h1,h2{line-height:1.2}table{border-collapse:collapse;width:100%;font-variant-numeric:tabular-nums}
    th,td{text-align:left;padding:.3rem .6rem;border-bottom:1px solid #d7dfe1}
    summary{cursor:pointer;padding:.4rem} pre{overflow:auto;line-height:1.5}
    .line{display:block}.hits,.miss,.blank{display:inline-block;width:12ch;text-align:right;
    margin-right:1em;padding:0 .5em;user-select:none}.hits{background:#d8f3dd}.miss{background:#ffdcd6}
    .blank{color:#6c7274}a{color:#075b88}meter{width:9rem}small{color:#40494b}
    </style><h1>$(html_escape(title))</h1>""")
end

"""Write coverage totals, run provenance and highlighted source lines for one workload class."""
function coverage_html(path,files,packages,bundle)
    hits, total = CoverageTools.get_summary(files)
    integration = bundle["mode"] == "integration"
    open(path,"w") do io
        report_header(io,integration ? "Vellum real-driver integration coverage" : "Vellum unit test coverage")
        ratio = total == 0 ? "—" : string(round(100hits/total;digits=2),"%")
        println(io,"<p><strong>",ratio,"</strong> of executable source lines covered (",
                hits," of ",total,"). ",integration ? "Driver workloads." : "Unit-test release minimum: 95%.","</p>")
        println(io,"<p>Revision <code>",html_escape(bundle["revision"]),"</code> · ",
                length(bundle["runs"])," test runs</p><h2>Package totals</h2>",
                "<table><tr><th>Package</th><th>Revision</th><th>Covered</th><th>Executable</th></tr>")
        for row in packages
            println(io,"<tr><td>",html_escape(row.name),"</td><td>",html_escape(row.revision),
                    "</td><td>",row.covered,"</td><td>",row.executable,"</td></tr>")
        end
        println(io,"<tr><th>Combined</th><td></td><td>",hits,"</td><td>",total,"</td></tr></table>",
                "<h2>Test runs</h2><ul>")
        for (_,run) in sort!(collect(bundle["runs"]);by=first)
            description = join((run["package"],run["configuration"],"Julia "*run["julia"],
                                run["os"]*" "*run["arch"])," · ")
            println(io,"<li>",html_escape(description),"</li>")
        end
        println(io,"</ul><h2>Source coverage</h2>")
        println(io,"<p>Expand a file to inspect its source. Each numbered line shows its execution count. A dash marks a non-executable line.</p>")
        for file in sort(files;by=f->f.filename)
            c,t = CoverageTools.get_summary(file)
            name = html_escape(replace(file.filename,'\\'=>'/'))
            ratio = t == 0 ? "—" : string(round(100c/t;digits=1), "%")
            println(io,"<details><summary><meter min=0 max=",max(t,1)," value=",c,"></meter> ",name," · ",ratio,
                    " (",c,"/",t,")</summary><pre>")
            for (n,line) in enumerate(eachline(IOBuffer(file.source)))
                count = get(file.coverage,n,nothing)
                class = isnothing(count) ? "blank" : iszero(count) ? "miss" : "hits"
                print(io,"<span class=line id=\"",name,":",n,"\"><span class=",class,">",n," | ",something(count,"–"),
                      "</span>",html_escape(line),"</span>")
            end
            println(io,"</pre></details>")
        end
        println(io,"</html>")
    end
end

"""Render device latency distributions and the inventory of methods missing a device measurement."""
function gpu_html(tsv)
    rows = readlines(tsv)
    open(splitext(tsv)[1]*".html","w") do io
        report_header(io,"Vellum GPU profile")
        for line in rows[1:2]
            println(io,"<p>",html_escape(chopprefix(line,"# ")),"</p>")
        end
        entries = [split(line,'\t') for line in rows[4:end]]
        peak = maximum((parse(Float64,r[3]) for r in entries if !isempty(r[3]));init=1.0)
        println(io,"<p>Each row measures one CUDA device workload.</p>")
        vk_methods = joinpath(dirname(tsv),"vulkan-methods.tsv")
        if isfile(vk_methods)
            println(io,"<p><a href='vulkan-methods.html'>Vulkan device method timings</a> · ",
                    "<a href='vulkan.html'>Vulkan frame profile</a></p>")
        end
        println(io,"<table><tr><th>Function or blend mode</th><th>Inputs</th><th>Median device time (µs)</th><th>p95 (µs)</th><th>Definition</th><th>Status</th></tr>")
        for row in entries
            name,n,median,status = row
            p95 = length(row)>=8 ? row[8] : "—"
            bar = isempty(median) ? "—" : "<meter max=$peak value=$median></meter> $median"
            println(io,"<tr><td>",html_escape(name),"</td><td>",html_escape(n),"</td><td>",bar,
                    "</td><td>",html_escape(p95),"</td><td>",profile_source_link(dirname(tsv),row[6],row[7]),
                    "</td><td>",html_escape(status),"</td></tr>")
        end
        println(io,"</table>")
        cpu = joinpath(dirname(tsv),"cpu.tsv")
        if isfile(cpu)
            measured = Set((r[5],r[6],r[7]) for r in entries if !isempty(r[3]))
            if isfile(vk_methods)
                for line in Iterators.drop(readlines(vk_methods),1)
                    r = split(line,'\t')
                    endswith(rows[1],r[10]) && push!(measured,(r[2],r[3],r[4]))
                end
            end
            missing = [r for r in (split(line,'\t') for line in Iterators.drop(readlines(cpu),1))
                       if (r[1],r[2],r[3]) ∉ measured]
            println(io,"<details><summary>",length(missing)," package methods without a device measurement</summary>",
                    "<p>This inventory includes host operations such as file I/O and window management.</p>",
                    "<table><tr><th>Method</th><th>Defined at</th></tr>")
            for (method,file,line,_) in missing
                println(io,"<tr><td>",html_escape(method),"</td><td>",profile_source_link(dirname(tsv),file,line),"</td></tr>")
            end
            println(io,"</table></details>")
        end
        println(io,"</html>")
    end
end
