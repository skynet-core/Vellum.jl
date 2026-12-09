# Optional device check. The active environment must also provide VulkanCore and Shaderc_jll.
using Test, VellumUI
import Vellum, VulkanCore, Shaderc_jll

"""Render the same live panel revision through the two standard backend settings."""
function compare_backends(panel)
    frame = Vellum.snapshot(panel.canvas)
    images = map(target -> Vellum.rasterize(frame;target),(:cpu,:vulkan_queue))
    @test maximum(abs(Int(a)-Int(b)) for (a,b) in zip(images[1].data,images[2].data)) <= 2
    @test (images[1].width,images[1].height) == (images[2].width,images[2].height) == frame.size
    return images[2]
end

@testset "Workspace navigation and color mixing on CPU and Vulkan" begin
    controls = Page(:controls,"Controls",Choice(:material,("Copper","Glass","Stone")),
                    CheckBox(:grid,"Snap to grid"),Button(:apply,"Apply"))
    mixer = Page(:mixer,"Mixer",Slider(:red,0:255;value=12),Slider(:green,0:255;value=21),
                 Slider(:blue,0:255;value=74),ColorSwatch(:preview,(:red,:green,:blue)))
    panel = mount(controls,mixer;size=(640,350))
    try
        first = compare_backends(panel)
        focus!(panel,:material)
        key!(panel,:end)
        focus!(panel,:grid)
        key!(panel,:space)
        second = compare_backends(panel)
        @test value(panel,:material) == "Stone"
        @test second.data != first.data
        @test selectpage!(panel,:mixer)
        @test focus!(panel,:red)
        @test key!(panel,:end)
        @test value(panel,:preview) == "#FF154A"
        mixed = compare_backends(panel)
        @test mixed.data != second.data
        @test resize!(panel,(278,392))
        @test selectpage!(panel,:controls)
        @test value(panel,:grid) && value(panel,:material) == "Stone"
        compare_backends(panel)
    finally
        close(panel)
    end
end

@testset "Same retained revision on CPU and Vulkan" begin
    panel = mount(TextField(:name),Slider(:level,0:10;value=5),
        Label(:summary,(:name,:level),(name,level)->string(name," · ",level));size=(192,128))
    try
        first = compare_backends(panel)
        focus!(panel,:name)
        input_text!(panel,"Živa Ω")
        second = compare_backends(panel)
        @test second.data != first.data
        resize!(panel,(128,192))
        compare_backends(panel)
        @test focused(panel) === :name
        @test value(panel,:summary) == "Živa Ω · 5"
    finally
        close(panel)
    end
end

@testset "Vulkan queue debug HUD overlay matches CPU" begin
    panel = mount(TextField(:name;text="hud");size=(420,300))
    try
        base = Vellum.snapshot(panel)
        hud = VellumUI.DebugHUD(true;tag="vulkan")
        VellumUI.record_hud!(hud,0.0,2.0,1.0)
        VellumUI.record_hud!(hud,0.5,3.0,1.5)
        over = VellumUI.hud_frame_overlay(base,hud)
        cpu_img = Vellum.rasterize(over;target=:cpu)
        vk_img = Vellum.rasterize(over;target=:vulkan_queue)
        @test maximum(abs(Int(a)-Int(b)) for (a,b) in zip(cpu_img.data,vk_img.data)) <= 2
        off_vk = Vellum.rasterize(base;target=:vulkan_queue)
        @test vk_img[300-20,20] != off_vk[300-20,20]
    finally
        close(panel)
    end
end
