# Recorded software run

The same Linux x86-64 workstation ran Julia 1.13.4 with one thread and Qt Quick 6.12.1 with the offscreen software backend. Each row summarizes 30 samples after five warmups. The table reports milliseconds as median / nearest-rank p95. CPU frequency and affinity were unpinned. [Workload and timing boundaries](../README.md)

| Logical records | Toolkit | Four edits | Render and host copy |
| ---: | --- | ---: | ---: |
| 10,000 | Vellum | 3.969 / 4.585 | 54.224 / 56.856 |
| 100,000 | Vellum | 4.052 / 4.462 | 54.310 / 57.634 |
| 10,000 | Qt Quick | 0.421 / 0.480 | 0.345 / 0.381 |
| 100,000 | Qt Quick | 0.412 / 0.435 | 0.337 / 0.353 |

Every sample ended with the same 15 visible record IDs and record 3 selected. The Qt view used 16 delegates, made 30 data calls during each trace and issued zero render or scene-change requests during one settled second. The Julia fixture compared its persistent CPU output with a fresh raster. The Qt fixture checked reset and selected pixels in the copied image. Visuals and event-processing boundaries differ, and both timing endpoints precede display presentation. [Vellum samples](vellum.tsv) · [Qt, 10,000 records](qt10000.tsv) · [Qt, 100,000 records](qt100000.tsv) · [Fixture hashes](fixture-sha256.txt) · [Vellum source hashes](vellum-source-sha256.txt)
