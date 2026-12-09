"""
    cpu_reference_frame() -> Frame

Build a gradient, clipped compound path, dashed stroke and filtered group on
the same sample grid. Include image placement and a fractional clear region.
"""
function cpu_reference_frame()
    gradient = LinearGradient((0,0),(8,1),(
        GradientStop(0.15,Color(0,1,0,0.75)),
        GradientStop(0.5,Color(1,0,0,0.5)),
        GradientStop(0.5,Color(0,0,1)),
        GradientStop(0.8,Color(1,1,0)));
        space=:canvas,transform=Transform2D(1,0,0.25,1,0.25,0))
    outer = rectangle_path(0.25,0.75,12,8)
    inner = rectangle_path(3.5,2.25,4,3.5)
    compound = PathData((outer.commands...,inner.commands...))
    diagonal = PathData(((:move,0.75,7.75),(:line,12.25,4.25)))
    tile = Image(2,2)
    tile[1,1] = rgbx(255,0,0,255)
    tile[2,1] = rgbx(0,128,0,128)
    tile[1,2] = rgbx(0,0,255,255)
    tile[2,2] = rgbx(255,255,255,255)
    return drawing(size=(15,11)) do edit
        rectangle!(edit,0,0,15,11;fill=Solid(0.25,0.5,1))
        with_group(edit;opacity=0.75,blend=:multiply,effect=BoxBlur(0.5,0.25)) do child
            clip(child,rectangle_path(0.5,0.5,12,9))
            with_state(child;transform=Transform2D(1,0.125,0.25,1)) do transformed
                clip(transformed,rectangle_path(0.25,0.75,10,6))
                configure!(transformed;fill=gradient)
                draw(transformed,compound;winding=:evenodd)
                configure!(transformed;stroke=Solid(1,1,1),stroke_style=StrokeStyle(
                    width=0.75,dashes=(1,0.75),cap=:round))
                draw(transformed,diagonal;mode=:stroke)
            end
            with_group(child;effect=BoxBlur(0,0.25)) do nested
                configure!(nested;sampling=:linear)
                draw_image!(nested,resource!(nested,tile),(7.25,4.5,3.5,3))
            end
        end
        clear_region!(edit,(1.25,8.25,2.5,1.5))
    end
end

"""
    test_cpu_reference()

Compare the scan converter with direct per-sample containment across tile
boundaries. Check regional writes, cancellation, and detached pixel readback.
"""
function test_cpu_reference()
    C = CPUBackend
    frame = cpu_reference_frame()
    for (extent,samples) in (((15,11),2),((30,22),4))
        renderer = C.Renderer(tile_size=4,samples=samples)
        plan = prepare(renderer,frame)
        surface = make_surface(renderer,extent)
        try
            @test execute!(renderer,surface,plan) === surface
            actual = readback(surface)
            expected = readback(C.render_reference(frame;size=extent,tile_size=7,samples))
            @test actual.data == expected.data
            @test expected[end] == rgbx(64,128,255,255)
            @test any(p -> 0 < p.a < 255,expected)
            @test readback(surface).data !== actual.data
            fill!(actual,rgbx(0,0,0,0))
            @test readback(surface).data == expected.data

            region = (2,1,8,8)
            partial = make_surface(renderer,extent)
            @test execute!(renderer,partial,plan;region,reference=true) === partial
            pixels = readback(partial)
            @test all(getColor(pixels,x,y) ==
                (2 < x <= 10 && 1 < y <= 9 ? getColor(expected,x,y) : rgbx(0,0,0,0))
                for x in 1:extent[1], y in 1:extent[2])
            work = C.scratch_usage(renderer).work_bound
            @test work.reference && work.tiles == 4 && work.commit_bytes == 4*8*8
            @test work.predicates > 0 && work.fallback_primitives > 0

            token = C.Cancellation()
            @test isnothing(C.cancel!(token))
            @test_throws C.RenderCancelled execute!(renderer,surface,plan;cancellation=token)
            @test readback(surface).data == expected.data
        finally
            close(plan)
            close(renderer)
        end
    end
end

"""
    test_cpu_provider_execution()

Draw three source tiles into a surface with one cache slot. Withhold pixels
on a read failure or cancellation, release all execution-owned leases, and
retry the same prepared frame using the same destination.
"""
function test_cpu_provider_execution()
    C,T = CPUBackend,Vellum.ImageTiles
    red,green,blue = rgbx(255,0,0,255),rgbx(0,255,0,255),rgbx(0,0,255,255)
    colors = (UInt8[255,0,0,255],UInt8[0,255,0,255],UInt8[0,0,255,255])
    native = T.OwnedTileRevision(6,2,[((i-1,0),repeat(color,4))
        for (i,color) in enumerate(colors)];tile_size=2)
    source = InterruptedRaster(native,true,Int[])
    registry = T.RasterRegistry(namespace=67,source_bytes=4096,max_assets=1,max_revisions=1,max_leases=8)
    descriptor,pin = T.publish_revision!(registry,source)
    renderer = C.Renderer(;raster_registry=registry,tile_size=2,samples=1,
        provider_tile_size=2,provider_cache_bytes=16)
    frame = drawing(size=(8,4)) do edit
        rectangle!(edit,0,0,8,4;fill=Solid(0,0,1))
        configure!(edit;sampling=:nearest)
        with_group(edit) do child
            draw_image!(child,resource!(child,:image,descriptor),(1,1,6,2))
        end
    end
    plan = prepare(renderer,frame)
    surface = make_surface(renderer,(8,4))
    background = drawing(e -> rectangle!(e,0,0,8,4;fill=Solid(0,0,1));size=(8,4))
    before = rasterize(background)
    dense_plan = prepare(renderer,background)
    region = (1,1,6,2)
    retained = T.registry_usage(registry).leases
    try
        execute!(renderer,surface,dense_plan)
        @test retained == 2
        source.on_read = function (count)
            if count == 1
                @test_throws "reentrant CPU execution" execute!(renderer,surface,plan;region)
                @test_throws "cannot clear a CPU cache" C.clear_provider_cache!(renderer)
                @test_throws "cannot close a CPU renderer" close(renderer)
            end
        end
        @test_throws "injected tile read failure" execute!(renderer,surface,plan;region)
        @test source.reads == [0,2]
        @test readback(surface).data == before.data
        usage = C.provider_usage(renderer)
        @test usage.loads == usage.evictions == usage.peak_region_leases == 1
        @test usage.active_bindings == usage.active_region_leases == usage.committed_output_bytes == 0
        @test !usage.running && !usage.execution_active
        @test T.registry_usage(registry).leases == retained

        source.fail = false
        empty!(source.reads)
        token = C.Cancellation()
        source.on_read = count -> count == 2 && C.cancel!(token)
        @test_throws C.RenderCancelled execute!(renderer,surface,plan;region,cancellation=token)
        @test source.reads == [0,2]
        @test readback(surface).data == before.data
        @test C.provider_usage(renderer).committed_output_bytes == 0
        @test T.registry_usage(registry).leases == retained

        empty!(source.reads)
        source.on_read = Returns(nothing)
        @test execute!(renderer,surface,plan;region) === surface
        @test source.reads == [0,2,4]
        pixels = readback(surface)
        @test getColor(pixels,1,1) == getColor(pixels,8,4) == blue
        @test getColor(pixels,2,2) == red && getColor(pixels,4,2) == green &&
            getColor(pixels,6,2) == blue
        @test pixels.data == readback(C.render_reference(frame;raster_registry=registry,
            tile_size=2,samples=1,provider_tile_size=2,provider_cache_bytes=16)).data
        usage = C.provider_usage(renderer)
        @test usage.cache_bytes == usage.resident_cache_bytes == usage.peak_cache_bytes == 16
        @test usage.cache_entries == 1 && usage.hits > 0 && usage.evictions >= 3
        @test usage.committed_output_bytes == 48
        @test 0 < usage.source_pixels <= usage.admitted_source_pixels
        @test usage.samples == 12 <= usage.admitted_samples
        @test T.registry_usage(registry).leases == retained

        close(plan)
        @test_throws "raster lease is closed" execute!(renderer,surface,plan;region)
        @test T.registry_usage(registry).leases == retained-1
        @test readback(surface).data == pixels.data
        close(renderer)
        closed = C.provider_usage(renderer)
        @test closed.closed && closed.cache_bytes == closed.output_bytes == closed.color_bytes == 0
        @test_throws "CPU renderer is closed" prepare(renderer,frame)
    finally
        close(dense_plan)
        close(plan)
        close(renderer)
        close(pin)
        close(registry)
    end
end

"""Exercise the headless CPU reference renderer and tiled publication contracts."""
function test_cpu_backend()
    @testset "CPU predicate and scanline agreement" test_cpu_reference()
    @testset "CPU tiled rendering publication" test_cpu_provider_execution()
    @testset "Opaque and clipped rectangles on sample boundaries" begin
        frame = drawing(size=(20,13)) do e
            rectangle!(e,0,0,20,13;fill=Solid(0.2,0.4,0.8))
            with_group(e;opacity=0.5,effect=BoxBlur(1,1)) do g
                rectangle!(g,4.125,1.375,7.5,8;fill=Solid(1,0.5,0.25))
            end
            with_state(e;transform=Transform2D(-1,0,0,1,18,0)) do child
                clip(child,rectangle_path(2.125,2.5,13,7))
                rectangle!(child,-1,0,18,14;fill=Solid(0.8,0.5,0.2))
                clear_region!(child,(7.5,3.375,2.25,6))
            end
            # This path has the same bounds as a rectangle, but leaves the background visible.
            draw(e,PathData(((:move,2,1),(:line,8,1),(:line,6,8),(:line,2,9),(:close,))))
        end
        for samples in (1,2,4,8)
            renderer = CPUBackend.Renderer(;tile_size=3,samples)
            try
                expected = CPUBackend.render_reference(frame;tile_size=3,samples)
                @test rasterize(frame;backend=renderer).data == readback(expected).data
            finally
                close(renderer)
            end
        end
    end
end
