# Exercise the packaged Options panel with actual canvas input on all presenters.
include("window_chrome_wasm_replay.jl")

function check_options(ws,page)
    cdp(ws,"Page.navigate",(url="file://"*abspath(page),))
    @test timedwait(()->try node(ws,"main[data-state=ready][data-frames]:not([data-frames='0'])")!=0 catch; false end,30)==:ok
    win=window_path(ws,"settings")
    geometry(key)=read_property(ws,"$win.$key")
    option(id)=read_property(ws,"Module.readProperty($id)")
    function chord(key,code)
        for type in ("keyDown","keyUp")
            cdp(ws,"Input.dispatchKeyEvent",(;type,key,windowsVirtualKeyCode=code,modifiers=2))
        end
        settle_view(ws)
    end
    x,y,w,title=geometry.(("x","y","w","titleHeight"))
    function row(n,side=:label)
        xx=side===:plus ? x+w-31 : x+55
        yy=y+title+7+29+23+22n+10
        pointer(ws,xx,yy)
    end
    pointer(ws,x+53,y+title+7+29+10)
    @test option(52) == true
    @test option(98) == 2
    row(0,:plus);@test option(98)==3
    row(1);@test option(99)==true
    # The geometry signature stabilizes and stops scheduling layout passes.
    frame()=parse(Int,read_property(ws,"document.querySelector('main').dataset.frames"))
    sleep(.5);settled=frame();sleep(.35);@test frame()==settled
    row(4);@test option(102)==true
    row(5);@test option(103)==true
    function backing_width()
        canvas=node(ws,"main canvas")
        attrs=cdp(ws,"DOM.getAttributes",(nodeId=canvas,))["attributes"]
        return parse(Int,attrs[findfirst(==("width"),attrs)+1])
    end
    @test backing_width()==1920
    row(5);@test backing_width()==3840
    row(3);@test option(101)==false
    chord("+",187);@test option(100)==1.0
    row(3);@test option(101)
    chord("+",187);@test option(100)≈1.1
    @test geometry("w")≈w*1.1
    chord("0",48);@test option(100)==1.0
    @test geometry("w")≈w
    # Fitting a zoomed window at the viewport edge must preserve its unscaled geometry.
    pointer(ws,x+w/2,y+title/2;dx=1920)
    edge=geometry.(("x","y","w","h"))
    chord("+",187);chord("0",48)
    @test all(isapprox.(geometry.(("x","y","w","h")),edge))
    @test node(ws,"main input,main select,main .vd-window")==0
    println(basename(page)," retained Options, idle layout, texture dimensions and keyboard zoom verified")
end

if abspath(PROGRAM_FILE)==@__FILE__
    run_replays(ARGS;check=check_options)
end
