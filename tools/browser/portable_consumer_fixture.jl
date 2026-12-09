# Exercise consumer controls and dependent labels in a mounted Desktop.
using VellumUI, Vellum
kind=isempty(ARGS) ? "slider" : ARGS[1]
target=length(ARGS)>1 ? Symbol(ARGS[2]) : :canvas
if kind=="number"
    panel=mount(NumberField(:n,0:120;value=42),Button(:plus,"+1";command=Increment(:n)),Label(:status,(:n,),(n::Int)->string(n));size=(300,200))
else
    widget = kind=="buttons" ? Button(:press,"Press") : kind=="choice" ? Choice(:level,("A","B","C")) : Slider(:level,0:100;value=25)
    key=kind=="buttons" ? :press : :level
    formatter = kind=="choice" ? ((flag::Bool,value::String)->string(flag," ",value)) : ((flag::Bool,value::Int)->string(flag," ",value))
    panel=mount(CheckBox(:flag,"Flag"),widget,Label(:status,(:flag,key),formatter);size=(300,200))
end
desktop=mount_desktop(floating_window(:sample,"Sample",(100,100,300,200);body=panel);size=(600,400))
try
    mktempdir() do dir
        page=Vellum.savehtml(joinpath(dir,"consumer.html"),desktop;target)
        empty!(ARGS);push!(ARGS,page)
        include(joinpath(@__DIR__,"portable_consumer_$(kind)_replay.jl"))
    end
finally
    close(desktop);close(panel)
end
