"""Verify the GPU text outline cache reuses content-addressed values exactly."""
function test_captured_text_cache()
    @testset "Captured text outline cache" begin
        GLT = Vellum.OpenGLBackend.GLText
        LIMITS = Vellum.OpenGLBackend.FrameCurves.QUEUE_LIMITS
        fontfile = joinpath(@__DIR__,"fixtures","LiberationSans-Regular.ttf")
        frame = drawing(size=(220,40)) do edit
            ref = resource!(edit,:font,FontData("Liberation Sans",read(fontfile)))
            configure!(edit;font=ref,font_size=14,fill=Solid(0.1,0.2,0.3))
            Vellum.capture_text!(edit,"Cache me 42",(6,26))
        end

        plain = GLT.outline_frame(frame,LIMITS)
        cache = Vellum._CapturedTextCache(32*1024*1024)
        first = GLT.outline_frame(frame,LIMITS;cache=cache)
        misses = cache.misses
        second = GLT.outline_frame(frame,LIMITS;cache=cache)

        @test isequal(first.nodes,plain.nodes)
        @test isequal(second.nodes,plain.nodes)
        @test misses > 0
        @test cache.misses == misses  # the repeat adds no new work
        @test cache.hits > 0
        @test cache.evictions == 0

        # One shared cache serves frames from distinct canvases: keys include
        # the font reference, so faces never cross canvases.
        other = drawing(size=(220,40)) do edit
            ref = resource!(edit,:font,FontData("Liberation Sans",read(fontfile)))
            configure!(edit;font=ref,font_size=14,fill=Solid(0.1,0.2,0.3))
            Vellum.capture_text!(edit,"Cache me 42",(6,26))
        end
        @test isequal(GLT.outline_frame(other,LIMITS;cache=cache).nodes,
                      GLT.outline_frame(other,LIMITS).nodes)

        # The node-identity cache reuses an unchanged layer's whole outline and
        # still produces byte-identical nodes for the same frame.
        node_cache = Dict{UInt64,Any}()
        cached_once = GLT.outline_frame(frame,LIMITS;cache=cache,node_cache=node_cache)
        cached_twice = GLT.outline_frame(frame,LIMITS;cache=cache,node_cache=node_cache)
        @test isequal(cached_once.nodes,plain.nodes)
        @test isequal(cached_twice.nodes,plain.nodes)
        @test !isempty(node_cache)

        # A re-recorded run is a new object, so identity reuse misses; the content key still
        # finds the earlier outline and hands back the very same immutable path.
        path_of(outlined) = only(outlined.nodes).operation.path
        for id in collect(keys(node_cache))
            id < GLT.CONTENT_KEY_BASE && delete!(node_cache,id)
        end
        reconstructed = GLT.outline_frame(frame,LIMITS;cache=cache,node_cache=node_cache)
        @test path_of(reconstructed) === path_of(cached_twice)
        @test isequal(reconstructed.nodes,plain.nodes)
        # Changing the fill changes the key, and the result is still exact.
        refilled = drawing(size=(220,40)) do edit
            ref = resource!(edit,:font,FontData("Liberation Sans",read(fontfile)))
            configure!(edit;font=ref,font_size=14,fill=Solid(0.9,0.2,0.3))
            Vellum.capture_text!(edit,"Cache me 42",(6,26))
        end
        @test isequal(GLT.outline_frame(refilled,LIMITS;cache=cache,node_cache=node_cache).nodes,
                      GLT.outline_frame(refilled,LIMITS).nodes)

        # The OpenGL device-geometry path reuses identical text nodes and their
        # faces; a changed viewport recomputes and replaces the entry.
        OB = Vellum.OpenGLBackend
        run_node = only(collect(only(frame.nodes).operation.nodes))
        viewport = Vellum.Transform2D(1,0,0,1,0,0)
        plain_geom = OB.node_geometry(run_node,frame,viewport)
        geom_cache = Vellum._CapturedTextCache(32*1024*1024)
        cached_geom = OB.node_geometry(run_node,frame,viewport;text_cache=geom_cache)
        @test isequal(cached_geom,plain_geom)
        geom_nodes = Dict{UInt64,Any}()
        first_geom = OB.node_geometry(run_node,frame,viewport;text_cache=geom_cache,node_cache=geom_nodes)
        second_geom = OB.node_geometry(run_node,frame,viewport;text_cache=geom_cache,node_cache=geom_nodes)
        @test isequal(second_geom,plain_geom)
        @test length(geom_nodes) == 1
        scaled = OB.node_geometry(run_node,frame,Vellum.Transform2D(2,0,0,2,0,0);node_cache=geom_nodes)
        @test !isequal(scaled,plain_geom)
        @test length(geom_nodes) == 1  # the entry was replaced, not accumulated

        foreach(Vellum._releaseTextValue!,values(cache.entries))
    end
end