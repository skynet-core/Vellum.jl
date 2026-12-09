"""Shared typed lowering for the CPU-executable scene kernels."""
module SceneKernelLowering
using Vellum.VulkanBackend.QueueKernel: shader_expr, shader_stmt
import Vellum.Scene3D as Scene

"""Declare precise scalars and bounded vertex storage; leave other types to the common lowerer."""
function scene_declaration(name,type,value)
    if type === :VertexBuffer
        value == :(VertexBuffer(undef)) || throw(ArgumentError("expected an uninitialized face vertex buffer"))
        return "double $name[$(3Scene.MAX_CLIPPED_VERTICES)];\n"
    elseif type === :Float64
        return "precise double $name = "*shader_expr(value)*";\n"
    end
    return nothing
end

"""Lower typed scene functions with explicit read-only and write-only bounded buffer parameters."""
macro scene_kernel(output,block)
    output isa Symbol || throw(ArgumentError("scene kernel output must be a symbol"))
    chunks = String[]
    for expression in block.args
        expression isa LineNumberNode && continue
        fn = Meta.isexpr(expression,:macrocall) ? last(expression.args) : expression
        Meta.isexpr(fn,:function) || error("expected a scene kernel function")
        signature,body = fn.args
        call,ret = signature.args
        params = String[]
        for arg in call.args[2:end]
            arg === :data && continue
            name,type = arg.args
            if type in (:FaceInput,:FaceOutput)
                direction = type === :FaceInput ? "in" : "out"
                push!(params,direction*" double "*String(name)*"[$(3Scene.MAX_CLIPPED_VERTICES)]")
            elseif type === :VertexBuffer
                throw(ArgumentError("vertex-buffer arguments require FaceInput or FaceOutput"))
            else
                push!(params,shader_expr(type)*" "*String(name))
            end
        end
        push!(chunks,shader_expr(ret)*" "*shader_expr(call.args[1])*"("*join(params,", ")*") {\n"*
                     shader_stmt(body,scene_declaration)*"}\n")
    end
    return quote
        $(esc(block))
        const $(esc(output)) = $(join(chunks))
    end
end
end
