@testset "Mounted font reuse and detached frame replay" begin
    field = TextField(:field;text="aβ")
    font = VellumUI.default_font()
    panel = mount(field,Label(:echo,(:field,),identity);font)
    try
        focus!(panel,:field)
        key!(panel,:left)
        key!(panel,:right)
        # A warm caret repaint should fit well below one new copy of this TTF.
        @test (@allocated key!(panel,:left)) < length(font.data)
        creates = Vellum._hbUsage().creates
        @test input_text!(panel,"Ω")
        @test Vellum._hbUsage().creates == creates
        frame = Vellum.snapshot(panel.canvas)
        pixels = Vellum.rasterize(frame;target=:cpu).data
        close(panel)
        @test isnothing(panel.text_font.parsed)
        @test Vellum.rasterize(frame;target=:cpu).data == pixels
    finally
        close(panel)
    end
end

@testset "Grapheme selection, replacement and bounded history" begin
    original = "Ae\u0301 אבגZ"
    p = mount(TextField(:field;text=original),TextField(:other),
              Label(:echo,(:field,),s->s=="reject" ? error("rejected") : s))
    try
        focus!(p,:field)
        @test selection(p,:field) == (anchor=7,caret=7)
        @test selected_text(p,:field) == ""
        before = Vellum.snapshot(p.canvas)
        @test key!(p,:home) && key!(p,:right) && key!(p,:shift_right)
        @test selection(p,:field) == (anchor=1,caret=2)
        @test selected_text(p,:field) == "e\u0301"
        @test Vellum.snapshot(p.canvas).nodes[3] === before.nodes[3]
        @test Set(c.id for c in Vellum.changes(p.canvas).nodes) == Set([nodeid(p,:field)])
        @test input_text!(p,"É") && value(p,:echo) == "AÉ אבגZ"
        @test selection(p,:field) == (anchor=2,caret=2)
        @test key!(p,:undo) && value(p,:field) == original
        @test selected_text(p,:field) == "e\u0301"
        @test key!(p,:redo) && value(p,:field) == "AÉ אבגZ"
        @test key!(p,:end) && key!(p,:shift_left) && key!(p,:shift_left)
        @test selected_text(p,:field) == "גZ"
        @test selection(p,:field) == (anchor=7,caret=5)
        @test key!(p,:delete) && value(p,:echo) == "AÉ אב"
        @test key!(p,:undo) && selected_text(p,:field) == "גZ"
        @test key!(p,:backspace) && !key!(p,:redo)
        @test key!(p,:select_all)
        mark = selection(p,:field)
        revision = Vellum.snapshot(p.canvas)
        @test_throws ErrorException input_text!(p,"reject")
        @test revision === Vellum.snapshot(p.canvas) && selection(p,:field) == mark
        @test input_text!(p,"e") && input_text!(p,"\u0301")
        @test selection(p,:field) == (anchor=1,caret=1)
        @test key!(p,:backspace) && isempty(value(p,:echo))
        @test !key!(p,:delete) && !key!(p,:backspace) && !key!(p,:left) && !key!(p,:right)
        @test key!(p,:undo) && key!(p,:home) && key!(p,:delete)
        @test value(p,:field) == ""
        @test !key!(p,:redo)
        focus!(p,:other)
        @test !key!(p,:undo)
        @test input_text!(p,"hi")
        @test key!(p,:shift_home) && selected_text(p,:other)=="hi"
        focus!(p,:field)
        @test key!(p,:undo) && value(p,:field)=="e\u0301"
    finally
        close(p)
    end
end

@testset "Retained field pixels, pointer selection and exported offsets" begin
    p = mount(TextField(:name;text="ab ffi אבג"),Label(:echo,(:name,),identity);size=(240,120))
    try
        focus!(p,:name)
        before = Vellum.snapshot(p.canvas)
        image() = Vellum.rasterize(Vellum.snapshot(p.canvas)).data
        baseline = image()
        @test key!(p,:shift_home)
        @test selected_text(p,:name)==value(p,:name) && image()!=baseline
        @test Vellum.snapshot(p.canvas).nodes[2] === before.nodes[2]
        layout = p.editors[:name].layout
        @test layout.edges[8][1] > layout.edges[8][2] # Hebrew glyphs advance to the left logically.
        @test all(i -> abs(layout.edges[i][1]-layout.edges[i][2])>0, 4:6) # Ligature caret stops.
        x,y,w,h = bounds(p,:name)
        @test pointer!(p,:down,x+1,y+h/2)
        @test selection(p,:name) == (anchor=0,caret=0)
        @test pointer!(p,:move,x+w+20,y+h+20)
        @test !isempty(selected_text(p,:name))
        @test !pointer!(p,:cancel,0,0) && !pointer!(p,:move,0,0)
        @test key!(p,:select_all) && input_text!(p,"e\u0301 ab")
        @test key!(p,:shift_home)
        mktempdir() do dir
            output = joinpath(dir,"selected.html")
            Vellum.savehtml(output,p)
            spec = first(browser_payload(output)["config"]["widgets"])
            @test (spec["anchor"],spec["caret"]) == (5,0)
        end
        @test !key!(p,:shift_home)
    finally
        close(p)
    end
end
