using Test, Vellum, VellumUI
using VellumUI: mount, TextField, Slider, floating_window, mount_desktop, run_window

# Open the native desktop twice — HUD off, then HUD on — and verify the
# overlay changes exactly the bottom-left readout rectangle of the presented
# pixels. Requires a display; windows flash briefly.
#
# Usage: julia --threads=1 --project=@vellum-examples tools/check_debug_hud.jl

function capture_frame(;hud::Bool)
    withenv("VELLUM_DEBUG_HUD" => hud ? "1" : "0") do
        body = mount(TextField(:name;text="hud"),Slider(:level,0:10;value=2);size=(220,120))
        d = mount_desktop(floating_window(:win,"HUD test",(40,60,300,180);body=body);size=(420,300))
        captured = Ref{Union{Nothing,Vellum.Image}}(nothing)
        try
            run_window(d;title="HUD check",target=:cpu,
                before_swap=(window,input,img) -> begin
                    isnothing(captured[]) || return
                    captured[] = img
                    Vellum.GLHost.request_close!(window)
                end)
            return captured[]
        finally
            close(d)
            close(body)
        end
    end
end

@testset "Native debug HUD overlay" begin
    off = capture_frame(hud=false)
    on = capture_frame(hud=true)
    @test off !== nothing && on !== nothing
    @test (on.width,on.height) == (off.width,off.height)
    w,h = on.width,on.height
    @test on.data != off.data
    # Every changed byte lies in the bottom-left readout rectangle plus margin.
    for i in eachindex(on.data)
        on.data[i] == off.data[i] && continue
        pixel = div(i-1,4)
        x, y = pixel % w, div(pixel,w)
        @test 8 <= x < 8+372 && h-24-8-2 <= y < h-8+2  # row band with margin
    end
    # The overlay ground blends dark ink over the desktop background (RGB; alpha stays opaque).
    ground = 4*((h-20)*w + 20) + 1
    @test all(abs.(Int(on.data[ground+k]) - Int(off.data[ground+k])) > 0 for k in 0:2)
    println("HUD overlay verified at $(w)x$(h); windows closed.")
end