using VellumUI: DebugHUD, hud_text, record_hud!, hud_stats, hud_patch, composite_hud!, update_hud!

@testset "Debug HUD readout and overlay" begin
    hud = DebugHUD(false,fill(NaN,60),fill(NaN,60),fill(NaN,60),0,"",nothing)
    @test hud_text(hud) == "HUD: awaiting frames (n=0)"
    @test hud_stats(hud) === nothing
    record_hud!(hud,0.0,10.0,8.0)
    @test hud.n == 0  # disabled recorders stay empty
    hud.enabled = true
    record_hud!(hud,0.0,10.0,8.0)
    record_hud!(hud,0.5,12.0,9.0)
    record_hud!(hud,1.0,14.0,10.0)
    stats = hud_stats(hud)
    @test stats.n == 3
    @test isapprox(stats.fps,2.0)
    @test isapprox(stats.step_ms,12.0)
    @test isapprox(stats.present_ms,9.0)
    @test occursin("FPS 2.0",hud_text(hud))
    for i in 1:200
        record_hud!(hud,1.0+0.01i,5.0,4.0)
    end
    @test hud.n == 203
    @test length(hud.stamps) == 60  # the ring never grows
    @test hud_stats(hud).n == 60

    patch = hud_patch("HUD test")
    @test (patch.width,patch.height) == (372,24)
    @test all(abs.(patch.data[1:4] .- [14,19,23,209]) .<= 2)  # dark translucent ground
    @test maximum(patch.data) > 240  # bright captured glyphs

    dst = Vellum.Image(400,60)
    composite_hud!(dst,patch)
    p = 4*(30*400+10)+1  # inside the bottom-left overlay band
    @test all(abs.(dst.data[p:p+3] .- [14,19,23,209]) .<= 2)
    @test dst.data[1:4] == fill(0x00,4)  # top-left untouched
    tiny = Vellum.Image(10,10)
    composite_hud!(tiny,patch)
    @test all(==(0x00),tiny.data)  # too-small windows skip the overlay

    overlay = DebugHUD(true,fill(NaN,60),fill(NaN,60),fill(NaN,60),0,"",nothing)
    update_hud!(overlay)
    @test overlay.image !== nothing
    first_image = overlay.image
    update_hud!(overlay)
    @test overlay.image === first_image  # stable text reuses the patch
    record_hud!(overlay,0.0,10.0,8.0)
    record_hud!(overlay,0.5,12.0,9.0)
    update_hud!(overlay)
    @test overlay.image !== first_image  # changed text re-renders

    panel = mount(TextField(:name;text="hud");size=(420,300))
    try
        base = Vellum.snapshot(panel)
        hud_vk = DebugHUD(true;tag="vulkan")
        record_hud!(hud_vk,0.0,2.0,1.0)
        record_hud!(hud_vk,0.5,3.0,1.5)
        @test occursin(" · vulkan",VellumUI.hud_display_text(hud_vk))
        over = VellumUI.hud_frame_overlay(base,hud_vk)
        @test over.resources === base.resources
        off_img = Vellum.rasterize(base;target=:cpu)
        on_img = Vellum.rasterize(over;target=:cpu)
        @test on_img.data != off_img.data
        @test on_img[300-20,20] != off_img[300-20,20]
        mf = Vellum.MoveFrame(base,Vellum.FrameMove((:w,), (10.0,10.0,80.0,80.0), NTuple{4,Float64}[]))
        over_mf = VellumUI.hud_frame_overlay(mf,hud_vk)
        @test length(over_mf.move.statics) == 1
        @test over_mf.move.statics[1] == (8.0,268.0,372.0,24.0)
    finally
        close(panel)
    end
end