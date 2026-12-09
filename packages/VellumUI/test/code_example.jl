using Test, VellumUI
import Vellum
@testset "Code Example retained model" begin
    a, b = code_example(), code_example()
    try
        @test value(a,:message) == "Arthur is 42" == value(b,:message)
        @test value(a,:line1) == "using VellumUI # offline example"
        focus!(a,:name); key!(a,:select_all); input_text!(a,"Mira")
        @test value(a,:message) == "Mira is 42"
        @test value(b,:message) == "Arthur is 42"
        activate!(a,:plus)
        @test value(a,:message) == "Mira is 43"
        focus!(a,:age); key!(a,:select_all); input_text!(a,"999")
        @test value(a,:age) == 120
        key!(a,:undo)
        @test value(a,:age) == 43
        key!(a,:redo)
        @test value(a,:age) == 120
        @test value(a,:state) == "name = Mira; age = 120"
        activate!(a,:plus)
        @test value(a,:age) == 120
        key!(a,:select_all); input_text!(a,"0")
        @test value(a,:age) == 0
        @test !input_text!(a,"٣")
        x,y,w,h = bounds(a,:age)
        pointer!(a,:down,x+2,y+h/2); pointer!(a,:move,x+10,y+h/2); pointer!(a,:up,x+10,y+h/2)
        @test value(a,:age) == 60
        x,y,w,h = bounds(a,:theme)
        pointer!(a,:down,x+w/2,y+h/2); pointer!(a,:up,x+w/2,y+h/2)
        @test value(a,:line1) == "using VellumUI # offline example"
        @test value(b,:line1) == "using VellumUI # offline example"
        d = mount_desktop(floating_window(:code,"Code Example",(20,20,400,500);body=a);size=(700,600))
        try
            focus!(a,:name)
            pointer!(d,:down,10,10); pointer!(d,:up,10,10)
            pointer!(d,:down,10,10); pointer!(d,:up,10,10)
            @test focused(a) == :name
            @test value(a,:message) == "Mira is 60"
        finally
            close(d)
        end
    finally
        close(a); close(b)
    end
end
@testset "Number field validation and atomic increment" begin
    @test_throws ArgumentError NumberField(:n,-1:10)
    if Sys.WORD_SIZE == 64
        @test_throws ArgumentError NumberField(:n,0:9_007_199_254_740_992)
    end
    @test_throws ArgumentError mount(Slider(:x,0:3),Reveal(:bad,:x,"bad"))
    p = mount(NumberField(:n,0:120;value=42),Button(:plus,"+1";command=Increment(:n)),
              Label(:result,(:n,),x -> x>42 ? error("rejected") : string(x)))
    try
        before = Vellum.snapshot(p)
        @test_throws ErrorException activate!(p,:plus)
        @test value(p,:n) == 42 && value(p,:plus) == 0 && Vellum.snapshot(p) === before
    finally
        close(p)
    end
end
@testset "Numeric drafts and nearest-even drag" begin
    p = mount(NumberField(:odd,0:5;value=0),NumberField(:range,10:20;value=15),Label(:out,"output"))
    try
        x,y,w,h = bounds(p,:odd)
        pointer!(p,:down,x+10,y+h/2); pointer!(p,:up,x+10,y+h/2)
        @test value(p,:odd) == 2
        focus!(p,:range); key!(p,:select_all); input_text!(p,"1")
        @test value(p,:range) == 10
        @test p.editors[:range].mark.text == "1"
        @test_throws ArgumentError focus!(p,:out)
        @test p.editors[:range].mark.text == "1"
        focus!(p,:odd)
        @test p.editors[:range].mark.text == "10"
    finally
        close(p)
    end
end

@testset "Retained code theme" begin
    p, other = code_example(), code_example()
    try
        @test code_theme_palette(p,:code_theme) == :light
        @test_throws ArgumentError focus!(p,:code_theme)
        x,y,w,h = bounds(p,:theme)
        pointer!(p,:down,x+w/2,y+h/2); pointer!(p,:up,x+w/2,y+h/2)
        before = Vellum.rasterize(Vellum.snapshot(p))
        ids = copy(p.ids)
        x,y,w,h = bounds(p,:code_theme)
        pointer!(p,:down,x+3w/4,y+h/10); pointer!(p,:up,x+3w/4,y+h/10)
        @test code_theme_palette(p,:code_theme) == :dark
        @test code_theme_palette(other,:code_theme) == :light
        @test value(p,:line2) == "n = TextField(:name; text=\"Arthur\")"
        @test p.ids == ids
        after = Vellum.rasterize(Vellum.snapshot(p))
        @test before.data != after.data
        desktop = mount_desktop(floating_window(:code,"Code Example",(20,40,400,500);body=p);size=(700,600))
        try
            pointer!(desktop,:down,10,10); pointer!(desktop,:up,10,10)
            pointer!(desktop,:down,10,10); pointer!(desktop,:up,10,10)
            @test code_theme_palette(p,:code_theme) == :dark
            @test value(p,:line1) == "using VellumUI # offline example"
            focus!(p,:code_theme)
            VellumUI.activate!(p,p.widgets[p.rows[:theme]])
            @test focused(p) === nothing
            @test code_theme_palette(p,:code_theme) == :dark
            @test_throws ArgumentError focus!(p,:code_theme)
            VellumUI.activate!(p,p.widgets[p.rows[:theme]])
            @test code_theme_palette(p,:code_theme) == :dark
        finally
            close(desktop)
        end
    finally
        close(p); close(other)
    end
end

@testset "Covered conditional choice does not regain hidden focus" begin
    p = code_example()
    q = mount(TextField(:other;text="Other"))
    x,y,w,h = bounds(p,:theme)
    pointer!(p,:down,x+w/2,y+h/2); pointer!(p,:up,x+w/2,y+h/2)
    focus!(p,:code_theme)
    d = mount_desktop(floating_window(:p,"Code",(20,40,400,500);body=p),
                      floating_window(:q,"Other",(440,40,180,100);body=q);size=(700,600))
    try
        pointer!(d,:down,100,50); pointer!(d,:up,100,50)
        focus!(p,:code_theme)
        pointer!(d,:down,500,50); pointer!(d,:up,500,50)
        @test focused(p) === nothing
        VellumUI.activate!(p,p.widgets[p.rows[:theme]])
        pointer!(d,:down,100,50); pointer!(d,:up,100,50)
        @test focused(p) === nothing
        @test code_theme_palette(p,:code_theme) == :light
    finally
        close(d); close(p); close(q)
    end
end

@testset "Number field pointer caret respects row origin" begin
    for origin in (0.05,0.35)
        p = mount(NumberField(:number,0:9999;value=123);
                  size=(400,100),layout=BoxLayout(:number=>(origin,0.1,0.55,0.7)))
        try
            x,y,w,h = bounds(p,:number)
            click(px) = (pointer!(p,:down,px,y+h/2); pointer!(p,:up,px,y+h/2))
            click(x+20+10+9)
            @test input_text!(p,"9")
            @test value(p,:number) == 1923
            key!(p,:select_all); input_text!(p,"123")
            click(x+20+10+18)
            @test input_text!(p,"9")
            @test value(p,:number) == 1293
            key!(p,:select_all); input_text!(p,"123")
            click(x+w-4)
            @test input_text!(p,"9")
            @test value(p,:number) == 1239
        finally
            close(p)
        end
    end
end

@testset "CodeLine visibility forms" begin
    p = mount(CheckBox(:show,"Show"), Choice(:palette,("Light","Dark")),
              CodeLine(:always,:palette,"using VellumUI"),
              CodeLine(:conditional,:show,:palette,"using VellumUI"))
    try
        @test value(p,:always) == "using VellumUI"
        @test value(p,:conditional) == ""
        VellumUI.activate!(p,p.widgets[p.rows[:show]])
        @test value(p,:conditional) == "using VellumUI"
        VellumUI.activate!(p,p.widgets[p.rows[:show]])
        @test value(p,:conditional) == ""
        @test value(p,:always) == "using VellumUI"
    finally
        close(p)
    end
end

@testset "CodeLine token classes" begin
    line = CodeLine(:source,:palette,"using TextField(1, \"#text\") # note")
    @test Set(last.(line.tokens)) ⊇ Set((:comment,:call,:keyword,:number,:string,:punctuation))
    @test any(t -> t == ("\"#text\""=>:string),line.tokens)
    @test any(t -> t == ("# note"=>:comment),line.tokens)
    @test any(t -> t == ("custom_call"=>:call),CodeLine(:custom,:palette,"custom_call (1)").tokens)
    p = mount(Choice(:theme,("Light","Dark")),CodeLine(:line,:theme,"sqrt(√2)"))
    close(p)
end

@testset "Editable independent CodeTheme palettes" begin
    p = mount(CheckBox(:show,"Theme"),CodeTheme(:theme;visible=:show),
              CodeLine(:source,:theme,"using TextField(1, \"x\") # note"))
    kinds = (:comment,:call,:keyword,:number,:string,:punctuation)
    try
        original = [code_theme_color(p,:theme,k) for k in kinds]
        @test_throws ArgumentError focus!(p,:theme)
        VellumUI.activate!(p,p.widgets[p.rows[:show]])
        for (i,k) in enumerate(kinds)
            @test set_code_color!(p,:theme,k,0x102030+i)
        end
        @test [code_theme_color(p,:theme,k) for k in kinds] == [0x102030+i for i in 1:6]
        select_code_palette!(p,:theme,:dark)
        dark = [code_theme_color(p,:theme,k) for k in kinds]
        set_code_color!(p,:theme,:keyword,0xabcdef)
        select_code_palette!(p,:theme,:light)
        @test code_theme_color(p,:theme,:keyword) == 0x102033
        @test reset_code_theme!(p,:theme)
        @test [code_theme_color(p,:theme,k) for k in kinds] == original
        select_code_palette!(p,:theme,:dark)
        @test code_theme_color(p,:theme,:keyword) == 0xabcdef
        reset_code_theme!(p,:theme)
        @test [code_theme_color(p,:theme,k) for k in kinds] == dark
        @test_throws ArgumentError set_code_color!(p,:theme,:unknown,0)
        @test_throws ArgumentError set_code_color!(p,:theme,:call,0x1000000)
        select_code_token!(p,:theme,:call)
        @test code_theme_token(p,:theme) == :call
        focus!(p,:theme)
        key!(p,:down); key!(p,:right)
        @test code_theme_token(p,:theme) == :keyword
        x,y,w,h = bounds(p,:theme)
        old = code_theme_color(p,:theme,:keyword)
        pointer!(p,:down,x+w*0.95,y+h*0.5); pointer!(p,:up,x+w*0.95,y+h*0.5)
        @test code_theme_color(p,:theme,:keyword) == old
        pointer!(p,:down,x+w*0.4,y+h*0.5); pointer!(p,:move,x+w*0.8,y+h*0.1); pointer!(p,:up,x+w*0.8,y+h*0.1)
        @test code_theme_palette(p,:theme) == :dark
        @test code_theme_token(p,:theme) == :keyword
        VellumUI.activate!(p,p.widgets[p.rows[:show]])
        @test value(p,:source) == "using TextField(1, \"x\") # note"
        @test code_theme_token(p,:theme) == :keyword
    finally
        close(p)
    end
end

@testset "Bundled panel font fallbacks" begin
    @test VellumUI.default_font().family == "Ubuntu Light"
    p = mount(Label(:plain,"Label"),Label(:arrow,"Reverse ↓"),Label(:icon,"\ue624"),Label(:emoji,"💻"))
    try
        @test length(p.text_font.fallbacks) == 4
        @test all(key -> !isempty(value(p,key)),(:plain,:arrow,:icon,:emoji))
        @test !isempty(Vellum.snapshot(p).resources)
        desktop = mount_desktop(floating_window(:panel,"Panel",(10,30,300,200);body=p);size=(400,300))
        try
            @test Vellum.snapshot(desktop) isa Vellum.Frame
        finally
            close(desktop)
        end
    finally
        close(p)
    end
end

@testset "Default and custom monospace fonts" begin
    p = code_example()
    try
        body = VellumUI.panel_font!(p.text_font)
        code = VellumUI.panel_mono_font!(p.text_font)
        width(font,text) = VellumUI.caret_position(VellumUI.field_layout(text,font),4)
        @test body.typeface !== code.typeface
        @test width(code,"iiii") ≈ width(code,"WWWW")
        @test width(body,"iiii") < width(body,"WWWW")
        @test value(p,:line1) == "using VellumUI # offline example"
        @test VellumUI.desktop_drawing().alternate_font.family == "Hack"
    finally
        close(p)
    end
    custom = Vellum.FontData("Custom",read(joinpath(pkgdir(Vellum),"test","fixtures","LiberationSans-Regular.ttf")))
    p = mount(Choice(:theme,("Light","Dark")),CodeLine(:line,:theme,"custom()");font=custom)
    try
        @test VellumUI.panel_mono_font!(p.text_font) === VellumUI.panel_font!(p.text_font)
        @test VellumUI.desktop_drawing(;font=custom).alternate_font.data.bytes == custom.data.bytes
    finally
        close(p)
    end
end
