using Test
include(joinpath(@__DIR__,"..","src","browser_wire.jl"))
include(joinpath(@__DIR__,"..","src","portable_properties.jl"))
include(joinpath(@__DIR__,"..","src","portable_gallery_date.jl"))
@testset "portable calendar month lengths" begin
    D=PortableGalleryDate
    @test D.monthdays(Int32(2024),Int32(2))==29
    @test D.monthdays(Int32(1900),Int32(2))==28
    @test D.monthdays(Int32(2000),Int32(2))==29
    @test D.monthdays(Int32(2023),Int32(2))==28
    @test [D.monthdays(Int32(2024),Int32(m)) for m in 1:12] == [31,29,31,30,31,30,31,31,30,31,30,31]
end
