"""
    local_package_roots(root)

Return the maintained Julia packages under `root/packages` in path order.
Each child directory with a `Project.toml` is counted once.
"""
function local_package_roots(root)
    directory = joinpath(root,"packages")
    isdir(directory) || return String[]
    return filter(path -> isfile(joinpath(path,"Project.toml")),readdir(directory;join=true))
end

"""
    package_julia_sources(root)

Map the normalized package-relative paths under `src` and `ext` to their files.
Only Julia source files are included.
"""
function package_julia_sources(root)
    files = Dict{String,String}()
    for folder in ("src","ext")
        directory = joinpath(root,folder)
        isdir(directory) || continue
        for (dir,_,names) in walkdir(directory;follow_symlinks=true), name in names
            endswith(name,".jl") || continue
            path = joinpath(dir,name)
            files[replace(relpath(path,root),'\\'=>'/')] = path
        end
    end
    return files
end

"""
    loaded_local_packages(root)

Return loaded package modules whose project roots are maintained under
`root/packages`. Use this to inventory optional code in the caller's environment.
"""
function loaded_local_packages(root)
    paths = Set(realpath.(local_package_roots(root)))
    modules = Module[]
    for mod in Base.loaded_modules_array()
        directory = pkgdir(mod)
        directory !== nothing && isdir(directory) && realpath(directory) in paths && push!(modules,mod)
    end
    return sort!(modules;by=string)
end
