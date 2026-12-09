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

# The Vulkan move mirror's pack-time exclusion must keep drag frames byte-identical to a
# fresh full rasterization at every device scale.
@testset "Vulkan drag reuse matches fresh rasterization" begin
    vk = Vellum.VulkanBackend.QueueBackend()
    function vk_drag_matrix(extent)
        tol(a,b) = maximum(abs.(Int.(vec(a.data)) .- Int.(vec(b.data))))
        function submit_wait(surface,f;move=nothing)
            plan = Vellum.prepare(vk,f)
            token = try Vellum.submit!(vk,surface,plan;move=move) finally close(plan) end
            Vellum.wait(token;timeout=120)
        end
        body_a = mount(TextField(:name;text="one"),Slider(:level,0:10;value=2);size=(200,120))
        body_b = mount(TextField(:name;text="two");size=(200,120))
        d = mount_desktop(floating_window(:first,"First",(20,50,220,160);body=body_a),
                          floating_window(:second,"Second",(100,80,220,160);body=body_b);
                          size=(450,300))
        surface = Vellum.make_surface(vk,extent)
        fresh   = Vellum.make_surface(vk,extent)
        moved = 0
        function check!(f)
            (fr,move) = Vellum.unwrap_move(VellumUI.native_presentation(d,f,:vulkan_queue))
            submit_wait(surface,fr;move=move)
            submit_wait(fresh,fr)
            @test tol(Vellum.readback(surface),Vellum.readback(fresh)) == 0
        end
        try
            check!(Vellum.snapshot(d))
            x,y = 210.0,94.0
            pointer!(d,:down,x,y)
            for (dx,dy) in ((4,0),(4,0),(0,4),(4,4),(-4,0),(-4,-4),(0,-8),(8,4),(-12,0),(-12,4))
                x,y = x+dx,y+dy
                pointer!(d,:move,x,y)
                check!(Vellum.snapshot(d))
                moved += 1
            end
            pointer!(d,:up,x,y)
            check!(Vellum.snapshot(d))
            @test moved == 10
        finally
            close(surface); close(fresh); close(d); close(body_a); close(body_b)
        end
    end
    vk_drag_matrix((450,300))  # scale 1: mirror engaged
    vk_drag_matrix((900,600))  # integer HiDPI: mirror engaged at scale 2
    vk_drag_matrix((562,375))  # fractional: mirror gated off, full repaint
end
