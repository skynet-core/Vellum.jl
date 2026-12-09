using SHA
using Vellum
include("method_inventory.jl")

"""List exported name-to-definition mappings, including exports of authored submodules."""
function exported_bindings(mod)
    rows = String[]
    for name in names(mod)
        Base.isexported(mod, name) || continue
        owner = Base.binding_module(mod, name)
        push!(rows, join(("export", mod, name, owner), '\t'))
    end
    for name in names(mod; all=true, imported=false)
        isdefined(mod, name) || continue
        child = getfield(mod, name)
        child isa Module && child !== mod && parentmodule(child) === mod && nameof(child) === name || continue
        append!(rows, exported_bindings(child))
    end
    return rows
end

"""Suppress compiler-assigned serial numbers in closure and keyword wrapper names."""
stable_name(value) = replace(string(value), r"#\d+" => "#")

"""Capture source hashes, public exports and authored method signatures without source line numbers."""
function compatibility_snapshot()
    root = pkgdir(Vellum)
    paths = [joinpath(package,dir,"") for package in [root; local_package_roots(root)] for dir in ("src","ext")
             if isdir(joinpath(package,dir))]
    extensions = (Vellum.OpenGLBackend.glx_extension(), Vellum.VulkanBackend.queue_extension())
    rows = exported_bindings(Vellum)
    for extension in extensions
        append!(rows, exported_bindings(extension))
    end
    for package in loaded_local_packages(root)
        append!(rows,exported_bindings(package))
    end
    for method in package_methods(paths)
        # Print the binding signature without definition locations so unrelated
        # edits cannot show up as method changes.
        signature = stable_name(method.sig)
        keywords = join(stable_name.(Base.kwarg_decl(method)), ",")
        source = relpath(string(method.file), root)
        push!(rows, join(("method", method.module, stable_name(method.name), signature, keywords, source), '\t'))
    end
    for dir in paths, (directory, _, files) in walkdir(dir), file in files
        endswith(file, ".jl") || continue
        source = joinpath(directory, file)
        digest = open(sha256, source)
        push!(rows, join(("source", relpath(source, root), bytes2hex(digest)), '\t'))
    end
    return [join(("environment", VERSION, Sys.KERNEL, Sys.ARCH), '\t'); sort!(rows)]
end

"""Print changes in snapshot rows, preserving counts for identical normalized signatures."""
function compare_compatibility(baseline, current)
    first(baseline) == first(current) ||
        error("Compatibility snapshot requires $(first(baseline)). Current environment is $(first(current)).")
    counts = Dict{String,Int}()
    for row in baseline
        counts[row] = get(counts, row, 0) - 1
    end
    for row in current
        counts[row] = get(counts, row, 0) + 1
    end
    for (row, count) in sort!(collect(counts); by=first)
        count == 0 && continue
        prefix = count < 0 ? "-" : "+"
        for _ in 1:abs(count)
            println(prefix, row)
        end
    end
    return all(iszero, values(counts))
end

if abspath(PROGRAM_FILE) == @__FILE__
    Base.JLOptions().use_compiled_modules == 0 ||
        error("Use --compiled-modules=no to read method locations from the current checkout.")
    baseline = joinpath(@__DIR__, "..", "test", "fixtures", "compatibility.tsv")
    if length(ARGS) == 2 && first(ARGS) == "--capture"
        rows = compatibility_snapshot()
        open(last(ARGS), "w") do io
            foreach(row -> println(io, row), rows)
        end
    elseif length(ARGS) <= 1
        isempty(ARGS) || (baseline = only(ARGS))
        matches = compare_compatibility(readlines(baseline), compatibility_snapshot())
        flush(stdout)
        matches || error("Compatibility changes detected. Review the rows above.")
        println("Compatibility snapshot matches.")
    else
        error("Usage: check_compatibility.jl [baseline.tsv | --capture output.tsv]")
    end
end
