using Vellum.VulkanBackend.QueueKernel: ShaderBuffer, shader_preamble, shader_function

"""Assemble the Vulkan interface from typed bindings and Julia kernel expressions."""
function draw_program(output=:(draw_pixel(PointI(p.x+pass.x,p.y+pass.y)));streamed=false)
    buffers = ShaderBuffer[
        ShaderBuffer(0,:Plan,:words,:Float64,:read), ShaderBuffer(1,:Atlas,:texels,:UInt32,:read),
        ShaderBuffer(2,:Slots,:base,:UInt32,:read), ShaderBuffer(3,:Output,:pixels,:UInt32,:readwrite)]
    if streamed
        append!(buffers,[ShaderBuffer(4,:PagesLow,:pages_low,:UInt32,:read), ShaderBuffer(5,:PagesHigh,:pages_high,:UInt32,:read)])
    end
    packet = [(name,:Int) for name in fieldnames(Backend.QueueKernel.PacketTables)]
    pass = [(name,:Int) for name in fieldnames(Backend.QueueKernel.DrawPass)]
    first_page = Backend.MAX_ATLAS_BYTES÷4
    seam = first_page+Backend.STREAM_BUFFER_WORDS
    atlas = streamed ? :(function atlas_texel(offset::Int)::UInt32
        if offset < $first_page
            return at_offset(texels,offset)
        elseif offset < $seam
            return at_offset(pages_low,offset-$first_page)
        end
        return at_offset(pages_high,offset-$seam)
    end) : :(function atlas_texel(offset::Int)::UInt32
        return at_offset(texels,offset)
    end)
    expr = output isa Expr ? output : Meta.parse(output)
    entry = :(function main()::Nothing
        p::PointI = PointI(gl_GlobalInvocationID.xy)
        if p.x>=pass.width || p.y>=pass.height
            return nothing
        end
        if pass.mode==0
            pixels[(p.y+pass.y)*pass.stride+p.x+pass.x+1] = $expr
        else
            execute_pass!(pass,p)
        end
        return nothing
    end)
    return shader_preamble(buffers,[:PacketTables=>packet,:DrawPass=>pass]) * shader_function(atlas) * KERNEL_FUNCTIONS * shader_function(entry)
end

"""
    compile_program(program)

Compile the compute shader to SPIR-V with the selected Shaderc C API. Release both compiler objects.
"""
function compile_program(program)
    compiler = ccall((:shaderc_compiler_initialize,libshaderc_shared),Ptr{Cvoid},())
    compiler != C_NULL || error("shaderc initialization failed")
    try
        result = ccall((:shaderc_compile_into_spv,libshaderc_shared),Ptr{Cvoid},
            (Ptr{Cvoid},Cstring,Csize_t,Cint,Cstring,Cstring,Ptr{Cvoid}),compiler,program,sizeof(program),
            2,"vellum.comp","main",C_NULL)
        result != C_NULL || error("shaderc returned no compilation result")
        try
            status = ccall((:shaderc_result_get_compilation_status,libshaderc_shared),Cint,(Ptr{Cvoid},),result)
            if status != 0
                message = ccall((:shaderc_result_get_error_message,libshaderc_shared),Cstring,(Ptr{Cvoid},),result)
                error("Vulkan draw shader: ",unsafe_string(message))
            end
            bytes = ccall((:shaderc_result_get_length,libshaderc_shared),Csize_t,(Ptr{Cvoid},),result)
            data = ccall((:shaderc_result_get_bytes,libshaderc_shared),Ptr{UInt32},(Ptr{Cvoid},),result)
            return copy(unsafe_wrap(Vector{UInt32},data,Int(bytes)÷4))
        finally
            ccall((:shaderc_result_release,libshaderc_shared),Cvoid,(Ptr{Cvoid},),result)
        end
    finally
        ccall((:shaderc_compiler_release,libshaderc_shared),Cvoid,(Ptr{Cvoid},),compiler)
    end
end
