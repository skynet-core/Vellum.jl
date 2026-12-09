using Test
using VellumMeshIO
using Base64

@testset "glTF embedded and external resources" begin
    json(value) = VellumMeshIO.JSON.json(value)
    png = base64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC")
    positions = collect(reinterpret(UInt8, htol.(reinterpret(UInt32, Float32[0,0,0,1,0,0,0,1,0]))))
    payloads = Dict("tri positions.bin"=>positions, "images/a #.png"=>png)
    source = Dict{String,Any}(
        "asset"=>Dict("version"=>"2.0"), "scene"=>0, "scenes"=>[Dict("nodes"=>[0])],
        "nodes"=>[Dict("mesh"=>0)], "meshes"=>[Dict("primitives"=>[Dict("indices"=>1, "attributes"=>Dict("POSITION"=>0))])],
        "buffers"=>[Dict("uri"=>"tri%20positions.bin", "byteLength"=>length(positions)),
                    Dict("uri"=>"data:application/gltf-buffer;base64,AAEC", "byteLength"=>3)],
        "bufferViews"=>[Dict("buffer"=>0,"byteLength"=>36,"target"=>34962),
                        Dict("buffer"=>1,"byteLength"=>3,"target"=>34963)],
        "accessors"=>[Dict("bufferView"=>0,"componentType"=>5126,"count"=>3,"type"=>"VEC3","min"=>[0,0,0],"max"=>[1,1,0]),
                      Dict("bufferView"=>1,"componentType"=>5121,"count"=>3,"type"=>"SCALAR")],
        "images"=>[Dict("uri"=>"images/a%20%23.png", "name"=>"pixel")])
    load(doc; kwargs...) = readmesh(IOBuffer(json(doc)); format=:gltf, kwargs...)
    encode(asset, format; kwargs...) = begin
        out = IOBuffer()
        writemesh(out, asset; format, kwargs...)
        take!(out)
    end
    resolved = String[]
    lookup = name -> (push!(resolved, name); IOBuffer(payloads[name]))
    budget = sizeof(json(source)) + sum(length, values(payloads))
    asset = load(source; resolver=lookup, limits=MeshLimits(max_bytes=budget))
    @test resolved == ["tri positions.bin","images/a #.png"]
    @test asset.buffers == [positions, UInt8[0,1,2]]
    @test asset.images == [png]
    @test asset.image_mimes == ["image/png"]
    @test_throws ArgumentError load(source; resolver=lookup, limits=MeshLimits(max_bytes=budget-1))
    @test_throws ArgumentError load(source)
    @test_throws ArgumentError readmesh(IOBuffer("{\"asset\":{\"version\":\"2.0\"}} {}");format=:gltf)
    @test_throws ArgumentError readmesh(IOBuffer(UInt8[0xff]);format=:gltf)
    @test_throws ArgumentError readmesh(IOBuffer("[]");format=:gltf)
    integer = big(2)^64 + 1
    wide = Dict("asset"=>Dict("version"=>"2.0","extras"=>Dict("serial"=>integer)))
    @test load(wide).document["asset"]["extras"]["serial"] == integer
    @test readmesh(IOBuffer(encode(load(wide),:glb));format=:glb).document == wide
    wide_buffer = deepcopy(source)
    wide_buffer["buffers"][1]["byteLength"] = integer
    @test_throws ArgumentError load(wide_buffer; resolver=error)
    nested = "{\"asset\":{\"version\":\"2.0\"},\"extras\":" * repeat("[",300) * "0" * repeat("]",300) * "}"
    @test_throws ArgumentError readmesh(IOBuffer(nested);format=:gltf)
    string_data = "{\"asset\":{\"version\":\"2.0\"},\"extras\":\"" * repeat("[",300) * repeat("9",1100) * "\"}"
    @test length(readmesh(IOBuffer(string_data);format=:gltf).document["extras"]) == 1400
    for uri in ("https://example.test/mesh.bin", "/file.bin", "file%2Fescape.bin", "bad%2", "bad%GG",
                "a%00x", "a\\b.bin", "a%5cb.bin", "?q", "#a", "%43%3Asecret.bin", "data:application/xml;base64,AAEC",
                "data:application/gltf-buffer;base64,;a?x", "data:application/gltf-buffer;base64,AAE==")
        bad = deepcopy(source)
        bad["buffers"][1]["uri"] = uri
        @test_throws ArgumentError load(bad; resolver=error)
    end
    bad = deepcopy(source)
    bad["images"][1]["mimeType"] = "image/jpeg"
    @test_throws ArgumentError load(bad; resolver=lookup)
    bad = deepcopy(source)
    bad["extensionsUsed"] = bad["extensionsRequired"] = ["VENDOR_missing"]
    @test_throws ArgumentError load(bad; resolver=error)
    mktempdir() do directory
        path = joinpath(directory,"triangle.gltf")
        mkdir(joinpath(directory,"images"))
        write(path,json(source))
        for (name,bytes) in payloads
            write(joinpath(directory,name),bytes)
        end
        @test readmesh(path).buffers == asset.buffers
        @test readmesh(path).images == asset.images
        sub = mkdir(joinpath(directory,"sub"))
        bad = deepcopy(source)
        bad["buffers"][1]["uri"] = "%2e%2e/tri%20positions.bin"
        write(joinpath(sub,"model.gltf"),json(bad))
        @test_throws ArgumentError readmesh(joinpath(sub,"model.gltf"))
    end
    for format in (:gltf,:glb)
        encoded = encode(asset, format)
        again = readmesh(IOBuffer(encoded); format, resolver=error)
        @test again.document["meshes"] == asset.document["meshes"]
        @test again.document["nodes"] == asset.document["nodes"]
        @test again.images == [png]
        @test again.image_mimes == asset.image_mimes
        @test only(again.document["images"])["name"] == "pixel"
        @test VellumMeshIO.gltf_accessor(again,1) == [0,1,2]
        @test VellumMeshIO.gltf_accessor(again,0) == [(0,0,0),(1,0,0),(0,1,0)]
        if format == :glb
            @test length(again.buffers) == 1
            @test length(again.document["bufferViews"]) == 3
            @test !haskey(only(again.document["buffers"]), "uri")
            @test all(v -> v["buffer"] == 0, again.document["bufferViews"])
            @test !haskey(only(again.document["images"]), "uri")
            @test again.document["bufferViews"][2]["byteOffset"] == length(positions)
            @test again.document["bufferViews"][3]["byteOffset"] % 4 == 0
            packed = readmesh(IOBuffer(encode(again,:glb)); format=:glb)
            @test packed.buffers == again.buffers
            @test length(packed.document["bufferViews"]) == 3
            # Edited image payloads are authoritative and replace their original bufferView.
            changed = base64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYPgPAAEDAQAIicLsAAAAAElFTkSuQmCC")
            again.images[1] = changed
            for other in (:glb,:gltf)
                @test readmesh(IOBuffer(encode(again,other)); format=other).images == [changed]
            end
        else
            @test all(b -> startswith(b["uri"], "data:"), again.document["buffers"])
            @test startswith(only(again.document["images"])["uri"], "data:image/png;base64,")
        end
        @test asset.document == source
    end
    named = deepcopy(source)
    named["buffers"][2]["name"] = "indices"
    original = load(named; resolver=lookup)
    packed = readmesh(IOBuffer(encode(original,:glb));format=:glb)
    @test packed.document["buffers"][2]["name"] == "indices"
    @test packed.document["bufferViews"][2]["buffer"] == 1
    @test packed.buffers[2] == original.buffers[2]
    @test packed.images == [png]
    annotated = deepcopy(asset)
    annotated.document["asset"]["extras"] = Dict{String,Any}("applicationBufferIndex"=>1)
    retained = readmesh(IOBuffer(encode(annotated,:glb));format=:glb)
    @test retained.buffers[2] == asset.buffers[2]
    @test retained.document["asset"]["extras"] == Dict("applicationBufferIndex"=>1)
    vendor = deepcopy(asset)
    vendor.document["extensionsUsed"] = ["VENDOR_indices"]
    vendor.document["extensions"] = Dict("VENDOR_indices"=>Dict("buffer"=>1))
    for format in (:gltf,:glb)
        reread = readmesh(IOBuffer(encode(vendor,format)); format)
        @test reread.document["extensions"] == vendor.document["extensions"]
        @test reread.buffers[2] == asset.buffers[2]
    end
    delete!(vendor.document, "extensionsUsed")
    @test_throws ArgumentError encode(vendor,:glb)
    vendor.document["extensionsUsed"] = ["VENDOR_indices"]
    vendor.document["extensions"] = Dict("VENDOR_indices"=>3)
    @test_throws ArgumentError encode(vendor,:gltf)
    annotated.document["asset"]["extras"]["ref"] = NaN
    @test_throws ArgumentError encode(annotated,:gltf)

    raw_size = sum(length,asset.buffers) + sum(length,asset.images)
    for format in (:gltf,:glb)
        @test !isempty(encode(asset, format; limits=MeshLimits(max_bytes=raw_size)))
        @test_throws ArgumentError encode(asset, format; limits=MeshLimits(max_bytes=raw_size-1))
    end
    excess = deepcopy(asset)
    append!(excess.buffers[2], zeros(UInt8, 4096))
    @test_throws ArgumentError encode(excess, :glb; limits=MeshLimits(max_bytes=raw_size))
    large = deepcopy(asset)
    large.document["buffers"][2]["uri"] = "data:application/octet-stream;base64," * repeat("AAAA", 4096)
    @test_throws ArgumentError load(large.document; resolver=error, limits=MeshLimits(max_bytes=raw_size))
    for badbytes in (png[1:8], png[1:end-1], copy(png))
        length(badbytes) == length(png) && (badbytes[45] ⊻= 0x01)
        edited = deepcopy(asset)
        edited.images[1] = badbytes
        @test_throws ArgumentError encode(edited,:glb)
    end
    # A tEXt chunk can follow the complete IDAT sequence. A later IDAT is invalid.
    text_chunk = hex2bytes("0000000d74455874417574686f720056656c6c756ddf42dddf")
    idat_chunk = hex2bytes("000000004944415435af061e")
    unknown_critical = hex2bytes("0000000046414b45fb581cdb")
    prefix, iend = png[1:end-12], png[end-11:end]
    edited_png = deepcopy(asset)
    edited_png.images[1] = vcat(prefix, text_chunk, iend)
    @test readmesh(IOBuffer(encode(edited_png,:glb));format=:glb).images == edited_png.images
    for invalid in (vcat(prefix, text_chunk, idat_chunk, iend), vcat(prefix, unknown_critical, iend),
                    vcat(png[1:8], text_chunk, png[9:end]))
        edited_png.images[1] = invalid
        @test_throws ArgumentError encode(edited_png,:gltf)
    end
    # This ImageMagick fixture is a complete Exif-oriented 16×8 JPEG.
    jpeg = base64decode("/9j/4QAiRXhpZgAATU0AKgAAAAgAAQESAAMAAAABAAYAAAAAAAD/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgICAgMCAgIDAwMDBAYEBAQEBAgGBgUGCQgKCgkICQkKDA8MCgsOCwkJDRENDg8QEBEQCgwSExIQEw8QEBD/wAALCAAIABABAREA/8QAFQABAQAAAAAAAAAAAAAAAAAACAn/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/9oACAEBAAA/ACUq0//Z")
    edited = deepcopy(asset)
    edited.images[1] = jpeg
    @test_throws ArgumentError encode(edited,:glb)
    edited.image_mimes[1] = "image/jpeg"
    @test readmesh(IOBuffer(encode(edited,:glb));format=:glb).images == [jpeg]
    # This independently encoded 8×8 grayscale scan ends in a stuffed FF 00 data byte.
    stuffed = base64decode("/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/wAALCAAIAAgBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAABP/EABoQAAIDAQEAAAAAAAAAAAAAAAMEAQIFEgb/2gAIAQEAAD8AdtlFqe2Epp4mX5BMjwkZj1CoNq+cmsR0gKya9CDTs0YxE+Z6MKF6zM3nnv8A/9k=")
    edited.images[1] = stuffed
    @test readmesh(IOBuffer(encode(edited,:gltf));format=:gltf).images == [stuffed]
    for badbytes in (jpeg[1:end-1], jpeg[1:5], stuffed[1:end-2], UInt8[0xff,0xd8,0xff,0xd9])
        edited.images[1] = badbytes
        @test_throws ArgumentError encode(edited,:gltf)
    end
    # Caller edits must still agree with the declared image encoding at export time.
    original.images[1] = UInt8[1,2,3]
    @test_throws ArgumentError encode(original,:glb)
end

@testset "GLB headers, chunks, limits and loss policy" begin
    json_type, bin_type, custom_type = 0x4e4f534a, 0x004e4942, 0x54534554
    function jsonbytes(source)
        b = collect(codeunits(source))
        append!(b, fill(0x20, mod(-length(b),4)))
        return b
    end
    plain = json_type => jsonbytes("""{"asset":{"version":"2.0"}}""")
    with_bin = json_type => jsonbytes("""{"asset":{"version":"2.0"},"buffers":[{"byteLength":3}]}""")
    bin = bin_type => UInt8[1,2,3,0]
    extra = custom_type => UInt8[7,0,2,4]
    function file(chunks...; magic=0x46546c67, version=2, total=12+sum(c->8+length(last(c)),chunks; init=0))
        out = IOBuffer()
        write(out,htol(UInt32(magic)),htol(UInt32(version)),htol(UInt32(total)))
        for (id,bytes) in chunks
            write(out,htol(UInt32(length(bytes))),htol(UInt32(id)),bytes)
        end
        return take!(out)
    end
    load(bytes; kwargs...) = readmesh(IOBuffer(bytes); format=:glb, kwargs...)
    for invalid in (UInt8[], file(), file(plain; magic=1), file(plain; version=1), file(plain; total=20),
                    file(bin), file(plain,plain), file(with_bin), file(with_bin,bin,bin),
                    file(with_bin,extra,bin), file(with_bin,bin_type=>UInt8[1,2,3]),
                    file(with_bin,bin_type=>UInt8[1,2,3,4]), file(with_bin,bin_type=>zeros(UInt8,8)),
                    file(plain,bin), file(json_type=>UInt8[0x7b,0x7d,0x00,0x00]))
        @test_throws ArgumentError load(invalid)
    end
    @test isempty(load(file(plain)).buffers)
    @test load(file(with_bin,bin)).buffers == [UInt8[1,2,3]]
    opaque = load(file(with_bin,bin,extra))
    @test opaque.extra_chunks == [extra]
    saved = IOBuffer()
    writemesh(saved,opaque;format=:glb)
    reread = load(take!(saved))
    @test reread.extra_chunks == [extra]
    @test reread.buffers == opaque.buffers
    @test_throws ArgumentError writemesh(saved,opaque;format=:gltf)
    writemesh(saved,opaque;format=:gltf,allow_loss=true)
    @test isempty(readmesh(seekstart(saved);format=:gltf).extra_chunks)
    for bad in (bin, custom_type=>UInt8[1])
        edited = deepcopy(opaque)
        push!(edited.extra_chunks,bad)
        @test_throws ArgumentError writemesh(IOBuffer(),edited;format=:glb)
    end
end
