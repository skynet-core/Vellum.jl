# # Build a retained component studio
#
# Build a three-page app in Julia. Edit a name, use it on another page,
# and mix a color with three sliders. The desktop shows a navigation rail.
# At phone widths the same tabs move above the controls.
#
# Run these commands from the checkout root.
#
# ```sh
# julia --project=@vellum-ui -e 'using Pkg; Pkg.develop([Pkg.PackageSpec(path=p) for p in (".","packages/VellumCanvasViews","packages/VellumUI")])'
# julia --project=@vellum-ui tutorials/ui_demo.jl
# ```
#
# Open `tutorials/output/ui-demo.html` in a browser. Set `VELLUM_TUTORIAL_OUTPUT`
# to choose another destination for the standalone app and its PNG preview.
# To run the notebook, register the project and select **Vellum UI** in Jupyter.
#
# ```sh
# julia --project=@vellum-ui -e 'using Pkg; Pkg.add("IJulia"); using IJulia; IJulia.installkernel("Vellum UI","--project=@vellum-ui")'
# jupyter lab tutorials/ui_demo.ipynb
# ```

using Base64: base64encode
using Dates: Date
import Vellum
using VellumUI

# ## Put the controls on pages
#
# Each page and control gets a unique key. A label names its inputs by key,
# even when the input lives on another page. Here the gallery uses the name
# from the editor. The action button counts activations and the checkbox owns
# its Boolean value. The style label updates as you edit. The history label
# uses `on=:apply` to capture those settings only when the button fires.

# Browser exports support interpolation and `string` over a label's declared
# inputs. For example, `name -> "Hello, $name"` runs on both hosts.
# `Label(:shout, (:name,), uppercase)` works in a native panel. Exporting it
# raises an error naming `:shout` before writing the HTML or Wasm. Use a
# portable expression for a shared label, or compute a fixed uppercase value
# in Julia before exporting.

function editor_page(name)
    Page(:editor,"Text editor",
        TextField(:name;text=name),
        Slider(:level,0:100;value=100),
        Label(:summary,(:name,:level),(name,level)->"$name at $level%");
        description="Edit the name used in the widget gallery.",
        captions=(name="Display name",level="Level (%)"))
end
gallery = Page(:gallery,"Widget gallery",
    Choice(:shape,("Round","Bevel","Square")),
    Slider(:weight,1:12;value=4),
    Label(:style,(:name,:shape,:weight),(name,shape,weight)->"$name · $shape · $weight px"),
    CheckBox(:snap,"Snap to grid";checked=true),
    ColorPicker(:ink;value=(32,128,160,192),alpha=:blend),
    Button(:apply,"Apply style"),
    Label(:history,(:apply,:shape,:weight,:snap),
        (count,shape,weight,snap)->"$count · $shape · $weight px · Snap $snap";on=:apply);
    description="Choose a style, set its weight and apply it.",
    captions=(weight="Stroke weight",style="Live style",ink="Ink color",history="Last applied"))
colors = Page(:colors,"Color mixer",
    RGBPicker(:color;value=(32,128,160));
    description="Mix the RGB channels or open the swatch picker.")

# ## Open a panel
#
# From a Julia session with the declarations above, run the following and
# open the HTML. Type a name in the editor to change the bound summary.
#
# ```julia
# live = mount(editor_page("Ada");title="Editor",size=(420,260))
# try
#     Vellum.savehtml("editor.html",live;target=:webgl2)
# finally
#     close(live)
# end
# ```
#
# For the full studio, select a shape after mounting. The style follows the
# selection and the history keeps its initial value until **Apply style**.

function open_gallery!(panel)
    selectpage!(panel,:gallery)
    focus!(panel,:shape)
    key!(panel,:right)
    focus!(panel,:gallery)
    return panel
end

# ## Give each window its own controls
#
# Use a mounted panel as the window body. The **Code Example** below owns a
# name, an age and a sentence bound to both. **Widget Gallery** uses the
# three-page panel you have already edited. Both panels have a field named
# `:name`. Keys are local to a panel, so editing one name leaves the other
# alone. The two rectangles deliberately overlap.

function with_studio_windows(f,name)
    code_panel = mount(TextField(:name;text=name),Slider(:age,0:120;value=42),
        Label(:greeting,(:name,:age),(name,age)->"Hello, $name. Age $age."))
    studio = mount(editor_page(name),gallery,colors;title="Component studio",size=(486,392))
    try
        open_gallery!(studio)
        windows = (
            floating_window(:code_example,"Code Example",(112,108,338,208);body=code_panel),
            floating_window(:studio_gallery,"Widget Gallery",(380,178,486,420);body=studio),
        )
        desktop = mount_desktop(windows...;size=(900,640))
        try
            return f(desktop)
        finally
            close(desktop)
        end
    finally
        close(studio)
        close(code_panel)
    end
end

# Open the saved desktop and click the Code Example's exposed title. Type your
# name and move the age slider to see the sentence update. In the other
# window, select **Text editor** and change its name independently. Close
# that window and reopen it from the picker. Both edits should survive.
#
# To try the bundled browser desktop independently of this notebook, run
# `julia tools/cli.jl serve ui` from the checkout root. Open the printed URL.
# Add `--renderer webgpu` to start with WebGPU or `--port 0` to choose a
# free localhost port. Stop the server with Ctrl-C.
# With the Revise environment described in `packages/README.md`, add
# `--watch` for live development. Save an edit to this lesson and the open
# browser tab reloads with the exported starting values. A failed edit
# leaves the last successful page available while you fix the error.
#
# Drag any edge or corner of Widget Gallery to resize it. Type a name,
# move the window and change the renderer in **Backend**. Check its name
# and position again. Open **Notes** from **Demos**, write a second value,
# close the window and reopen it. Both edits belong to the running desktop.
#
# To compare renderers, rerun the lesson with `VELLUM_TUTORIAL_RENDERER=webgpu`
# or `webgl2`. Each export starts with the values held by the Julia panels
# at save time. For a native window, add `GLFW_jll` to the example project
# and run the same script with `VELLUM_TUTORIAL_HOST=native`. The native
# window never loads WebAssembly or a browser preview; it renders with the
# matching backend: `canvas` runs the CPU renderer, `webgl2` OpenGL and
# `webgpu` the owned Vulkan queue. Close the native window to generate the
# browser apps and PNG from the starting values.

# ## Build the studio and its previews
#
# Each run mounts a fresh studio using the name you supply. Export its live
# app and save a CPU snapshot of the same state. Closing the panel releases
# the live resources. The saved files and image can be used afterward.
# Set `VELLUM_TUTORIAL_PRESENTATION=desktop` to see the floating demo shell.

function build_studio(name,directory,target)
    panel = mount(editor_page(name),gallery,colors;title="Component studio",size=(840,520))
    try
        open_gallery!(panel)
        summary = value(panel,:style)
        @assert summary == "$name · Bevel · 4 px"
        @assert value(panel,:history) == "0 · Round · 4 px · Snap true"
        preview = Vellum.rasterize(Vellum.snapshot(panel))
        Vellum.savepng(joinpath(directory,"panel.png"),preview)
        page = joinpath(directory,"ui-demo.html")
        module_path = joinpath(directory,"ui-demo.wasm")
        if get(ENV,"VELLUM_TUTORIAL_PRESENTATION","studio") == "desktop"
            save_desktop(page;target,name,studio=panel,module_path)
        else
            Vellum.savehtml(page,panel;target,title="Component studio",module_path)
        end
        windows_page = joinpath(mkpath(joinpath(directory,"floating-windows")),"desktop.html")
        with_studio_windows(name) do desktop
            Vellum.savehtml(windows_page,desktop;target)
        end
        return (;panel,preview,page,summary,windows_page)
    finally
        close(panel)
    end
end

# ## Run it, then change the name
#
# In Jupyter, change the name below and rerun just this cell. The bound style,
# PNG and interactive preview are rebuilt from your new value. Switch between
# **Widget gallery**, **Text editor** and **Color mixer**. Choose `canvas`,
# `webgl2` or `webgpu` with `VELLUM_TUTORIAL_RENDERER`.

entered_name = "Mira"
directory = mkpath(get(ENV,"VELLUM_TUTORIAL_OUTPUT",joinpath(pkgdir(Vellum),"tutorials","output")))
target = Symbol(get(ENV,"VELLUM_TUTORIAL_RENDERER","canvas"))
if get(ENV,"VELLUM_TUTORIAL_HOST","browser") == "native"
    ## Native counterparts of the browser renderers. The window itself never
    ## loads WebAssembly or a browser preview.
    native_target = target === :webgl2 ? :opengl :
                    target === :webgpu ? :vulkan_queue :
                    target === :canvas ? :cpu :
                    throw(ArgumentError("VELLUM_TUTORIAL_RENDERER must be canvas, webgl2 or webgpu"))
    with_studio_windows(entered_name) do desktop
        run_window(desktop;title="Code Example and Widget Gallery",target=native_target,
                   hud=get(ENV,"VELLUM_DEBUG_HUD","1") != "0")
    end
    println("Native window closed; exporting preview and browser apps to $directory...")
    flush(stdout)
end
(;panel,preview,page,summary,windows_page) = build_studio(entered_name,directory,target)
println(summary)
if isdefined(Main,:IJulia) && Main.IJulia.inited
    source = "data:text/html;base64," * base64encode(read(page))
    display(MIME"text/html"(),"""<iframe title="Component studio" width="840" height="560" style="border:0;max-width:100%" src="$source"></iframe>""")
end
preview

# ## Change the design of a running panel
#
# Open **Settings → Style → Design** in the floating desktop to switch between
# Classic and Liquid Glass. Watch the edge of a button and the outline of a
# window. Switch the color scheme to see the same shapes in another palette.
#
# In your own app, pass a design to `mount`. Call `design!` on that panel
# to change its appearance while keeping the same controls and their values.

let panel = mount(Button(:apply, "Apply"); design=LiquidGlassDesign())
    try
        activate!(panel, :apply)
        design!(panel, ClassicDesign())
        @assert value(panel, :apply) == 1
        value(panel, :apply)
    finally
        close(panel)
    end
end

# ## Reuse a view in your own app
#
# A drum machine can use the same channel strip for its kick and snare.
# Give each strip an instance key. Inside the builder, `key(:level)`
# identifies that strip's slider wherever another widget needs its value.
# The builder runs when you construct the view. Mounting creates the live state.

function channel_strip(name, initial_level)
    View(name) do key
        (Slider(key(:level), 0:100; value=initial_level),
         Label(key(:readout), (key(:level),), level -> string(level, "%")))
    end
end

let kick = channel_strip(:kick, 70), snare = channel_strip(:snare, 45)
    mixer = mount(kick, snare)
    try
        focus!(mixer, viewkey(kick, :level))
        key!(mixer, :right)
        kick_readout = value(mixer, viewkey(kick, :readout))
        snare_readout = value(mixer, viewkey(snare, :readout))
        @assert (kick_readout, snare_readout) == ("71%", "45%")
        (kick=kick_readout, snare=snare_readout)
    finally
        close(mixer)
    end
end

# A view can also contain another view. For a ready-made RGB editor inside
# a builder, use `RGBPicker(key, :ink; value=(32, 128, 160))`. Read its
# swatch with `value(panel, viewkey(profile, :ink, :swatch))`. The runnable
# app in `packages/VellumUI/examples/label_profiles.jl` uses this pattern
# with two label profiles and an order summary.

# For translucent ink, use a `ColorPicker` directly. Its swatch opens a
# saturation/value square, a hue strip, and an opacity strip. Numeric entry
# supports gamma-encoded bytes and linear values. The color below is
# roughly 75% opaque; its red, green and blue values are unmultiplied.

let panel = mount(ColorPicker(:ink; value=(32, 128, 160, 192), alpha=:blend))
    try
        color = value(panel, :ink)
        @assert picker_to_srgba(color) == (32, 128, 160, 192)
        picker_to_linear(color)
    finally
        close(panel)
    end
end

# ## Connect a button to an editable number
#
# Open **Code Example** from the floating desktop’s picker. Type a name,
# drag the age, or press **Increment**. The sentence and the state readout
# follow the same age. Build the smaller version below with four public
# controls. The button names its target by key, so the same command works
# in Julia and in the exported offline viewer.

function birthday_card(person, starting_age)
    mount(TextField(:name; text=person),
          NumberField(:age, 0:120; value=starting_age),
          Button(:birthday, "Increment"; command=Increment(:age)),
          Label(:message, (:name, :age), (name, age) -> "$name is $age"))
end

# Change `starting_age` to 119 and run this cell again. Try 120 to see
# what happens at the upper bound. Each run builds and closes its own panel.

starting_age = 42
let card = birthday_card("Arthur", starting_age)
    try
        before = value(card, :message)
        activate!(card, :birthday)
        after = value(card, :message)
        @assert value(card, :age) == min(starting_age + 1, 120)
        (before=before, after=after)
    finally
        close(card)
    end
end

# ## Edit the syntax colors
#
# Open **Code Example**. Its Julia program stays on screen while you edit
# the name or age. Expand **Theme**, select the keyword color and change its
# red channel. Switch to the dark palette, then switch back. The light
# palette keeps your edit. Reset restores the active palette.
#
# Use the same controls in a panel of your own. The line below contains a
# keyword and a comment. The second line adds a call, punctuation and numbers.
# Change `keyword_color` and rerun the cell. The final value shows the color
# used for `using` in the light palette.
#
# VellumUI supplies Ubuntu Light for ordinary text and Hack for code. Put
# the actual icon in a caption, for example `Label(:saved, "🗄️ Saved")`.
# The offline browser viewer embeds the default typefaces. The browser
# supplies its platform's color emoji, so the same caption can look
# slightly different on another device.

keyword_color = 0x185e8a
let
    snippet = mount(CodeLine(:source, :syntax, "using VellumUI # demo"),
                    CodeLine(:call, :syntax, "n = NumberField(:n, 0:42) # item"),
                    CodeTheme(:syntax);
                    size=(400, 260),
                    layout=BoxLayout(:source => (0.03, 0.02, 0.94, 0.12),
                                     :call => (0.03, 0.15, 0.94, 0.12),
                                     :syntax => (0.03, 0.31, 0.94, 0.66)))
    try
        set_code_color!(snippet, :syntax, :keyword, keyword_color)
        select_code_palette!(snippet, :syntax, :dark)
        reset_code_theme!(snippet, :syntax)
        select_code_palette!(snippet, :syntax, :light)
        @assert code_theme_color(snippet, :syntax, :keyword) == keyword_color
        code_theme_color(snippet, :syntax, :keyword)
    finally
        close(snippet)
    end
end

# ## Open a web link
#
# Mount a `Link` beside a label or button. In a native window a user click
# opens the system browser. The same widget in an HTML export is a
# keyboard-accessible anchor. Use an absolute HTTP or HTTPS address.
#
# The notebook can demonstrate the action offline. Here the Julia host
# records the chosen address. Change the last path component, then run
# the cell again and inspect the result.

let
    visited = String[]
    url = "https://github.com/skynet-core/Vellum.jl"
    panel = mount(Link(:project, "Vellum repository", url; opener=address -> push!(visited, address)))
    try
        activate!(panel, :project)
        @assert visited == [url]
        @assert value(panel, :project) == 1
        only(visited)
    finally
        close(panel)
    end
end

# In a native app, omit `opener` and call `run_window(panel)`. In the
# exported demo, try the Gallery link, return and press Tab to keep moving
# through its controls. Code Example also links to the Vellum repository.
# Its eight-line Julia program stays visible when you close the theme editor.

# ## Add a floating window
#
# This export creates a Notes window with its own title bar and body. Move,
# collapse or resize it, then use the Demos picker to reopen it after closing.
# Its standalone file is saved below the chosen output directory.

notes = floating_window(:notes, "Notes", (100, 100, 280, 180); body="Hello from Julia")
notes_directory = mkpath(joinpath(abspath(directory),"notes-desktop"))
notes_page = save_desktop(joinpath(notes_directory,"notes.html"); target, windows=(notes,))

# ## Choose a date and commit the edit
#
# Open the main **Widget Gallery** and click its date. Choose another month,
# select a day and press **Cancel**. Reopen the calendar and compare the
# selected date. Repeat the edit and press **Save** to commit it.
#
# Mount a `DateField` to use the same kind of control in your own app. Give
# it a leap-day value so the example opens on a known month. Try changing
# `appointment` to `Date(2025, 2, 28)` and rerun the cell.

appointment = Date(2024, 2, 29)
calendar_page = let form = mount(DateField(:appointment; value=appointment),
                                 TextField(:note; text="Follow-up");
                                 size=(340, 300),
                                 layout=BoxLayout(:appointment => (0.05, 0.05, 0.9, 0.12),
                                                  :note => (0.05, 0.23, 0.9, 0.12)))
    try
        @assert value(form, :appointment) == appointment
        file = joinpath(mkpath(joinpath(directory, "calendar")), "appointment.html")
        Vellum.savehtml(file, form; target, title="Appointment")
        file
    finally
        close(form)
    end
end

# ## Keep a selection while scrolling a large table
#
# Open **Table** from the demo picker or try the station list below. Each
# station has a stable record ID. Reversing 10,000 rows moves station 3 to
# display position 9,998. The selection follows the station. Revealing the
# row scrolls the viewport far enough to see it again. Point at the table
# body and turn the wheel. The selection stays on station 3 as rows move.
#
# Change `station_count` to `100_000` and rerun this cell. In the exported
# table, change the order, scroll and drag the column divider. The numbered
# data source generates each visible cell from its row index. For a native
# application with its own records, `TableSource(n, id_at, cell_at)` accepts
# Julia accessors for stable IDs and cell text.

function export_stations(count,directory,target)
    table = Table(:stations,count; prefix="Station",columns=("ID","Station"),
                  row_counts=(10_000,100_000))
    list = mount(table;size=(480,420))
    try
        select_row!(list,:stations,3)
        reverse_rows!(list,:stations)
        reveal_row!(list,:stations,3)
        state = table_state(list,:stations)
        viewport = bounds(list,:stations)
        positions = visible_rows(table,state,viewport[4])
        @assert state.selected == 3 && count-2 in positions
        path = joinpath(mkpath(joinpath(directory,"table")),"stations.html")
        Vellum.savehtml(path,list;target,title="Stations")
        return (;path,selected=state.selected,positions)
    finally
        close(list)
    end
end

station_count = 10_000
station_table = export_stations(station_count,directory,target)
station_table.positions

# Open a saved app to try the same interactions outside the notebook.

if isdefined(Main,:IJulia) && Main.IJulia.inited
    for (file,caption) in ((windows_page,"Download the two-window app"),(notes_page,"Download the Notes desktop"),
                           (calendar_page,"Download the appointment calendar"),
                           (station_table.path,"Download the station table"))
        path = replace(relpath(file,pwd()),"\\"=>"/")
        relative = join((0x41 <= b <= 0x5a || 0x61 <= b <= 0x7a || 0x30 <= b <= 0x39 ||
                         b in (0x2f,0x2d,0x2e,0x5f,0x7e)) ? string(Char(b)) : "%"*uppercase(string(b;base=16,pad=2))
                        for b in codeunits(path))
        display(MIME"text/html"(),"""<a href="$relative" download>$caption</a>""")
    end
end

#md # ```@raw html
#md # <p><a href="apps/ui-demo.html">Open the interactive component studio</a></p>
#md # <p><a href="apps/floating-windows/desktop.html">Open the two-window app</a></p>
#md # <p><a href="apps/table/stations.html">Open the editable station table</a></p>
#md # ```

# ## Run the native app and measure an edit
#
# For a desktop window, use the same page descriptions in a Julia session
# with the GLFW provider installed.
#
# ```julia
# using Pkg
# Pkg.add("GLFW_jll")
# using GLFW_jll
# live = mount(editor_page("Ada"),gallery,colors;title="Component studio",size=(840,520))
# try
#     VellumUI.run_window(live;title="Component studio",target=:cpu)
# finally
#     close(live)
# end
# ```
#
# To see what takes time, run the retained-panel benchmark. It reports the
# cost of updating the model separately from the time to produce CPU pixels.
#
# ```sh
# julia --threads=1 --project=@vellum-ui packages/VellumUI/benchmark/panel.jl --profile
# ```
#
# In an earlier benchmark, CPU samples showed that clipping every row
# background added work even though layout already bounded it. Keeping
# clipping on the overflowing text lowered the median for a 320 × 180
# three-control frame from 6.95 to 5.60 ms on a Ryzen 9 9950X3D with
# Julia 1.13.4. Those timings describe that small editor workload.
#
# For the table, run `julia --threads=1 --project=docs tools/profile/ui_table.jl`
# from the checkout after instantiating the docs project. Compare the two row
# counts at the same viewport. Read the retained and visible row counts first,
# then the allocations and time for selection, sorting, scrolling, resizing
# and rendering the resulting frame.
#
# Open the floating demo and bring **Scene** forward. Scroll inside it,
# enable the wheel-zoom option and scroll again over the nested Gallery.
# On a touch screen, spread two fingers, then tap its checkbox at the new
# position. Check that the main Gallery has kept its own value. Use
# **Reset view**, or double-click the empty scene, to restore the bounds.
#
# Open **3D painting** and draw a loop. Click **Mode: Paint** to switch to
# **Rotate**, then drag horizontally until the loop is nearly edge-on.
# Switch back to **Paint**, choose a second color with the swatch, and draw
# another loop. Orbit again to see the angle between them. Scroll the wheel
# over the viewport to zoom, or hold Ctrl and drag with the primary button
# to move the camera center. Each stroke starts on the plane facing you
# and keeps its position in 3D space.
# With the canvas focused, press Ctrl+Z (Cmd+Z on macOS) to undo a stroke.
# Redo with Ctrl+Shift+Z (Cmd+Shift+Z on macOS) or Ctrl+Y.
#
# In **Settings → Font tweak**, expand **Ubuntu-Light** and increase **Scale**.
# Watch the Gallery text grow, then choose **Reset Ubuntu-Light**. In
# **Style → Gallery**, move the greeting to the right and reset its alignment.
# Open **Options** and try keyboard zoom. Ctrl or Cmd with 0 restores the zoom.
#
# Compare **Reactive** and **Continuous** in the wide desktop’s Backend panel.
# Start in Reactive, drag a window and read **Mean update**. The panel measures
# elapsed main-thread update time over up to 60 frames. Leave the desktop
# untouched. The readout uses the last completed updates and schedules no
# frames of its own. Choose Continuous to render while visible, then switch
# back to Reactive. Moving to the narrow layout also returns to Reactive.
# Both modes stop requesting frames when the page is hidden.
#
# The floating desktop exposed a different cost. In an instrumented drag,
# WebGL2 submitted 1,480 individual draws per frame. Batching consecutive
# draws that could share rendering state reduced that to 316. The code still
# submitted the same 1,480 instances. Four screenshots at fixed positions
# matched byte for byte. On SwiftShader, p95 time in the frame callback fell
# from 3.10 to 1.90 ms. Each drag frame now uploads 153,920 instance bytes.
#
# To repeat this comparison for your own renderer change, export the desktop
# before and after the edit. Supply the two HTML files to the paired Chromium
# trace documented in `docs/wiki/Profiling.md`. Check the screenshot hashes
# and draw counts in both reports before comparing the callback and GPU times.
