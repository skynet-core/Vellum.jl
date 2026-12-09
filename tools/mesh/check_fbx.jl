using assimp_jll

"""
    check_fbx(source, directory)

Read an FBX scene through Assimp's C API from Julia. Write binary FBX, text
FBX and GLB, reopen each and report its byte count. The output directory must
be new. Compare the resulting geometry and rig in a second reader.
"""
function check_fbx(source, directory)
    diagnostic() = unsafe_string(ccall((:aiGetErrorString,libassimp),Cstring,()))
    scene = ccall((:aiImportFile,libassimp),Ptr{Cvoid},(Cstring,Cuint),source,0)
    scene != C_NULL || error(diagnostic())
    try
        mkdir(directory)
        for (format,name) in (("fbx","binary.fbx"),("fbxa","text.fbx"),("glb2","rig.glb"))
            file = joinpath(directory,name)
            result = ccall((:aiExportScene,libassimp),Cint,(Ptr{Cvoid},Cstring,Cstring,Cuint),
                           scene,format,file,0)
            result == 0 || error(diagnostic())
            reopened = ccall((:aiImportFile,libassimp),Ptr{Cvoid},(Cstring,Cuint),file,0)
            reopened != C_NULL || error(diagnostic())
            ccall((:aiReleaseImport,libassimp),Cvoid,(Ptr{Cvoid},),reopened)
            println(name," reopened, ",filesize(file)," bytes")
        end
    finally
        ccall((:aiReleaseImport,libassimp),Cvoid,(Ptr{Cvoid},),scene)
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    length(ARGS) == 2 || error("usage: check_fbx.jl INPUT.fbx NEW_OUTPUT_DIR")
    check_fbx(ARGS...)
end
