# Lesson 07 — Retained UI Widgets, Custom Views, Virtual Tables, Themes, Pickers & Desktops
# Run: julia --project=@vellum-examples tutorials/guide/07_retained_ui_and_desktops.jl [output_dir]
# Pass --window (or set VELLUM_GUIDE_WINDOW=1) to open the multi-window Desktop natively with DebugHUD (F12).

using Dates: Date
import Vellum
using VellumUI

open_window = "--window" in ARGS || get(ENV, "VELLUM_GUIDE_WINDOW", "0") == "1"
pos_args = filter(!=("--window"), ARGS)
out_dir = mkpath(isempty(pos_args) ? get(ENV, "VELLUM_TUTORIAL_OUTPUT", joinpath(pkgdir(Vellum), "tutorials", "output")) : only(pos_args))

# 1. Compose a multi-page VellumUI panel with form widgets, custom View, RGBPicker, and DateField
accent = RGBPicker(:accent; value=(38, 126, 178))
controls_page = Page(:controls, "Controls",
    TextField(:project; text="Observatory"),
    NumberField(:samples, 1:100; value=24),
    Button(:bump, "Add Sample"; command=Increment(:samples)),
    Slider(:gain, 0:100; value=65),
    Choice(:mode, ("Line", "Area", "Candle")),
    CheckBox(:grid, "Show Grid"; checked=true),
    DateField(:launch; value=Date(2026, 12, 8)),
    Link(:docs, "Vellum Guide", "https://github.com/skynet-core/Vellum.jl"),
    Label(:summary, (:project, :samples, :mode, :grid),
          (p, n, m, g) -> "$p · $n pts · $m · Grid $g");
    description="Edit widgets and inspect cross-page labels.")
colors_page = Page(:palette, "Palette",
    accent,
    ColorPicker(:overlay; value=(230, 120, 40, 200), alpha=:blend);
    description="Mix RGB channels or click the popup swatches.")

studio = mount(controls_page, colors_page; title="VellumUI Tour", size=(500, 430))
# Declarative LiquidGlassDesign theme toggle + programmatic UI tests (identical across CPU/Vulkan/Wasm)
design!(studio, LiquidGlassDesign())
@assert value(studio, :samples) == 24
k_bump = :bump
pointer!(studio, :down, bounds(studio, k_bump)[1] + 8, bounds(studio, k_bump)[2] + 8)
pointer!(studio, :up, bounds(studio, k_bump)[1] + 8, bounds(studio, k_bump)[2] + 8)
@assert value(studio, :samples) == 25

# Test RGBPicker swatch popup open/drag/dismiss safely
selectpage!(studio, :palette)
k_swatch = viewkey(accent, :swatch)
sx, sy, sw, sh = bounds(studio, k_swatch)
pointer!(studio, :down, sx + 4, sy + 4)
pointer!(studio, :up, sx + 4, sy + 4)
@assert studio.picker_states[k_swatch].open
selectpage!(studio, :controls)

# 2. Virtualized 50,000-row Table backed by both portable IndexedRows & custom Julia TableSource
big_table = Table(:stations, 50_000; prefix="Beacon", columns=("ID", "Beacon"), row_counts=(10_000, 50_000))
table_panel = mount(big_table; size=(420, 320))
select_row!(table_panel, :stations, 42)
reverse_rows!(table_panel, :stations)
reveal_row!(table_panel, :stations, 42)
@assert table_state(table_panel, :stations).selected == 42

# 3. Multi-window Floating Desktop + PNG & Wasm HTML export
desktop = mount_desktop(
    floating_window(:studio, "Studio Controls", (28, 44, 500, 458); body=studio),
    floating_window(:table, "50k Virtual Table", (410, 96, 420, 348); body=table_panel);
    size=(880, 560))
try
    Vellum.savepng(joinpath(out_dir, "07_desktop.png"), Vellum.snapshot(desktop))
    Vellum.savepng(joinpath(out_dir, "07_studio.png"), studio)
    Vellum.savehtml(joinpath(out_dir, "07_desktop.html"), desktop;
                    target=:webgl2, module_path=joinpath(out_dir, "07_desktop.wasm"))
    Vellum.savehtml(joinpath(out_dir, "07_studio.html"), studio;
                    target=:webgpu, module_path=joinpath(out_dir, "07_studio.wasm"))
    Vellum.savehtml(joinpath(out_dir, "07_table.html"), table_panel;
                    target=:canvas, module_path=joinpath(out_dir, "07_table.wasm"))
    if open_window
        target = Base.find_package("VulkanCore") !== nothing ? :vulkan_queue : :cpu
        run_window(desktop; title="Lesson 07 — Floating Desktop", target, hud=true)
    end
finally
    close(desktop); close(table_panel); close(studio)
end

println("Lesson 07 complete -> VellumUI LiquidGlass desktop PNG + HTML/Wasm exported to ", out_dir)
