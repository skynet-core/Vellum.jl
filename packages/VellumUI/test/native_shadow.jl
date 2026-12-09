@testset "Retained native window shadow" begin
    desktop = mount_desktop(floating_window(:shadow,"Shadow",(100,100,200,120);body="");size=(500,320))
    try
        frame = Vellum.snapshot(desktop.canvas)
        for scale in (1,2)
            image = Vellum.rasterize(frame;size=(500*scale,320*scale))
            red(x,y) = image.data[4*((y*scale-1)*image.width+x*scale-1)+1]
            tail = [red(200,y) for y in 232:243]
            @test issorted(tail)
            @test length(unique(tail)) >= 7
            @test first(tail) < last(tail)
        end
        shadow = desktop.shadow_ref
        pointer!(desktop,:down,120,110)
        pointer!(desktop,:move,150,140)
        pointer!(desktop,:up,150,140)
        VellumUI.sync_present!(desktop)
        @test desktop.shadow_ref == shadow
        @test count(r -> r.reference == shadow,Vellum.snapshot(desktop.canvas).resources) == 1
    finally
        close(desktop)
    end
end
