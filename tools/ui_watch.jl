using FileWatching

mutable struct UIWatch
    page::Vector{UInt8}
    version::Int
    serial::Int
    wake::Channel{Nothing}
    subscribers::Set{TCPSocket}
    watchers::Dict{String,Task}
    process::Union{Nothing,Base.Process}
    stopping::Bool
    restart::Bool
    risky::Dict{String,Bool}
end

function watch_directories(root)
    result = String[root]
    for rel in ("src", "packages/VellumUI/src", "packages/VellumUI/assets", "packages/VellumCanvasViews/src", "test/fixtures")
        base = joinpath(root,rel)
        isdir(base) || continue
        for (dir,subdirs,_) in walkdir(base)
            filter!(name -> !startswith(name,"."),subdirs)
            push!(result,dir)
        end
    end
    append!(result,joinpath.(Ref(root),["tutorials","public/playground","tools"]))
    return unique(filter(isdir,result))
end

function watch_relevant(root,dir,name)
    isempty(name) && return true # a coalesced/overflow event: rebuild safely
    (startswith(name,".") || endswith(name,"~") || endswith(name,".tmp") || endswith(name,".swp")) && return false
    path = normpath(joinpath(dir,name))
    roots = (joinpath(root,"src"),joinpath(root,"packages","VellumUI"),joinpath(root,"packages","VellumCanvasViews"),joinpath(root,"test","fixtures"))
    any(base -> path == base || startswith(path,base*string(Base.Filesystem.path_separator)),roots) && return true
    return path in (joinpath(root,"tutorials","ui_demo.jl"),joinpath(root,"public","playground","render.jl"),joinpath(root,"public","playground","catalog.jl"),joinpath(root,"tools","ui_watch_worker.jl"),joinpath(root,"NOTICE"),joinpath(root,"Project.toml"),joinpath(root,"Manifest.toml"),joinpath(root,"Manifest-v1.13.toml"),joinpath(root,"public","playground","Project.toml"),joinpath(root,"public","playground","Manifest.toml"),joinpath(root,"public","playground","Manifest-v1.13.toml"))
end

# A changed generated browser expression, top-level type or constant must be
# loaded into a new process. Keep the previous classification too, so deleting
# such a definition cannot accidentally be treated as an ordinary method edit.
function watch_risky(path)
    endswith(path,".jl") || return true
    isfile(path) || return true
    source = read(path,String)
    return occursin(r"(?m)^\s*(?:(?:mutable\s+)?struct|abstract\s+type|primitive\s+type|const|macro|module|baremodule)\b|@browser|@eval",source)
end

function watch_change!(state,root,dir,name)
    path = normpath(joinpath(dir,name))
    tutorial = joinpath(root,"tutorials","ui_demo.jl")
    if path != tutorial
        risky = try watch_risky(path) catch; true end
        state.restart |= get(state.risky,path,true) || risky
        state.risky[path] = risky
    end
    watch_signal!(state)
end

function watch_signal!(state)
    state.serial += 1
    isready(state.wake) || put!(state.wake,nothing)
end

function watch_install!(state,root)
    for dir in watch_directories(root)
        if haskey(state.watchers,dir)
            !istaskdone(state.watchers[dir]) && continue
            delete!(state.watchers,dir)
        end
        state.watchers[dir] = @async begin
            try
                while !state.stopping
                    name,event = watch_folder(dir)
                    state.stopping && break
                    if event.renamed || event.changed
                        if watch_relevant(root,dir,name)
                            watch_change!(state,root,dir,name)
                            # Editors may replace a whole directory atomically.
                            isdir(joinpath(dir,name)) && watch_install!(state,root)
                        end
                    end
                end
            catch err
                state.stopping || println(stderr,"Watch failed for ",dir,": ",sprint(showerror,err))
            end
        end
    end
end

function watch_send!(state)
    for io in collect(state.subscribers)
        try
            print(io,"data: $(state.version)\n\n")
            flush(io)
        catch
            delete!(state.subscribers,io)
            close(io)
        end
    end
end

function watch_stop_worker!(state)
    process = state.process
    state.process = nothing
    if !isnothing(process)
        if process_running(process)
            if state.stopping
                kill(process,Base.SIGKILL)
            else
                close(process.in)
            end
        end
        wait(process)
        close(process)
    end
end

function watch_worker!(state,root,renderer,output)
    julia = Base.julia_cmd()
    project = joinpath(root,"public","playground")
    loadpath = get(ENV,"JULIA_LOAD_PATH",Sys.iswindows() ? "@;@v#.#;@stdlib" : "@:@v#.#:@stdlib")*(Sys.iswindows() ? ";" : ":")*"@vellum-watch"
    cmd = addenv(`$julia --startup-file=no --project=$project $(joinpath(root,"tools","ui_watch_worker.jl")) $renderer $output`,"JULIA_LOAD_PATH"=>loadpath)
    process = open(cmd,"r+")
    state.process = process
    while !eof(process)
        line = readline(process)
        if startswith(line,"__VELLUM_READY__ ")
            println("Watch worker PID ",chopprefix(line,"__VELLUM_READY__ "))
            return process
        end
        println(line)
    end
    error("watch worker exited before becoming ready")
end

function watch_request!(process)
    println(process,"render")
    flush(process)
    while !eof(process)
        line = readline(process)
        startswith(line,"__VELLUM_DONE__ ") && return chopprefix(line,"__VELLUM_DONE__ ")
        println(line)
    end
    return "restart"
end

function watch_builds!(state,root,renderer,dir)
    output = joinpath(dir,"generation.html")
    while !state.stopping
        take!(state.wake)
        state.stopping && break
        # One editor save commonly emits several events, including rename and
        # close-write. Collapse that burst before starting expensive work.
        sleep(0.15)
        while isready(state.wake)
            take!(state.wake)
        end
        serial = state.serial
        restart = state.restart
        state.restart = false
        rm(output;force=true)
        println("Rebuilding UI demo ($renderer)...")
        flush(stdout)
        try
            restart && watch_stop_worker!(state)
            process = isnothing(state.process) ? watch_worker!(state,root,renderer,output) : state.process
            result = watch_request!(process)
            if result=="restart" && !state.stopping
                watch_stop_worker!(state)
                process = watch_worker!(state,root,renderer,output)
                result = watch_request!(process)
            end
            state.stopping && break
            if result=="ok" && isfile(output) && state.serial==serial
                page = read(output)
                if state.serial==serial
                    state.page = page
                    state.version += 1
                    println("UI demo ready (revision $(state.version)).")
                    flush(stdout)
                    watch_send!(state)
                end
            elseif state.serial==serial
                println(stderr,"UI rebuild failed; retaining the last successful page. Save again to retry.")
            end
        catch err
            state.stopping && break
            println(stderr,"Watch worker failed (",nameof(typeof(err)),"); retaining the last successful page.")
            watch_stop_worker!(state)
        end
    end
end

function watch_page(state)
    page,version = state.page,state.version
    script = "<script>(()=>{const events=new EventSource('/__vellum_events?version=$version');events.onmessage=()=>{events.close();location.reload()}})()</script>"
    html = isempty(page) ? "<!doctype html><html><head><title>Vellum UI</title></head><body><p>Building Vellum UI…</p></body></html>" : String(copy(page))
    if occursin("</body>",html)
        html = replace(html,"</body>"=>script*"</body>";count=1)
    else
        html *= script
    end
    return Vector{UInt8}(codeunits(html))
end

function watch_client(io,state)
    try
        fields = split(strip(cli_line(io)))
        length(fields)==3 || return cli_response(io,400,"Bad Request",codeunits("Bad request\n"))
        method,target,version = fields
        startswith(version,"HTTP/1.") || return cli_response(io,400,"Bad Request",codeunits("Bad request\n"))
        total = 0
        while true
            header = cli_line(io)
            total += ncodeunits(header)
            total <= 32768 || return cli_response(io,431,"Request Header Fields Too Large",codeunits("Headers too large\n"))
            isempty(strip(header)) && break
        end
        method in ("GET","HEAD") || return cli_response(io,405,"Method Not Allowed",codeunits("Method not allowed\n"))
        if target=="/"
            page = watch_page(state)
            return cli_response(io,200,"OK",page;head=method=="HEAD",type="text/html; charset=utf-8")
        elseif method=="GET" && startswith(target,"/__vellum_events?version=")
            known = tryparse(Int,chopprefix(target,"/__vellum_events?version="))
            isnothing(known) && return cli_response(io,400,"Bad Request",codeunits("Bad version\n"))
            print(io,"HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\nConnection: keep-alive\r\nX-Content-Type-Options: nosniff\r\n\r\n: connected\n\n")
            flush(io)
            push!(state.subscribers,io)
            if known < state.version
                print(io,"data: $(state.version)\n\n")
                flush(io)
            end
            # The browser closes this stream on reload or disconnect; read sleeps
            # until EOF, so disconnected tabs do not accumulate subscribers.
            while isopen(io) && !eof(io)
                read(io,UInt8)
            end
            return
        end
        return cli_response(io,404,"Not Found",codeunits("Not found\n");head=method=="HEAD")
    catch err
        err isa InterruptException && rethrow()
    finally
        delete!(state.subscribers,io)
        close(io)
    end
end

function cli_watch_main(options)
    root = normpath(joinpath(@__DIR__,".."))
    project = joinpath(root,"public","playground")
    loadpath = get(ENV,"JULIA_LOAD_PATH",Sys.iswindows() ? "@;@v#.#;@stdlib" : "@:@v#.#:@stdlib")*(Sys.iswindows() ? ";" : ":")*"@vellum-watch"
    probe = addenv(`$(Base.julia_cmd()) --startup-file=no --project=$project -e 'using Revise, Vellum, VellumUI'`,"JULIA_LOAD_PATH"=>loadpath)
    if !success(pipeline(probe;stdout=devnull,stderr=devnull))
        println(stderr,"Watch mode needs Revise and the prepared playground environment. Run: julia --project=@vellum-watch -e 'using Pkg; Pkg.add(\"Revise\")' and julia --project=public/playground -e 'using Pkg; Pkg.instantiate()'")
        return 1
    end
    server = try
        listen(ip"127.0.0.1",options.port)
    catch err
        println(stderr,"Cannot listen on 127.0.0.1:$(options.port): ",sprint(showerror,err))
        return 1
    end
    bundled = joinpath(project,"previews","ui_demo-$(options.renderer).html")
    initial = try isfile(bundled) ? read(bundled) : UInt8[] catch; UInt8[] end
    state = UIWatch(initial,0,0,Channel{Nothing}(1),Set{TCPSocket}(),Dict{String,Task}(),nothing,false,false,Dict{String,Bool}())
    _,port = getsockname(server)
    mktempdir() do dir
        watch_install!(state,root)
        for dir in keys(state.watchers), name in readdir(dir)
            path = joinpath(dir,name)
            isfile(path) && (state.risky[path] = try watch_risky(path) catch; true end)
        end
        build = @async watch_builds!(state,root,options.renderer,dir)
        watch_signal!(state)
        println("Watching Vellum UI at http://127.0.0.1:$port/ (initial build in progress)")
        flush(stdout)
        try
            while true
                client = accept(server)
                @async watch_client(client,state)
            end
        catch err
            err isa InterruptException || rethrow()
        finally
            state.stopping = true
            close(server)
            foreach(close,collect(state.subscribers))
            for dir in keys(state.watchers)
                try unwatch_folder(dir) catch; end
            end
            watch_stop_worker!(state)
            isready(state.wake) || put!(state.wake,nothing)
            wait(build)
        end
    end
    return 0
end
