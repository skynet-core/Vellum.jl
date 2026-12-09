"""Run the exact retained Julia example shown in About on a real native host."""
function check_about_example(platform)
    source = "using VellumUI\npanel = mount(\n    Label(:message, \"Hello\"))\nrun_window(panel)\nclose(panel)"
    presented = Ref(0)
    function inspect(window,panel,image)
        @test VellumUI.value(panel,:message) == "Hello"
        @test (image.width,image.height) == (320,180)
        presented[] += 1
        Vellum.GLHost.request_close!(window)
    end
    sandbox = Module(:AboutExample)
    Core.eval(sandbox,:(const inspect = $inspect))
    controlled = replace(source,"run_window(panel)" => "run_window(panel; platform=:$(platform), before_swap=inspect)")
    Base.include_string(sandbox,controlled,"About example")
    @test presented[] > 0
end
