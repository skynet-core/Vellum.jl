# Scene effects

Use a single Julia function to color a visible 3D surface on CPU or the owned
Vulkan queue. The renderer first resolves depth and picking, then passes the
winning pixel’s packed sRGB8 color, object ID, zero-based pixel coordinates
and four UInt32 parameters to the effect. The result supplies red, green and
blue in the low three bytes. Covered pixels receive opaque alpha. On Vulkan,
the scene overlay is composited afterwards.

This example adds up to 32 units of red. Change the backend constructor to
render the same program on Vulkan.

```julia
using Vellum, VellumScene3D
paint = @scene_effect function brighter(color::UInt32, id::UInt32, x::UInt32,
        y::UInt32, red_add::UInt32, p1::UInt32, p2::UInt32, p3::UInt32)::UInt32
    red::UInt32 = min(effect_red(color) + min(red_add, UInt32(255)), UInt32(255))
    return effect_rgb(red, effect_green(color), effect_blue(color))
end
backend = SceneCPU()             # use SceneVulkan() for the owned Vulkan queue
surface = make_surface(backend, (160,120); effect=paint)
set_effect_params!(surface, (32,0,0,0))
# ticket = wait(submit!(backend, surface, scene))
# close(surface) when done
```

The complete example builds a scene, submits it, prints warmed timings and
closes the surface. The crystal workshop lets you change a highlight parameter
on an imported model and inspect the result inline. [Run instructions](../../packages/README.md#run-a-julia-authored-scene-effect) · [Example source](../../packages/VellumScene3D/examples/scene_effect.jl) · [Crystal notebook](../../tutorials/mesh_paint.ipynb)

**Supported Julia expressions.** Use typed UInt32 arguments and locals,
explicit returns, arithmetic (`+`, `-`, `*`), bit operations (`&`, `|`,
constant shifts from 0 to 31), `min`, `max`, comparisons, Boolean conditions,
branches and the channel helpers. Arithmetic wraps at 32 bits. Use
`UInt32(...)` for integer constants. The macro checks the whole function
before surface creation and generates private GPU names for Julia variables,
including Unicode names.

**Changing parameters.** Use `SceneEffect(paint; params=(...))` to supply
initial values. Call `set_effect_params!` on an idle surface to update its next
submission and reuse the pipeline. A pending submission owns its parameter
snapshot. Vulkan can present the finished GPU color buffer directly. Capture,
picking and host-side shading explicitly request readback.

## Supply a native shader

For an operation outside the portable subset, supply `vulkan_glsl` and, if
the effect should also work on CPU, a `cpu` callable. These stripes use
integer division by a parameter. Both implementations guard a zero divisor.

```julia
function cpu_stripes(color::UInt32, id::UInt32, x::UInt32, y::UInt32,
                     p0::UInt32, p1::UInt32, p2::UInt32, p3::UInt32)::UInt32
    stripe = (x ÷ max(p0, UInt32(1))) & UInt32(255)
    return effect_rgb(stripe, effect_green(color), effect_blue(color))
end
raw = SceneEffect(; cpu=cpu_stripes, vulkan_glsl="""
uint user_effect(uint color, uint id, uint x, uint y,
                 uint p0, uint p1, uint p2, uint p3) {
    uint stripe = (x / max(p0, 1u)) & 255u;
    return effect_rgb(stripe, effect_green(color), effect_blue(color));
}
""")
```

Opening a surface selects the variant for its backend. With the supported
policy `fallback=:error`, a missing variant raises an `ArgumentError`. This
lets an application report a GPU-only effect before rendering on CPU. Shaderc
reports compilation failures when the Vulkan target opens and the provider
releases partial resources. Native GLSL runs as trusted code inside the
owned scene pipeline. Its entry point reads the documented arguments and
returns the packed color. The CPU variant accepts the same eight UInt32 values.

## Shade from world coordinates

Use `shade_image(shader, ticket)` when a host-side Julia function needs the
reconstructed world position. It reads the completed ID and depth planes back
on Vulkan. Surface effects run during rendering on `SceneCPU` and the owned
`SceneVulkan`. The browser workshops can present a previously captured image.
Browser widget paints and native shader variants for additional backends are
tracked in the framework backlog. [Host callback](../../packages/VellumScene3D/src/vulkan_queue.jl) · [Widget paint work](../../TODO.md#retained-ui-framework-and-demo)


## Parameter update cost

On Linux software Vulkan, a warm call to `set_effect_params!` used to resolve provider packages on every edit. An owned surface now reuses its loaded extension. Across 120 updates of a 16 × 16 surface, median host time went from 35.97 to 0.371 μs on Julia 1.10.13 and from 51.49 to 0.350 μs on Julia 1.13.4. Median allocation fell from 24,448 to 456 bytes and from 39,504 to 464 bytes, respectively. These measure changing four parameter words on an idle surface. GPU drawing and presentation have separate timing endpoints.
