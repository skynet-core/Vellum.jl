using Test
include("../coverage.jl")

@testset "Borrowed EGL coverage selection" begin
    @test_throws "unit coverage runner selects its own test arguments" run_coverage_tests("unit",true,["egl-surfaceless"],pwd())
    @test_throws "expected egl-surfaceless or egl-x11" run_coverage_tests("integration",true,["egl"],pwd())
    if Sys.islinux() || Sys.isfreebsd()
        withenv("DISPLAY"=>nothing) do
            @test_throws "X11 EGL driver coverage requires DISPLAY" run_coverage_tests("integration",true,["egl-x11"],pwd())
        end
    end
end

@testset "Julia coverage of browser macro calls" begin
    source = """
        function generated(value)
            render(@browser input -> begin
                prepared(input)
                return input*2
            end); return verify(value)
        end
        unchanged() = begin
            runtime(value)
        end
        """
    function classified(browser_bindings;hit=nothing)
        counts = fill!(Vector{CoverageTools.CovCount}(undef,countlines(IOBuffer(source))),nothing)
        counts[3] = hit
        file = CoverageTools.FileCoverage("test/example.jl",source,counts)
        return amend_package_coverage!(file,browser_bindings).coverage
    end
    @test classified(false)[3:4] == [0,0]
    adjusted = classified(true)
    @test adjusted[3:4] == [nothing,nothing]
    @test adjusted[5] == 0
    @test adjusted[8] == 0
    @test classified(true;hit=12)[3] == 12
end

@testset "Qualified Vellum browser coverage" begin
    source = """
        function generated(value)
            render(Vellum.@browser input -> begin
                prepared(input)
                return input*2
            end); return verify(value)
        end
        function other(value)
            render(Other.@browser input -> begin
                unrelated(input)
                return input+1
            end); return verify(value)
        end
        """
    function classified(enabled;hit=nothing)
        counts = fill!(Vector{CoverageTools.CovCount}(undef,countlines(IOBuffer(source))),nothing)
        counts[3] = hit
        file = CoverageTools.FileCoverage("test/qualified.jl",source,counts)
        return amend_package_coverage!(file,enabled).coverage
    end
    original = classified(false)
    adjusted = classified(true)
    @test adjusted[3:4] == [nothing,nothing]
    @test adjusted[2] == original[2]
    @test adjusted[5] == original[5]
    @test adjusted[9:10] == original[9:10]
    @test classified(true;hit=19)[3] == 19
    @test "c946e20c-62ba-45fc-8430-41a1d1684b29" in BROWSER_BINDING_PACKAGES
end

"""Create a testable package with one selected branch and an unloaded extension."""
function write_coverage_fixture(root,name,uuid;dependency=nothing)
    for folder in ("src","ext","test")
        mkpath(joinpath(root,folder))
    end
    dependencies = dependency === nothing ? "" : "[deps]\n$(dependency.name) = \"$(dependency.uuid)\"\n"
    write(joinpath(root,"Project.toml"),"""
        name = "$name"
        uuid = "$uuid"
        version = "0.1.0"
        $dependencies
        [extras]
        Test = "8dfed614-e22c-5e08-85e1-65c5234f0b40"

        [targets]
        test = ["Test"]
        """)
    write(joinpath(root,"src","$name.jl"),"""
        module $name
        include("branch.jl")
        end
        """)
    write(joinpath(root,"src","branch.jl"),"""
        function choose(flag)
            if flag
                return :on
            end
            return :off
        end
        """)
    write(joinpath(root,"ext","Unloaded.jl"),"""
        function dormant()
            return 17
        end
        """)
    test = dependency === nothing ? "@test $name.choose(true) === :on" :
           "using $(dependency.name)\n@test $(dependency.name).choose(false) === :off\n@test $name.choose(false) === :off"
    write(joinpath(root,"test","runtests.jl"),"using Test, $name\n$test\n")
    return coverage_package(root)
end

"""The fixture's deliberately unloaded extension keeps every report below the unit gate."""
function report_below_gate(root,args,report)
    @test_throws "unit coverage is below 95%" coverage_main([args;"--output";report];root)
    return TOML.parsefile(splitext(report)[1]*".counts.toml")
end

@testset "Revision-aware coverage merging" begin
    mktempdir() do scratch
        core = write_coverage_fixture(joinpath(scratch,"core"),"CoreFixture","52514a28-6313-418d-8eca-1ed62563c355")
        provider = write_coverage_fixture(joinpath(scratch,"provider"),"ProviderFixture","fec2460d-43e7-4ee2-a901-725fba8bd22a";
                                          dependency=core)
        a,b,combined = (joinpath(scratch,name*".tsv") for name in ("core","provider","combined"))
        first_run = report_below_gate(core.root,String[],a)
        second_run = report_below_gate(core.root,["--package",provider.root,"--test",provider.name],b)
        counts(record,package,path) = record["packages"][package.uuid]["files"][path]["counts"]
        @test counts(first_run,core,"src/branch.jl")[3] > 0
        @test counts(first_run,core,"src/branch.jl")[5] == 0
        @test counts(second_run,core,"src/branch.jl")[3] == 0
        @test counts(second_run,core,"src/branch.jl")[5] > 0
        @test isempty(filter(>(0),counts(second_run,provider,"ext/Unloaded.jl")))
        @test 0 in counts(second_run,provider,"ext/Unloaded.jl")
        a_bundle,b_bundle = (splitext(file)[1]*".counts.toml" for file in (a,b))
        absent = report_below_gate(core.root,["--package",provider.root,"--merge",a_bundle],
                                  joinpath(scratch,"unloaded.tsv"))
        @test maximum(counts(absent,provider,"src/branch.jl")) == 0
        arguments = ["--package",provider.root,"--merge",a_bundle,b_bundle]
        merged = report_below_gate(core.root,arguments,combined)
        @test length(merged["runs"]) == 2
        older = deepcopy(first_run)
        older["schema"] = 2
        @test_throws "coverage schema mismatch" merge_coverage_bundle!(deepcopy(merged),older)
        core_counts = counts(merged,core,"src/branch.jl")
        @test core_counts[3] == counts(first_run,core,"src/branch.jl")[3]
        @test core_counts[5] == counts(second_run,core,"src/branch.jl")[5]
        @test counts(merged,provider,"src/branch.jl")[5] > 0

        stem = splitext(combined)[1]
        totals = split.(readlines(stem*"-packages.tsv"),'\t';keepempty=true)
        @test last(totals)[1] == "TOTAL"
        @test parse(Int,last(totals)[5]) == sum(parse(Int,row[5]) for row in totals[2:end-1])
        @test occursin("ProviderFixture/src/branch.jl",read(combined,String))
        lcov_files = CoverageTools.LCOV.readfile(stem*".info")
        @test Set(getproperty.(lcov_files,:filename)) ⊇ Set(("src/branch.jl",joinpath(provider.root,"src","branch.jl")))
        html = read(stem*".html",String)
        @test occursin("id=\"ProviderFixture/src/branch.jl:1\"",html)
        @test occursin("Package totals",html)

        @test_throws "duplicate coverage run" coverage_main([arguments;a_bundle];root=core.root)
        @test_throws "coverage mode mismatch" coverage_main(["--integration";arguments];root=core.root)
        @test_throws "include the coverage package" coverage_main(["--merge",b_bundle];root=core.root)
        another_revision = joinpath(scratch,"another-revision.toml")
        first_run["revision"] = "different"
        open(io->TOML.print(io,first_run),another_revision,"w")
        @test_throws "coverage revision mismatch" coverage_main(["--merge",another_revision];root=core.root)
        branch = joinpath(core.root,"src","branch.jl")
        write(branch,replace(read(branch,String),":off"=>":old"))
        @test_throws "coverage source changed" coverage_main(arguments;root=core.root)
    end
end

@testset "Local coverage dependency closure" begin
    mktempdir() do dir
        ids = ("9a64ce6c-8463-4f49-964b-1b8432fbe100",
               "9a64ce6c-8463-4f49-964b-1b8432fbe101",
               "9a64ce6c-8463-4f49-964b-1b8432fbe102",
               "9a64ce6c-8463-4f49-964b-1b8432fbe103")
        root = name -> joinpath(dir,name)
        a = write_coverage_fixture(root("CoverageA"),"CoverageA",ids[1])
        b = write_coverage_fixture(root("CoverageB"),"CoverageB",ids[2];dependency=(name="CoverageC",uuid=ids[3]))
        c = write_coverage_fixture(root("CoverageC"),"CoverageC",ids[3])
        d = write_coverage_fixture(root("CoverageD"),"CoverageD",ids[4])
        open(joinpath(a.root,"Project.toml"),"a") do io
            write(io,"\n[weakdeps]\nCoverageB = \"$(b.uuid)\"\n")
        end
        open(joinpath(b.root,"Project.toml"),"a") do io
            write(io,"\n[weakdeps]\nCoverageD = \"$(d.uuid)\"\n")
        end
        packages = [a,b,c,d]
        copies = Dict(p.uuid=>p.root for p in packages)
        dependencies = coverage_local_dependencies(packages,a,copies)
        @test Set(p.path for p in dependencies) == Set([b.root,c.root])
    end
end
