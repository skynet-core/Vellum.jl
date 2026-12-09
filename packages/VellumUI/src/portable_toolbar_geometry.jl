# The painter culls using the incoming size before proportional scaling and
# offset are applied. Reserve enough space for both that test and final ink.
@inline function toolbar_row(scale::Float64,incoming::Float64,proportional::Float64,offset::Float64,points::Float64)
    size=incoming*proportional
    shift=incoming*offset+points
    pad=3.0*scale
    max(28.0*scale, 2.0*incoming-0.7*size,
        1.3*size+2.0*pad-2.0*shift,
        1.3*size+2.0*pad+2.0*shift,
        2.0*pad+2.0*abs(points))
end
@inline toolbar_baseline(y::Float64,row::Float64,size::Float64,fit::Float64)=y+(row+0.7*size*fit)/2.0
