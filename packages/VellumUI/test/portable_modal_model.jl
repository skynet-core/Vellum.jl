using Test
include(joinpath(@__DIR__, "..", "src", "portable_modal_model.jl"))
@testset "Modal transitions" begin
    i(x)=Int32(x)
@test modal_transition(i(1),i(0),i(0),i(0),i(3)) == (i(2),i(1),i(0),i(0))
@test modal_transition(i(2),i(1),i(0),i(0),i(0)) == (i(1),i(0),i(0),i(0))
@test modal_transition(i(1),i(0),i(1),i(0),i(0)) == (i(1),i(0),i(0),i(0))
@test modal_transition(i(2),i(0),i(0),i(0),i(4)) == (i(3),i(0),i(0),i(0))
@test modal_transition(i(3),i(0),i(0),i(0),i(0)) == (i(3),i(0),i(0),i(0))
@test modal_transition(i(1),i(0),i(1),i(0),i(7)) == (i(1),i(0),i(0),i(1))
end
