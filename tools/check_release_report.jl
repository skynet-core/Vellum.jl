using Test
include("release_report.jl")

"""Write a small report fixture and hash its current assets."""
function fixture_manifest(directory)
    manifest = Dict("schema"=>1,"artifacts"=>release_artifact_manifest(directory))
    delete!(manifest["artifacts"],"manifest.toml")
    open(io->TOML.print(io,manifest;sorted=true),joinpath(directory,"manifest.toml"),"w")
end

@testset "Offline release report validation" begin
    mktempdir() do directory
        write(joinpath(directory,"index.html"),"<a href='source.html#L2'>Source</a>")
        write(joinpath(directory,"source.html"),"<span id='L2'>Definition</span>")
        fixture_manifest(directory)
        @test verify_release_report(directory)["schema"] == 1
        write(joinpath(directory,"source.html"),"<span id='L3'>Moved</span>")
        @test_throws "missing or changed" verify_release_report(directory)
        fixture_manifest(directory)
        @test_throws "Missing anchor" verify_release_report(directory)
        write(joinpath(directory,"index.html"),"<img src='https://example.test/external.png'>")
        fixture_manifest(directory)
        @test_throws "Non-local URL" verify_release_report(directory)
        @test_throws ArgumentError release_path(directory,"../elsewhere")
    end
end

@testset "Browser timeline revision" begin
    mktempdir() do directory
        revision = repeat("a",40)
        input = mkpath(joinpath(directory,"profiles"))
        bundle = mkpath(joinpath(directory,"report"))
        rows = "frame\thost_ms\tdevice_ns\tread_ms\n1\t0.2\t300\t0.1\n"
        write(joinpath(input,"webgl2.tsv"),"# Browser · $revision (working tree)\n"*rows)
        write(joinpath(input,"webgpu.tsv"),"# Browser · $revision\n"*rows)
        catalog = Dict()
        package_timelines!(catalog,bundle,directory,input,Dict())
        @test evidence_revision(catalog["webgl2"],revision,false) == "working-tree measurement"
        @test evidence_revision(catalog["webgpu"],revision,false) == "current commit"
    end
end

@testset "Coverage source provenance" begin
    mktempdir() do root
        relative = "src/example.jl"
        write(joinpath(root,"Project.toml"),"name = \"CoreFixture\"\nuuid = \"root\"\nversion = \"0.1.0\"\n")
        mkpath(joinpath(root,"src"))
        write(joinpath(root,relative),"f() = 1\n")
        hash = bytes2hex(sha256(read(joinpath(root,relative))))
        revision = repeat("a",40)
        package = Dict("name"=>"CoreFixture","revision"=>revision,
            "files"=>Dict(relative=>Dict("sha256"=>hash,"counts"=>[1])))
        bundle = Dict("schema"=>2,"packages"=>Dict("root"=>package),"root_uuid"=>"root",
            "mode"=>"unit","revision"=>revision,"runs"=>Dict("fixture"=>Dict("package"=>"CoreFixture")))
        stem = joinpath(root,"report")
        save_bundle() = open(io->TOML.print(io,bundle),stem*".counts.toml","w")
        save_bundle()
        unchanged = release_coverage(root,stem)
        @test unchanged["covered"] == unchanged["executable"] == 1
        @test isempty(unchanged["changed_sources"])
        write(joinpath(root,relative),"f() = 2\n")
        changed = release_coverage(root,stem)
        @test changed["changed_sources"] == [relative]
        entry = Dict("files"=>["coverage.html"],"metadata"=>changed)
        @test evidence_revision(entry,bundle["revision"],true) == "source hashes differ from checkout"

        write(joinpath(root,relative),"f() = 1\n")
        provider = joinpath(root,"packages","ProviderFixture")
        mkpath(joinpath(provider,"src"))
        write(joinpath(provider,"Project.toml"),"name = \"ProviderFixture\"\nuuid = \"provider\"\nversion = \"0.1.0\"\n")
        write(joinpath(provider,relative),"f() = 1\n")
        @test release_coverage(root,stem)["missing_packages"] == ["ProviderFixture"]
        bundle["packages"]["provider"] = Dict("name"=>"ProviderFixture","revision"=>"version:0.1.0",
            "files"=>Dict(relative=>Dict("sha256"=>hash,"counts"=>[0])))
        bundle["packages"]["extra"] = Dict("name"=>"ExtraFixture","revision"=>"version:0.1.0",
            "files"=>Dict(relative=>Dict("sha256"=>hash,"counts"=>fill(1,100))))
        save_bundle()
        covered = release_coverage(root,stem)
        @test (covered["covered"],covered["executable"]) == (1,2)
        @test covered["unlisted_packages"] == ["extra"]
        @test isempty(covered["missing_packages"])
        write(joinpath(provider,relative),"f() = 4\n")
        @test release_coverage(root,stem)["changed_sources"] == ["ProviderFixture/$relative"]
        write(joinpath(provider,relative),"f() = 1\n")
        bundle["packages"]["provider"]["revision"] = "version:1.0.0"
        save_bundle()
        @test release_coverage(root,stem)["package_identity_mismatches"] == ["ProviderFixture"]
    end
end

@testset "Unit coverage release gate" begin
    revision = repeat("a",40)
    file = "data/coverage-unit.counts.toml"
    run = Dict("package"=>"Vellum","revision"=>revision,"working_tree"=>false)
    metadata = Dict{String,Any}("mode"=>"unit","revision"=>revision,"covered"=>95,"executable"=>100,
        "coverage_schema"=>3,"changed_sources"=>String[],"missing_packages"=>String[],
        "package_identity_mismatches"=>String[],"expected_packages"=>["Vellum"],
        "runs"=>[run])
    entry = Dict("files"=>[file],"metadata"=>metadata)
    manifest = Dict("revision"=>revision,"working_tree"=>false,"evidence"=>Dict("coverage-unit"=>entry))
    @test isempty(release_coverage_issues(manifest))
    for (key,value,message) in (("coverage_schema",2,"earlier accounting"),("covered",94,"below 95%"),
                                ("revision",repeat("b",40),"different revision"),
                                ("changed_sources",["src/ex.jl"],"digests"),
                                ("missing_packages",["Other"],"missing from coverage"))
        saved = metadata[key]
        metadata[key] = value
        @test occursin(message,only(release_coverage_issues(manifest)))
        metadata[key] = saved
    end
    manifest["working_tree"] = true
    @test occursin("working tree",only(release_coverage_issues(manifest)))
    manifest["working_tree"] = false
    run["working_tree"] = true
    @test occursin("clean release-revision provenance",only(release_coverage_issues(manifest)))
    run["working_tree"] = false
    mktempdir() do directory
        mkpath(joinpath(directory,"data"))
        files = Dict("src/sample.jl"=>Dict("counts"=>[ones(Int,95);zeros(Int,5)]))
        counters = Dict("schema"=>3,"revision"=>revision,"mode"=>"unit",
            "runs"=>Dict("fixture"=>copy(run)),
            "packages"=>Dict("root"=>Dict("name"=>"Vellum","files"=>files)))
        open(io->TOML.print(io,counters),joinpath(directory,file),"w")
        manifest["schema"] = 1
        manifest["artifacts"] = release_artifact_manifest(directory)
        write_manifest() = open(io->TOML.print(io,manifest),joinpath(directory,"manifest.toml"),"w")
        write_manifest()
        @test verify_release_report(directory;check_coverage=true)["revision"] == revision
        metadata["covered"] = 96
        write_manifest()
        @test_throws "totals differ from the raw counters" verify_release_report(directory;check_coverage=true)
    end
end

@testset "CPU outputs belong to the recorded run" begin
    mktempdir() do directory
        input = mkpath(joinpath(directory,"input"))
        output = mkpath(joinpath(directory,"bundle"))
        write(joinpath(input,"cpu.tsv"),"replaced sample table")
        expected = bytes2hex(sha256("original sample table"))
        open(joinpath(input,"cpu.cpuprofile"),"w") do io
            JSON.print(io,Dict("metadata"=>Dict("artifact_sha256"=>Dict("cpu.tsv"=>expected))))
        end
        @test_throws "CPU profile input hash differs" package_cpu!(Dict(),output,directory,input,Dict())
    end
end

@testset "Device timing outputs belong to the recorded run" begin
    mktempdir() do directory
        input = mkpath(joinpath(directory,"input"))
        output = mkpath(joinpath(directory,"bundle"))
        write(joinpath(input,"vulkan-methods.tsv"),"function\nchanged\n")
        metadata = Dict("sample_table_sha256"=>bytes2hex(sha256("function\noriginal\n")))
        open(io->TOML.print(io,metadata),joinpath(input,"vulkan-methods.metadata.toml"),"w")
        @test_throws "Sample table hash differs" timing_table(IOBuffer(),Dict(),output,directory,input,Dict(),
            nothing,"vulkan-methods","Vulkan timing fixture")

        summary,raw = "interval\nblit\n","frame\n1\n2\n"
        write(joinpath(input,"vulkan-window-x11.tsv"),summary)
        raw_path = joinpath(input,"vulkan-window-x11.samples.tsv")
        write(raw_path,raw)
        metadata = Dict{String,Any}("sample_table_sha256"=>bytes2hex(sha256(summary)),
            "raw_samples_sha256"=>bytes2hex(sha256(raw)),"sample_count"=>2,
            "revision"=>"fixture","source_sha256"=>Dict{String,String}())
        save_metadata() = open(io->TOML.print(io,metadata),joinpath(input,"vulkan-window-x11.metadata.toml"),"w")
        save_metadata()
        catalog,html = Dict(),IOBuffer()
        timing_table(html,catalog,output,directory,input,Dict(),nothing,"vulkan-window-x11","Window fixture")
        @test "data/vulkan-window-x11.samples.tsv" in catalog["vulkan-window-x11"]["files"]
        @test occursin("href=\"data/vulkan-window-x11.samples.tsv\"",String(take!(html)))
        write(raw_path,"frame\n1\n")
        @test_throws "Raw sample table missing or changed" timing_table(IOBuffer(),Dict(),mktempdir(directory),directory,input,
            Dict(),nothing,"vulkan-window-x11","Window fixture")
        metadata["raw_samples_sha256"] = bytes2hex(sha256(read(raw_path)))
        save_metadata()
        @test_throws "Raw sample count differs" timing_table(IOBuffer(),Dict(),mktempdir(directory),directory,input,Dict(),
            nothing,"vulkan-window-x11","Window fixture")
    end
end

@testset "Loaded host timing release gate" begin
    mktempdir() do bundle
        data = mkpath(joinpath(bundle,"data"))
        revision = repeat("b",40)
        inventory = "method\tsource\tline\tinclusive_samples\nexample\tsrc/v.jl\t1\t8\n"
        columns = "name\tmethod\tsource\tline\tinputs\tsamples\tmedian_ns\tp95_ns\tallocations\tbytes\trevision\tjulia\tcpu\n"
        valid = "fixture\texample\tsrc/v.jl\t1\t8\t51\t100\t120\t0\t0\t$revision\t1.13.4\tfixture\n"
        stacks = Dict("files"=>["data/cpu.tsv","data/cpu.cpuprofile"],"metadata"=>Dict{String,Any}(
            "revision"=>revision,"verified_run_inputs"=>["cpu.tsv","cpu-methods.tsv"],
            "inventoried_methods"=>1,"methods_without_direct_timing"=>0))
        evidence = Dict("cpu-stacks"=>stacks,"cpu-methods"=>Dict("files"=>["data/cpu-methods.tsv"]))
        manifest = Dict{String,Any}("schema"=>1,"revision"=>revision,"working_tree"=>false,"evidence"=>evidence)
        function save_tables(timed;recorded=timed)
            write(joinpath(data,"cpu.tsv"),inventory)
            write(joinpath(data,"cpu-methods.tsv"),timed)
            metadata = Dict("revision"=>revision,"artifact_sha256"=>Dict(
                "cpu.tsv"=>bytes2hex(sha256(inventory)),"cpu-methods.tsv"=>bytes2hex(sha256(recorded))))
            open(io->JSON.print(io,Dict("nodes"=>[],"samples"=>[],"metadata"=>metadata)),joinpath(data,"cpu.cpuprofile"),"w")
            manifest["artifacts"] = release_artifact_manifest(bundle)
            pop!(manifest["artifacts"],"manifest.toml",nothing)
            open(io->TOML.print(io,manifest;sorted=true),joinpath(bundle,"manifest.toml"),"w")
        end
        save_tables(columns*valid)
        @test release_report_main(["--check-host-timings",bundle])["revision"] == revision
        gc_columns = chomp(columns)*"\tgc_collections\tgc_time_ns\n"
        save_tables(gc_columns*chomp(valid)*"\t2\t45000\n")
        @test verify_release_report(bundle;check_host_timings=true)["revision"] == revision
        save_tables(gc_columns*chomp(valid)*"\t2\t-1\n")
        @test_throws "Invalid GC measurement" verify_release_report(bundle;check_host_timings=true)
        save_tables(chomp(columns)*"\tgc_collections\n"*chomp(valid)*"\t2\n")
        @test_throws "Incomplete host GC measurement" verify_release_report(bundle;check_host_timings=true)
        stacks["metadata"]["methods_without_direct_timing"] = 1
        @test occursin("1 of 1 loaded host methods",only(release_host_timing_issues(manifest)))
        stacks["metadata"]["methods_without_direct_timing"] = 0
        manifest["working_tree"] = true
        @test occursin("working tree",only(release_host_timing_issues(manifest)))
        manifest["working_tree"] = false
        save_tables(columns)
        @test_throws "inventory totals differ from the raw tables" verify_release_report(bundle;check_host_timings=true)
        save_tables(columns*replace(valid,"\t100\t120\t"=>"\t120\t100\t"))
        @test_throws "Invalid host measurement" verify_release_report(bundle;check_host_timings=true)
        save_tables(columns;recorded=columns*valid)
        @test_throws "Host timing table hash differs" verify_release_report(bundle;check_host_timings=true)
    end
end

@testset "Maintained package source links" begin
    mktempdir() do directory
        root = mkpath(joinpath(directory,"checkout"))
        bundle = mkpath(joinpath(directory,"bundle"))
        relative = "packages/Provider/src/implementation.jl"
        file = joinpath(root,relative)
        mkpath(dirname(file))
        source = "sample() = 42\n"
        write(file,source)
        hashes = Dict(relative=>bytes2hex(sha256(source)))
        link = source_cell(Dict(),bundle,root,"working tree",relative,"1",hashes)
        @test occursin("sources/working-tree/$relative.html#L1",link)
        @test read(joinpath(bundle,"sources","working-tree",relative),String) == source
    end
end

@testset "Release documentation scope and provenance" begin
    mktempdir() do directory
        root = mkpath(joinpath(directory,"checkout"))
        file = joinpath(mkpath(joinpath(root,"src")),"fixture.jl")
        write(file,"\"    answer()\\n\\nReturn the fixture value.\"\nanswer() = 1\n")
        stem = joinpath(directory,"audit")
        @test check_docstrings(root,stem*".tsv";check=true) == Dict(:matched=>1)
        revision = repeat("d",40)
        provenance_file = stem*".metadata.toml"
        provenance = TOML.parsefile(provenance_file)
        provenance["revision"] = revision
        provenance["working_tree"] = false
        open(io -> TOML.print(io,provenance),provenance_file,"w")
        bundle = mkpath(joinpath(directory,"bundle"))
        catalog = Dict{String,Any}()
        package_documentation!(catalog,bundle,root,stem)
        manifest = Dict("schema"=>1,"revision"=>revision,"working_tree"=>false,"evidence"=>catalog,
                        "artifacts"=>release_artifact_manifest(bundle))
        write_manifest() = open(io -> TOML.print(io,manifest),joinpath(bundle,"manifest.toml"),"w")
        write_manifest()
        @test isempty(release_documentation_issues(manifest))
        @test verify_release_report(bundle;check_documentation=true)["revision"] == revision
        audit = catalog["documentation"]["metadata"]
        audit["definitions"] = 2
        write_manifest()
        @test_throws "totals differ from the packaged audit" verify_release_report(bundle;check_documentation=true)
        audit["definitions"] = 1
        audit["definite_gaps"] = 1
        @test occursin("1 definite docstring gaps",only(release_documentation_issues(manifest)))
        audit["definite_gaps"] = 0
        audit["working_tree"] = true
        @test occursin("clean release-revision provenance",only(release_documentation_issues(manifest)))

        write(file,read(file,String)*"another() = 2\n")
        write(joinpath(root,"src","new.jl"),"new_method() = 3\n")
        changed = Dict{String,Any}()
        package_documentation!(changed,mkpath(joinpath(directory,"changed")),root,stem)
        @test changed["documentation"]["metadata"]["changed_sources"] == ["src/fixture.jl","src/new.jl"]
        open(io -> println(io,"missing\t1"),stem*"-summary.tsv","a")
        @test_throws "summary table differs from its recorded digest" package_documentation!(Dict(),bundle,root,stem)
    end
end
