using VellumMeshIO
using PlyIO
using SHA: sha256

"""Cross-check a local Stanford Bunny scan with PlyIO.jl and Python plyfile."""
function qualify_ply(path)
    scan = readmesh(path)
    source = load_ply(path)
    n = length(source["vertex"])
    for (name, values) in scan.vertices
        expected = source["vertex"][name]
        @assert eltype(expected) === eltype(values) && expected == values
    end
    @assert [Int.(p) .+ 1 for p in source["face"]["vertex_indices"]] == scan.faces
    println("Source ", basename(path), " SHA256 ", bytes2hex(sha256(read(path))))
    println("Compared ", n, " vertices, ", length(scan.faces), " polygons, source columns ", sort(collect(keys(scan.vertices))))
    for (j, key) in enumerate(("red","green","blue","alpha"))
        scan.vertices[key] = UInt8[mod(i*j,251) for i in 0:n-1]
    end
    mktempdir() do dir
        formats = ("ascii"=>:ply_ascii,"little"=>:ply,"big"=>:ply_big_endian)
        for (label, format) in formats
            file = joinpath(dir, "vellum-$label.ply")
            writemesh(file, scan; format)
            if label != "big"
                other = load_ply(file)
                for (key, data) in scan.vertices
                    @assert eltype(data) === eltype(other["vertex"][key]) && data == other["vertex"][key]
                end
                @assert [Int.(p) .+ 1 for p in other["face"]["vertex_indices"]] == scan.faces
            end
            samples = sort!([@elapsed(readmesh(file)) for _ in 1:11])
            output = sort!([@elapsed(writemesh(IOBuffer(),scan;format)) for _ in 1:11])
            println(label, " file_bytes=", filesize(file), " read_median_ms=", round(1000samples[6];digits=3),
                    " write_median_ms=", round(1000output[6];digits=3),
                    " read_allocated_bytes=", @allocated(readmesh(file)),
                    " write_allocated_bytes=", @allocated(writemesh(IOBuffer(),scan;format)))
        end
        python = get(ENV, "VELLUM_PLY_PYTHON", "python3")
        run(`$python $(joinpath(@__DIR__,"check_ply.py")) $path $dir`)
        for (label,_) in formats
            reference = readmesh(joinpath(dir,"independent-$label.ply"))
            @assert reference.metadata == scan.metadata && reference.faces == scan.faces
            @assert keys(reference.vertices) == keys(scan.vertices)
            for (key,column) in reference.vertices
                @assert eltype(column) === eltype(scan.vertices[key]) && column == scan.vertices[key]
            end
        end
        println("Vellum read the independent ASCII, little-endian and big-endian files with every typed measurement intact.")
    end
end

length(ARGS) == 1 || error("usage: julia --project=... tools/mesh/check_ply.jl /path/to/bun_zipper_res4.ply")
qualify_ply(only(ARGS))
