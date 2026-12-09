module ReadingLight

using Vellum
using InteractiveUtils: code_llvm

const LEVELS = Int32(0):Int32(10):Int32(100)

"""Apply one dimmer action and return a brightness percentage."""
function adjust(level::Int32, direction::Int32)::Int32
    current = clamp(level, Int32(0), Int32(100))
    increment = clamp(direction, Int32(-1), Int32(1)) * Int32(10)
    return clamp(current + increment, Int32(0), Int32(100))
end

"""Return an opaque, packed Android ARGB color at the given brightness."""
function argb(level::Int32)::Int32
    channel = UInt32(clamp(level, Int32(0), Int32(100)) * Int32(2) + Int32(32))
    return reinterpret(Int32, 0xff000000 | (channel << 16) | (channel << 8) | channel)
end

"""Use the same interaction and color functions in an ordinary Vellum InteractiveDrawing."""
function scene()
    frames = map(LEVELS) do level
        gray = (reinterpret(UInt32, argb(level)) & 0xff) / 255
        drawing(size=(120,40)) do edit
            rectangle!(edit, 0, 0, 120, 40; fill=Solid(gray,gray,gray))
        end
    end
    controls = [(kind=:button, label="Less", rect=(0,0,60,40), steps=1),
                (kind=:button, label="More", rect=(60,0,60,40), steps=1)]
    transitions = [1 + div(adjust(level, dir), 10) for level in LEVELS, dir in (Int32(-1),Int32(1))]
    return InteractiveDrawing("Reading light", frames, controls, transitions, ones(Int,length(frames),2))
end

"""Save the unedited compiler output and make a standalone module for one fixed Int32 function."""
function emit_llvm(out, name, f, signature)
    raw = sprint(io -> code_llvm(io, f, signature; raw=false, debuginfo=:none))
    write(joinpath(out, name*".julia.ll"), raw)
    # code_llvm prints the function body without the surrounding module's declarations.
    ir = replace(raw, Regex("@julia_"*name*"_[0-9]+") => "@light_"*name, " #0 {" => " {")
    references = Set(m.match for m in eachmatch(r"@[A-Za-z_][A-Za-z0-9_.]+", ir))
    allowed = Set(("@light_"*name, "@llvm.smin.i32", "@llvm.smax.i32", "@llvm.umin.i32", "@llvm.umax.i32"))
    if !issubset(references, allowed) || occursin(r"\b(ptr|load|store|invoke|alloca)\b", ir)
        error("the compiled function exceeded this fixture's primitive Int32 profile")
    end
    intrinsics = sort!([ref for ref in references if startswith(ref,"@llvm.")])
    declarations = ["declare i32 $ref(i32, i32)" for ref in intrinsics]
    write(joinpath(out, name*".ll"), ir, "\n", join(declarations,"\n"), "\n")
end

"""Emit the Vellum module, Android model IR and reference bytes for the Linux ARM64 verifier."""
function export_model(out)
    write(joinpath(out,"reading-light.wasm"), wasm_module(scene()))
    emit_llvm(out, "adjust", adjust, Tuple{Int32,Int32})
    emit_llvm(out, "argb", argb, Tuple{Int32})
    open(joinpath(out,"oracle.bin"), "w") do io
        for level in Int32(-5):Int32(105), action in Int32(-2):Int32(2)
            next = adjust(level,action)
            write(io, htol(next), htol(argb(next)))
        end
    end
end

end

if abspath(PROGRAM_FILE) == @__FILE__
    ReadingLight.export_model(only(ARGS))
end
