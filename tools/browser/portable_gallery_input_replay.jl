# Exercise the DOM-free Gallery via Wasm hit bounds and property accessors.
include("window_chrome_wasm_replay.jl")

function replay_gallery_input(ws,path)
    url=startswith(path,"http://") ? path : "file://"*abspath(path)
    cdp(ws,"Page.navigate",(;url))
    @test timedwait(()->try node(ws,"main[data-state=ready][data-frames]:not([data-frames='0'])")!=0 catch; false end,30)==:ok
    property(id)=wasm_property(ws,id)
    owner(key)=Int(read_property(ws,"$(window_path(ws,key)).interactionId"))
    bounds(key,kind,id)=wasm_input_bounds(ws,owner(key),kind,id)
    function center(rect)
        isnothing(rect) && error("Gallery control is unavailable")
        return rect["x"]+rect["w"]/2,rect["y"]+rect["h"]/2
    end
    tap(key,kind,id)=pointer(ws,center(bounds(key,kind,id))...)
    for key in ("check","click","angle","low","high","visible","interactive","toggle")
        @test node(ws,"[data-window=gallery] [data-key=$key]")==0
    end
    @test node(ws,"[data-window=settings] [data-key=sync-theme]")==0

    check=property(4);tap("gallery",8,2);@test property(4)!=check
    count=property(9);tap("gallery",8,7);@test property(9)==count+1
    angle=property(6);r=bounds("gallery",9,4)
    @test !isnothing(r)
    pointer(ws,r["x"]+r["w"]*0.8,r["y"]+r["h"]/2)
    @test property(6)!=angle
    angle=property(6);keypress(ws,"ArrowRight",39);sleep(.2);@test property(6)==min(360,angle+1)

    # Footer visibility hides the gallery content and restores it when toggled again.
    visible=property(11);tap("gallery",8,9);@test property(11)!=visible
    tap("gallery",8,9);@test property(11)==visible
    check_point=center(bounds("gallery",8,2))
    interactive=property(12);tap("gallery",8,10);@test property(12)!=interactive
    check=property(4);pointer(ws,check_point...);@test property(4)==check
    tap("gallery",8,10);@test property(12)==interactive
    check=property(4);tap("gallery",8,2);@test property(4)!=check

    # Sync theme remains an interactive Wasm-backed Settings control.
    sync=property(1);tap("settings",10,0);@test property(1)!=sync
end

if abspath(PROGRAM_FILE)==@__FILE__
    if isempty(ARGS) || (length(ARGS)==1 && only(ARGS) in ("canvas","webgl2","webgpu"))
        target=isempty(ARGS) ? :canvas : Symbol(only(ARGS))
        mktempdir() do dir
            page=save_desktop(joinpath(dir,"gallery-$target.html");target)
            run_replays([page];check=replay_gallery_input)
        end
    else
        run_replays(ARGS;check=replay_gallery_input)
    end
end
