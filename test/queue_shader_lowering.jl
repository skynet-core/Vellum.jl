module DrawShaderTests

using Test
using Vellum.VulkanBackend.QueueKernel: @draw_kernel, PointD, PointI, Pixel, LayerStack,
                                       at_offset, floor_point, pack_color, unpack_color
using Vellum.VulkanBackend.QueueKernel: QUEUE_LIMITS

# Average the first qualifying texels of a row, ignoring transparency and stopping at green.
@draw_kernel begin
    """Exercise unsigned masks and shifts in both kernel implementations."""
    function mask_bits(value::UInt32,shift::Int)::UInt32
        return ((value >> shift) & UInt32(255)) | (UInt32(1) << shift)
    end

    """Test either color channel against the filter threshold."""
    function passes_filter(color::Pixel, threshold::Float32)::Bool
        return color.w > 0f0 && (color.x >= threshold || color.z >= threshold)
    end

    function store_filtered(data, dst::Int, color::Pixel)::Nothing
        data.pixels[dst] = pack_color(color)
        return nothing
    end

    function filtered_pixel(data, p::PointI)::UInt32
        origin::PointI = floor_point(PointD(p.x + 0.75, p.y + 0.25))
        layers::LayerStack = LayerStack(undef)
        accepted::Int = 0
        for i in 1:4
            color::Pixel = unpack_color(at_offset(data.texels, origin.x + i - 1))
            if color.w == 0f0
                continue
            elseif !passes_filter(color, 0.5f0)
                break
            end
            accepted += 1
            layers[accepted] = color
        end
        result::Pixel = Pixel(0,0,0,0)
        left::Int = accepted
        while left > 0
            result += layers[left]
            left -= 1
        end
        scale::Float32 = accepted == 0 ? 0f0 : 1f0 / Float32(accepted)
        result *= scale
        store_filtered(data, p.y+1, result)
        return data.pixels[p.y+1]
    end
end

function check_lowering(ext)
    @test mask_bits(UInt32(0x1234),8) == UInt32(0x112)
    @test occursin("((value >> shift) & uint(255)) | (uint(1) << shift)",KERNEL_FUNCTIONS)
    red, transparent, blue, green = 0xff0000ff, 0x00000000, 0xffff0000, 0xff00ff00
    data = (texels=[red,transparent,blue,green], pixels=fill(0xffffffff,4))
    @test filtered_pixel(data,PointI(0,0)) == 0xff800080
    @test filtered_pixel(data,PointI(1,1)) == blue
    @test filtered_pixel(data,PointI(3,2)) == transparent
    @test data.pixels == [0xff800080,blue,transparent,0xffffffff]

    # A compiler accepts either indexing convention. These expressions distinguish
    # Julia's one-based subscript from at_offset's zero-based packet word.
    @test occursin("pixels[(dst)-1] = packUnorm4x8(color)", KERNEL_FUNCTIONS)
    @test occursin("unpackUnorm4x8(texels[((origin.x + i) - 1)])", KERNEL_FUNCTIONS)
    @test occursin("vec4 layers[$(QUEUE_LIMITS.depth+1)]", KERNEL_FUNCTIONS)
    # A missing shader helper should name the unresolved call, and the compiler
    # should remain usable for the next program after releasing the failed result.
    @test_throws r"(?s)Vulkan draw shader:.*unknown_filter" ext.compile_program(ext.draw_program("unknown_filter(p)"))
    for streamed in (false,true)
        generated = ext.draw_program(;streamed)
        @test occursin("uint atlas_texel(int offset)", generated)
        @test occursin("void main()", generated)
        @test length(ext.compile_program(generated)) > 5
        template = ext.draw_program("filtered_pixel(p)";streamed)
        program = replace(template, "void main() {" => KERNEL_FUNCTIONS * "\nvoid main() {")
        spirv = ext.compile_program(program)
        @test length(spirv) > 5 && first(spirv) == 0x07230203
    end

    # Exercise the macro entry point so rejected code cannot produce a divergent GPU body.
    expand(body) = macroexpand(@__MODULE__, :(@draw_kernel begin
        function unsupported(data, i::Int)::Int
            $body
        end
    end))
    @test_throws "exactly one index" expand(:(return data.pixels[i,i]))
    @test_throws "exactly one index" expand(:(data.pixels[i,i] = 3))
    @test_throws "inclusive kernel range" expand(:(for k in 1:2:7; i += k; end))
    @test_throws "uninitialized layer stack" expand(:(layers::LayerStack = LayerStack()))
    @test_throws "unsupported Vulkan shader expression" expand(:(return (i, i)))
    @test_throws "expected a Julia kernel function" macroexpand(@__MODULE__, :(@draw_kernel begin value = 1 end))
end

end
