#!/usr/bin/env julia
using Sockets

const CLI_USAGE = """
Usage: julia tools/cli.jl serve ui [--port PORT] [--renderer canvas|webgl2|webgpu] [--watch]

Serve the bundled self-contained UI demo on 127.0.0.1. The default port is
8000 and the default renderer is webgl2. Use --port 0 for an available port.
Use --watch to rebuild from this checkout and reload after successful changes.
"""

function parse_cli(args)
    any(x -> x in ("--help","-h"),args) && return nothing
    length(args) >= 2 && args[1:2] == ["serve","ui"] || throw(ArgumentError("expected 'serve ui'"))
    port,renderer,watch = 8000,"webgl2",false
    seen = Set{String}()
    i = 3
    while i <= length(args)
        pieces = split(args[i],'=';limit=2)
        name = first(pieces)
        name in ("--port","--renderer","--watch") || throw(ArgumentError("unknown option: $name"))
        name in seen && throw(ArgumentError("option repeated: $name"))
        push!(seen,name)
        if name == "--watch"
            length(pieces) == 1 || throw(ArgumentError("--watch takes no value"))
            watch = true
            i += 1
            continue
        end
        value = if length(pieces) == 2
            last(pieces)
        else
            i += 1
            i <= length(args) || throw(ArgumentError("missing value for $name"))
            args[i]
        end
        if name == "--port"
            number = tryparse(Int,value)
            !isnothing(number) && 0 <= number <= 65535 || throw(ArgumentError("port must be an integer in 0:65535"))
            port = number
        else
            value in ("canvas","webgl2","webgpu") || throw(ArgumentError("renderer must be canvas, webgl2 or webgpu"))
            renderer = value
        end
        i += 1
    end
    return (;port,renderer,watch)
end

"""Read one bounded HTTP header line."""
function cli_line(io;limit=8192)
    bytes = UInt8[]
    while length(bytes) < limit
        byte = read(io,UInt8)
        byte == 0x0a && return String(bytes)
        push!(bytes,byte)
    end
    throw(ArgumentError("HTTP header line too long"))
end

function cli_response(io,status,reason,body;head=false,type="text/plain; charset=utf-8")
    print(io,"HTTP/1.1 $status $reason\r\nContent-Type: $type\r\nContent-Length: $(length(body))\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n")
    head || write(io,body)
    flush(io)
end

function cli_client(io,file)
    try
        line = strip(cli_line(io))
        fields = split(line)
        length(fields) == 3 || return cli_response(io,400,"Bad Request",codeunits("Bad request\n"))
        method,target,version = fields
        startswith(version,"HTTP/1.") || return cli_response(io,400,"Bad Request",codeunits("Bad request\n"))
        total = length(line)
        while true
            header = cli_line(io)
            total += ncodeunits(header)
            total <= 32768 || return cli_response(io,431,"Request Header Fields Too Large",codeunits("Headers too large\n"))
            isempty(strip(header)) && break
        end
        method in ("GET","HEAD") || return cli_response(io,405,"Method Not Allowed",codeunits("Method not allowed\n"))
        target == "/" || return cli_response(io,404,"Not Found",codeunits("Not found\n");head=method=="HEAD")
        page = try
            read(file)
        catch
            return cli_response(io,503,"Service Unavailable",codeunits("Bundled preview unavailable\n");head=method=="HEAD")
        end
        cli_response(io,200,"OK",page;head=method=="HEAD",type="text/html; charset=utf-8")
    catch err
        err isa InterruptException && rethrow()
    finally
        close(io)
    end
end

function cli_main(args=ARGS)
    options = try
        parse_cli(args)
    catch err
        println(stderr,"Error: ",sprint(showerror,err))
        print(stderr,CLI_USAGE)
        return 2
    end
    isnothing(options) && (print(CLI_USAGE); return 0)
    if options.watch
        return cli_watch_main(options)
    end
    file = normpath(joinpath(@__DIR__,"..","public","playground","previews","ui_demo-$(options.renderer).html"))
    isfile(file) || (println(stderr,"Bundled UI preview is missing: ",file); return 1)
    server = try
        listen(ip"127.0.0.1",options.port)
    catch err
        println(stderr,"Cannot listen on 127.0.0.1:$(options.port): ",sprint(showerror,err))
        return 1
    end
    _,port = getsockname(server)
    println("Serving Vellum UI at http://127.0.0.1:$port/")
    flush(stdout)
    try
        while true
            client = accept(server)
            @async cli_client(client,file)
        end
    catch err
        err isa InterruptException || rethrow()
    finally
        close(server)
    end
    return 0
end

include(joinpath(@__DIR__,"ui_watch.jl"))

if abspath(PROGRAM_FILE) == @__FILE__
    Base.exit_on_sigint(false)
    exit(cli_main())
end
