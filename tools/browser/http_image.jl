# Normal CLI desktop exports, driven through Wasm input and CDP.
# Pass exported standalone HTML paths as arguments to test CLI bundles.
using Test, Base64, Sockets, VellumUI
import Vellum, HTTP, JSON
include("window_chrome_wasm_replay.jl")

# Fulfil the random image at the protocol edge, without injecting page code.
const random_requests=Ref(0)
const random_body=Ref("")
const unexpected_requests=String[]
function cdp(ws,method,params=(;))
    HTTP.WebSockets.send(ws,JSON.json((id=1,method,params)))
    while true
        r=JSON.parse(String(HTTP.WebSockets.receive(ws)))
        if get(r,"method","")=="Fetch.requestPaused"
            p=r["params"]; url=p["request"]["url"]
            expected=url=="https://picsum.photos/640"
            expected ? (random_requests[]+=1) : push!(unexpected_requests,url)
            HTTP.WebSockets.send(ws,JSON.json((id=2,method="Fetch.fulfillRequest",params=(requestId=p["requestId"],responseCode=expected ? 200 : 403,responseHeaders=[(name="Content-Type",value="image/jpeg"),(name="Access-Control-Allow-Origin",value="*")],body=expected ? random_body[] : ""))))
        elseif get(r,"id",0)==1
            haskey(r,"error") && error(r["error"])
            return r["result"]
        end
    end
end
function bounds(ws,kind,id)
    timedwait(()->!isnothing(wasm_input_bounds(ws,-1,kind,id)),10)==:ok || error("Timed out waiting for Wasm input kind=$kind id=$id")
    b=wasm_input_bounds(ws,-1,kind,id)
    isnothing(b) && error("Missing Wasm input kind=$kind id=$id")
    b
end
function tap_control(ws,kind,id;dx=0,dy=0)
    b=bounds(ws,kind,id)
    pointer(ws,b["x"]+b["w"]/2,b["y"]+b["h"]/2;dx,dy)
end
function set_url(ws,url)
    tap_control(ws,11,5)
    for event in ("keyDown","keyUp")
        cdp(ws,"Input.dispatchKeyEvent",(type=event,key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
    end
    cdp(ws,"Input.insertText",(text=url,))
end
function shift_tab(ws)
    for event in ("keyDown","keyUp")
        cdp(ws,"Input.dispatchKeyEvent",(type=event,key="Tab",code="Tab",modifiers=8,windowsVirtualKeyCode=9))
    end
end
function cursor_style(ws)
    canvas=node(ws,"main canvas")
    attrs=cdp(ws,"DOM.getAttributes",(nodeId=canvas,))["attributes"]
    for i in 1:2:length(attrs)-1
        attrs[i]=="style" && return attrs[i+1]
    end
    ""
end
function hover_control(ws,kind,id)
    b=bounds(ws,kind,id)
    cdp(ws,"Input.dispatchMouseEvent",(type="mouseMoved",x=b["x"]+b["w"]/2,y=b["y"]+b["h"]/2,buttons=0))
end
no_proxies(ws)=(@test node(ws,"[data-key^=app-http]")==0)
function count_color(ws,color)
    image=shot(ws,0,100,1920,800)
    data=image.data
    count(i->color==:red ? data[i]>180 && data[i+1]<80 && data[i+2]<80 : data[i+2]>170 && data[i]<100 && data[i+1]<130,1:4:length(data)-3)
end

mktempdir() do dir
    html=Ref(UInt8[])
    red=read(joinpath(pkgdir(VellumUI),"test","fixtures","http-red.jpg"))
    blue=read(joinpath(pkgdir(VellumUI),"test","fixtures","http-blue.png"))
    random_body[]=base64encode(red)
    requests=Dict{String,Int}(); request_lock=ReentrantLock()
    server=HTTP.serve!("127.0.0.1",0;verbose=false) do req
        path=String(req.target)
        lock(request_lock) do; requests[path]=get(requests,path,0)+1; end
        path=="/" && return HTTP.Response(200,["Content-Type"=>"text/html"],html[])
        path=="/redirect" && return HTTP.Response(302,["Location"=>"/red"],"")
        path=="/red" && return HTTP.Response(200,["Content-Type"=>"image/jpeg"],red)
        path=="/blue" && return HTTP.Response(200,["Content-Type"=>"image/png"],blue)
        path=="/slow" && (sleep(1); return HTTP.Response(200,["Content-Type"=>"text/plain"],"slow response"))
        path=="/text" && return HTTP.Response(200,["Content-Type"=>"text/plain; charset=utf-8"],"plain response ✓")
        path=="/invalid" && return HTTP.Response(200,["Content-Type"=>"image/jpeg"],"not an image")
        HTTP.Response(404,"not found")
    end
    _,port=getsockname(server.listener.server)
    base="http://127.0.0.1:$port"
    hits(path)=lock(request_lock) do; get(requests,path,0); end
    files=isempty(ARGS) ? [save_desktop(joinpath(dir,"$target.html");target) for target in (:canvas,:webgl2,:webgpu)] : ARGS
    function replay_http(ws,path)
        html[]=read(path)
        initial_requests=sum(hits(endpoint) for endpoint in ("/redirect","/red","/blue","/text","/invalid","/slow"))
        cdp(ws,"Fetch.enable",(patterns=[(urlPattern="https://*",requestStage="Request")],))
        cdp(ws,"Page.navigate",(url=base*"/",))
        @test timedwait(()->try node(ws,"main[data-state=ready][data-frames]:not([data-frames='0'])")!=0 catch; false end,30)==:ok
        pointer(ws,296,13) # HTTP tab at the fixed 1920-pixel replay viewport
        @test timedwait(()->!isnothing(wasm_input_bounds(ws,-1,36,1)),10)==:ok
        no_proxies(ws)
        hover_control(ws,36,1)
        @test occursin("pointer",cursor_style(ws))
        @test sum(hits(endpoint) for endpoint in ("/redirect","/red","/blue","/text","/invalid","/slow"))==initial_requests
        before=hits("/red")
        set_url(ws,base*"/redirect")
        keypress(ws,"Tab",9); keypress(ws,"Enter",13)
        @test timedwait(()->hits("/red")>before && count_color(ws,:red)>5000,15)==:ok
        no_proxies(ws)
        before=hits("/blue")
        set_url(ws,base*"/blue")
        tap_control(ws,36,1;dx=200,dy=100)
        @test hits("/blue")==before
        tap_control(ws,36,1)
        @test timedwait(()->hits("/blue")>before && count_color(ws,:blue)>5000,15)==:ok
        no_proxies(ws)
        before=hits("/text")
        set_url(ws,base*"/text"); tap_control(ws,36,1)
        @test timedwait(()->hits("/text")>before && wasm_property(ws,266)=="plain response ✓",10)==:ok
        @test wasm_property(ws,265)=="HTTP 200 OK"
        no_proxies(ws)
        # Switching away and back preserves the displayed HTTP response.
        pointer(ws,260,13)
        @test wasm_property(ws,41)=="demos"
        pointer(ws,296,13)
        @test timedwait(()->!isnothing(wasm_input_bounds(ws,-1,36,1)),10)==:ok
        @test wasm_property(ws,264)==base*"/text"
        @test wasm_property(ws,266)=="plain response ✓"
        before=hits("/invalid")
        set_url(ws,base*"/invalid"); tap_control(ws,36,1)
        @test timedwait(()->hits("/invalid")>before && startswith(wasm_property(ws,265),"Request failed"),10)==:ok
        no_proxies(ws)
        set_url(ws,"not a URL"); tap_control(ws,36,1)
        @test timedwait(()->wasm_property(ws,265)=="Request failed: enter an HTTP or HTTPS URL",5)==:ok
        @test wasm_property(ws,267)==false
        before=hits("/slow")
        set_url(ws,base*"/slow")
        keypress(ws,"Tab",9); keypress(ws," ",32); keypress(ws," ",32)
        @test timedwait(()->hits("/slow")>before,5)==:ok
        @test !occursin("pointer",cursor_style(ws))
        sleep(1.3)
        @test hits("/slow")==before+1
        no_proxies(ws)
        set_url(ws,base*"/text")
        keypress(ws,"Tab",9); keypress(ws,"Tab",9); shift_tab(ws); keypress(ws,"Tab",9)
        previous=random_requests[]
        keypress(ws," ",32)
        @test timedwait(()->begin wasm_input_bounds(ws,-1,36,1); random_requests[]>previous end,10)==:ok
        @test timedwait(()->count_color(ws,:red)>5000,15)==:ok
        no_proxies(ws)
        @test isempty(unexpected_requests)
        cdp(ws,"Fetch.disable")
    end
    try
        run_replays(files;check=replay_http)
    finally
        close(server)
    end
end
