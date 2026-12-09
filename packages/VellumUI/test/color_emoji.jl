@testset "Retained native color emoji" begin
    panel = mount(Label(:icons,"💻 🌙 ☀️ 🔧 🗄️"),Label(:mixed,"Settings ☀️ and 🌙");size=(600,150))
    try
        frame = Vellum.snapshot(panel.canvas)
        image = Vellum.rasterize(frame)
        pixels = image.data
        @test any(i -> max(pixels[i],pixels[i+1],pixels[i+2])-min(pixels[i],pixels[i+1],pixels[i+2]) > 35,1:4:length(pixels)-3)
        @test value(panel,:icons) == "💻 🌙 ☀️ 🔧 🗄️"
        @test Vellum.snapshot(panel.canvas) === frame
    finally
        close(panel)
    end
    @test_throws ArgumentError mount(Label(:unsupported,"\U0010ffff"))
end

@testset "Color emoji resources are lazy and retry after rollback" begin
    panel = mount(Button(:button,"Ordinary text"))
    owner = panel.text_font
    try
        @test isempty(owner.emoji_references)
        @test_throws ErrorException Vellum.transaction!(panel.canvas) do edit
            Vellum.with_state(edit;font=panel.font,font_size=16,fill=Vellum.Solid(0,0,0)) do group
                VellumUI.capture_ui_text!(group,"💻",(0,20),owner;size=16)
            end
            error("rollback")
        end
        collision = Vellum.transaction!(panel.canvas) do edit
            Vellum.resource!(edit,Vellum.Image(1,1))
        end
        @test set_caption!(panel,:button,"💻")
        refs = only(values(owner.emoji_references))
        @test length(refs) == 1
        retained = refs["computer"]
        @test retained != collision
        @test any(record -> record.reference == retained,Vellum.snapshot(panel.canvas).resources)
        @test set_caption!(panel,:button,"💻 again")
        @test refs["computer"] == retained
        @test length(refs) == 1
    finally
        close(panel)
    end
    @test isempty(owner.emoji_references)
end

@testset "Color emoji editing uses matching caret geometry" begin
    panel = mount(TextField(:text;text="a☀️b"))
    try
        @test focus!(panel,:text)
        @test key!(panel,:left)
        @test input_text!(panel,"🌙")
        @test value(panel,:text) == "a☀️🌙b"
        @test key!(panel,:shift_left)
        @test selected_text(panel,:text) == "🌙"
        @test key!(panel,:backspace)
        @test value(panel,:text) == "a☀️b"
    finally
        close(panel)
    end
end
