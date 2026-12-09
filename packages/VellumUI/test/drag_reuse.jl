@testset "Window drag reuse matches full rasterization" begin
    # Two overlapping windows like the ui_demo tutorial. Every drag step must
    # leave pixels byte-identical to a full rasterize of the same frame, both
    # when strips follow the rigid move over flat background and when static
    # content (the other window, the picker, the surface edge) forces repaint.
    # The matrix covers device scale 1, integer HiDPI 2 (reuse engaged) and a
    # fractional scale where 4 px logical steps become integer physical shifts:
    # reuse must stay gated off there (bilinear shadow resampling).
    @test Vellum.CPUBackend.rects_disjoint_from_statics((0,0,10,10),(5,5,10,10),
          [(8,8,20,20)]) == false
    @test Vellum.CPUBackend.rects_disjoint_from_statics((0,0,10,10),(5,5,10,10),
          [(100,100,20,20)]) == true

    function drag_matrix(extent)
        body_a = mount(TextField(:name;text="one"),Slider(:level,0:10;value=2);size=(200,120))
        body_b = mount(TextField(:name;text="two");size=(200,120))
        d = mount_desktop(floating_window(:first,"First",(20,50,220,160);body=body_a),
                          floating_window(:second,"Second",(100,80,220,160);body=body_b);
                          size=(450,300))
        backend = Vellum.CPUBackend.Renderer()
        surface = Vellum.make_surface(backend,extent)
        previous = nothing
        moved = 0
        try
            function check!()
                frame = Vellum.snapshot(d)
                pres = VellumUI.native_presentation(d,frame,:cpu)
                Vellum.CPUBackend.update_surface!(backend,surface,pres,previous)
                @test Vellum.readback(surface).data == Vellum.rasterize(pres.frame;size=extent).data
                previous = pres
            end
            check!()
            @test previous !== nothing
            # Grab the front window's title bar, then walk it over the background,
            # across the rear window, to the right edge, up over the picker and
            # back down. Pointer positions are logical; 4 px steps become whole
            # physical shifts at scales 1, 2 and 1.25 alike.
            x,y = 210.0,94.0
            pointer!(d,:down,x,y)
            for (dx,dy) in ((4,0),(4,0),(0,4),(4,4),(-4,0),(-4,-4),(0,-8),(8,4),(-12,0),(-12,4))
                x,y = x+dx,y+dy
                pointer!(d,:move,x,y)
                check!()
                moved += 1
            end
            pointer!(d,:up,x,y)
            check!()
            @test moved == 10
        finally
            close(surface); close(backend); close(d); close(body_a); close(body_b)
        end
    end

    drag_matrix((450,300))  # scale 1: reuse engaged, mixed static overlap
    drag_matrix((900,600))  # integer HiDPI: reuse engaged at scale 2
    drag_matrix((562,375))  # fractional scale: reuse gated off, full repaint
end

# The Vulkan move mirror's pack-time exclusion must keep drag frames byte-identical to a
# fresh full rasterization at every device scale. Guarded so environments without the
# Vulkan stack still run the CPU matrix above.
if isdefined(Vellum, :VulkanBackend)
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
end

@testset "Subpixel pointer drags snap to physical pixels without title-seam bleed" begin
    page = mount(Page(:editor,"Editor",TextField(:name;text="Mira"));title="Studio",size=(300,200))
    d = mount_desktop(floating_window(:studio,"Studio",(40,50,300,228);body=page);size=(450,320))
    try
        d.pixel_scale = (2.0,2.0)
        win = only(d.windows)
        prev = VellumUI.native_presentation(d,Vellum.snapshot(d),:cpu).move
        pointer!(d,:down,120.125,60.125)
        for dy in (0.25,0.375,0.75,1.125,1.625)
            pointer!(d,:move,120.25,60.125+dy)
            @test isinteger(2*win.x) && isinteger(2*win.y)
            cur = VellumUI.native_presentation(d,Vellum.snapshot(d),:cpu).move
            if win.y != 50.0 && cur.bounds != prev.bounds
                @test Vellum.translation_hint(prev,cur,(900,640),(450,320)) !== nothing
            end
            prev = cur
            img = Vellum.rasterize(Vellum.snapshot(d);size=(900,640))
            seam = round(Int,2*(win.y+win.spec.titleHeight))
            col = round(Int,2*(win.x+win.w/2))
            @test img[seam,col].r <= 60 && img[seam+1,col].r <= 60
        end
        pointer!(d,:up,120.25,61.75)
        # Edge resize also keeps moved edges pixel-aligned.
        pointer!(d,:down,win.x+win.w-1,win.y+120)
        pointer!(d,:move,win.x+win.w+4.25,win.y+120)
        @test isinteger(2*win.w)
    finally
        close(d); close(page)
    end
end

@testset "LiquidGlass drag reuse matches full rasterization" begin
    body_front = mount(TextField(:name;text="glass");size=(180,100),design=LiquidGlassDesign())
    body_rear = mount(TextField(:name;text="rear");size=(180,100),design=LiquidGlassDesign())
    # Top window starts disjoint from rear window (move reuse engaged) then moves near it (falls back safely).
    d = mount_desktop(floating_window(:rear,"Rear",(30,50,180,120);body=body_rear),
                      floating_window(:front,"Front",(320,60,180,120);body=body_front);
                      size=(600,320),design=LiquidGlassDesign())
    backend = Vellum.CPUBackend.Renderer()
    extent = (600,320)
    surface = Vellum.make_surface(backend,extent)
    try
        prev = VellumUI.native_presentation(d,Vellum.snapshot(d),:cpu)
        @test prev.move !== nothing
        Vellum.CPUBackend.update_surface!(backend,surface,prev,nothing)
        @test Vellum.readback(surface).data == Vellum.rasterize(prev.frame;size=extent).data
        x,y = 400.0,70.0
        pointer!(d,:down,x,y)
        reuse_count = 0
        for dx in (-8.0,-8.0,-8.0,-160.0,-8.0)
            x += dx
            pointer!(d,:move,x,y)
            cur = VellumUI.native_presentation(d,Vellum.snapshot(d),:cpu)
            if cur.move !== nothing && prev.move !== nothing
                Vellum.translation_hint(prev.move,cur.move,extent,extent) !== nothing && (reuse_count += 1)
            end
            Vellum.CPUBackend.update_surface!(backend,surface,cur,prev)
            @test Vellum.readback(surface).data == Vellum.rasterize(cur.frame;size=extent).data
            prev = cur
        end
        pointer!(d,:up,x,y)
        @test reuse_count >= 2
        # Verify rear-overlap disables glass move reuse cleanly.
        @test prev.move === nothing
    finally
        close(surface); close(backend); close(d); close(body_front); close(body_rear)
    end
end