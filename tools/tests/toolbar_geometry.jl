using Test
include(joinpath(@__DIR__,"..","..","packages","VellumUI","src","portable_toolbar_geometry.jl"))

@testset "toolbar pre- and post-font bounds" begin
    for proportional in (0.1,0.25,1.0,2.0), offset in (-2.0,-0.5,0.0,0.5,2.0), points in (-10.0,0.0,10.0), fit in (0.0,0.25,1.0)
        incoming=13.0
        row=toolbar_row(1.0,incoming,proportional,offset,points)
        baseline=toolbar_baseline(0.0,row,incoming*proportional,fit)
        final=baseline+incoming*fit*offset+points
        @test baseline >= incoming*fit
        @test final-incoming*proportional*fit >= -1e-10
        @test final+0.3*incoming*proportional*fit <= row+1e-10
    end
end
