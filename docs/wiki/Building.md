# Building from a checkout

Open Julia in the root of the Vellum checkout. The project supports Julia 1.10 or later in the 1.x series. Instantiate with a network connection the first time so Julia can install the versioned packages and platform artifacts.

```julia
using Pkg
Pkg.activate(".")
Pkg.instantiate()
using Vellum

frame = drawing(size=(32, 20)) do edit
    rectangle!(edit, 2, 3, 12, 8; fill=Solid(1, 0, 0))
end
image = rasterize(frame)
@assert size(image) == (20, 32)
@assert image[4, 3] == rgbx(255, 0, 0, 255)
savepng("first-frame.png", image)
```

## Select the providers for your application

The root project installs the CPU renderer, PNG and JPEG codecs, font outline handling and the Wasm exporter. From a clean consumer project, `Pkg.develop(path="/path/to/Vellum.jl")` installs the same core. CI draws and reads back a PNG and exports a Wasm scene with the display variables unset, then checks the dependency graph for graphics drivers, window libraries and OpenCV.

The checkout includes a desktop project for the native workshops. From the checkout root run `julia --project=environments/desktop -e 'using Pkg; Pkg.instantiate()'` once, then `julia --project=environments/desktop tutorials/liquid_glass.jl`. The project uses the local Vellum source. The drawing and backend selection APIs work in either project when their providers are installed.

| Feature in your own Julia project | Packages to add with `Pkg.add` |
| --- | --- |
| Shape text with HarfBuzz | `HarfBuzz_jll` |
| Decode and encode WebP, including animated input | `libwebp_jll` |
| Present the owned Vulkan queue on Linux or FreeBSD | The Vulkan queue packages below and a GLFW host or borrowed Xlib/Wayland handles. Wayland_jll supports explicitly managed buffer scaling on Linux. |
| Draw offscreen with the owned Vulkan queue | `VulkanCore`, `Shaderc_jll`, and a Vulkan device with `shaderFloat64` |
| Draw to an offscreen desktop OpenGL surface through GLX | `Skia`, `Xorg_libX11_jll` |
| Open a GLFW window or use Wayland shared-memory presentation | `GLFW_jll` activates the GLFW host when selected. Use `Wayland_jll` for shared memory. |
| Process images with OpenCV | `OpenCV_jll` activates the optional OpenCV extension on first use. FreeBSD aarch64 uses OpenCV 4 from ports. |

Browser export embeds Vellum's own Canvas 2D, WebGL2 or WebGPU bindings alongside the Wasm drawing program. The geometry and shaders ship with the export. Open the file in a browser with the graphics APIs you want to exercise.

Desktop window integration requires an accessible display and the appropriate OS driver. The Linux Wayland shared-memory presenter borrows a host surface. The chart workshop can open either a Wayland or an X11 window. Offscreen desktop OpenGL on X11 uses a first-party GLX/Skia provider for solid paths, strokes, clips and isolated groups. The extended bridge profiles require compatible bridges. See the [usage guide](Library-usage.md) and [testing guide](Testing.md).

For GLFW on FreeBSD Wayland, install the `glfw` system package. Set `VELLUM_GLFW_LIBRARY=/usr/local/lib/libglfw.so.3` or pass `glfw_host(library="/usr/local/lib/libglfw.so.3")` to select the system build. The FreeBSD GLFW_jll artifact provides X11. Vellum gets the Wayland surface command from the Vulkan instance because the FreeBSD VulkanCore bindings omit it. [Window qualification](Testing.md#verify-native-swapchain-output) · [Vulkan Wayland surface declaration](https://raw.githubusercontent.com/KhronosGroup/Vulkan-Headers/main/include/vulkan/vulkan_wayland.h)

To build the tutorial and API reference locally, instantiate the `docs` project, then run `julia --project=docs docs/make.jl` from the checkout root. The documentation build uses Literate.jl and Documenter.jl. Open `docs/build/route.html` to read the rendered tutorial.

The display-backed Linux Vulkan provider requires GTK 4.14 or newer built with Vulkan support, a usable display and a Vulkan driver. The provider selects the display device with `device=:auto`. It loads GTK on the first Vulkan request. The explicit bridge constructor remains available for the extended native profiles.

## GitHub Actions

Pushes, pull requests and manual runs build, precompile and test Vellum on Linux and FreeBSD on amd64 and aarch64. The Linux jobs use GitHub's Ubuntu runners. The FreeBSD jobs boot a FreeBSD 14.4 guest, verify the CPU architecture reported by Julia and run the same `tools/ci.jl` entry point in that guest.

CI installs Julia 1.13.4. Its official FreeBSD release archive covers amd64. On FreeBSD aarch64 the job builds Julia from its checksum-verified full source archive. A cold source build under emulation can exhaust the hosted job time limit. To reuse a prepared toolchain, set the repository variables `FREEBSD_AARCH64_JULIA_URL` and `FREEBSD_AARCH64_JULIA_SHA256` to a trusted tar archive with a single top-level directory containing `bin/julia`, and its SHA-256. FreeBSD amd64 uses the Wasmtime binary from Wasmtime_jll. The FreeBSD aarch64 guest builds the matching Wasmtime C library and test runner and installs OpenCV 4 from FreeBSD packages.

For FreeBSD 14.4 aarch64, the core artifact inventory resolves FreeType and FriBidi. Wasmtime_jll 46.0.1 lacks an artifact for this target. The FreeBSD 14 aarch64 quarterly package for Wasmtime 49.0.1 supplies only the CLI. Vellum needs the C library for Wasm export, so the CI source build pins the Wasmtime 46.0.1 commit and uses its Cargo lockfile. The same catalog supplies LLVM 20.1.8 and has no Julia package. [CI source build](../../tools/ci.jl) · [FreeBSD aarch64 quarterly catalog](https://pkg.freebsd.org/FreeBSD:14:aarch64/quarterly/data.pkg)

To reuse a prepared Wasmtime build when running `tools/ci.jl FreeBSD aarch64`,
set `LIBWASMTIME_LOCATION` to `libwasmtime.so` and `VELLUM_WASMTIME_CLI` to the
matching `wasmtime` executable. The CI entry point uses those files for the C
API and browser tests without cloning or rebuilding Wasmtime.

When building Julia's OpenBLAS on FreeBSD aarch64 with Clang and the packaged
GFortran, include the directory reported by `gfortran -print-file-name=libgfortran.so`
in the linker's `LIBRARY_PATH`. The ARM64 guest failed to link OpenBLAS with
`-lgfortran` until Clang could find that directory. A standalone Clang link
against the installed GCC 14 Fortran runtime passed. OpenBLAS then completed its 1,522 checks inside the guest. Cargo's locked Wasmtime
CLI uses crates beyond the C library's dependency set. Populate its own cache
before an offline build. [FreeBSD source-build workflow](../../.github/workflows/ci.yml)

The desktop manifest resolves GLFW, Skia, Xlib and Wayland artifacts. Its Shaderc_jll and Vulkan_Loader_jll lack FreeBSD aarch64 artifacts. The system packages ship Shaderc 2026.4's shared library, Vulkan Loader 1.4.360 and the Mesa 26.2.2 lavapipe and RADV drivers. The Vulkan extension selects the system `libshaderc_shared.so.1` when Shaderc_jll has no FreeBSD aarch64 artifact. The GLFW 3.5.1, Mesa and Vulkan loader packages enable both X11 and Wayland. Xvfb and Sway are in the catalog. VulkanCore 2.0.0 selects its x86_64 FreeBSD bindings on both FreeBSD architectures. Full qualification still needs the Julia Vulkan ABI and displayed pixels on the guest. [FreeBSD aarch64 quarterly catalog](https://pkg.freebsd.org/FreeBSD:14:aarch64/quarterly/data.pkg)

Runner and toolchain details are maintained in the [GitHub runner reference](https://docs.github.com/en/actions/reference/runners/github-hosted-runners), [FreeBSD VM action](https://github.com/vmactions/freebsd-vm), [Julia downloads](https://julialang.org/downloads/manual-downloads/) and [FreeBSD Julia port](https://github.com/freebsd/freebsd-ports/blob/main/lang/julia/Makefile).

## Native renderer artifacts

These entries describe the binary artifacts selected from the pinned
desktop manifest. Platform execution and presentation checks are recorded
in the testing guide. [Desktop manifest](../../environments/desktop/Manifest-v1.13.toml) · [Platform qualification](Testing.md#native-platform-qualification)

| Platform | Wasmtime 46.0.1 | Skia 0.40.1 | Shaderc 2022.1 | Vulkan Loader 1.3.243 | GLFW 3.5.1 |
| --- | --- | --- | --- | --- | --- |
| FreeBSD 14.4 arm64 | Missing | Available | Missing | Missing | Available |
| Windows amd64 | Available | Missing | Available | Available | Available |
| Windows arm64 | Missing | Missing | Missing | Missing | Missing |
| macOS amd64 and arm64 | Available | Available | Available | Available | Available |
| iOS arm64 | Missing | Missing | Missing | Missing | Missing |
| Android arm64 | Missing | Missing | Missing | Missing | Missing |

Porting the current Skia-based OpenGL renderer to Win32 requires a Windows
Skia binary as well as the native context and presentation code. The
amd64 Vulkan fixture has matching pinned GLFW, Shaderc and loader
artifacts. It also requires a Vulkan driver in a Windows desktop session.
[Win32 Vulkan fixture](Testing.md#qualify-win32-vulkan)

## Implementation language and generated programs

New browser implementations must compile pure Julia to WebAssembly. GPU builds can lower Julia or the Vellum API through LLVM IR to a shader module. A Vulkan command buffer records copies, barriers, pipeline bindings, draws and dispatches. A compute dispatch still needs a compiled compute pipeline. Keep the Julia kernel, its resource interface and the rebuild procedure together so a reviewer can trace a submitted program to its source.

The repository prohibits first-party JavaScript, Julia-to-JavaScript translation and handwritten Vulkan GLSL shaders. Some existing backends still use those paths. [Repository rules](../../AGENTS.md) · [Migration work](../../TODO.md#implementation-language-and-compiler-boundaries)

