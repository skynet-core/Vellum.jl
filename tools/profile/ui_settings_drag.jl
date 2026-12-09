# Measure the desktop's real main-thread timing while a user drags Settings.
# Pass two exported pages to alternate reference and candidate in the same browser.
include(joinpath(@__DIR__, "..", "browser", "window_chrome_wasm_replay.jl"))

function profile_settings_drag(ws, page)
    cdp(ws, "Page.navigate", (url="file://" * abspath(page),))
    ready = timedwait(30) do
        try
            node(ws, "main[data-state=ready][data-frames]:not([data-frames='0'])") != 0
        catch
            false
        end
    end
    ready === :ok || error("Desktop failed to start: $page")
    win = window_path(ws, "settings")
    field(name) = read_property(ws, "$win.$name")
    frames() = parse(Int, read_property(ws, "document.querySelector('main').dataset.frames"))
    origin = field("x")
    x = origin + field("w") / 2
    y = field("y") + field("titleHeight") / 2
    cdp(ws, "Input.dispatchMouseEvent", (type="mousePressed", x, y, button="left", buttons=1, clickCount=1))
    start = frames()
    for i in 1:100
        next_x = x + (isodd(i) ? -8 : 8)
        cdp(ws, "Input.dispatchMouseEvent", (type="mouseMoved", x=next_x, y, button="left", buttons=1))
        sleep(0.025)
    end
    count = frames() - start
    @test count >= 60
    @test field("x") ≈ origin + 8
    mean = parse(Float64, read_property(ws, "document.querySelector('main').dataset.cpuMean"))
    println(basename(page), ": ", count, " redraws, last 60 averaged ", round(mean; digits=3), " ms")
    cdp(ws, "Input.dispatchMouseEvent", (type="mouseReleased", x=x+8, y, button="left", buttons=0, clickCount=1))
end

if abspath(PROGRAM_FILE) == @__FILE__
    if isempty(ARGS)
        mktempdir() do dir
            page = save_desktop(joinpath(dir, "current-webgl2.html"); target=:webgl2)
            run_replays([page]; check=profile_settings_drag)
        end
    elseif length(ARGS) == 2
        reference, candidate = abspath.(ARGS)
        run_replays([reference, candidate, candidate, reference]; check=profile_settings_drag)
    else
        error("Usage: julia --project=public/playground tools/profile/ui_settings_drag.jl [reference.html candidate.html]")
    end
end
