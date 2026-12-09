using Vellum
using SHA
include("method_inventory.jl")
include("profile/workloads.jl")

"""Resolve package methods selected by the existing CPU and CUDA workload suite."""
function cuda_workload_methods()
    selected = Set{Method}()
    profile_workloads(32) do _,f,inputs...
        push!(selected,which(f,Tuple{eltype.(inputs)...}))
    end
    return selected
end

"""Load available desktop extensions for reflection without opening any render targets."""
function inventory_packages(core_only)
    packages = Module[Vellum]
    core_only && return packages
    append!(packages,loaded_local_packages(pkgdir(Vellum)))
    for (dependencies,extension,load) in ((("Skia","Xorg_libX11_jll"),:VellumGLXExt,Vellum.OpenGLBackend.glx_extension),
                                         (("VulkanCore","Shaderc_jll"),:VellumVulkanExt,Vellum.VulkanBackend.queue_extension))
        if !all(name -> Base.find_package(name)!==nothing,dependencies)
            println(stderr,"Source inventory only for $extension. Install $(join(dependencies,", ")) for runtime signatures.")
            continue
        end
        try
            push!(packages,load())
        catch error
            error isa InterruptException && rethrow()
            println(stderr,"Source inventory only for $extension. ",sprint(showerror,error))
        end
    end
    return packages
end

"""Encode arbitrary signatures and textual definitions as single-line TSV values."""
inventory_cell(value) = replace(string(value),'\\'=>"\\\\",'\t'=>"\\t",'\r'=>"\\r",'\n'=>"\\n")

"""Emit one table with the column order supplied by the row schema."""
function write_inventory_rows(path,rows)
    open(path,"w") do io
        println(io,join(keys(first(rows)),'\t'))
        for row in rows
            println(io,join(inventory_cell.(values(row)),'\t'))
        end
    end
end

"""Summarize runtime evidence alongside each stable authored source location."""
function definition_inventory_rows(definitions,methods)
    attached = Dict{String,Vector{eltype(methods)}}()
    for method in methods
        for origin in split(method.origins,'|';keepempty=false)
            push!(get!(() -> eltype(methods)[],attached,origin),method)
        end
    end
    return map(definitions) do d
        location = method_location(d)
        runtime = get(attached,location,eltype(methods)[])
        cuda = any(m -> m.domain_evidence == "CUDA workload entry",runtime)
        domain = cuda ? :both : d.domain
        evidence = cuda ? "CUDA workload entry" : d.domain_evidence
        kind = d.kind === :method && any(m -> m.role === :constructor,runtime) ? :constructor : d.kind
        visibility = isempty(runtime) ? "source_only" : join(sort!(unique(m.visibility for m in runtime)),'|')
        (;package="Vellum",location,d.file,d.line,d.column,d.last_line,d.scope,kind,d.name,d.signature,
          d.positional,d.origin,domain,domain_evidence=evidence,visibility,runtime_entries=length(runtime))
    end
end

"""Write source and runtime inventories with environment and source identity for later report joins."""
function write_method_inventory(directory;core_only=false)
    root = realpath(pkgdir(Vellum))
    files = inventory_source_files(root)
    definitions = source_method_inventory(root,files)
    packages = inventory_packages(core_only)
    methods = runtime_method_inventory(root,definitions,packages;device_methods=cuda_workload_methods())
    sources = definition_inventory_rows(definitions,methods)
    mkpath(directory)
    write_inventory_rows(joinpath(directory,"definitions.tsv"),sources)
    write_inventory_rows(joinpath(directory,"methods.tsv"),methods)
    hashes = [(;file,sha256=bytes2hex(open(sha256,joinpath(root,file)))) for file in files]
    write_inventory_rows(joinpath(directory,"sources.tsv"),hashes)
    revision = try
        readchomp(`git -C $root rev-parse HEAD`)
    catch
        "unknown"
    end
    write_inventory_rows(joinpath(directory,"environment.tsv"),[(;revision,julia=VERSION,os=Sys.KERNEL,
        arch=Sys.ARCH,loaded_providers=join(packages,','))])
    missing = count(r -> r.attribution === :missing,methods)
    multiple = count(r -> r.attribution === :multiple,methods)
    println(length(sources)," source records, ",length(methods)," runtime entries, ",missing,
            " missing origins, ",multiple," with multiple candidate origins.")
    return (;sources,methods)
end

if abspath(PROGRAM_FILE) == @__FILE__
    Base.JLOptions().use_compiled_modules == 0 ||
        error("Use --compiled-modules=no to read method locations from the current checkout.")
    core_only = !isempty(ARGS) && first(ARGS)=="--core-only"
    arguments = core_only ? ARGS[2:end] : ARGS
    length(arguments)==1 || error("Usage: inventory_methods.jl [--core-only] output-directory")
    write_method_inventory(only(arguments);core_only)
end
