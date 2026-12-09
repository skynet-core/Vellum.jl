"""Read the embedded model separately from the trusted browser host program."""
function browser_payload(path)
    html = read(path,String)
    data = match(r"<script type=application/json id=view>(.*?)</script>"s,html)
    return Vellum.JSON.parse(only(data.captures))
end

@testset "Standalone retained browser export" begin
    panel = mount(TextField(:name),Slider(:level,0:100;value=25),
        Label(:summary,(:name,:level),(name::String,level::Int)->"$name at $level%"),
        Label(:echo,(:name,),identity),Label(:literal,(),()->"<script>"))
    mktempdir() do dir
        focus!(panel,:name)
        input_text!(panel,"Ž</script>")
        revision = Vellum.snapshot(panel.canvas)
        for target in (:canvas,:webgl2,:webgpu)
            output = joinpath(dir,string(target)*".html")
            wasm = output*".wasm"
            @test Vellum.savehtml(output,panel;target,module_path=wasm) == output
            @test read(wasm)[1:4] == [0x00,0x61,0x73,0x6d]
            payload = browser_payload(output)
            specs = payload["config"]["widgets"]
            @test payload["target"] == string(target)
            @test payload["layers"] == ["backgrounds","sliders","captions","focus"]
            @test payload["config"]["focus"] == 0
            @test first(specs)["text"] == "Ž</script>"
            @test first(specs)["dependents"] == [2,3]
            @test specs[2]["stops"] == 101 && specs[2]["index"] == 25
            @test specs[2]["strings"] === nothing
            @test specs[3]["parts"] == [0," at ",1,"%"]
            @test specs[4]["parts"] == [0]
            @test specs[5]["parts"] == ["<script>"]
            @test !occursin("Ž</script>",read(output,String))
        end
        @test Vellum.snapshot(panel.canvas) === revision
        path = joinpath(dir,"existing.html")
        write(path,"existing")
        unsupported = mount(TextField(:name),Label(:summary,(:name,),name->name=="one" ? "one" : "other"))
        try
            @test_throws ArgumentError Vellum.savehtml(path,unsupported)
            @test read(path,String) == "existing"
        finally
            close(unsupported)
        end
        @test_throws ArgumentError Vellum.savehtml(path,panel;module_path=path)
        @test_throws ArgumentError Vellum.savehtml(path,panel;target=:unsupported)
        @test read(path,String) == "existing"
    end
    close(panel)
    @test_throws ArgumentError Vellum.savehtml("closed.html",panel)
end

@testset "Mounted desktop browser snapshot" begin
    first = mount(TextField(:name;text="First"))
    second = mount(TextField(:name;text="Second"))
    focus!(first,:name)
    focus!(second,:name)
    desktop = mount_desktop(floating_window(:gallery,"First",(20,40,250,180);body=first),
                            floating_window(:scene,"Second",(80,90,250,180);body=second);size=(600,400))
    try
        mktempdir() do dir
            path = joinpath(dir,"desktop.html")
            Vellum.savehtml(path,desktop;target=:canvas,title="<Desk & Ω>")
            config = browser_payload(path)["config"]
            @test browser_payload(path)["title"] == "<Desk & Ω>"
            @test !occursin("<Desk & Ω>",read(path,String))
            @test config["consumer"] === true
            @test config["pickerOrder"] == ["gallery","scene"]
            @test [w["key"] for w in config["extraWindows"]] == ["gallery","scene"]
            @test [w["body"]["focus"] for w in config["extraWindows"]] == [0,0]
            @test [w["body"]["widgets"][1]["text"] for w in config["extraWindows"]] == ["First","Second"]
            @test config["extraWindows"][1]["y"] == desktop.windows[1].y
            demo = joinpath(dir,"demo.html")
            save_desktop(demo;target=:canvas,title="<Demo & Ω>",date="2024-02-29")
            @test browser_payload(demo)["config"]["settings"]["date"] == "2024-02-29"
            windows = browser_payload(demo)["config"]["extraWindows"]
            @test count(w -> w["key"] == "notes",windows) == 1
            @test all(key -> any(w -> w["key"] == key,windows),
                      ("frame","modals","popups","tooltips","window-options","panels","strip","text-layout","code-editor","completion"))
            custom = mount(TextField(:mine;text="Custom notes"))
            try
                customdemo = joinpath(dir,"custom-notes.html")
                save_desktop(customdemo;target=:canvas,windows=(floating_window(:notes,"My notes",(30,40,260,180);body=custom),))
                supplied = filter(w -> w["key"] == "notes",browser_payload(customdemo)["config"]["extraWindows"])
                @test length(supplied) == 1
                @test only(supplied)["title"] == "My notes"
                @test only(supplied)["body"]["widgets"][1]["text"] == "Custom notes"
            finally
                close(custom)
            end
            @test_throws ArgumentError save_desktop(demo;date="2023-02-29")
            @test browser_payload(demo)["title"] == "<Demo & Ω>"
            @test !occursin("<Demo & Ω>",read(demo,String))
        end
    finally
        close(desktop)
        close(first)
        close(second)
    end
end

@testset "Native-only label validation before export" begin
    panel = mount(TextField(:name;text="Mira"),Label(:summary,(:name,),uppercase))
    try
        @test value(panel,:summary) == "MIRA"
        focus!(panel,:name)
        key!(panel,:select_all)
        input_text!(panel,"Zoë")
        @test value(panel,:summary) == "ZOË"

        window = floating_window(:code,"Code Example",(80,80,320,220);body=panel)
        save_panel(path,wasm) = Vellum.savehtml(path,panel;module_path=wasm)
        save_demo(path,wasm) = save_desktop(path;windows=(window,),module_path=wasm)
        diagnostic = r"ArgumentError: browser label :summary .*string.*interpolation"
        desktop = mount_desktop(window)
        try
            save_window(path,wasm) = Vellum.savehtml(path,desktop;module_path=wasm)
            mktempdir() do dir
                for (name,save) in (("panel",save_panel),("demo",save_demo),("desktop",save_window))
                    path = joinpath(dir,name*".html")
                    wasm = joinpath(dir,name*".wasm")
                    @test_throws diagnostic save(path,wasm)
                    @test !ispath(path) && !ispath(wasm)

                    write(path,"existing HTML")
                    write(wasm,"existing Wasm")
                    @test_throws diagnostic save(path,wasm)
                    @test read(path,String) == "existing HTML"
                    @test read(wasm,String) == "existing Wasm"
                end
            end
        finally
            close(desktop)
        end
    finally
        close(panel)
    end
end

@testset "Portable string calls and slider formatting" begin
    slider = Slider(:level,0.0:0.25:1.0;value=0.5)
    panel = mount(slider,Label(:summary,(:level,),v->string("[",v,"]")))
    try
        slider_spec,label_spec = VellumUI.browser_widgets(panel)
        @test slider_spec.strings == ["0.0","0.25","0.5","0.75","1.0"]
        @test slider_spec.numbers == [0,0.25,0.5,0.75,1]
        @test slider_spec.index == 2
        @test label_spec.parts == ["[",0,"]"]
    finally
        close(panel)
    end
end

@testset "Native button commands fail before browser output" begin
    calls = Ref(0)
    panel = mount(Button(:import,"Import";enabled=false,command=_ -> (calls[] += 1)))
    window = floating_window(:commands,"Commands",(80,80,320,220);body=panel)
    desktop = mount_desktop(window)
    try
        diagnostic = r"ArgumentError: button :import has a Julia command.*filesystem"
        save_panel(path,wasm) = Vellum.savehtml(path,panel;module_path=wasm)
        save_demo(path,wasm) = save_desktop(path;windows=(window,),module_path=wasm)
        save_window(path,wasm) = Vellum.savehtml(path,desktop;module_path=wasm)
        mktempdir() do dir
            for (name,save) in (("panel",save_panel),("demo",save_demo),("desktop",save_window))
                path = joinpath(dir,name*".html")
                wasm = joinpath(dir,name*".wasm")
                @test_throws diagnostic save(path,wasm)
                @test !ispath(path) && !ispath(wasm)
                write(path,"existing HTML")
                write(wasm,"existing Wasm")
                @test_throws diagnostic save(path,wasm)
                @test read(path,String) == "existing HTML" && read(wasm,String) == "existing Wasm"
            end
        end
        @test calls[] == 0
    finally
        close(desktop)
        close(panel)
    end
end

@testset "Demo table key is reserved, consumer table key is allowed" begin
    spec = floating_window(:table,"My table",(10,30,180,120);body="Custom")
    mktempdir() do dir
        path = joinpath(dir,"existing.html")
        write(path,"unchanged")
        @test_throws ArgumentError save_desktop(path;target=:canvas,windows=(spec,))
        @test read(path,String) == "unchanged"
        desktop = mount_desktop(spec;size=(240,180))
        try
            Vellum.savehtml(path,desktop;target=:canvas)
            payload = browser_payload(path)
            @test only(payload["config"]["extraWindows"])["key"] == "table"
            @test payload["config"]["consumer"] === true
        finally
            close(desktop)
        end
    end
end

@testset "Desktop settings use public widget descriptions" begin
    mktempdir() do dir
        page = save_desktop(joinpath(dir,"settings.html");target=:canvas)
        spec = browser_payload(page)["config"]["settings"]
        @test spec["scale"] == Dict("min"=>85,"max"=>120,"step"=>5,"initial"=>100)
        @test spec["alignment"]["options"] == ["Left","Center","Right"]
        @test spec["alignment"]["initial"] == "Left"
        @test spec["sync"]["initial"] === true
    end
end

@testset "Custom checkbox designs retain explicit semantics hosts" begin
    panel = mount(CheckBox(:flag,"Flag");design=LiquidGlassDesign())
    try
        mktempdir() do dir
            for mode in (:canvas,:dom)
                path = joinpath(dir,"$(mode).html")
                Vellum.savehtml(path,panel;semantics=mode)
                html = read(path,String)
                @test occursin("checkbox-panel",html)
                @test occursin("\"semantics\":\"$(mode)\"",html)
            end
        end
    finally
        close(panel)
    end
end
