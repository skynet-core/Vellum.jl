using Test, Base64, Vellum
using Vellum: @browser
import JSON, HTTP
include("replay.jl")

"""The test tab, request sequence and intercepted request count for a private Firefox session."""
mutable struct FirefoxReplay
    socket::HTTP.WebSockets.WebSocket
    context::String
    sequence::Int
    blocked::Int
end

"""Send a WebDriver BiDi command and return the distinct request identifier."""
function send_bidi(replay,method,params)
    id = replay.sequence += 1
    HTTP.WebSockets.send(replay.socket,JSON.json((;id,method,params)))
    return id
end

"""Wait for a Firefox response while aborting any intercepted remote page requests."""
function bidi(replay,method,params=(;))
    id = send_bidi(replay,method,params)
    while true
        reply = JSON.parse(String(HTTP.WebSockets.receive(replay.socket)))
        if get(reply,"method",nothing)=="network.beforeRequestSent" && reply["params"]["isBlocked"]
            replay.blocked += 1
            send_bidi(replay,"network.failRequest",(request=reply["params"]["request"]["request"],))
        elseif get(reply,"type",nothing)=="error"
            error("Firefox $method failed: $(reply["message"])")
        elseif get(reply,"id",nothing)==id
            return reply["result"]
        end
    end
end

"""Navigate the reusable Firefox test tab to a previously generated local export."""
navigate(replay::FirefoxReplay,url) = bidi(replay,"browsingContext.navigate",(;context=replay.context,url,wait="complete"))

"""Evaluate a browser expression and decode its JSON result without Firefox-specific DOM objects."""
function evaluate(replay::FirefoxReplay,expression;awaitPromise=false)
    serialized = awaitPromise ? "Promise.resolve($expression).then(value => JSON.stringify(value))" : "JSON.stringify($expression)"
    response = bidi(replay,"script.evaluate",(;expression=serialized,target=(context=replay.context,),awaitPromise))
    response["type"]=="success" || error(response["exceptionDetails"])
    result = response["result"]
    return result["type"]=="undefined" ? nothing : JSON.parse(result["value"])
end

"""Capture visible Firefox pixels in CSS coordinates at the current device density."""
function capture_replay_pixels(replay::FirefoxReplay,box)
    response = bidi(replay,"browsingContext.captureScreenshot",(context=replay.context,clip=(;type="box",box...)))
    return decode_png(base64decode(response["data"]))
end

"""Set the Firefox viewport to the common test dimensions and device density."""
function set_replay_viewport(replay::FirefoxReplay,ratio;width=900,height=800)
    bidi(replay,"browsingContext.setViewport",(context=replay.context,viewport=(;width,height),devicePixelRatio=ratio))
end

"""Observe the WebGPU adapter used by each document in the test tab."""
function install_adapter_probe(replay::FirefoxReplay)
    bidi(replay,"script.addPreloadScript",(functionDeclaration=replay_adapter_probe,contexts=[replay.context]))
end

"""Start an isolated Firefox process, block remote requests and run the shared replay checks."""
function check_firefox(dir,single,page)
    all(==("--headed"),ARGS) || throw(ArgumentError("Firefox replay accepts only --headed"))
    binary = get(ENV,"VELLUM_FIREFOX","firefox")
    mode = "--headed" in ARGS ? String[] : ["--headless"]
    profile = mkpath(joinpath(dir,"firefox"))
    log = joinpath(dir,"firefox.log")
    endpoint = r"WebDriver BiDi listening on (ws://127\.0\.0\.1:[0-9]+)"
    process = run(pipeline(`$binary $mode --no-remote --profile $profile --remote-debugging-port 0 about:blank`;
                           stdout=devnull,stderr=log);wait=false)
    try
        timedwait(()->!process_running(process) || occursin(endpoint,read(log,String)),25)==:ok &&
            process_running(process) || error("Firefox did not start:\n"*read(log,String))
        url = only(match(endpoint,read(log,String)).captures)*"/session"
        HTTP.WebSockets.open(url) do socket
            replay = FirefoxReplay(socket,"",0,0)
            session = bidi(replay,"session.new",(capabilities=(alwaysMatch=(;),),))
            println("Firefox replay · ",session["capabilities"]["browserVersion"])
            try
                replay.context = only(bidi(replay,"browsingContext.getTree")["contexts"])["context"]
                bidi(replay,"session.subscribe",(events=["network.beforeRequestSent"],contexts=[replay.context]))
                patterns = [(type="pattern",protocol=scheme) for scheme in ("http","https","ws","wss")]
                bidi(replay,"network.addIntercept",(phases=["beforeRequestSent"],urlPatterns=patterns,contexts=[replay.context]))
                canary = joinpath(dir,"blocked-resource.html")
                write(canary,"<script src='https://replay.invalid/external-renderer.js'></script>")
                navigate(replay,"file://"*canary)
                @test replay.blocked == 1
                set_replay_viewport(replay,1)
                install_adapter_probe(replay)
                check_replay(replay,dir,single,page)
                @test replay.blocked == 1
            finally
                bidi(replay,"session.end")
            end
        end
    catch
        println(stderr,read(log,String))
        rethrow()
    finally
        process_running(process) && kill(process)
        wait(process)
    end
end

@testset "Firefox offline gallery and data drawing" begin
    mktempdir() do dir
        single,page = replay_pages(dir)
        check_firefox(dir,single,page)
    end
end
