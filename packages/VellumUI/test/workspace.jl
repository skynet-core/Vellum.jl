@testset "Retained pages with cross-page bindings" begin
    editor = Page(:editor,"Editor",TextField(:name),Slider(:red,0:255),
                  Label(:activity,(:marked,:save),(marked,saves) -> "$marked / $saves";on=:save))
    preview = Page(:preview,"Preview",Slider(:green,0:255;value=72),Slider(:blue,0:255;value=113),
                   ColorSwatch(:swatch,(:red,:green,:blue)),Label(:caption,(:name,),identity))
    notes = Page(:notes,"Notes",TextField(:memo),CheckBox(:marked,"Mark for review"),Button(:save,"Save"))
    wakes = Ref(0)
    panel = mount(editor,preview,notes; size=(680,480),wake=()->(wakes[] += 1))
    other = mount(editor,preview,notes; size=(340,480))
    keys = (:editor,:preview,:notes,:name,:red,:green,:blue,:swatch,:caption,:memo,:activity,:marked,:save)
    ids = map(key -> nodeid(panel,key),keys)
    try
        @test activepage(panel) === :editor
        @test allunique(ids)
        @test all(iszero,bounds(panel,:swatch))
        @test value(panel,:swatch) == "#004871"
        @test_throws ArgumentError selectpage!(panel,:name)
        @test_throws ArgumentError selectpage!(panel,:missing)
        @test_throws ArgumentError focus!(panel,:green)
        @test focus!(panel,:name)
        @test input_text!(panel,"Júlia")
        @test value(panel,:caption) == "Júlia"
        @test nodeid(panel,:caption) ∉ [c.id for c in Vellum.changes(panel.canvas).nodes]
        present(panel,0)
        present(other,0)

        # Navigate while a slider still owns the pointer. The late move and
        # release must never change the old slider or a control at the new point.
        x,y,w,h = bounds(panel,:red)
        @test pointer!(panel,:down,x+w-1,y+h/2)
        @test value(panel,:red) == 255
        @test selectpage!(panel,:preview)
        @test focused(panel) === :preview
        @test !pointer!(panel,:move,x,y)
        @test !pointer!(panel,:up,x,y)
        @test (value(panel,:red),value(panel,:green),value(panel,:blue)) == (255,72,113)
        @test !input_text!(panel,"hidden")
        @test_throws ArgumentError focus!(panel,:swatch)
        @test_throws ArgumentError focus!(panel,:name)
        @test key!(panel,:shift_tab) && focused(panel) === :blue
        @test key!(panel,:tab) && focused(panel) === :preview
        @test key!(panel,:tab) && focused(panel) === :green
        @test key!(panel,:home)
        @test value(panel,:swatch) == "#FF0071"
        image = present(panel,1)
        sx,sy,_,sh = bounds(panel,:swatch)
        @test image[floor(Int,sy+sh/2),floor(Int,sx+5)] == Vellum.rgbx(255,0,113,255)

        # Desktop tabs form a column; the same keys form a row after rotation.
        tab = bounds(panel,:editor)
        next = bounds(panel,:preview)
        @test tab[1] == next[1] && tab[2] < next[2]
        @test resize!(panel,(340,480))
        tab = bounds(panel,:editor)
        next = bounds(panel,:preview)
        @test tab[2] == next[2] && tab[1] < next[1]
        @test activepage(panel) === :preview && focused(panel) === :green
        @test map(key -> nodeid(panel,key),keys) == ids
        nx,ny,nw,nh = bounds(panel,:notes)
        @test !pointer!(panel,:down,nx+nw/2,ny+nh/2)
        @test !pointer!(panel,:up,0,0)
        @test activepage(panel) === :preview
        @test !pointer!(panel,:down,nx+nw/2,ny+nh/2)
        @test pointer!(panel,:up,nx+nw/2,ny+nh/2)
        @test activepage(panel) === :notes && focused(panel) === :notes
        @test focus!(panel,:marked) && key!(panel,:space)
        @test value(panel,:activity) == "false / 0"
        @test focus!(panel,:save) && key!(panel,:enter)
        @test value(panel,:activity) == "true / 1"
        @test focus!(panel,:notes)
        @test key!(panel,:home) && activepage(panel) === :editor
        @test value(panel,:name) == "Júlia"
        present(panel,2)
        count = wakes[]
        @test !selectpage!(panel,:editor)
        @test !resize!(panel,(340,480))
        @test Views.request_work!(panel.view,62) === nothing && wakes[] == count

        # Both mounts were made from the same three Page values.
        @test activepage(other) === :editor && focused(other) === nothing
        @test value(other,:name) == "" && value(other,:swatch) == "#004871"
        @test value(other,:activity) == "false / 0"
        @test Views.request_work!(other.view,62) === nothing
    finally
        close(panel)
        close(other)
    end
    @test_throws ArgumentError selectpage!(panel,:preview)
end

@testset "Page keys and color channel validation" begin
    field = TextField(:name)
    @test_throws ArgumentError Page(:p," ",field)
    @test_throws ArgumentError mount(Page(:p,"One",field),Page(:p,"Two",TextField(:another)))
    @test_throws ArgumentError mount(Page(:p,"One",field),Page(:q,"Two",field))
    @test_throws ArgumentError mount(Page(:name,"One",field))
    for invalid in (TextField(:channel),Slider(:channel,-1:255),
                    Slider(:channel,0:256),Slider(:channel,0.0:1.0:255.0))
        @test_throws ArgumentError mount(Page(:p,"RGB",invalid,ColorSwatch(:rgb,(:channel,:channel,:channel))))
    end
    @test_throws ArgumentError mount(Page(:p,"RGB",ColorSwatch(:rgb,(:missing,:missing,:missing))))
    @test_throws ArgumentError mount(Page(:p,"Text",Label(:out,(:p,),identity)))
end
