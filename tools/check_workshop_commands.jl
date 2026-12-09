using Test

# These commands are printed verbatim in packages/README.md and README.md.
const WORKSHOP_SETUP = "using Pkg; Pkg.develop(path=pwd()); local_packages = [Pkg.PackageSpec(path=dir) for dir in readdir(\"packages\"; join=true) if isfile(joinpath(dir, \"Project.toml\"))]; Pkg.develop(local_packages); Pkg.add([\"HarfBuzz_jll\", \"JSON\"])"
const NOTEBOOK_SETUP = "using Pkg; Pkg.add(\"IJulia\"); using IJulia; IJulia.installkernel(\"Vellum examples\", \"--project=@vellum-examples\")"
const WORKSHOP_OUTPUTS = Dict(
    "candlesticks" => ("candlesticks.html","candlesticks.wasm"),
    "surface_plot" => ("surface-plot.html","surface-plot.wasm"),
    "touch_controls" => ("touch-controls.html","touch-controls.wasm"),
    "ui_demo" => ("panel.png","ui-demo.html","ui-demo.wasm","floating-windows/desktop.html","table/stations.html"),
    "signal_desk" => ("signal-desk.html","signal-desk.wasm"),
    "glass_market" => ("glass-market.html","glass-market.wasm"),
    "liquid_glass" => ("liquid-glass.html","liquid-glass.wasm"),
    "glass_controls" => ("glass-controls.html","glass-controls.wasm"),
    "mesh_print" => ("phone-stand.obj","phone-stand.stl","phone-stand.png"),
    "mesh_paint" => ("crystal.glb","crystal.png"),
    "mesh_interchange" => ("markers.gltf","markers.glb","markers.png"),
)

"""Run the published setup and each script in a fresh named environment and isolated load path."""
function check_workshop_commands()
    root = dirname(@__DIR__)
    readme = read(joinpath(root,"README.md"),String)
    guide = read(joinpath(root,"packages","README.md"),String)
    @test occursin(WORKSHOP_SETUP,guide)
    mktempdir() do scratch
        depot = mkpath(joinpath(scratch,"depot"))
        environment = mkpath(joinpath(depot,"environments","vellum-examples"))
        write(joinpath(environment,"Project.toml"),"[deps]\n")
        separator = Sys.iswindows() ? ';' : ':'
        depots = join([depot; DEPOT_PATH],separator)
        env = ["JULIA_DEPOT_PATH"=>depots,"JULIA_LOAD_PATH"=>join(("@","@stdlib"),separator),
               "JULIA_PKG_PRECOMPILE_AUTO"=>"0","VELLUM_TUTORIAL_HOST"=>"browser",
               "VELLUM_TUTORIAL_RENDERER"=>"webgl2"]
        setup = Cmd(`$(Base.julia_cmd()) --startup-file=no --project=@vellum-examples -e $WORKSHOP_SETUP`;dir=root)
        run(addenv(setup,env...))
        for (name,outputs) in sort!(collect(WORKSHOP_OUTPUTS);by=first)
            @testset "$name published command" begin
                command = "julia --project=@vellum-examples tutorials/$name.jl"
                @test occursin(command,readme)
                out = mkpath(joinpath(scratch,name))
                source = joinpath(root,"tutorials",name*".jl")
                run(addenv(Cmd(`$(Base.julia_cmd()) --startup-file=no --project=@vellum-examples $source`;dir=out),env...,"VELLUM_TUTORIAL_OUTPUT"=>out))
                for file in outputs
                    @test isfile(joinpath(out,file)) && filesize(joinpath(out,file)) > 0
                end
            end
        end
        @test occursin(NOTEBOOK_SETUP,guide)
        jupyter = mkpath(joinpath(scratch,"jupyter"))
        kernel = Cmd(`$(Base.julia_cmd()) --startup-file=no --project=@vellum-examples -e $NOTEBOOK_SETUP`;dir=root)
        run(addenv(kernel,env...,"JUPYTER_DATA_DIR"=>jupyter,"IJULIA_NODEFAULTKERNEL"=>"1"))
        kernel_files = String[]
        for (dir,_,files) in walkdir(jupyter), file in files
            file == "kernel.json" && push!(kernel_files,joinpath(dir,file))
        end
        @test any(path -> occursin("--project=@vellum-examples",read(path,String)),kernel_files)
        @test occursin("julia --project=. tutorials/route.jl",readme)
        out = mkpath(joinpath(scratch,"route"))
        source = joinpath(root,"tutorials","route.jl")
        run(addenv(Cmd(`$(Base.julia_cmd()) --startup-file=no --project=$root $source`;dir=out),env...,"VELLUM_TUTORIAL_OUTPUT"=>out))
        @test isfile(joinpath(out,"route.png")) && filesize(joinpath(out,"route.png")) > 0
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    @testset "Published workshop commands" check_workshop_commands()
end
