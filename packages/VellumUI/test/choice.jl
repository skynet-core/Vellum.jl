@testset "Retained single-selection group" begin
    for options in ((), ("",), ("same","same"), ("two\nlines",), "single string")
        @test_throws ArgumentError Choice(:mode, options)
    end
    @test_throws ArgumentError Choice(:mode, ["One", "Two"]; value="Three")

    names = ["Plan", "Front", "Side"]
    choice = Choice(:view, names;value="Front")
    names[2] = "Edited"
    panel = mount(choice, Label(:status,(:view,),v -> string("View: ",v)),
                  TextField(:notes); size=(300,162))
    try
        @test value(panel,:view) == "Front"
        @test value(panel,:status) == "View: Front"
        @test key!(panel,:tab)
        @test focused(panel) === :view
        original = Vellum.snapshot(panel.canvas)
        @test key!(panel,:down)
        @test value(panel,:view) == "Side"
        @test !input_text!(panel,"unused")
        changed = Vellum.snapshot(panel.canvas)
        @test changed.nodes[3] === original.nodes[3]
        @test Set(c.id for c in Vellum.changes(panel.canvas).nodes) == Set(nodeid(panel,k) for k in (:view,:status))
        @test key!(panel,:right)
        @test value(panel,:view) == "Plan"
        @test key!(panel,:up)
        @test value(panel,:view) == "Side"
        @test key!(panel,:home)
        @test !key!(panel,:home)
        @test key!(panel,:end)
        @test key!(panel,:left)
        @test value(panel,:view) == "Front"
        @test VellumUI.native_key!(panel,nothing,264,0,nothing)
        @test value(panel,:view) == "Side"
        @test VellumUI.native_key!(panel,nothing,265,0,nothing)
        @test value(panel,:view) == "Front"

        x,y,w,h = bounds(panel,:view)
        option_x(i) = x + (i-0.5)*w/length(names)
        y += h/2
        # An interrupted press, drag across options or release outside keeps the current choice.
        for (phase,end_x) in ((:cancel,option_x(3)),(:up,option_x(2)),(:up,x+w+1))
            @test !pointer!(panel,:down,option_x(3),y)
            @test !pointer!(panel,phase,end_x,y)
            @test value(panel,:view) == "Front"
        end
        @test !pointer!(panel,:down,option_x(3),y)
        @test pointer!(panel,:up,option_x(3),y)
        @test value(panel,:status) == "View: Side"
        image = present(panel,0)
        before = Vellum.rasterize(original)
        # The selected underline moves between option cells.
        x,y,w,h = bounds(panel,:view)
        samples = [(floor(Int,y+h-1), floor(Int,option_x(i))) for i in (2,3)]
        @test all(p -> before[p...] != image[p...],samples)
        @test !pointer!(panel,:down,option_x(3),y+h/2)
        @test !pointer!(panel,:up,option_x(3),y+h/2)
        @test Views.next_work_time(panel.view,1) === nothing
        @test resize!(panel,(170,285))
        @test value(panel,:view) == "Side"
        @test key!(panel,:tab)
        @test focused(panel) === :notes
        @test key!(panel,:shift_tab)
        @test focused(panel) === :view
    finally
        close(panel)
    end
end
