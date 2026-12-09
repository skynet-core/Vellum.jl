using Test, VellumUI

@testset "Minimize, maximize and Ctrl-drag" begin
    panel = mount(Slider(:amount,0:100;value=30),TextField(:name;text="Kept");size=(220,132))
    spec = floating_window(:panel,"Panel",(30,60,220,160);body=panel,minimizable=true,maximizable=true)
    other = floating_window(:other,"Other",(300,120,160,130);body="Other")
    d = mount_desktop(spec,other;size=(600,400))
    try
        w = VellumUI.desktop_window(d,:panel)
        @test w !== nothing
        original = (w.x,w.y,w.w,w.h)
        @test maximize!(d,:panel)
        @test w.maximized && !w.minimized
        @test (w.x,w.y,w.w,w.h)==(0.0,28.0,600.0,372.0)
        @test minimize!(d,:panel)
        @test w.open && w.minimized && w.maximized
        @test restore!(d,:panel)
        @test w.maximized && !w.minimized
        @test resize!(d,(700,500))
        @test (w.x,w.y,w.w,w.h)==(0.0,28.0,700.0,472.0)
        @test restore!(d,:panel)
        @test !w.maximized && (w.x,w.y,w.w,w.h)==original
        @test value(panel,:name)=="Kept"
        @test value(panel,:amount)==30
        x,y,ww,hh=bounds(panel,:amount)
        px,py=w.x+x+ww/2,w.y+w.spec.titleHeight+y+hh/2
        before=(w.x,w.y)
        pointer!(d,:down,px,py;modifiers=2)
        pointer!(d,:move,px+40,py+25)
        pointer!(d,:up,px+40,py+25)
        @test (w.x,w.y)==(before[1]+40,before[2]+25)
        @test value(panel,:amount)==30
        @test maximize!(d,:panel)
        pointer!(d,:down,250,150;modifiers=2)
        @test !w.maximized && w.w==original[3] && w.h==original[4]
        before=(w.x,w.y)
        pointer!(d,:move,260,160)
        pointer!(d,:up,260,160)
        @test (w.x,w.y)==(before[1]+10,before[2]+10)
        @test value(panel,:amount)==30
        @test !minimize!(d,:missing)
        @test !restore!(d,:panel)
    finally
        close(d)
        close(panel)
    end
end
