# Testing and coverage

From a Julia session at the checkout root, run the suite in its package test environment.

```julia
using Pkg
Pkg.activate(".")
Pkg.test()
```

The headless suite exercises rendering, codecs, resource ownership and browser export. On a Linux desktop with X11 and Wayland available, set `ENV["VELLUM_TEST_GLFW"] = "true"` and `ENV["VELLUM_TEST_WAYLAND"] = "required"` before `Pkg.test()` to require live window checks. An ordinary headless pass establishes the behavior exercised on that run. Look at the platform settings before using a pass as evidence for a display integration.

The browser check traces Canvas path fills, WebGL2 instanced draws and WebGPU render-pass draws back to a Wasm call. It compares displayed pixels at 1× and 2× and checks that WebGL2 reuses its vertex buffers. From the checkout root, run the fresh consumer check with Chromium installed. Set `VELLUM_BROWSER` to the browser executable when it differs from `google-chrome`. Pass `--headed` for a desktop session.

```sh
julia --project=. tools/ci.jl --browser
```

Run the same offline replay assertions with a Firefox build that exposes WebGPU. The Firefox harness uses a temporary profile and WebDriver BiDi. It verifies that a remote script request is blocked before running the Vellum exports. [Firefox WebGPU availability](https://developer.mozilla.org/en-US/docs/Mozilla/Firefox/Experimental_features) · [Firefox runner](../../tools/browser/firefox.jl)

```sh
VELLUM_FIREFOX=/path/to/firefox julia --project=. tools/ci.jl --browser --firefox
```

The tests wait for the WebGPU queue and the browser compositor. They capture the displayed canvas and check scene changes, retained recordings and live drawing updates. The group test checks equal shade where one rectangle is visible and where two overlap. It allows a two-value channel difference in the half-opacity mix, which Firefox's Canvas 2D implementation reached. [Shared replay checks](../../tools/browser/replay.jl)

The HTTP desktop regression runs separately with a local fixture server and checks all three normal exports. Set `VELLUM_BROWSER` if Chromium is not available as `google-chrome`. Pass standalone CLI-exported HTML paths as arguments to test those bundles instead.

```sh
julia --project=public/playground tools/browser/http_image.jl
```

### Linux amd64 browser qualification

Every passing profile below exercised Canvas 2D, WebGL2 and WebGPU at 1× and 2× with network requests blocked. The tests report the actual WebGL renderer and the `GPUAdapterInfo` returned to the Vellum viewer. Firefox masks the device strings in this build. Its rows record the selected Vulkan ICD and the reported adapter fallback flag.

| Browser and profile | Graphics device | Assertions passed |
| --- | --- | ---: |
| Chrome 158.0.8127.88 headless | Mesa llvmpipe for WebGL2 and SwiftShader for WebGPU | 257, including workshop interaction |
| Chrome 158.0.8127.88 on private X11 | Mesa llvmpipe for WebGL2 and SwiftShader for WebGPU | 178 |
| Firefox Nightly 163.0a1 build `20261126193150` | Mesa lavapipe ICD, WebGPU fallback | 180 |
| Firefox Nightly 163.0a1 build `20261126193150` | NVIDIA RTX 3090 ICD, WebGPU hardware adapter | 180 |
| Firefox Nightly 163.0a1 build `20261126193150` | Mesa RADV Raphael ICD, WebGPU hardware adapter | 180 |

With the native Vulkan flags below, headless Chrome 158 passed 190 offline replay assertions at 1× and 2× on the physical Radeon 610M. The same configuration passed 1,599 retained UI and floating desktop assertions, including screenshots compared with Canvas 2D. WebGPU reported AMD RDNA 2 and `fallback=false`. The corresponding headless RTX 3090 run failed Vulkan compositor initialization on this host. Headed on a private X11 display, the RTX 3090 passed the 190 replay assertions with WebGPU reporting NVIDIA Ampere and `fallback=false`. A combined retained run passed 1,598 of 1,599 checks. Its Canvas 2D panel presented twice on tab restoration, and five subsequent runs of the focused panel suite each passed all 282 checks with one frame per renderer. After Code Example was integrated, the full 1,707-assertion suite passed on both the headed RTX 3090 and headless Radeon 610M. Earlier Chromium profiles also produced blank WebGPU screenshots on both adapters despite correct canvas readback. Use the reported adapter and displayed pixels to qualify each configuration. [Shared replay checks](../../tools/browser/replay.jl) · [Chromium headless GPU guidance](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/docs/gpu/using-gpu-hardware-in-headless-chrome.md)

```sh
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/radeon_icd.json
julia --project=public/playground tools/browser/check.jl --retained-ui --desktop-ui --use-angle=vulkan --use-vulkan=native --enable-features=Vulkan --ignore-gpu-blocklist
```


Run `julia --project=. tools/ci.jl --headless` to install Vellum and its artifacts in an empty consumer project. The check then disables display access and package downloads. It compares CPU rasterization with the PNG round trip and verifies standalone Wasm exports for Canvas 2D, WebGL2 and WebGPU. It also checks that the consumer has no window or OpenCV dependencies.

Run `julia --project=. tools/ci.jl --opencv` to check the OpenCV migration in a separate fresh project. The test exercises the default API's first-use extension load and the explicit provider handle. Both routes process the same padded BGR rows and nonzero ROI. The test compares Gray8 pixels and copied bytes, checks task and callback scope, and verifies that the row padding stays intact.

Run `julia --project=. tools/ci.jl --opencv-bridge /absolute/path/to/bridge.so`
to qualify a custom OpenCV 4 bridge that implements the `vtr_` job ABI. The
fresh consumer uses the bridge as both the configured default and an explicit
handle. It checks the same offset ROI and padded rows through synchronous and
queued inversion, verifies that Gray8 output survives closing the source,
and exercises the write lease through wait, close, finalization and
cancellation.

Run `julia --project=. tools/ci.jl --image-previews` to compare both image
preview APIs in a fresh offline consumer. The test renders a nonuniform
image at half scale, checks odd-edge pixels and cache reads, and compares
the PNG output byte for byte. It takes a queued completion through the
packaged API after submitting the work through the existing API.

Run `julia --project=. tools/ci.jl --paragraphs` to check shaped paragraph
boxes and bounded unshaped typesetting in a fresh consumer with HarfBuzz.
It compares metrics, selection geometry and PNG output between the existing
and packaged APIs, then draws a layout built before the package loaded.
Portable mixed-direction text and unbounded typesetting leave the paragraph
engine unloaded.

Run `julia --project=. tools/ci.jl --gallery` to compare named galleries and
interactive app exports across the existing and packaged APIs. A
single-drawing export and direct Wasm compilation leave the gallery
engine unloaded. The browser suite also checks single-drawing replay
and scene switching in Canvas 2D, WebGL2 and WebGPU. Pass `--workshops`
to exercise controls in the exported lessons.

Run `julia --project=. tools/ci.jl --asset-sync` to import and display two
raster revisions over independent streams. Pass `--loopback` to use a
localhost TCP connection. Both runs cancel an import and retry on the same
session after loading the optional package, then compare the old and new
frames. Run `julia --project=. tools/ci.jl --canvas-views` to exercise the
editor selection example, rate-limited work, stale completions and the
handoff of a ticket issued through the existing API.

Run `julia --project=. tools/ci.jl --glfw x11` on an accessible X11 display or use `--glfw wayland` on a Wayland compositor. The fresh consumer opens the reading-light workshop through both the default and explicit host APIs, reads the OpenGL back buffer, and compares it with the CPU image. It also opens a window through an explicit GLFW library path and checks the native handles exposed to Vulkan.

The live GLFW frame check creates an incomplete upload framebuffer and
verifies that the default read binding is restored. It retries after an
inspection callback throws and checks the new physical extent and pixels
after a resize.

Run `julia --project=. tools/ci.jl --brushes` to install `VellumBrushes` in a fresh project and run both brush APIs offline. The check compares the paint-layer example's PNG bytes and exercises pressure, previews, rollback, undo, redo, and immutable tile revisions under the same canvas resource ID.

Run `julia --project=. tools/ci.jl --scene3d` to render the surface-plot workshop through both scene APIs in a fresh consumer. It compares three PNGs, the HTML lesson and the embedded program byte for byte. Run `--scene3d-vulkan` with a Float64-capable Vulkan device to compare color, depth and picking with CPU, including all 450 workshop faces at three orbit angles. It also compares composed frames with captured glyphs and checks shading before and after ticket supersession. A separate check confirms that a 2D Vulkan render leaves the scene pipeline unloaded.

Run `julia --project=. tools/ci.jl --desktop` on Linux with GTK 4.14+, X11 and Wayland available. It installs Vellum, shaping and native OpenGL dependencies in a fresh consumer project, unsets both bridge overrides and tests OpenGL and Vulkan on each display system. The host submits retained edits, changes the window size with a redraw pending, closes each renderer and checks that it still owns its window and GL context. X11 checks compare actual window pixels with the CPU rasterizer. Wayland checks use compositor frame feedback.

Run `julia --project=. tools/ci.jl --egl-window` on Linux or FreeBSD with Mesa EGL for a fresh consumer check against a surfaceless pbuffer. Add `x11` to also create, resize and swap an actual EGL window on the selected X11 display. Both fixtures verify framebuffer pixels, an independent EGL read surface, host OpenGL state, thread ownership and retry after a failure inside the framebuffer draw.

Run `julia --project=. tools/ci.jl --native-providers` with X11 and a Vulkan device
available. It installs GLX OpenGL and owned Vulkan into one fresh project,
unsets both bridge overrides and runs the Vulkan tests with display access
disabled. The checks cover live capability limits, retained source budgets,
upload and allocation diagnostics, cancellation, and teardown. Mesa software
drivers can exercise both paths.

The headless GLX fixture scripts 17 startup failures. It checks cleanup of
configuration lists, temporary Skia references, pbuffers, contexts and
displays. The success case verifies that the target's physical extent fits
the drawable, texture, renderbuffer and viewport limits.

The OpenGL check compares nested and sibling box filters at 1× and 2×,
including off-frame contributions and the 24-pixel maximum radius. It
also replaces a request from a second thread during a tiled read and
checks that the previous publication survives.

Run `julia --project=. tools/ci.jl --vulkan-queue` to test a fresh headless installation of the Vulkan queue provider. It exercises the public draw and submission APIs, cancellation, inactive page reuse, provider failure and readback against the CPU renderer. A Mesa software device also works. The regular unit suite executes the same Julia shader functions on the CPU.

This suite also compares nested, anisotropic box filters with the CPU reference, including geometry beyond the viewport. It grows a source atlas while dense images and tiles are resident, cancels that submission, then retries and checks the pixels and upload counts. The tutorial rendering report includes the owned Vulkan queue alongside the GSK Vulkan path.

Run `julia --project=. tools/ci.jl --vulkan-unit` for Vulkan device selection,
buffer rollback, queue acceptance, fence publication and swapchain recovery
with physical driver discovery disabled. The test project installs the Vulkan
bindings and needs a loader. Scripted results exercise allocation and cleanup,
acquire and present errors, and Wayland scale changes without a compositor.
Startup failures check that handles and mapped buffers are released in
dependency order and that the same host window can open again. Normal close
retains those resources after a retryable device wait error and releases them
after device loss.
The indexed-scene fixture also checks both dispatches, packed geometry and
overlays, allocation rollback, timeout and retry, and device loss. It
compares the mapped color, ID and depth planes before and after publication.
Run `julia --project=tools/coverage tools/coverage.jl --test-arg --vulkan-unit --output reports/vulkan-unit.tsv`
to collect a Vulkan unit bundle for the combined coverage report.

Run `julia --project=. tools/ci.jl --gsk-unit` on Linux with GTK 4.14 or newer.
GTK's Cairo renderer exercises GSK snapshots, retained source textures,
rollback, budgeted fallbacks and readback without a display or GPU. Run
`julia --project=tools/coverage tools/coverage.jl --test-arg --gsk-unit --output reports/gsk-unit.tsv`
to collect its unit coverage bundle.

The first-party 3D check compares Vulkan color bytes and every physical pixel's object ID and camera-space depth against `SceneCPU`. It covers indexed shared edges, clipping, depth ties, camera changes with resident geometry, overlay blending and cancellation. The native window suite also presents the 3D color plane from its device buffer.

The desktop image check draws a dense patch and two adjacent source tiles. It changes just one tile, verifies the transferred byte count, and compares the interpolated seam and fractional crop with the CPU image. A provider throws during its second page read. The test verifies that the committed pixels and textures survive, then retries. OpenGL also exercises fence polling, cancellation and close with a draw pending. The Vulkan check inspects the native type of each resident texture on the test driver.

The native bridge comparison in `docs/native-bridge.md` maps the 74 legacy
entry points to Julia call sites and their regression checks. The OpenGL
suite exercises inactive reuse and eviction under separate byte and slot
limits, including fence timeout, wait failure and cancellation.
On Linux, the VellumScene3D unit suite supplies Julia callbacks with the
legacy C signatures to check camera and mesh bytes, overlays, picking,
presentation statuses, and retry after a fence or close timeout.

The browser check switches scenes and reads displayed pixels through a disposable local browser profile. To reproduce the contract scene on CPU, load Vellum, include `test/fixtures/drawing_contract.jl`, and call `savepng("contract.png", drawing_contract_frame())`. Its expected pixels use zero-based `(x, y)`. The Julia image index is `image[y+1, x+1]`.

The codec fixtures check both Exif byte orders through the JPEG dimensions
and bounded decode APIs. The BMP cases verify top-down 32-bit rows and
compare packed, padded scanlines in the private indexed decoder. The public
BMP profile continues to require uncompressed 24-bit or supported 32-bit files.

The path checks compare compact SVG numbers and arc flags with explicit
command buffers. They verify reflected Bézier controls and compare absolute
and relative moves in filled contours. The image checks compare premultiplied
pixels after odd-sized reductions, wrapped sampling and mask clipping,
including fractional placements that miss the destination entirely.
The SVG import tests check inline paint priority, hidden groups, inherited
dashes and forward gradient references under definitions. The sparse page
test stages packed edge tiles and compares the Julia compute kernel with the
CPU renderer, including missing pages and affine sampling. It also checks
lease cleanup after cancellation and slot preservation on overflow.
The native Vulkan suite compares actual device readback for the same fixture.

The OpenType fixtures exercise compact metrics, Unicode name records,
composite transforms and both explicit and class-based pair positioning.
The GLFW blit fixture scripts drawable lag, resize failures and context
restoration. The X11 and Wayland workshop tests exercise the same presenter
with actual render surfaces and back-buffer readback.

### Check an idle desktop workshop

Run `julia --project=. tools/ci.jl --workshop-idle` on Linux with Xvfb, Weston,
Mesa OpenGL and libXtst. The runner opens private X11 and Wayland displays.
It first runs Julia on one thread so an idle window must yield for same-thread
Julia timers. The second run delivers a worker completion from another thread.
The default settled interval is three seconds per display. Set
`VELLUM_IDLE_SECONDS=60` for the longer measurement.

The test counts GLFW dispatches and presented frames, moves the pointer within
one control, presses and releases a button in one burst, and checks the resulting
pixels. It also waits for a 400 ms drawing timer, exposes the same-size window,
and requests close from a Julia timer. On Linux amd64 with Julia 1.13.4, each
display recorded zero dispatches and zero presents over 60 seconds. The former
X11 loop made 247 timed waits in three seconds. Device energy requires a separate
physical measurement. [Workshop check](../../tools/check_idle_windows.jl)

### Measure and merge line coverage

Run `julia --project=tools/coverage tools/coverage.jl` from the root. Open
`reports/coverage.html` to inspect highlighted source and execution counts or
load `reports/coverage.info` in an LCOV-compatible editor. The runner also writes
per-file totals, package and combined totals in `coverage-packages.tsv`, and
mergeable counts in `coverage.counts.toml`. It writes them before enforcing the
95% combined unit minimum. The scan includes every Julia file under each
package's `src` and `ext` directories, including executable lines in unloaded
extensions. On lines inside Vellum's `@browser` expressions, the report uses
Julia's runtime counters and leaves JavaScript execution to the browser suite.
Use freshly measured format 2 bundles when merging these counts.

On a headless Linux run, expand `src/opengl/vulkan_desktop.jl` in
`reports/coverage.html` and find `gtk_init_check`. The line has zero hits in
the core suite. Run the GSK unit coverage command above with GTK installed
and open `reports/gsk-unit.html`. The same line now has hits from the
test that asks GSK to open a surface without a display. Both counts are
also available in the corresponding LCOV file.

Collect unit bundles from each worker on the same source revision. Use
`--output worker.tsv` to give a worker's reports a distinct stem. Combine them
from the matching checkout with
`julia --project=tools/coverage tools/coverage.jl --merge linux.counts.toml freebsd.counts.toml`.
The merger checks revisions, source paths and source hashes before adding line
hits. It rejects duplicate run IDs and reports whose source has changed.

Packages in the checkout's `packages` directory are included automatically.
Pass `--package /path/to/provider` to include a checkout elsewhere. Use
`--test ProviderName` to measure a provider's tests.
The runner keeps package source identities separate and counts calls across
the supplied package checkouts. Supply these checkouts when merging their
bundles. Core source names stay relative to the repository in LCOV. Extracted
source names point to their current checkout files.

Use `--integration` for a separate report from live Linux display workloads.
The runner selects GLX, GLFW and GDK checks on X11 and GDK and shared-memory
checks on Wayland from the available display connections. Give an extracted
package's driver workload with `--test ProviderName --test-arg SUITE`.
Integration bundles merge with `--integration --merge` and have their own
reports. The unit gate evaluates unit bundles. Run
`julia --project=tools/coverage tools/coverage/check.jl` to check merge behavior
with two fixture packages.

On Linux or FreeBSD, capture borrowed EGL driver coverage on a surfaceless
pbuffer or an X11 window. The X11 run uses the current `DISPLAY`.

```sh
julia --project=tools/coverage tools/coverage.jl --integration \
  --test-arg egl-surfaceless --output reports/coverage-egl-surfaceless.tsv
julia --project=tools/coverage tools/coverage.jl --integration \
  --test-arg egl-x11 --output reports/coverage-egl-x11.tsv
```

The fixtures check rendered pixels, separate draw and read bindings, thread
ownership, resize, rollback and teardown through the native EGL driver.

Run the browser check with `--workshops` to send pointer and keyboard input
to the offline workshops. Add `--live-binance` for a networked check of the
48-bar snapshot, incoming updates and live hover tooltip. The browser suite
also checks the interior holes of B, 8, O, D and 0 across all three renderers.

### Compare positioned glyphs

Instantiate the `tools/text` project and run `julia --project=tools/text tools/text/compare.jl`. Open `reports/fonts.html` for actual-size rendering, enlarged differences and ink bounds. The companion `reports/fonts.tsv` records per-frame and per-glyph alpha and premultiplied RGB errors, coordinates, UTF-8 cluster offsets and pixel hashes. All three rasterizers receive the same captured glyph IDs, faces, positions and transforms. The cases span 9–16 px with fractional origins, 2× density and rotation on transparent surfaces. [Pinned text corpus](../../test/fixtures/text/README.md)

### Compare text shaping

Run the pinned Pango and HarfBuzz checks with the text project instantiated. Linux amd64, Linux arm64 under QEMU and FreeBSD 14.4 amd64 in a VM reproduced both native transcript hashes and passed all 42 comparisons across the 14 cases.

```sh
JULIA_PKG_OFFLINE=true julia --project=tools/text tools/text/check_shaping.jl --check
```

Pango selects fonts from a private map built from the exact fixture files. Direct HarfBuzz reshapes the visual runs with full paragraph context. The checker compares Vellum's captured face and glyph order, normalizes raw UTF-8 clusters to extended grapheme starts, and measures unhinted advances, offsets, cumulative positions and total widths in logical pixels. It uses a 1/64 px tolerance and checks the native transcript hashes. It also checks that the requested paragraph language and Pango's effective run language give equivalent HarfBuzz results wherever Pango derives a different tag. The Hindi and Marathi fixtures exercise a language-sensitive glyph substitution.

The results go to `reports/text-qualification`. `shaping-summary.tsv` contains the gate results. `shaping-glyphs.tsv` contains raw and normalized clusters and positions. `shaping-runs.tsv` records Pango's visual runs, actual file hashes, base face indices, normalized axes, scripts, directions and languages. The default variable instance is part of the comparison. [Pinned corpus and references](../../test/fixtures/text/README.md)

### Check glyph raster regressions

```sh
JULIA_PKG_OFFLINE=true julia --project=tools/text tools/text/check_rasters.jl
```

On Linux amd64, run the native gate on X11 with the desktop environment instantiated, GTK's OpenGL and Vulkan renderers available, and Mesa llvmpipe selected for both APIs. Set `VK_DRIVER_FILES` to the installed lavapipe ICD manifest on systems with multiple Vulkan drivers. The browser gate defaults to `google-chrome`. Set `VELLUM_BROWSER` to the executable if it has another name.

```sh
GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1 JULIA_PKG_OFFLINE=true \
  julia --project=environments/desktop tools/text/native_rasters.jl
julia tools/ci.jl --browser --text-rasters --enable-unsafe-swiftshader \
  --use-angle=swiftshader --enable-features=Vulkan --use-vulkan=swiftshader
```

Each gate compares complete lines and isolated glyphs against pinned patches for its renderer. The native gate reads back GLX, GSK OpenGL, GSK Vulkan and the owned Vulkan queue. The browser gate captures the displayed Canvas 2D, WebGL2 and WebGPU canvases at device pixel ratios of 1 and 2. It verifies the Wasm imports and runs with remote requests blocked. The baselines were recorded with Mesa llvmpipe and Chrome 158 with SwiftShader.

All coordinates are physical pixels. The alpha cell limit is the maximum sum of absolute alpha error over any 2×2 neighborhood. RGB limits apply to each premultiplied channel.

| Unhinted grayscale mode | Peak alpha / 2×2 alpha / peak RGB | WebGL2 peak alpha / 2×2 alpha / peak RGB |
| --- | ---: | ---: |
| Horizontal 1× | 16 / 32 / 14 | 64 / 160 / 48 |
| Horizontal 2× | 16 / 48 / 14 | 48 / 96 / 36 |
| Rotated 2× | 32 / 64 / 26 | 48 / 80 / 36 |

WebGL2 uses its own limits to cover the edge coverage differences observed between Chromium captures. The largest observed difference was 48 alpha levels at one pixel and 128 over a 2×2 cell. The four WebGL2 defect controls each changed at least one pixel by 223 alpha levels in the qualification runs.

Each renderer's controls remove an A limb, clip a q descender, move a rotated accent one pixel, and sever a connected Devanagari headline. The same checks accept a one-level change in edge alpha. The gates write `raster-gate.tsv`, `native-raster-gate.tsv`, and `browser-raster-gate.tsv` under `reports/text-qualification`, alongside metadata with the corpus, font and baseline hashes. [Raster fixtures and reproduction](../../test/fixtures/text/README.md)

### Check fitted grayscale and opaque LCD text

On Linux amd64 and arm64, and FreeBSD amd64, run `julia --project=. tools/text/check_freetype_layout.jl` from the checkout root with a C11 compiler. The probe uses headers from the installed FreeType artifact and checks byte sizes, alignments and all members of the ten native records used for hinting and LCD text. The corresponding CI jobs run the same probe. Set `CC` to select a compiler. [FreeType layout probe](../../tools/text/check_freetype_layout.jl)

Use the same Linux amd64 native and browser setup as the raster check. Run the LCD check with the text project instantiated.

```sh
GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1 JULIA_PKG_OFFLINE=true \
  julia --project=environments/desktop tools/text/native_rasters.jl --hinting
julia tools/ci.jl --browser --text-hinting --enable-unsafe-swiftshader \
  --use-angle=swiftshader --enable-features=Vulkan --use-vulkan=swiftshader
JULIA_PKG_OFFLINE=true julia --project=tools/text tools/text/check_lcd.jl
```

The fitted grayscale gates compare the 13 axis-aligned corpus lines at both 1× and 2× with normal, light, and unhinted FreeType outlines. They require at least 75% alpha-weighted ink overlap with CPU output, fractional edge coverage, and a maximum premultiplied tint error of three 8-bit levels. The qualified Linux runs kept at least 82% overlap across all eight renderers. The opaque LCD check compares RGBA bytes against FreeType 2.15.0 references for both horizontal and both vertical stripe orders. The reports are `native-hinting.tsv`, `browser-hinting.tsv`, and `lcd-gate.tsv` under `reports/text-qualification`. [Pinned LCD references](../../test/fixtures/text/lcd-reference.sha256)

Julia 1.13.4 passed all 81 FreeType C layout comparisons and 440 captured-text assertions on Linux amd64, Linux arm64 under QEMU and FreeBSD 14.4 amd64 in a VM. All three runs matched the four LCD reference images byte for byte. The corpus includes fallback fonts, bidirectional visual order, fitted outline antialiasing, cached face provenance and opaque LCD stripe order. [Text fixtures](../../test/text.jl) · [LCD byte comparison](../../tools/text/check_lcd.jl)

On Linux arm64 under QEMU, the fitted grayscale gate passed all 390 rows, including 78 CPU references and 78 samples each on GLX, GSK OpenGL, GSK Vulkan and the owned Vulkan queue. The Mesa 25.0.7 run used llvmpipe and lavapipe with LLVM 19.1.7. At 1× and 2×, minimum ink overlap was 82.46% and maximum tint error was one channel value.

On FreeBSD 14.4 amd64, the same five engines passed all 390 fitted grayscale rows. Minimum ink overlap was 82.46% and maximum tint error was one channel value. The VM used GTK 4.22.5 and Mesa 26.2.2_1 on Xvfb. Run the native gate with `LD_PRELOAD=/usr/local/lib/libxkbcommon.so.0` to supply the system GTK build's versioned XKB symbols alongside the packaged providers.

Both Linux arm64 and FreeBSD amd64 passed the updated 373-check shaping and hinting suite. The checks now include logical cluster ordering in the standalone shaper, ligature overrides, hard breaks and invalid shaping inputs.

## Build the method inventory

With the desktop project instantiated, run the inventory from the checkout root.

```sh
julia --startup-file=no --compiled-modules=no --project=environments/desktop tools/inventory_methods.jl profiles/inventory
```

`definitions.tsv` records authored signatures and callback locations across the package, extensions, tests, tools and examples. `methods.tsv` lists Julia dispatch signatures, generated entries and their source locations. It reports methods with missing locations or multiple candidate callbacks on a source line. The source hashes and loaded provider list identify the inputs to the run. Pass `--core-only` before the output directory to scan optional provider source without loading the extension modules.

The execution-domain column uses the Julia and GLSL kernel definitions, browser bindings and the explicit CUDA workload list. Timings come from separate profiler runs.

## Qualify glTF interchange

Run `julia --project=. tools/ci.jl --mesh-io` for standalone file/stream conversion and CPU scene checks. Set `VELLUM_TEST_VULKAN=required` on a configured host to compare color, depth and instance picks through the owned Vulkan queue. Core 2D consumers can run without the mesh package.

For an independent check, run the commands below from the checkout root with Node.js 20 or later, npm, Julia and Chromium. Set `VELLUM_BROWSER` if the executable is named differently from `google-chrome`. The scratch directory holds the test dependencies and all three models. [Khronos BoxTextured model](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/BoxTextured) · [Khronos validator](https://github.com/KhronosGroup/glTF-Validator) · [Three.js glTF loader](https://threejs.org/docs/#examples/en/loaders/GLTFLoader)

```sh
mesh_check=$(mktemp -d)
npm install --prefix "$mesh_check" --ignore-scripts --no-audit --no-fund gltf-validator@2.0.0-dev.3.10 three@0.180.0
cp packages/VellumMeshIO/test/fixtures/BoxTextured.glb "$mesh_check"
julia --project=packages/VellumMeshIO -e 'using Pkg; Pkg.instantiate()'
julia --project=packages/VellumMeshIO -e 'using VellumMeshIO; cd(only(ARGS)) do; model=readmesh("BoxTextured.glb"); writemesh("exported.gltf", model); writemesh("exported.glb", model); end' "$mesh_check"
node tools/mesh/check_gltf.mjs "$mesh_check" "$mesh_check/BoxTextured.glb" "$mesh_check/exported.gltf" "$mesh_check/exported.glb"
```

The reference GLB had SHA-256 `b510eca2e2ef33f62f9ed57d6e7ce2d10ebb2bdebc4a8e59d347719ba81abdf4`. The Khronos validator reported zero errors and zero warnings on the reference and both exports. Three.js rendered the same 12 textured triangles for each in Chromium 158 with SwiftShader. All 128 × 128 RGBA pixels matched, with 7,948 pixels covered and 824 foreground colors. [Qualification script](../../tools/mesh/check_gltf.mjs)

## Compare a package migration

On Linux x86-64 with Julia 1.13.4 and the desktop project instantiated, compare the checkout with the pre-extraction snapshot.

```sh
julia --startup-file=no --compiled-modules=no --project=environments/desktop tools/check_compatibility.jl
```

The snapshot tracks exported bindings, loaded method signatures and keyword arguments, and a SHA-256 hash for each shipped Julia source file. The check reads method locations from the current checkout and loads the OpenGL and Vulkan extensions without opening a device. After a migration, review each added or removed row and run the fresh consumer checks for the affected entry points. Use `--capture /tmp/vellum-compatibility.tsv` to record a candidate without replacing the original fixture.

## Tutorial acceptance

To check the published Julia scripts, Markdown and IJulia notebooks, install Jupyter's `nbclient` runtime (CI uses version 0.11.0). Run these commands from the checkout root. Set `JUPYTER_EXECUTE` to the path of `jupyter-execute` if you installed it in a separate environment.

```sh
julia --startup-file=no --project=docs -e 'using Pkg; Pkg.instantiate()'
julia --startup-file=no --project=docs docs/check_notebooks.jl
```

The check regenerates the Markdown and notebook cells in a temporary directory. It runs each published script in a clean project and each notebook in a fresh Julia kernel, then repeats both runs with one parameter changed. It compares the saved files and inline display byte for byte. For the mesh lessons, it checks that narrowing the stand changes the OBJ, STL and preview, and that switching the crystal palette changes the GLB and preview. The route edit must move the station pixels while preserving the park. The Binance symbol edit must change the HTML configuration.

The studio test also edits the name twice after **Run All** in the same IJulia kernel. Changing Mira to Zoë and then Júlia changes the name and bound label in the embedded app and produces three distinct PNGs. The script and notebook runs compare the standalone studio, Notes window, two-window app and offline station table outputs. The table starts with 10,000 records and retains station 3 when its position changes. [Notebook checks](../../docs/check_notebooks.jl) · [Table qualification](Virtual-table.md)

To check the playground copies, instantiate the checkout and `public/playground` projects, then run `julia --project=. public/playground/build_lessons.jl --check`. It runs the editor source for every browser workshop on Canvas 2D, WebGL2 and WebGPU and compares the exports with the published files.

The playground's browser check exercises the same edits in the editor and compares displayed pixels on all three renderers. [Playground verification guide](../../public/playground/readme.md)

The Linux x86-64 CI job opens a fresh Chromium profile and blocks remote requests before loading the export. It inspects the compiled WebAssembly module's imports and checks that the page embeds its scripts. For both a retained scene and a changing data model, it observes a Wasm caller on the stack of the Canvas fill, WebGL2 instanced draw and WebGPU render-pass draw, then reads the displayed pixels. The separate live Binance check enables network access for market data.

Every tutorial must have one Julia drawing definition. A host adapter can deliver data and input. Vellum owns the drawing, Wasm compilation and graphics presentation. A tutorial is accepted after its scene has rendered through CPU, desktop OpenGL, native Vulkan and browser WebGL2. Retained-scene checks edit and remove a node, check the surviving pixels and revisit a previously displayed revision. Fix renderer defects in the library and add a regression there. The surface plot uses Vulkan depth testing with `VELLUM_TUTORIAL_RENDERER=vulkan` or `vulkan_queue` on a native host. The browser export builds the mesh frames with CPU depth testing. Both paths shade the resulting pixels with the same Julia function.

Run `julia --project=environments/desktop tools/check_orbit_windows.jl` on Linux with Xvfb, Weston, libXtst and a Float64-capable Vulkan device. It opens private X11 and Wayland windows, drags the orbit slider and advances it with an arrow key. It reads the Vulkan frames at the actual framebuffer dimensions and compares them with the CPU reference.

Instantiate and activate `environments/desktop` with the browser test environment on `LOAD_PATH` for the native comparison. Pass `--tutorial-proof --workshops` to regenerate `reports/tutorials/index.html` and exercise the interactive controls with remote requests blocked. The report compares each lesson's opening drawing and a changed state. It uses pinned prices for the candlestick comparison, including an update to the newest candle at the same timestamp. Add `--live-binance` to check that the live trade count advances at the same opening timestamp and that a forced WebSocket closure reconnects and receives market data.

On Linux with Xvfb and Weston installed, run `LIBGL_ALWAYS_SOFTWARE=1 julia --project=environments/desktop tools/check_candle_windows.jl` to qualify the live chart in private X11 and Wayland windows. The check moves the pointer over a candle, compares the tooltip fields with the hovered record, verifies tooltip and crosshair pixels, and waits for a same-candle trade update on each host.

The signal desk and glass market checks keep the native surfaces open across a foreground replacement. The report checks unchanged backdrop pixels on every renderer and records the GSK nodes reused. The browser checks settled scenes for draws and uploads across two idle animation frames.

The touch-controls check removes every accessibility descendant from the mounted canvas, compares screenshots before and after removal, then clicks the switch and drags the slider with browser pointer events. The glass toolbar check compares hover, held, activated and keyboard-focused frames on each renderer and exercises touch cancellation and reduced motion. Reload the page after inspecting fallback nodes in DevTools to restore their accessibility semantics.

Pass `--smoothing` to measure WebGL2 coverage of an oblique edge at 1× and 2× display density. The test compares composited screenshot pixels with the area of the pixel on either side of the line, and changes display density while the scene is open. With `VELLUM_EDGE_BASELINE` set to an earlier export of `slope_scene()` and `VELLUM_GLASS_BASELINE` set to an earlier WebGL2 glass tutorial, the check also writes a side-by-side map, matched crops and measurements to `reports/smoothing/index.html`. Generate the current `tutorials/output/glass-controls.html` before comparing two builds.

On a Linux desktop with both display protocols available, run `julia --project=environments/desktop tools/check_glass_windows.jl` to present the glass tutorial in Wayland and X11 windows using desktop OpenGL and Vulkan. The check reads the presented frame at the window's framebuffer dimensions.

The shadow check measures RGB darkening beneath the glass toolbar over sand and over water at four distances, using an unobstructed map for comparison. Set `VELLUM_SHADOW_BASELINE` to an older glass-controls WebGL2 export to generate matching before-and-after crops in `reports/shadow/index.html`. Use `VELLUM_GLASS_COMPARISON` to pin the second map for a line-smoothing comparison when the tutorial design has since changed.

### Measure a first-time Julia developer’s learning curve

Start each participant with a fresh project and the published README. Record the checkout revision, Julia version, OS, and prior Julia and graphics experience under an anonymous session number. Give each person the same prompts, one at a time. Let them use the linked documentation, Julia help and their IDE. Record the first place they look and any help you give.

| Prompt for the participant | Observable completion |
| --- | --- |
| Change the example rectangle into a circle. | The participant opens an image they generated that contains the circle. |
| Add a caption to your drawing and share both a PNG and an offline browser version. | The caption and circle are visible in both files with networking disabled. |
| Build a slider that shows its current value in a label. | A pointer drag and a keyboard change each update the visible label. |
| From the studio, add a control bound to an existing value and show the same model in a second view. | An edit in one view changes the other. Record which public APIs the participant needed, then repeat offline and after resizing. |

For each task, record start, first visible change, verified completion or abandonment, and minutes spent installing or compiling. Separately count minutes spent finding and changing code, help requests and visits to internal source. Save the participant's runnable example and observations with permission. A blocked task belongs in the results alongside completed tasks. After the first five sessions, group the observed sticking points by task, change the relevant API or documentation, and give the same prompts to a new reader. [Starting example](../../README.md) · [Studio workshop](../../tutorials/ui_demo.ipynb) · [Consumer workflows](Retained-UI-parity.md#which-workflows-will-expose-framework-gaps)

## Native platform qualification

The local Linux amd64 rows use Julia 1.13.4 on the working tree based on `5930598`. The host driver was Mesa 26.3.1 with llvmpipe for OpenGL and lavapipe for Vulkan. The hosted rows record the commit that produced the evidence. Install the runtime and optional providers from the [Building guide](Building.md#select-the-providers-for-your-application). Browser replay has its own [renderer and device results](#linux-amd64-browser-qualification).

| OS and architecture | Renderer and device | Presenter | Installation, pixels and recovery verified |
| --- | --- | --- | --- |
| Linux amd64 | CPU | Headless | Fresh consumer installation with 56 checks for rasterization, PNG, Wasm export and optional dependency isolation. |
| Linux amd64 | CPU with GLFW OpenGL blit | Xvfb and Weston | 37 X11 and 41 Wayland checks for workshop pixels, host selection, recovery and resize. The full window back buffer matched the uploaded pixels while a separate draw framebuffer was bound before presentation. |
| Linux amd64 | CPU | Wayland shared memory on Weston | Both 64,000-pixel frames matched, including a partial-damage update. The presenter detached and closed while its borrowed connection stayed live. [Shared-memory check](#verify-wayland-shared-memory-output) |
| Linux amd64 | OpenGL, llvmpipe | Surfaceless EGL pbuffer | Framebuffer pixels, EGL binding restoration, failure injection and retry. |
| Linux amd64 | OpenGL, llvmpipe | X11 and Wayland borrowed EGL | X11 resize and retry. X11 at 125%, Weston at 100% and Sway at 125% each matched all captured CPU pixels. |
| Linux amd64 | Vulkan, lavapipe | Owned offscreen queue | Pixel comparisons at 1× and 2× with cold shader caching disabled. Rejected submit and device loss preserve the last published pixels and permit retry or reopen. |
| Linux amd64 | Vulkan, lavapipe | Raw GDK and GLFW on X11 and Wayland | Resize while a draw was pending, suspension, surface loss and reopen. The full Weston kiosk frames at 100% and Sway frames at 125% each matched all CPU pixels after cancellation and retry. |
| Linux aarch64 | CPU | Headless under QEMU user-mode emulation | Julia 1.13.4 on the working tree based on `5930598`. All 56 fresh consumer checks passed, including CPU pixels, PNG and Wasm exports for all three browser targets. All 61 headless native image interop checks passed in a separate run. |
| Linux aarch64 | OpenGL, Mesa 25.0.7 llvmpipe with LLVM 19.1.7 | GLX pbuffer on Xvfb under QEMU user-mode emulation | Julia 1.13.4. Passed all 227 checks for pixel parity, device precision, nested filters and resident textures. |
| Linux aarch64 | OpenGL, Mesa 25.0.7 llvmpipe with LLVM 19.1.7 | Borrowed EGL pbuffer, Xvfb, Weston and Sway under QEMU user-mode emulation | Julia 1.13.4. Passed 47 pbuffer and 52 X11 checks, including resize, EGL binding restoration and presentation retry. Both full Weston captures at 100% and both Sway captures at 125% matched the CPU reference pixel for pixel. |
| Linux aarch64 | Vulkan bindings with scripted driver results | Headless under QEMU user-mode emulation | Julia 1.13.4. Passed all 3,163 checks, including startup rollback, window lease recovery and close retry. |
| Linux aarch64 | Vulkan, Mesa 25.0.7 lavapipe with LLVM 19.1.7 | Owned offscreen queue under QEMU user-mode emulation | Julia 1.13.4. The full queue suite passed all 303 checks. The cold drawing contract timed out on the default wait and stayed pending. A caller-specified wait published the same submission after 19.5 seconds total. Every output byte matched CPU. The 3D scene queue passed all 42 checks in its separate run. |
| Linux aarch64 | Vulkan, Mesa 25.0.7 lavapipe with LLVM 19.1.7 | Raw GLFW on Xvfb, Weston and Sway under QEMU user-mode emulation | Julia 1.13.4. Passed 24 X11 and 21 Wayland checks for suspension, out-of-date swapchain recovery, retained readback after surface loss and reopening. The X11 window matched the CPU reference before and after resize. Both Sway captures at 125% matched all 64,000 CPU reference pixels per frame. |
| Linux aarch64 | Vulkan, lavapipe with LLVM 20.1.2 | Raw X11 and Wayland | Julia 1.13.4 at `564c72f`. Both 64,000-pixel Wayland captures matched the CPU reference. [Hosted window captures](https://github.com/skynet-core/Vellum.jl/actions/runs/45686578998) |
| FreeBSD 14.4 amd64 | CPU | Headless in a VM | Julia 1.13.4 on the working tree based on `5930598`. All 54 fresh consumer checks passed. The hosted job at `5930598` also passed the full package tests. [Hosted FreeBSD result](https://github.com/skynet-core/Vellum.jl/actions/runs/45690056166/job/139472799403) |
| FreeBSD 14.4 amd64 | CPU with GLFW OpenGL blit | Xvfb and Sway | Julia 1.13.4. With the ports GLFW provider, Xvfb passed all 16 framebuffer routing and recovery checks. Sway passed the earlier 11 checks for read binding recovery, redraw and physical resize. |
| FreeBSD 14.4 amd64 | OpenGL, Mesa 26.2.2 llvmpipe with LLVM 19.1.7 | Offscreen GLX pbuffer on Xvfb | Julia 1.13.4. Passed 227 checks for pixel parity, device precision, nested filters, resident textures and recovery. Skia's interface was assembled from the active GLX context. |
| FreeBSD 14.4 amd64 | OpenGL, Mesa 26.2.2 llvmpipe with LLVM 19.1.7 | Borrowed EGL pbuffer and X11 window on Xvfb | Julia 1.13.4. Passed 47 pbuffer and 52 X11 checks, including resize, binding restoration and presentation retry. |
| FreeBSD 14.4 amd64 | OpenGL, Mesa 26.2.2 llvmpipe with LLVM 19.1.7 | Borrowed GLFW EGL window on Xvfb and Sway | Julia 1.13.4. At 125% scale on each window system, both full 320 × 200 frames matched the CPU reference. The tests also check the frame retained after cancelling a draw. |
| FreeBSD 14.4 amd64 | Vulkan, Mesa 26.2.2 lavapipe with LLVM 19.1.7 | Owned offscreen queue | Julia 1.13.4. Passed 302 checks, including 1× and 2× pixels, the default `:vulkan` selector, upload rollback and device-loss recovery. |
| FreeBSD 14.4 amd64 | GTK 4.22.5 GSK OpenGL and Vulkan on Mesa 26.2.2 | Offscreen textures on Xvfb | Julia 1.13.4. Each GSK renderer passed 78 fitted grayscale comparisons against CPU at 1× and 2×. [Fitted grayscale gate](#check-fitted-grayscale-and-opaque-lcd-text) |
| FreeBSD 14.4 amd64 | Vulkan, Mesa 26.2.2 lavapipe with LLVM 19.1.7 | Raw GLFW window on Xvfb and Sway | Julia 1.13.4. Passed 24 X11 and 23 Wayland checks, including suspension, swapchain recovery and reopening after surface loss. Both 2D and 3D reject explicit buffer scaling on FreeBSD. The full X11 window matched the CPU reference before and after resize. Both full 320 × 200 Sway frames at 125% matched every CPU pixel. |

With automatic Vulkan driver selection on the Linux amd64 host, GTK failed
to attach its queue to a nested Weston surface. The subsequent GSK render
call crashed inside GTK. The qualified Wayland rows use Mesa lavapipe.

The FreeBSD 14.4 aarch64 CI guest image passed system driver probes under QEMU. `glxinfo` opened an OpenGL 4.6 core context on Xvfb using Mesa 26.2.2 llvmpipe. `vulkaninfo` found the lavapipe device with Vulkan 1.4.354 and `shaderFloat64`, along with the Xlib and Wayland surface extensions. Shaderc's `glslc` compiled a Float64 compute shader to SPIR-V. A native C probe loaded `/usr/local/lib/libshaderc_shared.so.1` and compiled Vellum's ordinary and streamed draw shaders to valid SPIR-V headers. The pinned Wasmtime 46.0.1 C library linked on the guest and passed a native smoke test for WebAssembly assembly, invalid-input diagnostics and result disposal. Julia installation, the matching Wasmtime CLI, Vellum pixels and presenter recovery on that target still need verification.

The hosted Linux aarch64 job at `5930598` reached Mesa and timed out during its first Vulkan draw. The FreeBSD aarch64 job at the same revision exhausted the job limit during LLVM compilation. The FreeBSD aarch64 display rows and the complete release-revision matrix are still open. [Hosted build results](https://github.com/skynet-core/Vellum.jl/actions/runs/45690056166) · [FreeBSD aarch64 toolchain and artifact inventory](Building.md#github-actions)

| Platform | Renderers and presenter to qualify | Application evidence |
| --- | --- | --- |
| FreeBSD 14.4 aarch64 | CPU headless, offscreen OpenGL and Vulkan, X11 and Wayland | System driver and shader probes passed in QEMU. The native Wasmtime C library passed its smoke test. Julia, the Wasmtime CLI and application checks are pending. |
| Windows | OpenGL and Vulkan offscreen and through Win32 | Driver-independent Vulkan checks passed for the Win32 surface ABI and ownership. Native Windows installation, displayed pixels and recovery are pending. [Windows test](#qualify-win32-vulkan) |
| macOS | Metal/AppKit, desktop OpenGL and Vulkan portability | Installation, pixels, recovery and per-renderer limits are pending. |
| iOS | Metal/UIKit | Packaged Julia execution, backing scale, rotation and resume are pending on hardware. |
| Android | Vulkan and GLES on native surfaces | Packaged Julia execution, rotation, resume and surface recreation are pending on hardware. |

`savehtml` generates browser replay for a drawing authored in Julia. Its
WebAssembly program replays the authored scene in the browser. The mobile
qualification above requires a packaged application that executes Julia.

## Qualify iPhone and Android devices

Publish separate results for browser replay and a native app. Start with the same
reading-light controls in both runs so touch behavior and final state can be compared.

**Browser replay.** From the repository root, generate a self-contained comparison page
on a development machine. Serve the generated directory from an HTTPS origin trusted
by the phone. WebGPU requires a secure context. [WebGPU specification](https://www.w3.org/TR/webgpu/)

```sh
julia --project=environments/desktop -e 'using Pkg; Pkg.instantiate()'
VELLUM_TUTORIAL_HOST=browser VELLUM_TUTORIAL_RENDERER=compare VELLUM_TUTORIAL_OUTPUT=reports/mobile-smoke \
  julia --project=environments/desktop tutorials/touch_controls.jl
```

Open `touch-controls.html` in Safari on an iPhone and Chrome on an Android phone.
On each available Canvas 2D, WebGL2 and WebGPU panel, turn the light on, drag
brightness through all five stops and tap Cool. Check the label and the displayed
light. Rotate, background and resume the browser, then repeat the gesture.
After the page loads, disconnect the network and operate it again. Capture the
rendered result and record unavailable panels individually. [Workshop source](../../tutorials/touch_controls.jl)

For automated feedback on changes, run `julia --project=. tools/ci.jl --browser --mobile-smoke`
with a WebGPU-capable Chromium installation. On a Linux host using software rendering,
append `--enable-unsafe-swiftshader --use-angle=swiftshader --enable-features=Vulkan --use-vulkan=swiftshader`.
This check passed 30 assertions in desktop Chromium with touch emulation and external
requests blocked. It exercises cancellation, a five-stop slider drag, color selection
and state retention across portrait and landscape viewports on all three renderers.
Safari and Chrome results from physical phones are pending.

**Native app.** The first milestone is a signed release-mode ARM64 application
that installs, launches offline and processes a new input using its packaged
Julia code. A build-time compiled Julia application is a candidate. Prove that the
code and native dependencies link and execute on the device before choosing the
toolchain. Julia's tier list covers Linux ARM64 and macOS ARM64 separately. It
currently has no iOS or Android target. [Julia platform support](https://julialang.org/downloads/support/)

Keep the reading light's Julia model, actions and drawing code identical across
hosts. Give the host responsibility for input coordinates, safe areas, accessibility,
surface lifecycle and waking the renderer on damage. Exercise the same interaction
with the default backend and an explicit backend override. Record the backend that
actually presented the frame. An idle or backgrounded host should suspend frame
requests until an event, damage or due animation needs another frame.

- **iPhone.** Use a macOS/Xcode runner to package a UIKit host with a Metal view.
  Bundle the application code, fonts and required libraries. Verify signing,
  release-mode execution off the debugger, safe areas, display scale, rotation,
  VoiceOver, interrupts and surface recovery. Check the intended distribution path
  against Apple's rules for bundled and downloaded code. [Metal view](https://developer.apple.com/documentation/metalkit/mtkview) · [App Review guidelines](https://developer.apple.com/app-store/review/guidelines/#software-requirements)
- **Android.** Package the native runtime and libraries for the Android NDK
  `arm64-v8a` ABI in an installable release build. Check dependencies and supported
  page sizes. Vellum's current owned Vulkan queue requires `shaderFloat64`. On a
  phone without it, the host needs a qualified GLES or CPU presenter, or a Vulkan
  path with a lower precision requirement. Recreate the native surface on resume,
  exercise TalkBack and repeat on devices with different GPU drivers. [Queue capability check](../../ext/VellumVulkanExt/device.jl) · [Android ABIs](https://developer.android.com/ndk/guides/abis) · [Native library page sizes](https://developer.android.com/guide/practices/page-sizes) · [Android Vulkan](https://developer.android.com/games/develop/vulkan/overview)

Record the exact device, OS, browser or app build, backend, GPU, commit and checks
that passed. Cover the oldest OS/device combination claimed and a current one.
Run simulators or emulators on changes for early feedback. Require physical-device
runs for release qualification. During sustained touch input, capture dropped
frames and input-to-present latency. On a settled screen and in the background,
measure UI wakeups and energy against a static baseline on the same device. A 3D
capability claim also needs a mesh rendered and picked on the phone using the
selected scene backend. [Mobile power acceptance](../../TODO.md#mobile-power-and-responsiveness)

### Build the Android ARM64 interaction fixture

The fixture compiles two Julia functions for adjusting a reading light and computing its color. The same functions define a Vellum drawing with eleven states. An Android Activity displays the level and calls the compiled functions through JNI when the user taps **Less** or **More**. Android supplies the buttons, swatch, and system font. The build retains the generated LLVM IR for inspection and emits a standalone Wasm version of the Vellum drawing for comparison. Its supported compilation scope is the two allocation-free `Int32` functions. [Julia model](../../tools/mobile/android/model.jl) · [Android Activity](../../tools/mobile/android/ReadingLight.java)

On a Linux development machine, use a JDK, LLVM with AArch64 support, LLD, Python 3, OpenSSL, and previously installed Android SDK Platform 35 and Build Tools 35. Put `julia`, `clang`, `ld.lld` and the JDK executables on `PATH`. Adjust the build-tools revision below to match the installation. The script assembles an offline APK for ARM64 with a minimum Android API level of 24, runs D8 in release mode, and verifies the APK with `apksigner`. Each build uses a new temporary test signing key. Keep the same APK when testing it on multiple devices. [Build script](../../tools/mobile/android/build.py) · [APK signatures](https://developer.android.com/tools/apksigner)

```sh
export PATH="$ANDROID_HOME/build-tools/35.0.0:$JAVA_HOME/bin:$PATH"
julia --project=. -e 'using Pkg; Pkg.instantiate()'
android_build=$(mktemp -d)
python3 -B tools/mobile/android/build.py "$ANDROID_HOME/platforms/android-35/android.jar" "$android_build"
```

For a host-side execution check, install Node.js and QEMU's `qemu-aarch64` user-mode emulator. Supply a Linux ARM64 dynamic loader from an AArch64 sysroot. The verifier opens the **signed APK**, extracts its library, checks the ELF load segments and APK alignment, calls the two exported JNI symbols and compares the results with Julia. It also checks every state transition and swatch color in the Vellum Wasm drawing. [Verifier](../../tools/mobile/android/verify.py) · [Android's 16 KiB page-size guidance](https://developer.android.com/guide/practices/page-sizes)

```sh
python3 -B tools/mobile/android/verify.py "$android_build" /path/to/aarch64-linux-gnu/ld-linux-aarch64.so.1
```

On November 27, 2026, Julia 1.13.4, Clang/LLD 23.1.5, JDK 21, D8 8.7.18 and the AOSP API 35 reference JAR produced a 38,215-byte, non-debuggable test APK on Linux x86-64. Julia 1.10.13 also built the fixture and passed the same checks. AOSP `apksigner` 35.0.2 verified its v2 and v3 signatures. All three ELF load segments had 16 KiB alignment and the 3,088-byte native library was stored at APK byte 16,384. QEMU 11.1.3 returned 1,110 matching integers across 555 input pairs. All 22 Wasm transitions and rendered fill colors matched. These measurements cover packaging, model execution and the shared drawing state. Android installation, Activity startup and touch input remain open. The test workspace had no Android system image, USB device access or KVM device. Use an ARM64 Android Virtual Device on an ARM64 host for an accelerated emulator run. [Android Emulator acceleration](https://developer.android.com/studio/run/emulator-acceleration)

To qualify the APK on a designated ARM64 test phone or Android Virtual Device, select its serial and run the following commands. Open the app offline, tap **More** once and check for `Reading light 10%` and a swatch with RGB `#343434`. Test both endpoints, rotate, background and resume, then confirm the level still matches. Record the serial's device model and OS version, the APK SHA-256, the screenshots, and whether the run used a phone or an emulator. Native Vellum surface presentation, physical input latency, fonts supplied by the application and energy measurements have separate release checks above.

```sh
adb devices -l
adb -s "$ANDROID_SERIAL" shell getprop ro.product.cpu.abilist
adb -s "$ANDROID_SERIAL" install "$android_build/reading-light-arm64.apk"
adb -s "$ANDROID_SERIAL" shell am start -W -n org.vellum.spike/.ReadingLight
```

## Verify the offline retained editor

Run the retained editor tutorial through Chromium with external requests blocked. The runner exports a separate `ui-demo.html` for each of Canvas 2D, WebGL2 and WebGPU. Set `VELLUM_BROWSER` to the Chromium executable when needed. For a software Vulkan adapter on Linux, append the SwiftShader flags from the mobile smoke test above. [Tutorial](../../tutorials/ui_demo.jl) · [Browser assertions](../../tools/browser/retained_ui.jl)

```sh
VELLUM_BROWSER_IDLE_SECONDS=60 julia --project=. tools/ci.jl --browser --retained-ui
```

The check uses a 390 × 844 CSS-pixel viewport at 2× device pixel ratio. It selects the existing name, sends a browser IME composition, and checks that the dependent label updates when `Júlia λ界` is committed. It starts a touch on the slider, moves the contact outside the row to its minimum, and checks pointer capture and continued text-field focus. Compositor captures confirm that glyphs changed in the label and the central slider rail changed from blue to gray. After rotation to 844 × 390, the same canvas, text input, range input and output nodes retain their identities and values.

The idle check counts calls to `requestAnimationFrame`, Canvas 2D clears on the displayed canvas, WebGL2 instanced draws and WebGPU queue submissions. It also samples the panel’s reported frames and pending work. The default observation lasts one second per target. Set `VELLUM_BROWSER_IDLE_SECONDS` to lengthen it. On November 27, 2026, Chromium 158.0.8127.88 on Linux x86-64 passed all 60 assertions with SwiftShader for the GPU targets. Across one settled minute **per target**, each reported zero additional animation-frame requests, renderer calls and panel frames, with zero pending work. Running the short check together with `--mobile-smoke` passed 90 assertions. Measuring energy or validating the native keyboard on a phone requires the device qualification above.

The expanded run passed 78 assertions. After the committed edit, Tab moved focus to the named slider, the right arrow incremented its value and Shift-Tab returned to the original field. Chromium’s accessibility tree reported the edited textbox value, focused slider value and the updated child of the polite live status on all three renderers. Screen-reader speech and platform accessibility bridges require separate device runs.

The full tutorial pixel run passed 432 checks with the edited field. At a desktop viewport of 260 × 320 and device scale 1, mean absolute RGB error on opaque panel pixels was 0 for the owned Vulkan queue, 0.193 for GSK Vulkan, 0.246 for desktop OpenGL, and 0.566 for browser WebGL2. The comparison captures the actual responsive canvas at the same logical extent as the CPU reference.

## Verify the floating browser desktop

Use `VELLUM_BROWSER_IDLE_SECONDS=60` with the desktop suite for a settled-minute qualification. The wide Backend panel starts in Reactive mode. The replay enables Continuous, hides and restores the actual tab, returns to Reactive, and resizes to a narrow layout. It separately inspects scheduling, renderer calls, painted frames and pending work. A restored checkout passed 1,538 desktop assertions on a physical Radeon 610M, including six settled one-minute intervals per renderer. Canvas, WebGL2 and WebGPU each scheduled zero additional animation frames or drawing operations during observed intervals, including the hidden tab and return to Reactive. Combined retained-panel and desktop runs each passed 1,820 checks on SwiftShader and a physical RTX 3090 using shorter intervals. The mean readout measures elapsed main-thread update time over up to 60 frames. GPU completion and display presentation have their own measurement endpoints.

Open either GPU preview directly and drag **Widget Gallery** across **Scene**. Click Scene's exposed title bar, edit its copy of the gallery and reopen a closed window from the picker. On a wide screen the four windows start in the arrangement shown in the design reference. [WebGL2 desktop](../../public/playground/previews/ui_demo-webgl2.html) · [WebGPU desktop](../../public/playground/previews/ui_demo-webgpu.html)

From the checkout root, run the browser checks against the shipped offline previews. On a Linux runner with Chromium and SwiftShader, use the following command.

```sh
julia --project=. tools/ci.jl --browser --desktop-ui \
  --enable-unsafe-swiftshader --use-angle=swiftshader \
  --enable-features=Vulkan --use-vulkan=swiftshader
```

The run writes compositor screenshots and `comparison.json` to `reports/desktop-ui/`. Inspect `webgpu-wide.png` for the opening arrangement and `webgpu-raised.png` for stacking after a click. The report records renderer identity, window bounds, drag timings and pixel differences against Canvas 2D. Its idle check counts application frames, animation requests and drawing calls during a settled interval. Input-to-display latency and device energy require separate measurements. [Browser assertions](../../tools/browser/desktop_reference.jl) · [Reference cases](Retained-UI-parity.md)

The same command generates a consumer desktop from two mounted panels and exercises it offline. It checks editing the frontmost control, keyboard focus after raising, closing and reopening, pointer capture, independent values and narrow touch navigation. Open `reports/desktop-ui/webgpu-retained-initial.png` and `webgpu-retained-reopened.png` to inspect the two states. [Consumer browser fixture](../../tools/browser/desktop_reference.jl)

Open **Table** in the picker to select a row and reverse the order. At both 10,000 and 100,000 records, the browser fixture scrolls to the selected record, checks its accessible state and rendered highlight, and drags the column divider. It counts visible row controls and verifies that rendering settles on Canvas 2D, WebGL2 and WebGPU. [Table fixture](../../tools/browser/table.jl) · [Fixed-viewport CPU workload](Profiling.md#measure-scrolling-a-retained-table)

To open the native Label profiles editor on Linux, run `julia --project=. tools/ci.jl --ui --window` for CPU rendering or `julia --project=. tools/ci.jl --ui --vulkan` for Vulkan rendering and presentation. Both default to Wayland. Append `--x11` to open the editor on X11. Closing the window ends the command.

To run the UI package tests followed by the offscreen Vulkan checks, use `julia --project=. tools/ci.jl --ui --vulkan --test`.

For automated native input tests on Linux, run `julia --project=. tools/ci.jl --ui --window --smoke` with Xvfb, libXtst and Weston installed. The fixture sends real pointer and keyboard events to two overlapping panels on X11 and in a nested Weston Wayland session. It checks focus after reopening, changed frame hashes, and counts frames and scheduler tickets over a settled interval. The CPU, OpenGL and Vulkan queue passed on both hosts. The Wayland Vulkan run used Mesa Lavapipe 26.3.1 selected through `VK_DRIVER_FILES`. Automatic Vulkan device selection on the same machine returned `VK_ERROR_SURFACE_LOST_KHR`. [Native fixture](../../tools/check_ui_desktop.jl)

For a side-by-side comparison, open the pinned egui web build at 1920 × 936 with a light theme and device scale 1. Open Backend and its Settings window. Close Code Example, open Scene from the right-hand picker, and arrange About, Widget Gallery, Scene and Settings using the reference bounds in the browser assertions. Double-click empty Scene background to fit its gallery, click the Settings title to bring it forward, and scroll the picker to the bottom. Font Book is now near the top and Organize windows is visible below the tests. To measure a settled minute on Vellum, set `VELLUM_BROWSER_IDLE_SECONDS=60` when running the same browser command. [Pinned build and capture instructions](#capture-the-egui-reference-demo)

In the verified Linux Chromium run, each visible desktop submitted two startup frames. Over the next 60 seconds, Canvas 2D, WebGL2 and WebGPU each recorded zero further animation requests, renderer calls or frames, with zero pending work. WebGL2 used ANGLE with Vulkan SwiftShader, and WebGPU reported the SwiftShader fallback adapter.

## Qualify Win32 Vulkan

Run the Windows fixture from the checkout root in a Windows desktop session
with a Vulkan loader and a graphics driver that supports `shaderFloat64`,
`VK_KHR_win32_surface` and `VK_KHR_swapchain`.

```sh
julia --project=environments/desktop -e "using Pkg; Pkg.instantiate()"
julia --project=environments/desktop test/vulkan_win32.jl
```

The fixture compares offscreen and resident RGBA bytes against the CPU
renderer. It checks presentation acceptance, duplicate borrowing, suspension,
resize and reopening the surface on the same window. Before and after resize,
it samples the desktop's visible client rectangle and compares every pixel
with the fitted CPU reference, including letterbox bars. Keep the test window
unobscured while the fixture runs. [Win32 WSI requirements](https://docs.vulkan.org/spec/latest/chapters/VK_KHR_surface/wsi.html#platformCreateSurface_win32) · [Win32 desktop raster capture](https://learn.microsoft.com/en-us/windows/win32/api/wingdi/nf-wingdi-bitblt)

## Verify GLFW ownership and platform selection

The core suite uses GLFW's Null platform for a headless test. It opens and
closes native GLFW window handles, checks thread ownership and wait timeouts,
and reopens after a rejected context or a callback error. [GLFW initialization guide](https://www.glfw.org/docs/3.4/intro_guide.html)

The same suite scripts Vulkan queue presentation results to verify that a
pending retry keeps its rendered frame, a resize replaces the owned surface,
and timeout or callback failure releases the last surface. It checks that an
inspection callback reads back once and that a rejected draw releases its plan.

The 86 GLFW checks and 27 stroke geometry checks passed on Linux amd64,
FreeBSD amd64 and Linux arm64 under QEMU. The ARM64 run used
`--compile=min --optimize=0` after the emulator reported a segmentation fault
with the default compilation mode.

On Linux, run `julia --project=. tools/ci.jl --glfw x11` or use `wayland`.
The workshop test compares the rendered back buffer to the CPU frame. On a
Wayland test session with a separate X11 display available, it also verifies
automatic X11 selection after an explicit Wayland open and automatic Wayland
selection after a rejected X11 open.

The headless OpenGL suite scripts EGL configuration and context acquisition.
It checks private-context cleanup after a failed bind or renderer startup,
an unsuccessful destroy followed by retry, supported framebuffer formats,
and exact PCI device selection with a fallback to the DRM primary node.

## Verify native swapchain output

From the checkout root on a Linux or FreeBSD desktop, run
`julia --project=. tools/ci.jl --vulkan-window x11` or replace `x11` with
`wayland`. The fresh consumer presents directly through Vellum's Vulkan queue.
The GLFW check covers suspension, reopening and retention of the last valid
frame after surface loss. On X11 it also reads every window pixel before and
after resize. The Linux runner also runs a GDK fixture that checks resize
during a pending draw, Wayland frame callbacks and host ownership after close.

For Wayland on FreeBSD, install `glfw` with `pkg` and set
`VELLUM_GLFW_LIBRARY=/usr/local/lib/libglfw.so.3` when running the window checks.
The tested ports build of GLFW 3.5.1 includes both Wayland and X11. The tested
FreeBSD GLFW_jll artifact includes X11.

For independent Wayland pixels on Linux, install Xvfb, Weston with its X11
backend and desktop and kiosk shells, GTK 4.14+ and a Vulkan implementation. Run
`julia --project=. tools/ci.jl --virtual-vulkan-windows`. The Julia runner
uses private authenticated X servers. The Weston desktop shell allows a GDK
toplevel to resize while a draw is pending. A separate kiosk compositor fills
its output with the client window, so the runner can compare two complete images
with the CPU reference, including the black bars and the frame retained after
cancelling an edit.

Open `reports/vulkan-windows/index.html` for the full-size compositor captures
beside the CPU references. The TSV records maximum per-channel error and the
GPU transfer interval. The Linux build jobs publish the same directory as the
`vulkan-window-pixels-x86_64` and `vulkan-window-pixels-aarch64` artifacts.

On Linux and FreeBSD with Sway, its wlroots X11 backend and Xvfb installed, run
`julia --project=. tools/ci.jl --virtual-vulkan-windows --fractional`. This
uses GLFW, verifies that Sway configures 256 × 160 logical units at 125% scale,
and compares all 320 × 200 compositor pixels in each frame. Open
`reports/vulkan-windows-sway/index.html` for the captures and measurements.

With Weston's headless Vulkan renderer and `weston-screenshooter`
available, run
`julia --project=. tools/ci.jl --virtual-vulkan-windows --headless`.
This uses Weston's framebuffer capture protocol on a private Wayland
socket and writes `reports/vulkan-windows-headless/index.html`. Set
`VK_DRIVER_FILES` to select the driver for both Weston and the test
client when qualifying a specific device.

## Verify borrowed Wayland OpenGL output

With Xvfb, Weston and desktop EGL available, run
`julia --project=. tools/ci.jl --virtual-opengl-windows`. The test opens a
GLFW Wayland window, borrows its EGL drawable and captures the entire
320 × 200 compositor output from the private X server. It compares the
initial frame, the frame preserved through cancellation and the replacement
with the CPU reference. It also rejects an unavailable PCI selector after
opening the private EGL context and checks the caller's binding before
retrying with device selection set to `:auto`.

Open `reports/opengl-windows/weston/index.html` for the 100% scale captures.
The TSV records the physical and logical dimensions, observed scale, driver
identity, maximum channel error and host draw duration in nanoseconds.
The host duration includes EGL back-buffer drawing and synchronization.
The Linux workflow uploads the Weston and X11 results as
`opengl-window-pixels-x86_64` and `opengl-window-pixels-aarch64`.

With Sway and its wlroots X11 backend available, add `--fractional` to the
same command. It configures the private output at 125% and verifies that
GLFW receives the compositor's scale and reports 256 × 160 logical units
for the 320 × 200 framebuffer. Open
`reports/opengl-windows/sway-125/index.html` for these captures. [Sway output configuration](https://man.archlinux.org/man/sway-output.5)

On FreeBSD, the Sway check uses the same system GLFW override as the Vulkan
checks above. The X11 check also works with the FreeBSD GLFW_jll artifact.

Add `--headless` to test on a private Weston output using its headless
Vulkan renderer and `weston-screenshooter`. This mode works without an
X server and records the EGL client's OpenGL vendor, renderer and version
in `reports/opengl-windows/weston-headless/measurements.tsv`. Open the
`index.html` in that directory for the captured frames.

## Verify Wayland shared-memory output

On Linux with Xvfb and Weston’s X11 backend and kiosk shell, run
`julia --project=. tools/ci.jl --virtual-wayland-shm`. The fixture borrows a
GLFW Wayland surface, presents two CPU frames through `wl_shm` and reads
all 64,000 compositor pixels in each frame from the private X server. The
second commit changes a 59 × 26 region. The fixture checks the submitted
damage rectangle, compares both complete captures to their source images,
and closes the detached presenter while the GLFW connection remains live.

## Verify fractional X11 OpenGL output

Run `julia --project=. tools/ci.jl --virtual-opengl-windows --x11-fractional`
to set `Xft.dpi` to 120 on a private Xvfb server. The test reads GLFW's
1.25 content scale, maps a 256 × 160 logical layout to a 320 × 200 EGL
window and captures the pixels through a separate X11 connection. Open
`reports/opengl-windows/x11-125/index.html` for the results. [GLFW X11 content scale source](https://github.com/glfw/glfw/blob/3.4/src/x11_init.c)

## Capture the egui reference demo

The capture tool runs the deployed egui demo in two fresh Chromium profiles and checks the rendered canvas after mouse, keyboard and touch input. It verifies the three deployment files against their Git blob IDs before serving them on loopback. The reference uses egui 0.37.0 at source commit `d617d03`, deployed as `f70da44`. [Deployment](https://github.com/emilk/egui/commit/f70da447fcb6d09f8cc3df1457f51d963970d7c2) · [Workspace version](https://github.com/emilk/egui/blob/d617d03e17911a5e54d48f0969ae40470bd10097/Cargo.toml#L29) · [Reference cases](Retained-UI-parity.md)

From the repository root, use Node.js 22 or newer, Chromium, ImageMagick 7 (`magick`) and Tesseract with English data. Download the pinned deployment once into a temporary directory. Subsequent captures can reuse it offline. Set `VELLUM_BROWSER` to your Chromium executable, or omit the assignment to use `google-chrome`. [Capture script](../../tools/browser/egui_reference.mjs)

```sh
egui_assets=$(mktemp -d)
egui_deployment=f70da447fcb6d09f8cc3df1457f51d963970d7c2
for file in index.html egui_demo_app.js egui_demo_app_bg.wasm; do
    curl --fail --location --silent --show-error \
        "https://raw.githubusercontent.com/emilk/egui/$egui_deployment/$file" \
        --output "$egui_assets/$file" || exit 1
done
VELLUM_BROWSER=/path/to/chromium node tools/browser/egui_reference.mjs "$egui_assets"
```

On November 27, 2026, Linux x86-64 Chrome 158.0.8127.88 rendered the demo with ANGLE WebGL2 and the SwiftShader Vulkan device. Both profiles used light appearance, 100% viewport scale and one physical pixel per CSS pixel. The pinned font definitions use Ubuntu-Light for proportional text, Hack for monospace and egui-icons for special symbols. The narrow profile exposed five emulated touch points. This run exercised single-contact input. Physical iPhone and Android input, keyboards and power measurements have their own device qualification. [Font definitions](https://github.com/emilk/egui/blob/d617d03e17911a5e54d48f0969ae40470bd10097/crates/epaint/src/text/font_definitions.rs#L119-L187) · [Device qualification](#qualify-iphone-and-android-devices)

| Viewport and case | Observed result in the rendered frames |
| --- | --- |
| 1280 × 900, Widget Gallery | The empty editor showed its hint. Typing `Vellum Orbit` and pressing Tab left that text visible and the scalar at 42. Dragging the slider from `(930, 337)` to `(1000, 337)` changed its label to 330° and the separate DragValue to 330. The text remained visible. |
| 390 × 844, About and demo picker | Touching **Continue to the demo!** exposed the demos menu. A second tap opened its list. Selecting **Code Editor** displayed the window title and its syntax-highlighting introduction. Closing the editor revealed the **Link** row in Widget Gallery underneath. |

The script prints its run directory under `reports/egui-reference/`. Open `report.json` for the viewport and canvas dimensions, browser and renderer, input coordinates, elapsed times, recognized text and per-file hashes. The directory contains three desktop PNGs and five narrow PNGs. Run `sha256sum -c SHA256SUMS` inside it to verify the saved files. The November run’s `desktop-edited.png` has SHA-256 `5ac23a0b54c3dd6933c20ccdce29fc3c81784e6f49ce3506c020c603276e882a` and `narrow-selected.png` has `619283410388dec9e135f779ae8276660a1df5d70a56531ef256e04b84db1a8e`. Later runs check the visible words and values independently of the capture date or PNG encoding.

### Compare VellumUI typography with egui

After downloading the pinned demo as described above, pass the Vellum preview directory as the third argument. The tool opens a fresh browser profile for each combination of light or dark theme and 1× or 2× device scale. It saves actual compositor screenshots of egui, Canvas 2D, WebGL2 and WebGPU at the same 1920 × 936 logical viewport.

```sh
node tools/browser/egui_reference.mjs "$egui_assets" reports/ui-appearance public/playground/previews
python3 tools/browser/measure_gallery_text.py reports/ui-appearance/capture-XXXXXX
```

Replace `capture-XXXXXX` with the directory printed by the first command. Inspect `gallery-text.tsv` for the ink width, height and normalized overlap of each of the first nine Gallery labels. Dimensions are in physical pixels. The comparison aligns each label by up to two logical pixels so window placement does not dominate the stroke measurement. Inspect the PNGs separately for baselines, spacing, colors and icons. Browser and source hashes are in `appearance.json`. [Capture source](../../tools/browser/egui_reference.mjs) · [Measurement source](../../tools/browser/measure_gallery_text.py)

### Exercise the native Extra Viewport

The native reference uses the same source revision as the browser deployment. Build the X11 demo with its Glow (OpenGL) renderer. The native check uses Python 3.11 or newer with `python-xlib`, an authenticated Xvfb display with XTEST and GLX, ImageMagick 7 with X11 support, and English Tesseract. The following commands keep Cargo’s registry, build artifacts and Python dependencies in a temporary directory. [Native window source](https://github.com/emilk/egui/blob/d617d03e17911a5e54d48f0969ae40470bd10097/crates/egui_demo_lib/src/demo/extra_viewport.rs) · [X11 capture tool](../../tools/browser/egui_reference.x11.py)

```sh
egui_native=$(mktemp -d)
egui_source=d617d03e17911a5e54d48f0969ae40470bd10097
curl --fail --location --silent --show-error \
    "https://codeload.github.com/emilk/egui/tar.gz/$egui_source" --output "$egui_native/source.tar.gz"
tar -xzf "$egui_native/source.tar.gz" -C "$egui_native"
CARGO_HOME="$egui_native/cargo" CARGO_TARGET_DIR="$egui_native/target" \
    CARGO_INCREMENTAL=0 CARGO_PROFILE_DEV_DEBUG=0 cargo +stable build --locked \
    --manifest-path "$egui_native/egui-$egui_source/Cargo.toml" \
    -p egui_demo_app --bin egui_demo_app --no-default-features --features glow,x11
python3 -m venv "$egui_native/python"
"$egui_native/python/bin/python" -m pip install 'python-xlib==0.33'
"$egui_native/python/bin/python" tools/browser/egui_reference.x11.py "$egui_native/target/debug/egui_demo_app"
```

On November 27 the locked build used Rust 1.100.0 on Linux x86-64, Mesa 26.3.1, OpenGL 4.6 core and llvmpipe. Clicking **Extra Viewport** in the demo registry created a second X11 toplevel. Reading its geometry from the X server, then issuing a configure request, moved it from `(0, 0)` to `(520, 360)` and resized it from 400 × 512 to 560 × 440. The main window stayed at `(0, 0)` and 1280 × 1024. Sending `WM_DELETE_WINDOW` to the child closed it and returned the registry row from its selected blue to its original gray. Clicking that row again created a new X11 window ID. This checks native window ownership and the picker on X11. Window-manager decorations and user dragging require a window-manager session.

The `x11-*` run directory contains four screenshots, the captured X11 IDs and geometries in `report.json`, the app’s GL renderer log and `SHA256SUMS`. The November run used main XID `0x400004`, child `0x40000a` and reopened child `0x400010`. These identifiers are allocated by the test’s private X server on each run.

## Exercise retained panels on Linux ARM64 and FreeBSD amd64

On November 27, 2026, Julia 1.13.4 ran the CPU retained-panel and workshop checks from a working tree based on `5930598`. The Linux run used Debian ARM64 binaries under QEMU user-mode emulation on an x86-64 machine. The FreeBSD run used a 14.4-RELEASE amd64 KVM guest. Both used software presentation on private Xvfb displays. [Panel assertions](../../tools/check_ui_window.jl) · [Workshop assertions](../../tools/check_idle_windows.jl) · [Package suite](../../packages/VellumUI/test/runtests.jl)

| Check | Linux ARM64, Weston | FreeBSD amd64, Sway 1.12 and ports GLFW 3.5.1 |
| --- | --- | --- |
| Headless package, including browser file generation, Unicode input, bindings and replay | 195 passed | 195 passed |
| Native X11 panel | 46 passed | 46 passed |
| Native Wayland panel and separate floating-window resize | 41 + 13 passed | 45 + 17 passed |
| X11 / Wayland idle and input, one Julia thread | 16 / 16 passed | 16 / 16 passed |
| X11 / Wayland CPU-worker wake on `--threads=1,1` | 21 / 21 passed | 21 / 21 passed |

The panel checks type `ac`, change focus with Tab and Shift+Tab, copy, paste, undo, redo and cut a selection, read back the system clipboard, drag a slider to 10, and compare each presented frame byte-for-byte with the CPU reference. The number of panel assertions varies with the number of frames delivered by the compositor. Each of the eight idle intervals recorded zero GLFW event dispatches and zero presentations over at least three seconds. The checks then exercised a queued press/release, a 400 ms action deadline, a refresh and a close from a Julia timer. A separate worker published the exact ticket collected by the window thread in the worker cases. These runs measure desktop scheduling and input. Phone keyboards, physical ARM hardware and battery consumption have separate qualification.

From a checkout with the desktop environment instantiated and system Xvfb, XTEST and Weston installed, run the following commands. On the emulated Linux machine the default LLVM optimization intermittently aborted. `-O0` passed both the package suite and the workshop checks. The final editing checks used `-O0` on both guests. All fixture timeouts and measurement assertions retained their original values.

```sh
export JULIA_LOAD_PATH="@:$PWD/packages:@stdlib" LIBGL_ALWAYS_SOFTWARE=1 VELLUM_IDLE_SECONDS=3
julia -O0 -t1 --project=environments/desktop packages/VellumUI/test/runtests.jl
julia -O0 -t1 --project=environments/desktop tools/check_ui_window.jl
julia -O0 -t1 --project=environments/desktop tools/check_idle_windows.jl
julia -O0 -t1,1 --project=environments/desktop tools/check_idle_windows.jl --worker-wake
```

On FreeBSD install `graphics/glfw` and set `VELLUM_GLFW_LIBRARY=/usr/local/lib/libglfw.so.3`. The amd64 run used a clean copy from the 3.5.1 package. Run the headless command above directly. For the native checks, the Linux entry points start Weston. On FreeBSD, load their check functions and use a test-owned 320 × 240 Xvfb display and a nested Sway X11 output. Use a tiled client for the Wayland panel interaction, and a floating client at `(0, 0)` for workshop refresh and the separate resize case. Configure `output * scale 1`, `xwayland disable`, `default_border none`, and `floating_minimum_size 1 x 1`. In the floating cases add `for_window [app_id=".*"] floating enable, border none, move position 0 0`. Start Sway as an unprivileged user with `WLR_BACKENDS=x11 WLR_RENDERER=pixman WLR_X11_OUTPUTS=1`. The following invocations use the `DISPLAY`, `XAUTHORITY` and, for Sway, `WAYLAND_DISPLAY` and `XDG_RUNTIME_DIR` for those private servers. [Private X11 and Sway helpers](../../tools/ci_wsi.jl)

```sh
cd tools
export VELLUM_GLFW_LIBRARY=/usr/local/lib/libglfw.so.3
# Use x11 and wayland in separate sessions. Supply resize only on the floating Wayland output.
julia -t1 --project=../environments/desktop -e '
  include_string(Main, first(split(read("check_ui_window.jl",String),"\ntarget = Symbol(")))
  @testset "Native panel" check_ui_window(Symbol(ARGS[1]),:cpu;resize_only="resize" in ARGS)
' wayland resize
# Use -t1 for the owner-thread case, and -t1,1 plus worker for the worker case.
julia -t1,1 --project=../environments/desktop -e '
  include_string(Main, first(split(read("check_idle_windows.jl",String),"\nseconds = parse(")))
  @testset "Native workshop" check_idle_window(Symbol(ARGS[1]),3;worker_wake="worker" in ARGS)
' wayland worker
```
