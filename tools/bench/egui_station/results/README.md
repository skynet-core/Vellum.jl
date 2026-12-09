# Recorded egui software run

Linux x86-64, Rust 1.100.0, egui/egui_extras 0.37.0 and hdrshot-egui-backend 0.2.0. Raw samples, screenshots and system details are beside this file. Five warmups precede 30 samples per count. Values are milliseconds, median / nearest-rank p95. These are unpinned runs on the same machine as the [earlier Qt/Vellum study](../../qt_station/results/README.md), at different times and with distinct rendering paths.

| Logical rows | UI, 12 frames | Tessellation, 12 frames | Software render and copy, 12 frames | Final frame UI | Final frame tessellation | Final frame render and copy |
|---:|---:|---:|---:|---:|---:|---:|
| 10,000 | 0.855 / 1.148 | 0.088 / 0.147 | 3.468 / 4.236 | 0.051 / 0.072 | 0.007 / 0.013 | 0.202 / 0.301 |
| 100,000 | 0.816 / 1.025 | 0.084 / 0.119 | 3.020 / 3.946 | 0.047 / 0.065 | 0.007 / 0.010 | 0.190 / 0.226 |

The observed final viewport contains 15 callback-derived rows and the selection is record 3 in both cases. The final UI pass built 15 rows, while the full 12-frame trace invoked 186 row callbacks with a maximum of 16 per pass at both sizes. The offscreen egui context requested no further repaint after settling, and its repaint callback count did not change during the one-second idle interval. The offscreen loop measures core scheduling. The fixture description explains the rendering endpoints, including differences from the one-frame Qt and Vellum workloads. [Fixture description](../README.md)
