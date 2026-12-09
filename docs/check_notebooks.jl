using Base64, Pkg, SHA, Test
import JSON
include("tutorials.jl")
include("lesson_edits.jl")

"""
    check_literate_sources(root, scratch, names)

Regenerate the named lessons under `scratch` and compare their Markdown and notebook cells with the checkout.
"""
function check_literate_sources(root, scratch, names)
    generated = joinpath(scratch, "literate")
    sources = mkpath(joinpath(generated, "tutorials"))
    mkpath(joinpath(generated, "docs", "src"))
    for name in names
        cp(joinpath(root, "tutorials", name * ".jl"), joinpath(sources, name * ".jl"))
    end
    generate_tutorial(generated)
    for name in names
        @testset "$name sources" begin
            markdown = joinpath("docs", "src", name * ".md")
            @test read(joinpath(generated, markdown), String) == read(joinpath(root, markdown), String)
            notebook = joinpath("tutorials", name * ".ipynb")
            authored_cells = map((generated, root)) do tree
                [(c["cell_type"], join(c["source"])) for c in JSON.parsefile(joinpath(tree, notebook))["cells"]]
            end
            @test first(authored_cells) == last(authored_cells)
        end
    end
end

"""
    lesson_kernel(directory, consumer)

Write a temporary kernel specification for the Julia project at `consumer` and return the kernel name.
"""
function lesson_kernel(directory, consumer; name="vellum-qualification")
    path = mkpath(joinpath(directory,"kernels",name))
    argv = [Base.julia_cmd().exec; "--startup-file=no"; "--project=$consumer"; "--color=yes"; "-i"; "-e";
            "import IJulia; IJulia.run_kernel()"; "{connection_file}"]
    write(joinpath(path,"kernel.json"),JSON.json((;argv,display_name="Vellum qualification",language="julia")))
    return name
end

"""
    execute_lesson(client, kernel, file, environment)

Execute the temporary notebook in a fresh kernel, verify its cell counts and return its displayed MIME data.
"""
function execute_lesson(client, kernel, file, environment)
    directory = dirname(file)
    cmd = Cmd(`$client --inplace --kernel_name=$kernel --startup_timeout=180 --timeout=300 $file`;dir=directory)
    run(addenv(cmd,environment...,"VELLUM_TUTORIAL_OUTPUT"=>directory))
    cells = filter(c->c["cell_type"]=="code",JSON.parsefile(file)["cells"])
    @test !isempty(cells)
    @test [c["execution_count"] for c in cells] == collect(1:length(cells))
    outputs = [o for c in cells for o in c["outputs"]]
    @test all(o->o["output_type"]!="error",outputs)
    return [o["data"] for o in outputs if haskey(o,"data")]
end

"""
    lesson_outputs(directory)

Return SHA-256 digests of the lesson's exported previews, programs and mesh files.
"""
function lesson_outputs(directory)
    return Dict(file=>open(sha256,joinpath(directory,file)) for file in readdir(directory)
                if last(splitext(file)) in (".png",".wasm",".html",".gltf",".glb",".obj",".mtl",".stl"))
end

"""
    check_lesson(client, kernel, environment, consumer, root, scratch, name; edited=false)

Run a lesson as a script and in a fresh notebook kernel. Compare their saved and inline output, then return the file digests.
With `edited=true`, apply the same parameter edit independently to the script and the notebook code cell.
"""
function check_lesson(client,kernel,environment,consumer,root,scratch,name;edited=false)
    scriptdir = mkpath(joinpath(scratch,name,"script"))
    bookdir = mkpath(joinpath(scratch,name,"notebook"))
    file = joinpath(root,"tutorials",name*".jl")
    notebook = joinpath(bookdir,name*".ipynb")
    published = joinpath(root,"tutorials",basename(notebook))
    if edited
        source = edit_lesson(name,read(file,String))
        file = joinpath(scriptdir,basename(file))
        write(file,source)
        document = JSON.parsefile(published)
        old = first(lesson_edits[name])
        cell = only(c for c in document["cells"] if c["cell_type"]=="code" && occursin(old,join(c["source"])))
        cell["source"] = [edit_lesson(name,join(cell["source"]))]
        write(notebook,JSON.json(document))
    else
        cp(published,notebook)
    end
    cmd = Cmd(`$(Base.julia_cmd()) --startup-file=no --project=$consumer $file`;dir=scriptdir)
    loadpath = join(("@","@stdlib"),Sys.iswindows() ? ';' : ':')
    run(addenv(cmd,"JULIA_LOAD_PATH"=>loadpath,"VELLUM_TUTORIAL_OUTPUT"=>scriptdir,
               "VELLUM_TUTORIAL_HOST"=>"browser","VELLUM_TUTORIAL_RENDERER"=>"webgl2"))
    displays = execute_lesson(client,kernel,notebook,environment)
    expected = lesson_outputs(scriptdir)
    @test !isempty(expected)
    @test lesson_outputs(bookdir) == expected
    mesh = haskey(mesh_lesson_outputs,name)
    if mesh || name in ("route","ui_demo")
        png = only(d["image/png"] for d in displays if haskey(d,"image/png"))
        filename = only(file for file in keys(expected) if endswith(file,".png"))
        @test sha256(base64decode(join(png))) == expected[filename]
        if mesh
            @test Set(keys(expected)) == Set(mesh_lesson_outputs[name])
        end
    end
    if !mesh && name != "route"
        html = only(file for file in keys(expected) if endswith(file,".html"))
        @test haskey(expected,first(splitext(html))*".wasm")
        inline = only(join(d["text/html"]) for d in displays if haskey(d,"text/html") && occursin("<iframe",join(d["text/html"])))
        src = only(match(r"src=\"data:text/html;base64,([^\"]+)\"",inline).captures)
        @test sha256(base64decode(src)) == expected[html]
    end
    if name == "ui_demo"
        for path in ("notes-desktop/notes.html","floating-windows/desktop.html","table/stations.html")
            exported = read(joinpath(scriptdir,path))
            @test !isempty(exported)
            @test read(joinpath(bookdir,path)) == exported
            @test any(d->haskey(d,"text/html") && occursin("href=\"$path\" download",join(d["text/html"])),displays)
            expected[path] = sha256(exported)
        end
    end
    return expected
end

"""
    check_studio_reruns(client, kernel, environment, root, directory)

Run the studio notebook once, then run two edits of its input cell in the
same kernel. Inspect each displayed app, bound label and image.
"""
function check_studio_reruns(client,kernel,environment,root,directory)
    notebook = JSON.parsefile(joinpath(root,"tutorials","ui_demo.ipynb"))
    marker = first(lesson_edits["ui_demo"])
    editable = only(c for c in notebook["cells"] if c["cell_type"]=="code" && occursin(marker,join(c["source"])))
    names = ("Mira","Zoë","Júlia")
    for (i,name) in enumerate(names[2:end])
        cell = deepcopy(editable)
        cell["source"] = [replace(join(editable["source"]),marker=>"entered_name = "*repr(name))]
        haskey(cell,"id") && (cell["id"] = "edit-$i")
        push!(notebook["cells"],cell)
    end
    file = joinpath(mkpath(directory),"edit-twice.ipynb")
    write(file,JSON.json(notebook))
    execute_lesson(client,kernel,file,environment)
    runs = filter(c->c["cell_type"]=="code" && occursin("entered_name = ",join(c["source"])),JSON.parsefile(file)["cells"])
    @test length(runs) == length(names)
    images = Set{String}()
    for (cell,name) in zip(runs,names)
        data = [o["data"] for o in cell["outputs"] if haskey(o,"data")]
        frame = only(join(d["text/html"]) for d in data if haskey(d,"text/html"))
        html = String(base64decode(only(match(r"src=\"data:text/html;base64,([^\"]+)\"",frame).captures)))
        model = JSON.parse(only(match(r"<script type=application/json id=view>(.*?)</script>"s,html).captures))
        raw_widgets = haskey(model["config"],"widgets") ? model["config"]["widgets"] : only(model["config"]["extraWindows"])["body"]["widgets"]
        widgets = Dict(w["key"]=>w for w in raw_widgets)
        @test widgets["name"]["text"] == name
        @test widgets["style"]["text"] == "$name · Bevel · 4 px"
        png = only(join(d["image/png"]) for d in data if haskey(d,"image/png"))
        push!(images,bytes2hex(sha256(base64decode(png))))
    end
    @test length(images) == length(names)
end

"""
    check_route_edit(consumer, original, changed)

Compare the original and edited route PNGs at the station and park pixels.
"""
function check_route_edit(consumer,original,changed)
    check = """
        using Vellum, Test
        before, after = read_image.(ARGS)
        @test size(before) == size(after) == (192,320)
        @test before[65,73] == after[129,73] == rgbx(255,255,255,255)
        @test before[65,67] == after[129,67] == rgbx(31,64,140,255)
        @test before[129,67] == after[65,67] == rgbx(245,240,224,255)
        @test before[50,150] == after[50,150] == rgbx(158,199,148,255)
        """
    run(addenv(`$(Base.julia_cmd()) --startup-file=no --project=$consumer -e $check $original $changed`,
               "JULIA_LOAD_PATH"=>join(("@","@stdlib"),Sys.iswindows() ? ';' : ':')))
end

"""
    check_notebooks()

Qualify every published lesson in temporary drawing and kernel projects, with each kernel started by Jupyter.
Set `JUPYTER_EXECUTE` to select a particular `jupyter-execute` executable.
"""
function check_notebooks()
    client = get(ENV,"JUPYTER_EXECUTE","jupyter-execute")
    isnothing(Sys.which(client)) && error("install Jupyter nbclient or set JUPYTER_EXECUTE to its jupyter-execute command")
    root = dirname(@__DIR__)
    previous = Base.active_project()
    mktempdir() do scratch
        consumer = joinpath(scratch,"consumer")
        kerneltools = joinpath(scratch,"kernel-tools")
        try
            names = tutorial_names(root)
            @test Set(names) == Set(keys(lesson_edits))
            @testset "Literate source parity" check_literate_sources(root,scratch,names)
            Pkg.activate(consumer)
            Pkg.develop(path=root)
            Pkg.add(["JSON","HarfBuzz_jll"])
            mesh_consumer = joinpath(scratch,"mesh-consumer")
            Pkg.activate(mesh_consumer)
            Pkg.develop([Pkg.PackageSpec(path=path) for path in (root,joinpath(root,"packages","VellumMeshIO"),
                                                                joinpath(root,"packages","VellumScene3D"))])
            ui_consumer = joinpath(scratch,"ui-consumer")
            Pkg.activate(ui_consumer)
            Pkg.develop([Pkg.PackageSpec(path=path) for path in (root,joinpath(root,"packages","VellumCanvasViews"),
                                                                joinpath(root,"packages","VellumUI"))])
            Pkg.activate(kerneltools)
            withenv("IJULIA_NODEFAULTKERNEL"=>"1") do
                Pkg.add("IJulia")
            end
            data = joinpath(scratch,"jupyter")
            kernel = lesson_kernel(data,consumer)
            mesh_kernel = lesson_kernel(data,mesh_consumer;name="vellum-mesh")
            ui_kernel = lesson_kernel(data,ui_consumer;name="vellum-ui")
            projects = Dict(name => (mesh_consumer,mesh_kernel) for name in keys(mesh_lesson_outputs))
            projects["ui_demo"] = (ui_consumer,ui_kernel)
            environment = ["JUPYTER_PATH"=>data,"JUPYTER_RUNTIME_DIR"=>mkpath(joinpath(scratch,"runtime")),
                "JULIA_LOAD_PATH"=>join(("@",kerneltools,"@stdlib"),Sys.iswindows() ? ';' : ':'),
                "VELLUM_TUTORIAL_HOST"=>"browser","VELLUM_TUTORIAL_RENDERER"=>"webgl2"]
            @testset "Julia and IJulia tutorial outputs" begin
                edits = joinpath(scratch,"edited")
                for name in names
                    @testset "$name" begin
                        project,selected = get(projects,name,(consumer,kernel))
                        original = check_lesson(client,selected,environment,project,root,scratch,name)
                        changed = check_lesson(client,selected,environment,project,root,edits,name;edited=true)
                        if haskey(mesh_lesson_outputs,name)
                            @test all(changed[file] != original[file] for file in mesh_lesson_outputs[name])
                        else
                            # The Binance symbol is driver input stored in HTML. Other interactive edits change Wasm.
                            ext = name in ("route","ui_demo") ? ".png" : name == "candlesticks" ? ".html" : ".wasm"
                            output = only(file for file in keys(original) if endswith(file,ext))
                            @test changed[output] != original[output]
                            if name == "ui_demo"
                                @test changed["ui-demo.html"] != original["ui-demo.html"]
                                @test changed["ui-demo.wasm"] == original["ui-demo.wasm"]
                                @test changed["floating-windows/desktop.html"] != original["floating-windows/desktop.html"]
                            end
                        end
                    end
                end
                @testset "Same-kernel studio edits" check_studio_reruns(client,ui_kernel,environment,root,joinpath(scratch,"reruns"))
                @testset "Edited route pixels" check_route_edit(consumer,
                    joinpath(scratch,"route","notebook","route.png"),
                    joinpath(edits,"route","notebook","route.png"))
            end
        finally
            Pkg.activate(dirname(previous))
        end
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    check_notebooks()
end
