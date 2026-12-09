using Test
module BrowserWire end
module PortableWindowManager end
module PortableToolbar end
module PortableSettings
module P end
end
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_panels.jl"))
@testset "Panels window margins" begin
    bounds=PortablePanels.panel_bounds
    @test bounds(100.,50.,300.,300.,30.,10.,10.,10.,0.)==(110.,90.,280.,150.)
    @test bounds(100.,50.,300.,300.,30.,20.,30.,15.,12.)==(120.,95.,250.,133.)
    @test bounds(0.,0.,20.,40.,20.,30.,30.,30.,30.)==(30.,50.,0.,0.)
end
@testset "Desktop content starts below the measured toolbar" begin
    @test PortablePanels.window_inset(1000.,600.,14.,48.,1.) == 48.
    @test PortablePanels.window_inset(300.,600.,14.,56.,1.) == 160.
    @test PortablePanels.window_inset(300.,180.,14.,76.,1.) == 96.
end
