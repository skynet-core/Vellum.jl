using Test, VellumUI

@testset "Floating window focus after chrome migration" begin
    for demo in (false,true)
        driver=VellumUI.desktop_browser_runtime(;portable_demos=demo).driver
        @test occursin("Module.wmCreate",driver)
        @test occursin("host.canvas.focus",driver)
        @test !occursin(".parts.title.focus",driver)
        @test !occursin("button.dataset.part=part",driver)
    end
end
