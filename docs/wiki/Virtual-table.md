# Virtual table qualification

`Table(:records, 10_000; row_counts=(10_000, 100_000))` provides a
numbered, indexed source that can be exported offline. `TableSource(count,
id_at, cell_at)` instead calls Julia for a stable string or integer ID and two
cell values for each visible row. Callback sources require a Julia host and
are rejected before a standalone browser file is written. Source and display
positions are one-based; `table_state(panel, :records).selected` is the record
ID, not a display position. `reveal_row!` takes a source position and accounts
for reverse order. The caller supplies unique IDs and keeps callback data alive.

Run `julia --project=docs tools/profile/ui_table.jl` to reproduce the native
measurement. On Linux x86-64, Julia 1.13.4, one thread, a 480 × 420 logical
viewport, CPU rasterization, three warmups and twelve samples, both sizes
retained one table node and generated 15 visible rows per frame. Each sample
selected ID 3, reversed the rows, revealed that source record, resized a column,
and rasterized the result. The 10,000- and 100,000-row cases respectively
allocated median 12,413,704 and 12,547,040 bytes per sample and took median
55.86 and 56.41 ms (maximum 92.10 and 99.31 ms). These values include CPU
rasterization and captured text, not just table layout. After taking the final
work item, the retained view reported no next scheduled work. This is a
bounded-work result, not a claim of low allocation or device energy use.

`tools/browser/check.jl --desktop-ui` exercises the same indexed table through
an offline demo window and a consumer-mounted desktop on Canvas 2D, WebGL2 and
WebGPU. It checks both row counts, selection by record ID after reversing and
scrolling, column dragging, bounded semantic rows, selected-state accessibility,
and settled rendering counters. The separate direct panel export uses the same
portable table presenter without attaching or taking ownership of the panel.

## Scroll a native table

With the pointer over the body, turn the wheel one step to move one row. Scrolling keeps the selected record and keyboard focus. High-resolution wheels accumulate partial steps per table. A wheel event over a title bar or outside the table leaves its viewport in place.

On Linux, run `julia --project=. tools/ci.jl --ui --window --smoke` to exercise native input. A separate replay delivered wheel events through X11 and nested Wayland with CPU, OpenGL and Vulkan queue rendering. The check scrolls from row 40 to 39 and back, verifies a change in the presented frame and checks that scrolling outside the table schedules no redraw. [Window test](../../tools/check_ui_table_wheel.jl)

## CPU redraw and allocation costs

A paired run on Julia 1.13.4 compared a fresh CPU snapshot with updating and reading back a persistent CPU surface after the same four table edits. Inputs alternated between two column widths and row orders. All 48 frame pairs had identical pixels. Four pairs per size warmed the renderers and the remaining 20 pairs were timed, alternating which renderer ran first. Both arms used a 480 × 420 viewport, one thread and the same source frame.

| Records | Fresh snapshot median / p95 | Persistent surface median / p95 | Median bytes allocated, fresh / persistent |
| ---: | ---: | ---: | ---: |
| 10,000 | 57.22 / 64.68 ms | 49.34 / 52.27 ms | 8.39 / 5.90 MB |
| 100,000 | 56.90 / 66.11 ms | 48.90 / 54.55 ms | 8.47 / 5.95 MB |

At 100,000 records the four model edits alone took 3.15 ms median and allocated 3.67 MB. Over the 24 compared frames the persistent text cache counted 25 misses, 3,839 hits and zero evictions. A separate allocation profile of fresh snapshots sampled the cache's full-graph size calculation and glyph-outline conversion. A fixed viewport bounds the row work, but producing the CPU image still takes several display intervals at 60 Hz on this machine. For an application window, reuse its renderer and surface across input events. [CPU surface measurements](Profiling.md#persistent-cpu-surface-updates) · [Row and column workload](../../tools/profile/ui_table.jl)

An independent 40-sample profile of the warmed 100,000-row surface timed each phase. The four edits took 3.48 ms median and allocated 4.26 MB. Taking the retained snapshot allocated zero bytes. Updating the CPU surface took 56.45 ms median (61.66 ms p95) and allocated 8.24 MB. Garbage collection accounted for 23.64 ms across three updates. A host image readback took another 0.155 ms median and allocated 806,472 bytes. In this trace the four edits damaged the entire viewport. The warmed text cache recorded zero misses. CPU samples concentrated in tile drawing, raster masks and glyph geometry.

A trial cache of positioned glyph outlines improved alternating between two views, but scrolling into fresh rows raised median CPU update time from 56.85 to 182.86 ms and allocations from 8.78 to 133.43 MB. All 18 frame hashes matched. Vellum keeps its existing glyph cache. Include fresh rows when reproducing a text optimization.

## Compare the station trace with Qt Quick

A Linux offscreen run used the same 480 × 420 viewport, four edits and logical row order in VellumUI and Qt Quick 6.12.1. Both selected record 3, reversed the order, revealed the record and resized a column. All samples ended with 15 visible records, from 15 down to 1. Qt retained 16 delegates and made 30 model reads during the trace.

At 100,000 records Vellum’s median edit time was 4.052 ms, and its persistent render plus host readback took 54.310 ms. Qt Quick’s medians were 0.412 ms for the edits and 0.337 ms for processing events, rendering and copying its software image. Both fixtures checked pixels. Fonts, antialiasing, styling and event processing differed. A presentation-latency comparison still requires a windowed workload with aligned visuals and endpoints. [Reproduce both fixtures](../../tools/bench/qt_station/README.md) · [Raw samples and p95](../../tools/bench/qt_station/results/README.md)
