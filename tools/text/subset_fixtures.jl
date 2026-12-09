using HarfBuzz_jll: libharfbuzz, libharfbuzz_subset
using SHA

const SUBSET_SOURCES = (
    (file="CJKFallbackSubset.ttf",text="漢字かな",
     sha="9309d51ca023e89194b40f0b522ed17e718eb8b980f3f40db3df44f76336301c"),
    (file="AdwaitaSansVariableSubset.ttf",text=" 0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyzÀÁſ\u0301\u0323",
     sha="8381c33b9a44f066f2b99dba3d416a2342891e28c956a35dfd8d16ee2987e6d4"),
    (file="NotoColorEmojiSubset.ttf",text="😀",
     sha="15671215ab769fdc7162a045d56fd7d7e477c51b04e6b3c761d914d8fdd6cc44"),
    (file="DejaVuSerifLigatureSubset.ttf",text="office ffi",
     sha="ae665174c5b7fdb9b457d112db098cbe651dff847bfcf8bcb711172856d0c6b1"))

"""Return a standalone font with the requested Unicode subset and its layout tables."""
function subset_font(bytes::Vector{UInt8}, text::String)
    blob = ccall((:hb_blob_create,libharfbuzz),Ptr{Cvoid},
        (Ptr{UInt8},Cuint,Cint,Ptr{Cvoid},Ptr{Cvoid}),bytes,length(bytes),0,C_NULL,C_NULL)
    face = input = result = output = C_NULL
    try
        face = ccall((:hb_face_create,libharfbuzz),Ptr{Cvoid},(Ptr{Cvoid},Cuint),blob,0)
        input = ccall((:hb_subset_input_create_or_fail,libharfbuzz_subset),Ptr{Cvoid},())
        input != C_NULL || error("HarfBuzz could not allocate a subset input")
        unicode = ccall((:hb_subset_input_unicode_set,libharfbuzz_subset),Ptr{Cvoid},(Ptr{Cvoid},),input)
        for char in text
            ccall((:hb_set_add,libharfbuzz),Cvoid,(Ptr{Cvoid},UInt32),unicode,UInt32(char))
        end
        result = ccall((:hb_subset_or_fail,libharfbuzz_subset),Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid}),face,input)
        result != C_NULL || error("HarfBuzz could not subset the font")
        output = ccall((:hb_face_reference_blob,libharfbuzz),Ptr{Cvoid},(Ptr{Cvoid},),result)
        count = Ref{Cuint}(0)
        data = ccall((:hb_blob_get_data,libharfbuzz),Ptr{UInt8},(Ptr{Cvoid},Ref{Cuint}),output,count)
        count[] > 0 && data != C_NULL || error("HarfBuzz produced an empty subset")
        return copy(unsafe_wrap(Vector{UInt8},data,Int(count[])))
    finally
        output == C_NULL || ccall((:hb_blob_destroy,libharfbuzz),Cvoid,(Ptr{Cvoid},),output)
        result == C_NULL || ccall((:hb_face_destroy,libharfbuzz),Cvoid,(Ptr{Cvoid},),result)
        input == C_NULL || ccall((:hb_subset_input_destroy,libharfbuzz_subset),Cvoid,(Ptr{Cvoid},),input)
        face == C_NULL || ccall((:hb_face_destroy,libharfbuzz),Cvoid,(Ptr{Cvoid},),face)
        ccall((:hb_blob_destroy,libharfbuzz),Cvoid,(Ptr{Cvoid},),blob)
    end
end

"""Regenerate the committed subsets from exact, locally installed originals."""
function subset_fixtures(args)
    check = !isempty(args) && first(args) == "--check"
    sources = check ? args[2:end] : args
    length(sources) == length(SUBSET_SOURCES) ||
        throw(ArgumentError("pass M+1 Nerd Font, Adwaita Sans, Noto Color Emoji and DejaVu Serif files in that order"))
    root = joinpath(@__DIR__,"..","..","test","fixtures","text")
    for (source,spec) in zip(sources,SUBSET_SOURCES)
        bytes = read(source)
        bytes2hex(sha256(bytes)) == spec.sha || error("unexpected font bytes in $source")
        subset = subset_font(bytes,spec.text)
        file = joinpath(root,spec.file)
        if check
            read(file) == subset || error("subset differs from $file")
        else
            write(file,subset)
        end
        println(bytes2hex(sha256(subset)),"  ",spec.file)
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    subset_fixtures(ARGS)
end
