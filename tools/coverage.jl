# julia --project=tools/coverage tools/coverage.jl [--integration] [report.tsv]
using Pkg, Logging

if abspath(PROGRAM_FILE) == @__FILE__
    Pkg.instantiate(;allow_autoprecomp=false)
end
include("coverage/model.jl")
include("consumer.jl")
include("package_layout.jl")
include("report_html.jl")

"""Minimum combined unit line coverage required for a release, in percent."""
const COVERAGE_THRESHOLD = 95

"""Read measurement and merge options while retaining the positional report destination."""
function coverage_options(args)
    mode,merging = "unit",false
    roots,positionals,test_args = String[],String[],String[]
    workload = nothing
    output = nothing
    i = 1
    while i <= length(args)
        option = args[i]
        if option == "--integration"
            mode = "integration"
        elseif option == "--merge"
            merging = true
        elseif option in ("--package","--test","--test-arg","--output")
            i += 1
            i <= length(args) || throw(ArgumentError("missing value for $option"))
            value = args[i]
            if option == "--package"
                push!(roots,value)
            elseif option == "--test"
                workload = value
            elseif option == "--test-arg"
                push!(test_args,value)
            else
                output = value
            end
        elseif startswith(option,"--")
            throw(ArgumentError("unknown coverage option $option"))
        else
            push!(positionals,option)
        end
        i += 1
    end
    if merging
        isempty(positionals) && throw(ArgumentError("pass at least one .counts.toml bundle to --merge"))
        (workload === nothing && isempty(test_args)) || throw(ArgumentError("merge does not run a test workload"))
    elseif !isempty(positionals)
        output === nothing || throw(ArgumentError("specify only one report destination"))
        output = only(positionals)
    end
    return (;mode,merging,roots,positionals,test_args,workload,output)
end

"""Copy test inputs into an isolated tree and omit prior counters and generated output."""
function copy_coverage_tree(source,destination,ancestors=Set{String}())
    source = realpath(source)
    source ∉ ancestors || throw(ArgumentError("circular directory link in coverage checkout $source"))
    push!(ancestors,source)
    excluded = (".git",".agents",".claude",".codex",".opencode",".aws","profiles","reports")
    for (dir,folders,files) in walkdir(source)
        filter!(name -> name ∉ excluded && relpath(joinpath(dir,name),source) != joinpath("docs","build"),folders)
        target = mkpath(joinpath(destination,relpath(dir,source)))
        for name in files
            (name in excluded || endswith(name,".cov") || endswith(name,".mem")) && continue
            cp(joinpath(dir,name),joinpath(target,name);follow_symlinks=true)
        end
        for name in folders
            path = joinpath(dir,name)
            islink(path) || continue
            copy_coverage_tree(path,joinpath(target,name),ancestors)
        end
    end
    delete!(ancestors,source)
    return destination
end

"""Clear live-driver inputs and choose the requested real display workloads deliberately."""
const COVERAGE_DRIVER_ENV = ("VELLUM_TEST_WAYLAND","VELLUM_TEST_VULKAN",
    "VELLUM_TEST_VULKAN_WINDOW","VELLUM_TEST_VULKAN_QUEUE","VELLUM_TEST_OPENGL","VELLUM_TEST_GLFW",
    "GDK_BACKEND","VELLUM_OPENGL_LIBRARY","VELLUM_VULKAN_LIBRARY",
    "DISABLE_AMEND_COVERAGE_FROM_SRC")

"""
    run_coverage_tests(mode, core, test_args, source_root)

Run the requested unit or driver workload in an instrumented process and
return its configuration label. The EGL workloads select surfaceless or X11
explicitly. The X11 workload requires `DISPLAY`, while the surfaceless workload
clears display variables before opening EGL. Invalid selections raise
`ArgumentError` and test failures propagate.
"""
function run_coverage_tests(mode,core,test_args,source_root)
    reset = map(key -> key=>nothing,COVERAGE_DRIVER_ENV)
    coverage = "@$source_root"
    if core && mode == "unit" && test_args == ["--vulkan-unit"]
        withenv(reset...) do
            vulkan_unit_test(dirname(Base.active_project());coverage)
        end
        return "vulkan unit"
    end
    if core && mode == "unit" && test_args == ["--gsk-unit"]
        withenv(reset...) do
            gsk_unit_test(dirname(Base.active_project());coverage)
        end
        return "gsk unit"
    end
    if mode == "unit"
        core && !isempty(test_args) && throw(ArgumentError("Vellum's unit coverage runner selects its own test arguments"))
        withenv(reset...,"DISPLAY"=>nothing,"WAYLAND_DISPLAY"=>nothing,"WAYLAND_SOCKET"=>nothing) do
            Pkg.test(;coverage,test_args=`$test_args`)
        end
        return "unit"
    end
    if !core
        isempty(test_args) && throw(ArgumentError("select the extracted package's driver suite with --test-arg"))
        withenv(reset...) do
            Pkg.test(;coverage,test_args=`$test_args`)
        end
        return join(test_args,' ')
    end
    if test_args in (["egl-surfaceless"],["egl-x11"])
        (Sys.islinux() || Sys.isfreebsd()) || throw(ArgumentError("EGL driver coverage requires Linux or FreeBSD"))
        protocol = only(test_args)
        display = protocol == "egl-x11" ? get(ENV,"DISPLAY","") : nothing
        display == "" && throw(ArgumentError("X11 EGL driver coverage requires DISPLAY"))
        withenv(reset...,"DISPLAY"=>display,"WAYLAND_DISPLAY"=>nothing,"WAYLAND_SOCKET"=>nothing) do
            Pkg.test(;coverage,julia_args=["--threads=2"],test_args=["--coverage-integration",protocol])
        end
        return protocol
    end
    isempty(test_args) || throw(ArgumentError("expected egl-surfaceless or egl-x11 as the driver coverage argument"))
    Sys.islinux() || throw(ArgumentError("Vellum driver coverage needs Linux X11 or Wayland"))
    displays = String[]
    for (protocol,variable) in (("x11","DISPLAY"),("wayland","WAYLAND_DISPLAY"))
        isempty(get(ENV,variable,"")) && continue
        args = ["--coverage-integration",protocol]
        withenv(reset...,"GDK_BACKEND"=>protocol,"VELLUM_TEST_OPENGL"=>"required",
                "VELLUM_TEST_VULKAN"=>"required","VELLUM_TEST_WAYLAND"=>"required",
                "VELLUM_TEST_GLFW"=>(protocol == "x11" ? "true" : nothing)) do
            Pkg.test(;coverage,test_args=`$args`)
        end
        push!(displays,protocol)
    end
    isempty(displays) && throw(ArgumentError("driver coverage needs a live X11 or Wayland display"))
    return join(displays,", ")
end

"""
    coverage_run_provenance(package)

Record the Git revision and working-tree state when the root has a checkout.
Reject a root whose commit differs from the coverage inventory.
"""
function coverage_run_provenance(package)
    root = package.root
    ispath(joinpath(root,".git")) || return Dict{String,Any}()
    revision = strip(read(`git -C $root rev-parse HEAD`,String))
    revision == package.revision || error("Coverage checkout revision changed before capture")
    return Dict("revision"=>revision,"working_tree"=>!isempty(strip(read(`git -C $root status --porcelain`,String))))
end

"""
    coverage_local_dependencies(packages, workload, copies)

Resolve local direct test dependencies and the transitive strong dependencies of
those packages. Optional dependencies of a dependency are not pulled in.
"""
function coverage_local_dependencies(packages,workload,copies)
    declared = Set{String}()
    project = TOML.parsefile(joinpath(copies[workload.uuid],"Project.toml"))
    for field in ("deps","weakdeps","extras")
        union!(declared,values(get(project,field,Dict{String,String}())))
    end
    visited = Set{String}([workload.uuid])
    while true
        pending = [p for p in packages if p.uuid in declared && p.uuid ∉ visited]
        isempty(pending) && break
        for p in pending
            push!(visited,p.uuid)
            child = TOML.parsefile(joinpath(copies[p.uuid],"Project.toml"))
            union!(declared,values(get(child,"deps",Dict{String,String}())))
        end
    end
    return [Pkg.PackageSpec(path=copies[p.uuid]) for p in packages
            if p !== workload && p.uuid in declared]
end

"""
    capture_coverage(mode, packages, workload, test_args)

Run the selected package's tests in an isolated copy and collect its coverage.
Count every maintained source package from the supplied inventory.
"""
function capture_coverage(mode,packages,workload,test_args)
    previous = Base.active_project()
    return mktempdir() do scratch
        core = first(packages)
        provenance = coverage_run_provenance(core)
        core_copy = copy_coverage_tree(core.root,joinpath(scratch,core.name))
        bundled = Set(realpath.(local_package_roots(core.root)))
        copies = Dict(core.uuid=>core_copy)
        for p in packages[2:end]
            # A bundled provider may also supply source to a compatibility API.
            # Instrument the one shared copy so its executable lines count once.
            copies[p.uuid] = p.root in bundled ? joinpath(core_copy,relpath(p.root,core.root)) :
                copy_coverage_tree(p.root,joinpath(scratch,p.name))
        end
        selected = copies[workload.uuid]
        try
            Pkg.activate(selected)
            local_dependencies = coverage_local_dependencies(packages,workload,copies)
            isempty(local_dependencies) || Pkg.develop(local_dependencies)
            configuration = run_coverage_tests(mode,workload===first(packages),test_args,scratch)
            sources = with_logger(ConsoleLogger(stderr,Logging.Warn)) do
                Dict(p.uuid=>coverage_sources(copies[p.uuid];measured=true) for p in packages)
            end
            bundle = coverage_bundle(mode,packages,sources)
            if !isempty(provenance)
                provenance["working_tree"] |= coverage_run_provenance(core)["working_tree"]
            end
            bundle["runs"][string(uuid4())] = merge!(provenance,Dict("package"=>workload.name,
                "configuration"=>configuration,"julia"=>string(VERSION),"os"=>string(Sys.KERNEL),"arch"=>string(Sys.ARCH)))
            return bundle
        finally
            Pkg.activate(previous === nothing ? nothing : dirname(previous))
        end
    end
end

"""Merge or measure coverage and apply the unit gate after writing the evidence."""
function coverage_main(args;root=dirname(@__DIR__))
    options = coverage_options(args)
    packages = coverage_package.(unique(realpath.([root;local_package_roots(root);options.roots])))
    allunique(p.name for p in packages) && allunique(p.uuid for p in packages) ||
        throw(ArgumentError("coverage package names and UUIDs must be unique"))
    sources = Dict(p.uuid=>coverage_sources(p.root) for p in packages)
    bundle = coverage_bundle(options.mode,packages,sources)
    if options.merging
        for path in options.positionals
            merge_coverage_bundle!(bundle,TOML.parsefile(path))
        end
    else
        name = something(options.workload,first(packages).name)
        index = findfirst(p -> p.name==name,packages)
        index === nothing && throw(ArgumentError("unknown test package $name"))
        measured = capture_coverage(options.mode,packages,packages[index],options.test_args)
        merge_coverage_bundle!(bundle,measured)
    end
    default_file = options.mode == "integration" ? "coverage-integration.tsv" : "coverage.tsv"
    report = abspath(something(options.output,joinpath(root,"reports",default_file)))
    totals = write_coverage_reports(report,bundle,packages,sources)
    (;covered,executable) = totals
    percent = executable == 0 ? "—" : string(round(100covered/executable;digits=2),"%")
    println("Executable source lines covered: $covered / $executable ($percent)")
    options.mode=="integration" || executable>0 && 100covered>=COVERAGE_THRESHOLD*executable ||
        error("unit coverage is below $COVERAGE_THRESHOLD%")
    return totals
end

if abspath(PROGRAM_FILE) == @__FILE__
    coverage_main(ARGS)
end
