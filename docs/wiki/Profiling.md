# Profiling

For a small workload, build the frame once and pass it into a function so Julia specializes the measurement on the frame type. This example measures the allocations for a complete CPU snapshot, including its renderer and owned pixel buffer.

```julia
using Vellum
frame = drawing(size=(128, 96)) do edit
    rectangle!(edit, 12, 12, 60, 32; fill=Solid(0, 0.4, 0.7))
end
function snapshot_bytes(frame)
    rasterize(frame) # Compile this call and populate caches first.
    return @allocated rasterize(frame)
end
snapshot_bytes(frame)
```

To profile the warmed test workload, start Julia with the checkout active and run `using Pkg; Pkg.test(; test_args=["--profile", abspath("profiles")])`. Open `profiles/cpu.cpuprofile` in VS Code to explore the stacks. The HTML table shows inclusive sample counts. A zero means the sampler did not observe that method.

Open `profiles/cpu-methods.html` for directly timed workloads and `profiles/cpu-methods.tsv` for their source signatures, sample sizes and revision. The runner uses prepared inputs and an output buffer, warms each workload, and times 51 batches. Median and p95 report nanoseconds per input, including the loop and output store. Allocations and bytes are medians per batch. The `gc_collections` and `gc_time_ns` columns sum the process-wide GC activity observed inside those 51 timed intervals. Warm-up and output checks are outside those intervals. A short run can allocate on every call and still finish before the next collection.

## Investigate allocation pressure

Use the same Julia version, thread count, backend, inputs and sample count for both runs. When investigating interactive latency, measure a sequence of edits or frames long enough to see collections and keep cold startup separate. For CPU redraws, time `execute!(renderer, surface, plan)` on a reusable surface if that is what the application does. Include `prepare` in the measurement when the scene changes, and include readback when the application consumes an owned image.

Use the allocation sampler to find which Julia call sites allocate. Warm the operation before starting the sampler. A sample rate of 1 records each allocation and suits small reproductions.

```julia
using Profile
function snapshot_allocations(frame)
    rasterize(frame)
    Profile.Allocs.clear()
    Profile.Allocs.@profile sample_rate=1.0 rasterize(frame)
    return Profile.Allocs.fetch().allocs
end
```

Inspect the records' `size` and `stacktrace` fields to find costly sites, including small temporaries created for every pixel or command. Check suspect kernels with `@code_warntype` on representative concrete inputs. Reuse buffers with a clear owner, preserve independent snapshots, and compare output pixels or command bytes when changing a hot loop. Run the latency benchmark in a fresh process with the sampler off. Leave automatic GC enabled so collections appear in the results. [Julia memory management](https://docs.julialang.org/en/v1/manual/memory-management/) · [Julia performance tips](https://docs.julialang.org/en/v1/manual/performance-tips/)

### Measured allocation reductions

A single-threaded Julia 1.13.4 run on Linux x86-64 (Ryzen 9 9950X3D) measured these warmed operations. Bytes include the owned result. Each row compares medians for the same inputs before and after the change.

| Operation | Samples per version | Allocated bytes before → after | Elapsed ms before → after |
| --- | ---: | ---: | ---: |
| Edit a text field and update its dependent label at 320 × 180 | 40 | 1,852,832 → 118,720 | 0.754 → 0.106 |
| Prepare a fill with 32 transformed cubic contours | 51 | 306,504 → 113,784 | 0.262 → 0.206 |
| Prepare a bevel stroke on those contours | 51 | 4,809,816 → 2,080,608 | 1.419 → 0.975 |
| Pack 256 clear rectangles for native submission on the host | 200 | 815,088 → 294,896 | 0.224 → 0.086 |

The mounted panel now shares its parsed font across field and label edits. The geometry code reuses per-call point storage, and the native packer transforms rectangle corners directly. Before and after, the geometry produced identical pixels and the native submissions produced identical command words.

To repeat the UI measurement, run the following from the checkout with the docs environment instantiated. The CSV separates edit and CPU rasterization time, allocated bytes and GC time for each sample.

```sh
julia --threads=1 --project=docs packages/VellumUI/benchmark/panel.jl samples.csv
```

### Persistent CPU surface updates

The native CPU presenter now retains its surface and repaints tile-aligned damage when the previous frame, viewport and immutable resources permit reuse. It redraws every overlapping operation inside the region; changed unclipped text, external raster resources, resource changes and resize use the full frame. Public one-shot `rasterize` remains a full draw. Pixel comparisons cover overlapping and clipped geometry, filtered groups, page switches, resize, repeated frames and skipped revisions.

On Linux x86-64 with Julia 1.13.4 and one thread on a Ryzen 9 9950X3D, the 640 × 360 workspace benchmark alternated a choice and dependent label for 40 samples after four warm-ups. Full rasterization had 30.463 ms median, 30.963 ms p95 and 3,755,064 median allocated bytes. Persistent surface update plus detached readback had 15.365 ms median, 15.641 ms p95 and 3,798,728 bytes. Page switches required full damage: 33.984 ms median before and 36.191 ms after. The 320 × 180 text edit stayed near 5.3 ms because its two rows cover most of the surface. Other jobs were active, so these are indicative host measurements, not idle-machine or input-to-present latency results. The sampled choice-frame profile attributed 983 samples to the `draw_region!` traversal line before and 380 after; both profiles used 40 edits and a sampler, so their sample counts are not timings. Renderer preparation and the copied readback remain allocation costs.

With the [examples environment](../../packages/README.md#run-examples-and-keep-the-output) set up, reproduce the unprofiled timings in fresh processes, or add `--profile` to inspect the CPU samples:

```sh
julia --threads=1 --project=@vellum-examples packages/VellumUI/benchmark/panel.jl full.csv
julia --threads=1 --project=@vellum-examples packages/VellumUI/benchmark/panel.jl --incremental incremental.csv
```

A separate native measurement used the same 640 × 360 workspace on a private Xvfb 21.1.26 X11 server with GLFW_jll 3.5.1, the CPU renderer and Mesa 26.3.1 llvmpipe (LLVM 23.1.5). On the same Ryzen 9 9950X3D and Julia 1.13.4, four warm-up key pairs preceded 40 measured choice changes. The median was 15.12 ms and p95 was 20.80 ms from the first XTEST key call until `XGetImage` observed the new selection pixel in the X11 window. Each observed pixel matched the corresponding CPU frame; polling at 1 ms includes scheduling and X11 readback overhead. This is a software virtual-display measurement, not a physical screen or photon latency. During a settled one-second interval, the panel recorded zero presents, host wake callbacks and view tickets; OS-wide wakeups were not measured. [Raw samples](../../packages/VellumUI/benchmark/results/native-x11-2026-11-27.csv) · [Run metadata](../../packages/VellumUI/benchmark/results/native-x11-2026-11-27.txt) · [Native benchmark](../../packages/VellumUI/benchmark/native_panel.jl)

On Linux, install Xvfb and libXtst and add the native/test providers to the same examples environment, then run the measurement:

```sh
julia --project=@vellum-examples -e 'using Pkg; Pkg.add(["GLFW_jll", "Xorg_libX11_jll"])'
julia --threads=1 --project=@vellum-examples packages/VellumUI/benchmark/native_panel.jl native.csv
```

On each push and pull request the Linux CI jobs run `julia --project=. tools/ci.jl --ui --benchmark`. The `ui-performance-x86_64` and `ui-performance-aarch64` artifacts contain the per-edit CSV and a sampled CPU profile with Julia version, CPU, thread count and viewport. Compare runs on the same architecture. The ordinary test suites also enforce warmed allocation budgets for font reuse, scheduler checks, geometry preparation and native rectangle packing.

A separate sustained-edit run used mixed Hebrew and Latin text, a dependent label, and 300 insert/backspace pairs. Each version ran ten warm-up pairs and one collection before timing the edits with automatic GC enabled. Across the 600 edits, allocations fell from 1,122,161,232 to 81,568,224 bytes. Julia reported 42.2 ms of GC time before the change and zero during the measured interval afterward. Four CPU snapshots covering selection, replacement and resize matched byte for byte.

## Read the CPU workload results

For a tiled desktop image, look up the crop layout, page bounds, edge-page dimensions and cache partition workloads in this table. The renderer's `statistics(surface).uploaded_bytes` counts source bytes transferred, including abandoned candidates. Compare it with `committed_upload_bytes` to see how much upload work belonged to published frames.

The CPU profile includes loaded methods from the maintained packages. The 3D
workloads vary camera and mesh inputs to time scene construction, projection,
resource resolution and native bridge packing without opening a device.

The immediate drawing and recording workloads vary logical canvas sizes,
paths, transforms, clip masks, dash patterns and text. The text measurements
use warm typeface caches. Path-hit tests consume boolean results, and clip
mask workloads compare all output pixels after each timed batch.
The OpenType workloads measure horizontal advances, bearings, kerning and
cached outline lookup with varied character inputs.

The pixel-storage workloads vary row strides and channel formats. They measure
byte addressing, leased channel access, straight-pixel decoding, conversion to
linear grayscale, revision reads and damage queries.

The portable stroke workloads vary open and closed centerlines, cap style
and dash phase. They measure stroke expansion, interval traversal, point
containment, canvas bounds and rebasing to Float32 vertices.

The codec timings include BMP pixel decode and dimensions, and JPEG display
dimensions with an Exif-oriented fixture among the inputs.

The raster workloads measure SVG path parsing and contour flattening, plus
bilinear sampling, reduction and resizing of premultiplied thumbnails.
They also measure SVG paint replay with isolated opacity and gradient
definitions. The tiled footprint timing varies shear, sample bounds and filtering.

### Profile a floating-window drag in Chromium

The desktop browser check drags Widget Gallery through 30 positions. It records the duration of animation-frame callbacks that submitted a changed frame. The measurement includes JavaScript and synchronous renderer submission. Measuring GPU completion or input-to-display latency requires a separate trace. The per-renderer median, p95 and maximum are saved in `reports/desktop-ui/comparison.json` alongside the actual adapter and matching screenshots. [Run the browser check](Testing.md#verify-the-floating-browser-desktop) · [Timing code](../../tools/browser/desktop_reference.jl)

On Linux x86-64 with Chromium and SwiftShader, the reviewed 1920 × 936 run measured 2.9 ms median and 4.1 ms p95 for WebGL2, and 3.5 ms median and 5.3 ms p95 for WebGPU. Both used software rendering. For a performance regression, replay the same drag at the same scale and inspect the callback profile for time spent generating drawing commands, updating input regions and submitting the frame. Collect device timings separately before comparing with egui, Qt or SwiftUI.

To measure a WebGL2 renderer change, export one standalone desktop before changing the renderer, then repeat with a second filename after the change. In the [example project](../../packages/README.md#run-examples-and-keep-the-output), `using VellumUI; save_desktop("reference.html"; target=:webgl2)` creates the first input. Run the paired trace against both files in one Chromium session. The November 27 run used the following paths from the checkout root.

```sh
julia --project=public/playground tools/browser/check.jl --desktop-profile \
  --desktop-profile-reference=reports/desktop-webgl-batching/pages/reference.html \
  --desktop-profile-candidate=reports/desktop-webgl-batching/pages/candidate.html \
  --desktop-profile-output=reports/desktop-webgl-repeat \
  --enable-unsafe-swiftshader --use-angle=swiftshader \
  --enable-features=Vulkan --use-vulkan=swiftshader
```

At 1920 × 936 and device scale 1, each drag frame issued 1,262 rectangle and 222 label commands across 11 logical clip regions. Both renderers submitted 1,480 instances. Grouping consecutive draws with compatible state cut actual WebGL draw calls from 1,480 to 316 per frame. The new dynamic path streamed 153,920 instance bytes per drag frame. The previous warmed path uploaded zero instance bytes. This run used ANGLE Vulkan SwiftShader on Linux x86-64. [Trace and measurement code](../../tools/browser/desktop_profile.jl)

| Measurement across the same 30 positions | Before, median / p95 | After, median / p95 |
| --- | --- | --- |
| Animation-frame callback including submission | 1.80 / 3.10 ms | 1.40 / 1.90 ms |
| WebGL elapsed-time query | 87.36 / 90.68 ms | 81.90 / 88.11 ms |
| Submission to observed fence completion | 190.15 / 201.90 ms | 179.65 / 195.90 ms |

The fence observation includes queued work and the time until the host checked the fence. The trace saves one PNG at startup and at steps 10, 20 and 30. All four pairs had identical bytes. Inspect `reference/profile.json` and `candidate/profile.json` in the output directory for individual samples, clip counts, uploads and adapter identity. These timings describe this software renderer and workload.

### Compare a gallery drag with egui

A local Chromium 158 replay moved the gallery title through 30 identical pointer steps on each offline WebGL2 page. At 1920 × 936 CSS pixels and device pixel ratio 1, Vellum’s default backing store was 3840 × 1872 and egui’s was 1920 × 936. A separate experimental Vellum export used the smaller buffer. Each trial checked the gallery title and content against screenshots at offsets of (20, 10), (40, 20) and (60, 30) pixels. All three used ANGLE over software Vulkan. [Vellum sampling policy](../../src/browser_viewer.jl) · [Pinned egui deployment](https://github.com/emilk/egui/commit/f70da447fcb6d09f8cc3df1457f51d963970d7c2)

| WebGL2 page | Drawing callback, median / p95 | Pointer event to observed fence, median / p95 | Draw calls per sampled update |
| --- | ---: | ---: | ---: |
| egui, 1920 × 936 backing | 1.70 / 2.80 ms | 41.05 / 44.30 ms | 30 |
| Vellum, experimental 1920 × 936 backing | 1.20 / 2.00 ms | 39.60 / 49.60 ms | 314 |
| Vellum, default 3840 × 1872 backing | 1.35 / 1.90 ms | 113.35 / 121.90 ms | 314 |

The probe inserted a fence after drawing and polled it with a zero-delay browser timer. The event-to-fence interval includes main-thread scheduling and GPU queue completion. Display presentation and device energy need separate measurements. No draws occurred during the one-second settled interval. The egui page received another 60 animation callbacks and Vellum received zero. Each toolkit used its own text rendering and antialiasing. The surrounding window content differed. The effect of backing density on text and edge quality remains open. The local evidence archive contains the inputs, sample data, verified geometry and reproduction instructions under `reports/egui-drag-comparison/`.

On a physical Radeon 610M, the same Chromium build and offline pages ran three times using ANGLE WebGL2 over RADV. The third trial reversed the application order. Stock Vellum took 10.30 ms median in all three runs (p95 10.70–10.90 ms). At 1920 × 936 backing resolution, Vellum took 6.00–6.15 ms median (p95 6.50–7.00 ms), and egui took 6.00–6.15 ms median (p95 6.40–6.50 ms). The order of the matched-density medians varied. All 270 pointer moves and their saved geometry checkpoints passed. Vellum scheduled zero callbacks in each settled second. Both frameworks submitted zero draws in those intervals. The local evidence archive includes the raw traces, screenshots and adapter identity under `reports/egui-drag-radeon/`.

A separate RTX 3090 run used windowed Chromium on private X11. Across three trials, stock Vellum’s median event-to-fence time ranged from 6.10 to 12.30 ms, experimental 1× Vellum from 2.45 to 6.40 ms and egui from 18.15 to 18.50 ms. The raw records separate event-to-callback and callback-to-fence waits. In a separate image check on the same GPU, the 2× desktop tracked the gallery’s area-averaged 4× framebuffer more closely. At 28,438 edge pixels the mean largest-channel error was 6.44 levels out of 255 at 2× and 11.53 at 1×. These results apply to this CSS viewport at DPR 1. The local evidence archive includes both studies under `reports/egui-drag-rtx3090/` and `reports/browser-density-quality/`.

### Measure a steady Continuous redraw

The paired browser replay switches each demo into Continuous with a pointer, waits for warm-up and times 180 animation callbacks that submitted WebGL2 draws. It repeats the pair in reverse order. To run it, download the pinned egui files once and set `VELLUM_BROWSER` to Chromium. [Reference setup](Testing.md#capture-the-egui-reference-demo) · [Measurement code](../../tools/browser/continuous.mjs)

```sh
VELLUM_PROFILE_VULKAN=native node tools/browser/egui_reference.mjs "$egui_assets" reports/continuous public/playground/previews --continuous
```

On a Radeon 610M with Chromium 158 at 1920 × 936 CSS pixels, the measurements were as follows. The report records the actual graphics device, backing dimensions and draw count for each sample.

| Desktop | First pair mean / p95 | Reversed pair mean / p95 |
| --- | ---: | ---: |
| Vellum | 1.31 / 2.70 ms | 1.26 / 2.70 ms |
| egui | 1.49 / 2.10 ms | 1.55 / 1.80 ms |

Before retaining the clean display list, Vellum averaged 3.54–3.70 ms on this workload. The new path reuses geometry on clean frames and refreshes the visible mean at most four times a second. In this run Vellum had the lower mean and the higher p95. The default desktops show different windows and render at different backing sizes (3840 × 1872 for Vellum, 1920 × 936 for egui). These numbers measure time in the main-thread callback. GPU completion, input latency and energy each need their own measurement.

### Measure desktop GPU energy

On the RTX 3090, a private X11 run measured the NVML cumulative energy counter over 15-second intervals after 12 seconds of settling. Two five-interval runs per API alternated Reactive and Continuous on the four-window desktop. All 12 Reactive observations recorded zero additional app frames, animation requests and rendering calls. In the eight Continuous intervals the desktop rendered 693–897 frames. The first WebGL2 trial measured 47.08–47.28 W in Reactive and 54.17–70.05 W in Continuous. On the WebGPU repeat, a 69.14 W Reactive interval preceded a 59.52 W Continuous interval. Eight additional intervals alternated an empty and populated settled workspace. The direction of the observed power difference reversed between renderers. Physical phone measurements and trials under controlled load remain open. The local archive includes all 28 intervals, adapter identity, HTML hashes and reproduction instructions under `reports/desktop-gpu-energy/`. [NVIDIA energy counter](https://docs.nvidia.com/deploy/nvml-api/latest/api/group__nvmlDeviceQueries.html)

### Measure scrolling a retained table

Run `julia --threads=1 --project=docs tools/profile/ui_table.jl` in an instantiated docs environment. Each sample selects record 3, reverses the order, reveals that record, resizes a column and rasterizes the resulting 480 × 420 frame on the CPU. The script warms each size three times before measuring twelve samples. The companion tests count calls to a lazy record source and check that increasing the record count leaves the number of visible cells bounded. [Benchmark](../../tools/profile/ui_table.jl) · [Row and cell counts](../../packages/VellumUI/test/table.jl)

| Logical records | Retained table widgets | Visible rows | Median allocation | Median time |
| ---: | ---: | ---: | ---: | ---: |
| 10,000 | 1 | 15 | 12,413,704 bytes | 55.86 ms |
| 100,000 | 1 | 15 | 12,547,040 bytes | 56.41 ms |

These Linux x86-64 measurements used Julia 1.13.4. Both sizes settled with no pending scheduler deadline. The elapsed time includes the four model operations and one full CPU image. Browser tests measure the visible controls, selection pixels and idle work separately.

The egui Station benchmark uses the same lazy data, 480 × 420 viewport and 24-pixel rows as the Qt and Vellum fixtures. Its pointer trace selects record 3, reverses the table, reveals the selection and drags a column divider. At both 10,000 and 100,000 rows, egui built 186 rows over the 12 input frames, at most 16 per pass. The final 15 rows had IDs 15 down to 1 and the rendered selection remained on 3. At 100,000 rows, median times summed over the 12 frames were 0.816 ms building the UI, 0.084 ms tessellating and 3.020 ms software rendering and copying to RGBA. The Qt and Vellum fixtures each time one batch of edits and one render. Each fixture documents its own endpoints and samples. [egui instructions](../../tools/bench/egui_station/README.md) · [Recorded egui samples](../../tools/bench/egui_station/results/README.md) · [Qt and Vellum measurements](../../tools/bench/qt_station/results/README.md)

## Measure mesh import and export

For an in-memory OBJ baseline, use MakieAssets' `matball_base.obj` (1,844,153
bytes, SHA-256 `659c87deba91df25adea4523ae25892b73bff6ddf42017503cf46e8b595c5175`).
Run the following with `julia --project=packages/VellumMeshIO`, setting the path
to a local copy. Warm both paths before taking nine samples.

```julia
using VellumMeshIO, Statistics
bytes = read("matball_base.obj")
decode() = readmesh(IOBuffer(bytes); format=:obj)
asset = decode()
encode(asset) = writemesh(IOBuffer(), asset; format=:obj)
encode(asset)
for (name, run) in (("read", decode), ("write", () -> encode(asset)))
    samples = map(1:9) do _
        sample = @timed run()
        (time=sample.time, bytes=sample.bytes)
    end
    println(name, " median ms = ", 1000 * median(s.time for s in samples),
            ", median allocated bytes = ", median(s.bytes for s in samples))
end
```

On a Ryzen 9 9950X3D with Julia 1.13.4, reading the 14,372-face asset took
56.73 ms and allocated 115.8 MB. Writing it took 24.60 ms and allocated
77.3 MB. The allocation totals cover the whole operation. Peak memory, cold
startup, time to a visible frame and phone measurements remain open. The input
is 1.84 MB, so tracing parser allocations is a concrete next optimization
experiment. Preserve corner indices and attributes when comparing a change.

For the binary scene workload, convert the same asset once with
`writemesh("matball.glb", asset; allow_loss=true)`. Read the resulting 1,093,024 bytes
into memory and repeat the nine-sample measurement with `format=:glb`. The Julia
allocation profiler identified repeated boxing inside the dense accessor loop.
Passing the byte layout and component type into a specialized loop reduced
median import time from 10.30 to 1.76 ms and cumulative allocations from 15.93 to
6.82 MB on the same desktop. Validating the already-decoded asset went from 9.54
to 0.73 ms and from 10.22 to 1.10 MB. Assimp independently recovered all 14,372
faces from this GLB. [Provider comparisons](Mesh-providers.md)

### Compare the Julia-authored scene pixel kernel

A paired Vulkan run held the Julia queue, camera matrices, packed input buffers and driver constant. It alternated the original handwritten and generated pixel shaders on the 450-face surface-plot workshop at three camera angles. All 48 frame pairs matched byte for byte in color, picking IDs and Float64 depth. The Linux x86-64 run used Julia 1.13.4, Mesa llvmpipe with LLVM 23.1.5 and a 384 × 232 target. On each pipeline the first 18 submissions warmed it and the next 30 were timed. Device median/p95 fell from 19.34/24.95 ms to 11.29/14.04 ms. Median host submission rose from 0.091 to 0.098 ms, and Julia allocated 39,264 bytes for each submission on either path. The measurements cover this software Vulkan driver. [Julia kernel](../../packages/VellumScene3D/src/pixel_kernel.jl) · [Camera and parity checks](../../packages/VellumScene3D/test/vulkan.jl)

After porting clipping and projection as well, the whole two-pass pipeline passed another 48 frame-pair comparison on the same scene and driver. Across 30 timed submissions per pipeline, median/p95 device duration was 21.14/22.10 ms for the handwritten pipeline and 11.56/12.81 ms for the complete Julia port. Fence completion measured 21.24/22.18 and 11.64/12.87 ms respectively. Median host submission was 0.075 and 0.078 ms, and both allocated 39,888 Julia bytes per submission. Separate GPU readbacks checked the projected polygon words directly on all six clip planes, including a seven-vertex polygon. [Face kernel](../../packages/VellumScene3D/src/face_kernel.jl) · [Julia clipping fixtures](../../packages/VellumScene3D/test/face_kernel.jl)

On an NVIDIA GeForce RTX 3090 the same paired workload produced identical color, object ID and depth for all 48 frames and passed all 99 projection checks. Across two runs the handwritten device times were 0.601/0.643 and 0.609/0.671 ms median/p95. The Julia-generated times were 1.127/1.357 and 1.197/1.389 ms. Each submission allocated 57,568 host bytes on both paths in the first run. Two diagnostic pipelines swapped one pass at a time. The handwritten face pass with the generated pixel pass measured 0.627 ms median. The generated face pass with the handwritten pixel pass measured 1.042 ms. A later three-way trial warmed the GPU for three seconds before cycling the handwritten pipeline, the current Julia pipeline and a Julia candidate that bypassed clipping for fully visible triangles. The medians were 4.264, 5.028 and 4.962 ms and the GPU clock varied from 210 to 990 MHz. The candidate preserved pixels but its timing advantage over the existing Julia kernel was inconclusive, so this trial did not justify changing production. [Julia face kernel](../../packages/VellumScene3D/src/face_kernel.jl)

On the integrated Radeon 610M (RADV), the workshop also preserved every color, ID and depth word between GPU implementations. The handwritten and Julia-generated device times were 5.031/5.313 and 4.964/5.256 ms median/p95 in one run. The six-plane check passed 98 of 99 assertions. Both GPU implementations agreed on every projected polygon word. In the polygon clipped against five planes, one reciprocal depth differed from the Julia CPU oracle by one Float64 ULP, 0.6666666666666667 versus 0.6666666666666666. The strict CPU comparison remains open on this driver.

### Change a scene effect parameter on CPU and Vulkan

The 450-face workshop compared an unmodified surface and a Julia-authored color effect at three camera poses. Each arm had 18 warm-ups and 30 measured frames. The effect changed parameters for each submission. All 48 rendered frame pairs for each backend produced the same image from CPU and Vulkan. On the software Vulkan driver, CPU submission plus wait took 0.356 ms median without the effect and 0.426 ms with it. The CPU wait allocation increased by 32 bytes. The software GPU interval changed from 11.12 to 11.25 ms median. Updating parameters reused the pipeline and triggered no implicit readback. [Runnable example](../../packages/VellumScene3D/examples/scene_effect.jl) · [Optional crystal preview](../../tutorials/mesh_paint.ipynb)

| Physical GPU, Linux | Plain device median / p95 | Julia effect device median / p95 |
| --- | --- | --- |
| GeForce RTX 3090 | 1.179 / 1.441 ms | 0.966 / 1.126 ms |
| Radeon 610M, RADV | 4.969 / 5.248 ms | 4.954 / 5.299 ms |

Each physical GPU passed the 46 portable/raw capability and state assertions and 337 workshop frame and measurement assertions. These times describe one alternating trial per device. The raw variant uses integer division by a parameter and has an explicit Julia CPU implementation. [Effect contract](Scene-effects.md) · [Vulkan tests](../../packages/VellumScene3D/test/vulkan_effects.jl)

### Measure a mesh to its first visible frame

Use the same `matball_base.obj` as above. From the repository root, prepare a local consumer and run each command on an X11 desktop with GLFW 3.4 or newer. A private Xvfb server also works for software-driver measurements. The Vulkan run needs a Vulkan device with Float64 shaders.

```sh
julia --project=@vellum-mesh-profile -e 'using Pkg; Pkg.develop([PackageSpec(path=p) for p in (".","packages/VellumMeshIO","packages/VellumScene3D")]); Pkg.add(["GLFW_jll","VulkanCore","Shaderc_jll"])'
julia --project=@vellum-mesh-profile tools/mesh/profile_viewport.jl matball_base.obj cpu
julia --project=@vellum-mesh-profile tools/mesh/profile_viewport.jl matball_base.obj vulkan
```

Every sample starts in a fresh mapped 96 × 96 window. Timing begins before opening the input file and ends when all captured X11 pixels match the completed scene. It includes parsing, scene preparation, surface creation, rendering, presentation and verification readback. The CPU path uploads the finished image through the desktop presenter. The Vulkan path presents through its own swapchain. After timing, the benchmark verifies that a visible foreground pixel has a mesh picking ID. Sample zero includes first-use compilation inside that interval. Each backend runs in its own Julia process.

On 27 November 2026, Julia 1.13.4 on Linux x86-64, Ryzen 9 9950X3D and Xvfb with Mesa software graphics displayed all 14,372 triangles in 89 indexed parts. All twenty captured frames, including the two first-use samples, shared SHA-256 `913ad6b0ee7f870741f27d8201f73827164dc9abd837e7c1902b2e6f32df97db`. The table reports the original parser baseline and medians of nine subsequent samples. Peak RSS covers the entire Julia process, its driver and compilation, as far as accounted to that process.

| Backend | First use to visible | Warm file read | Warm scene preparation | Warm file to visible | Peak process RSS |
| --- | ---: | ---: | ---: | ---: | ---: |
| CPU, OpenGL image upload | 3.025 s | 62.44 ms | 5.11 ms | 99.47 ms | 798.4 MiB |
| Owned Vulkan, Mesa lavapipe | 3.020 s | 66.84 ms | 5.13 ms | 163.39 ms | 768.7 MiB |

Scene preparation allocated 20.77 MB on both backends. A Julia allocation profile traced the OBJ parser’s largest sites to per-record token arrays, formatted source locations and slash-separated corner indices. Reading bounded fields directly from string views and formatting locations when reporting an error reduced the in-memory median across nine reads from 60.41 to 37.87 ms and allocations from 115.84 to 63.88 MB. Repeating the same X11 benchmark with the updated parser gave the following results. Each of the twenty new captures matched the baseline hash.

| Backend | First use to visible | Warm file read | Warm scene preparation | Warm file to visible | Peak process RSS |
| --- | ---: | ---: | ---: | ---: | ---: |
| CPU, OpenGL image upload | 3.201 s | 38.89 ms | 5.18 ms | 75.40 ms | 750.0 MiB |
| Owned Vulkan, Mesa lavapipe | 2.987 s | 38.55 ms | 5.15 ms | 146.75 ms | 759.8 MiB |

The cold CPU sample increased while warmed reads improved. Import remained more expensive than scene preparation.

A separate run at `40b0a38` used the same OBJ, nine warmed samples and a new 96 × 96 window and scene surface for every sample. All thirty captured images, including first use on each renderer, matched the earlier SHA-256 and returned a valid mesh ID at a visible pixel.

| Renderer and host | First use to captured pixels | Warm read median | Warm preparation median | Warm file-to-capture median | Peak process RSS |
| --- | ---: | ---: | ---: | ---: | ---: |
| CPU with OpenGL upload, Xvfb | 3.524 s | 31.59 ms | 6.07 ms | 60.96 ms | 694.7 MiB |
| Radeon 610M Vulkan, private Xwayland | 3.855 s | 34.52 ms | 4.61 ms | 121.01 ms | 609.9 MiB |
| RTX 3090 Vulkan, Xvfb | 4.024 s | 33.63 ms | 4.86 ms | 196.96 ms | 664.3 MiB |

RADV required DRI3 for the swapchain. A rootful Xwayland server inside private GPU-backed Weston supplied it. The RTX used driver 620.73.04 and the Radeon used Mesa 26.3.1. These medians include fresh surface creation, submission and X11 readback. Mobile memory use, persistent-view frame timings and physical display latency need their own measurements. [Viewport benchmark](../../tools/mesh/profile_viewport.jl) · [Mesh and budget tests](../../packages/VellumMeshIO/test/scene.jl)

## Time a Wasm frame on each browser backend

To measure the floating Settings window, run `julia --project=public/playground tools/profile/ui_settings_drag.jl` with Chromium available through `VELLUM_BROWSER` or `google-chrome`. The replay drags the window through 100 pointer moves, checks its final position, and reads the Backend panel’s 60-frame mean main-thread update time. To compare two WebGL2 exports, pass both HTML paths. The runner reverses their order on the second pass. It uses Chromium’s software renderer. In a paired 1920 × 936 WebGL2 run, checking ordinary text before reading its geometry reduced the two run means from 3.30 and 3.25 ms to 3.07 and 2.93 ms. These measurements cover application work on the main thread during dragging. [Settings drag benchmark](../../tools/profile/ui_settings_drag.jl)

From the checkout, run the browser integration suite with its profiling flag on a desktop graphics driver. This workload uses a Julia `DataDrawing` with 256 rectangles and replays it through Vellum's production Wasm program on Canvas 2D, WebGL2 and WebGPU.

```julia
using Pkg
Pkg.activate("tools/browser")
Pkg.instantiate()
Pkg.activate(".")
push!(LOAD_PATH, abspath("tools/browser"))
append!(ARGS, ["--headed", "--browser-profile"])
include("tools/browser/check.jl")
```

Open `profiles/canvas.html`, `profiles/webgl2.html` or `profiles/webgpu.html` to see the browser, framebuffer size and distributions for 51 warmed draws. Each report links to the raw samples. Host submission measures the synchronous update. Readback includes waiting for a pixel, checked against its expected RGBA value on every submission. These intervals can overlap.

Set `VELLUM_BROWSER_PROFILE_DIR` to save the timing reports in a separate directory.

WebGL2 device time comes from an elapsed-time query. WebGPU uses timestamp writes at the start and end of the production render pass, then copies the timestamps and pixel into a readable buffer. Only the profiling page requests the optional device feature. Canvas 2D exposes host submission and pixel-readback timings. The graphics reports identify the device, and the runner reports unavailable or interrupted queries. Browser timestamp precision can give successive samples the same value or round a short interval to zero. [WebGL timer queries](https://registry.khronos.org/webgl/extensions/EXT_disjoint_timer_query_webgl2/) · [WebGPU timestamp queries](https://www.w3.org/TR/webgpu/#timestamp-query)

## Time CUDA drawing helpers

The CUDA helper workload needs a CUDA-capable device. From a fresh Julia session in the checkout, run the following.

```julia
using Pkg
Pkg.activate("tools/profile/gpu")
Pkg.instantiate()
Pkg.activate(".")
push!(LOAD_PATH, abspath("tools/profile/gpu"))
push!(ARGS, abspath("profiles/gpu.tsv"))
include("tools/profile/gpu.jl")
```

Open `profiles/gpu.html` for the numerical comparisons and median and p95 device times per batch. CUDA events cover execution of the helper kernels. A native draw has additional costs. CPU submission measures how long the host spends queuing work, device elapsed time measures execution on the GPU, and `readback(surface)` transfers completed pixels to a host image. The current CUDA report does not time an OpenGL or Vulkan draw.

On an X11 desktop, run `julia --project=environments/desktop tools/profile/opengl.jl` for the first-party OpenGL provider. Open `profiles/opengl.html` for median and p95 across 30 post-warm-up frames. The CPU and GPU clocks each have their own origin in `profiles/opengl.trace.json`. Load this file in Perfetto to inspect per-frame durations. The host readback starts after the final GPU timestamp becomes available.

## Time an offscreen Vulkan frame

Run `julia --project=environments/desktop tools/profile/vulkan.jl` on a Float64-capable Vulkan device with queue timestamps. Open `profiles/vulkan.html` for 30 warmed draws of 32 paths. Each draw submits the production compute kernel, waits for its fence and checks every output channel against the CPU renderer. The GPU interval covers queued input transfers and the draw. The host readback copies the published mapped output. Open `profiles/vulkan.trace.json` in Perfetto to inspect submission, execution and readback per frame. [Vulkan timestamp semantics](https://docs.vulkan.org/refpages/latest/refpages/source/vkCmdWriteTimestamp.html)

Match the `submit_frame!`, `Vulkan draw` and `readback` events by their
`frame` argument. The runner starts readback after the fence wait. The
CPU and device lanes use independent clock origins, and
`profiles/vulkan.tsv` records the corresponding timestamps in nanoseconds.
Both native trace files record the driver, warm-up and sample counts, the
CPU reference pixel hash and the digest of their raw sample table.

The same command measures the 13 Julia drawing functions used in the Vulkan kernel. Open `profiles/vulkan-methods.html` and follow a definition to its Julia source. For each function, a specialized compute dispatch writes 8,192 results from runtime inputs. The runner checks each result against Julia and records 51 post-warm-up device intervals. Each interval includes shader-side argument preparation, inlined callees and the output store.

The per-method TSV records each reference output's RGBA8 digest. Its
companion TOML file records the hashes of the timing table and Julia sources.

## Time Vulkan workshop uploads and filters

Run `julia --project=environments/desktop tools/profile/vulkan_workshop.jl reports/vulkan-workshop/run`
on a Float64-capable Vulkan device with queue timestamps. Use a separate output
directory per driver. The runner compares every rendered channel with the CPU
reference within two 8-bit values. It measures nested blur at 640 × 374 along
with combined and split uploads and atlas growth. It also drives volume drag,
spatial audio and reset in the Liquid Glass lesson through the native input mapper.

The Vulkan queue builds bounded indexes for long outlines and contour groups.
The shader visits the edges and contours that can cross each sample's physical
pixel row, including rows in filter halos. Index data uses up to 2 MiB within
the existing packet and device storage limits. [Row index source](../../src/opengl/queue_edge_index.jl)

Open `index.html` in the output directory for five measured runs per sequence.
The accompanying `passes.tsv` records device intervals, transfer byte counts,
host timings and pixel errors. The host submission interval includes staging
and any standalone transfer waits. Readback measures the copy of the published
mapped output. Each run starts with an empty atlas and retains the surface
through its sequence of state changes.

`Vellum.VulkanBackend.QueueBackend(profile_passes=true)` collects intervals for
the production dispatches. `Vellum.VulkanBackend.pass_timings(surface)` reports
the last published frame's upload, atlas relocation and compute intervals after
the fence signals. The vertical blur dispatch also composites its layer. Profiling
inserts execution barriers between measured passes, so the intervals include
synchronization overhead. Use `statistics(surface).gpu_ns` for the
elapsed interval of the final draw submission, and the split upload rows for the
preceding transfer submissions. [Khronos timestamp sample](https://docs.vulkan.org/samples/latest/samples/api/timestamp_queries/README.html)

## Measure window presentation

For a queue attached to a real window, `Vellum.VulkanBackend.window_statistics(surface)`
reports `gpu_ns` for the accepted frame's transfer and fitted blit, and
`queue_present_ns` for the host call that offered it to the compositor.
`Vellum.VulkanBackend.statistics(surface).gpu_ns` separately measures the
production drawing dispatch. Compositor scanout occurs after queue acceptance.

On an active X11 or Wayland display, run the window profiler from the checkout.
Use `wayland` in place of `x11` to measure a Wayland window.

```sh
julia --project=environments/desktop tools/profile/vulkan_window.jl x11 profiles
```

Each run checks the readback against three repeatable CPU frames during five
warm-ups and 51 measured frames. Its three output files record the raw frame
intervals in nanoseconds, their median and p95, and the source and sample
hashes. The offline release assembler includes both displays when their
files are present in the profiles directory.

Run the virtual window check in the Testing guide
before running the browser suite with `--reports`. It opens the four captured and reference images alongside
the coverage and profiling reports.

## Profile a window drag on the Vulkan queue

`tools/profile/vulkan_drag_phases.jl` replays a title-bar drag of the `tutorials/ui_demo.jl` desktop on the owned Vulkan queue. It follows the pipelined presenter in `ext/glfw/frame_window.jl` and reports the median, p95 and maximum of each phase in milliseconds: pointer input, scene snapshot, prepare, the wait on the previous frame's fence, window presentation and submission. It also lists every frame over 20 ms with its GC, allocation and buffer-growth counters, and how many frames used the move mirror.

```sh
PLATFORM=wayland STEPS=300 julia --threads=1 --project=@vellum-examples tools/profile/vulkan_drag_phases.jl
```

`WARMUP` sets how many untimed frames precede the measurement. `WARMUP=0` with `WARM_PATH=1` measures the first drag after startup with `warm_move_path!` applied, and `WARM_PATH=0` measures it cold. `GC_BUDGET_MB=256` defers collection the way the presenter does (a collection only past that many allocated megabytes), and `0` leaves the collector on. `ALLOCS=1` prints the Vellum source lines that allocate most. `ACQUIRE_WAIT` sets the driver wait for a free swapchain image, in seconds.

`tools/profile/vulkan_present_samples.jl` samples the same loop with Julia's profiler. Time blocked in a Vulkan wait or in the event wait is attributed to its Julia caller, which shows whether the host is idle in the driver or in a polling sleep.

## Assemble offline release evidence

From the checkout root, point the Julia assembler at the measurement files for
the release you are reviewing. Use a fresh output directory. Omit `--cpu`
and `--profiles` to read the host and device files from `profiles/`.

```sh
julia --project=. tools/check_docstrings.jl
julia --project=. tools/release_report.jl --output reports/release-review \
  --coverage reports/coverage --integration reports/coverage-integration
julia --project=. tools/release_report.jl --verify reports/release-review
julia --project=. tools/release_report.jl --check-coverage reports/release-review
julia --project=. tools/release_report.jl --check-documentation reports/release-review
julia --project=. tools/release_report.jl --check-host-timings reports/release-review
julia --project=. tools/check_release_report.jl
```

Open `index.html` for the evidence and recorded run provenance. The bundle
has local source snapshots, measurement tables, coverage HTML and LCOV,
VS Code and Speedscope CPU profiles, native GPU timelines, text comparisons
and a machine-readable TOML manifest. Sources for dirty CPU checkouts are
archived from their recorded file hashes. Historical method rows link to
the recorded Git revision. Coverage lists files whose recorded digests differ
from the checkout. The verifier checks artifact bytes, local HTML links and
rebased stack locations after the directory moves. It runs offline.

The unit coverage gate requires a clean checkout at the recorded revision,
coverage runs that record the same clean revision, and matching source digests
for the core and each maintained package. It calculates the 95% minimum from
those packages and checks the totals against the bundled raw counters. The
report index lists any unmet coverage requirements.

The loaded host timing gate requires a clean release-revision run, the
profiler's input hashes and a valid direct measurement for every method in
the loaded inventory. It derives the missing count by matching method
signatures and source locations, then checks the raw timing rows.

The automated docstring gate checks the audit tables against their digests,
verifies the full authored source inventory and clean revision, and rejects
definite gaps. The audit also lists interpolated docs, fields and callbacks
whose prose needs manual review. Use `--documentation STEM` to bundle a
separate audit produced by `tools/check_docstrings.jl`.

Use `--cpu DIR` for a separate host run produced by the package profiler.
Use `--profiles DIR` for device timings and timelines and `--text DIR` for
a separate text qualification run. Missing files and missing provenance
remain visible in the manifest. Review the release gates against matching
measurements before using the bundle as release evidence.
