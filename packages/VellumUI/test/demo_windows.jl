@testset "Independent demo models and drawing" begin
    keys = Set(w.key for w in VellumUI.browser_demo_windows())
    union!(keys,Set(w.key for w in VellumUI.browser_canvas_demo_windows()))
    @test all(in(keys),("frame","modals","popups","tooltips","window-options","panels","strip",
                       "text-layout","code-editor","completion","painting","multi-touch",
                       "interactive-container","bezier-curve","drag-and-drop","band",
                       "dancing-strings","screenshot","misc-demos"))
    node = Sys.which("node")
    if !isnothing(node)
        mktempdir() do dir
            source = joinpath(dir,"demos.js")
            open(source,"w") do io
                initial=VellumUI.desktop_initial_model("",VellumUI.desktop_settings_spec("2024-02-29"))
                for (name,program) in (("state",Vellum.JSON.json(initial)),("action",VellumUI.desktop_action),
                    ("customDraw",VellumUI.desktop_demo_draw),("canvasDraw",VellumUI.desktop_canvas_demo_draw),
                    ("canvasEvent",VellumUI.desktop_canvas_demo_event))
                    println(io,"const ",name," = ",program,";")
                end
                write(io,read(joinpath(@__DIR__,"demo_models.js"),String))
            end
            @test success(`$node $source`)
        end
    end
end
