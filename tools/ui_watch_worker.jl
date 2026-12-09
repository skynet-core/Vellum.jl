# A long-lived Revise worker; the controller restarts it for definitions that
# cannot be safely replaced in place (notably types and generated constants).
using Revise
using Vellum, VellumUI
include(joinpath(@__DIR__,"..","public","playground","render.jl"))
root = normpath(joinpath(@__DIR__,".."))
target = Symbol(ARGS[1])
output = ARGS[2]
println("__VELLUM_READY__ ",getpid())
flush(stdout)
for request in eachline(stdin)
    request == "render" || continue
    try
        Revise.revise(;throw=true)
    catch err
        showerror(stderr,err,catch_backtrace()); println(stderr)
        println("__VELLUM_DONE__ restart")
        flush(stdout)
        continue
    end
    try
        source = read(joinpath(root,"tutorials","ui_demo.jl"),String)
        page = Base.invokelatest(render_buffer,source,target)
        open(output,"w") do io
            write(io,page)
        end
        println("__VELLUM_DONE__ ok")
    catch err
        showerror(stderr,err,catch_backtrace()); println(stderr)
        println("__VELLUM_DONE__ error")
    end
    flush(stdout)
end
