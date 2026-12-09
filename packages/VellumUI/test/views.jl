@testset "Reusable views" begin
    function greeting(name)
        View(name) do key
            (TextField(key(:name);text="Ada"),
             Label(key(:message),(key(:name),), x -> string("Hello ",x)),
             View(key,:nested) do child
                 CheckBox(child(:enabled),"Enabled")
             end)
        end
    end
    a, b = greeting(:a), greeting(:b)
    @test viewkey(a,:nested,:enabled) != viewkey(b,:nested,:enabled)
    @test viewkey(a,Symbol("nested:enabled")) != viewkey(a,:nested,:enabled)
    @test_throws ArgumentError View(:bad) do key
        (42,)
    end
    @test_throws ArgumentError View(:empty) do key
        ()
    end
    panel = mount(a,b,Label(:flat,"Flat"))
    other = mount(a)
    try
        @test value(panel,viewkey(a,:message)) == "Hello Ada"
        focus!(panel,viewkey(a,:name))
        input_text!(panel,"X")
        @test value(panel,viewkey(a,:message)) == "Hello AdaX"
        @test value(panel,viewkey(b,:message)) == "Hello Ada"
        @test value(other,viewkey(a,:message)) == "Hello Ada"
        @test_throws ArgumentError mount(a,a)
        mktempdir() do dir
            path = joinpath(dir,"view.html")
            Vellum.savehtml(path,panel;target=:canvas)
            @test isfile(path)
        end
    finally
        close(panel)
        close(other)
    end
    workspace = mount(Page(:first,"First",a;captions=NamedTuple{(viewkey(a,:name),)}(("Name",))), Page(:second,"Second",b))
    try
        @test value(workspace,viewkey(a,:message)) == "Hello Ada"
        @test workspace.pages.pages[1].captions == ["Name", "Message", ""]
        specs = VellumUI.browser_widgets(workspace)
        serialized = VellumUI.browser_workspace(workspace)
        expanded, layout = VellumUI.scoped_workspace_captions(specs,serialized)
        @test expanded[1:length(specs)] == specs
        @test layout.pages[1].captions == ["", "Name", "", "Message", ""]
        @test [w.text for w in expanded[length(specs)+1:end] if w.kind == "label"][1:2] == ["Name", "Message"]
        @test length(layout.owner) == length(expanded) == length(layout.slot)
        @test layout.active == serialized.active
        @test selectpage!(workspace,:second)
        _, second_layout = VellumUI.scoped_workspace_captions(specs,VellumUI.browser_workspace(workspace))
        @test second_layout.active == 1
        @test value(workspace,viewkey(b,:message)) == "Hello Ada"
    finally
        close(workspace)
    end
end
