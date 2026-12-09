# Virtual station list in VellumUI and Qt Quick

Both fixtures show a 480 × 420 station list. The model computes IDs and labels on demand for 10,000 or 100,000 records. Each iteration starts at the top in forward order, with no selection and the column divider at 35%. It selects record 3, reverses the list, reveals record 3 and moves the divider to 60%. Each fixture verifies that the final viewport contains records 15 down to 1 with record 3 selected.

The Julia fixture uses public VellumUI table operations and reuses a CPU surface. It compares the persistent output with a fresh rasterization. The Qt fixture uses `QAbstractListModel`, `ListView`, software `QQuickRenderControl` and a persistent `QImage`. It checks selected and reset pixels, records live delegates and model reads, then counts scene changes and render requests over a settled second. The Vellum fixture calls the offscreen renderer directly. Its separate window tests measure idle scheduling. [Recorded samples](results/README.md) · [Retained view scheduling](../../../docs/wiki/Library-usage.md#schedule-a-retained-editor-view)

## Run the comparison

Set up the local Julia packages using the package guide. Install Qt Quick development tools, the Qt Quick QML modules, qmake and a C++17 compiler. From the repository root, run the following in a shell. Both programs return a failure status if their state or pixel assertions fail. [Julia package setup](../../../packages/README.md)

```sh
station_dir="$PWD/tools/bench/qt_station"
build_dir=$(mktemp -d)
cd "$build_dir"
qmake6 "$station_dir/qt_station.pro"
make -j2
export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QSG_RENDER_LOOP=basic
./qt_station "$station_dir/Station.qml" 10000 > qt10000.tsv
./qt_station "$station_dir/Station.qml" 100000 > qt100000.tsv
julia --threads=1 --project=@vellum-examples "$station_dir/vellum.jl" > vellum.tsv
```

The TSVs land in `$build_dir`. Both fixtures warm up five times and record 30 samples per row count. The Julia testset makes 210 assertions.

## Read the timings

- **Edit** measures the four public state changes.
- **Vellum render and readback** includes the persistent CPU surface update and a host image readback.
- **Qt render and copy** includes event processing, polish, synchronization, software rendering and copying the resulting image.

Both measurements end in CPU memory. Verification and hashing happen after timing. The fixtures use different fonts, antialiasing, styling and retained structures. End-to-end latency requires a separate windowed measurement that reaches presentation.
