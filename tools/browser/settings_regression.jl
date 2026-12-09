module SettingsRegression
include("window_chrome_wasm_replay.jl")

"""Replay the scrollable Settings window with raw pointer, touch and keyboard events."""
function check_settings_scrolling(ws,page,width,height)
    viewport(h)=cdp(ws,"Emulation.setDeviceMetricsOverride",(width=width,height=h,deviceScaleFactor=1,mobile=false))
    viewport(width<840 ? 844 : height)
    cdp(ws,"Page.navigate",(url="file://"*abspath(page),))
    @test timedwait(()->try node(ws,"main[data-state=ready][data-frames]:not([data-frames='0'])")!=0 catch; false end,30)==:ok
    if width<840
        pointer(ws,100,541) # Continue from the welcome panel.
        pointer(ws,250,41) # Open Settings from the compact picker.
        viewport(height)
    end
    win=window_path(ws,"settings")
    @test read_property(ws,"$win.open")
    # The platform resize is delivered asynchronously after the CDP response.
    @test timedwait(()->begin
        yy=read_property(ws,"$win.y");hh=read_property(ws,"$win.h")
        yy+hh<=height+0.5 && (width>=840 || yy>30)
    end,5)==:ok
    x,y,w,h,title=read_property.(Ref(ws),["$win.$k" for k in ("x","y","w","h","titleHeight")])
    pointer(ws,x+w/2,y+title/2)
    prop(id)=read_property(ws,"Module.readProperty($id)")
    scroll()=prop(67)
    limit()=prop(68)
    tap(id)=pointer(ws,control_point(ws,id)...)
    function wheel(x,y,dy)
        cdp(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=x,y=y,deltaX=0,deltaY=dy))
        settle_view(ws)
    end
    function swipe(x,y,dy)
        cdp(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,maxTouchPoints=1))
        try
            cdp(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(;x,y)]))
            cdp(ws,"Input.dispatchTouchEvent",(type="touchMove",touchPoints=[(x=x,y=y+dy)]))
            cdp(ws,"Input.dispatchTouchEvent",(type="touchEnd",touchPoints=[]))
            sleep(.2)
        finally
            cdp(ws,"Emulation.setTouchEmulationEnabled",(enabled=false,))
        end
    end
    function wait_offset(value)
        @test timedwait(()->abs(scroll()-value)<.5,5;pollint=.02)==:ok
    end
    tap(1);@test prop(51)
    tap(216);@test prop(108) # Hack
    tap(2);@test prop(52)
    @test limit()>0
    wheel(x+w/2,y+h/2,-100000);wait_offset(0)
    thumb=control_point(ws,21;kind=29)
    pointer(ws,thumb...;dy=45);@test scroll()>10
    wheel(x+w/2,y+h/2,-100000)
    swipe(control_point(ws,21;kind=29)...,45);@test scroll()>10

    # Focus an ordinary control and page through the measured viewport.
    tap(216)
    keypress(ws,"Home",36);wait_offset(0)
    keypress(ws,"PageDown",34)
    wait_offset(min(limit(),max(title,h-title-22)))
    keypress(ws,"PageUp",33);wait_offset(0)
    keypress(ws,"End",35);wait_offset(limit())
    frames()=read_property(ws,"document.querySelector('main').dataset.frames")
    settle_view(ws);last=frames();sleep(.35);@test frames()==last
    keypress(ws,"Home",36);wait_offset(0)

    wheel(x+w/2,y+title/2,100);@test scroll()==0
    wheel(x+w/2,y+h/2,100);@test scroll()>0
    # Starting a vertical touch gesture on the checkbox must preserve its value.
    tx,ty=control_point(ws,0;kind=10)
    initial=scroll();checked=prop(1)
    swipe(tx,ty,initial<limit()/2 ? -60 : 60)
    @test scroll()!=initial && prop(1)==checked

    cdp(ws,"Emulation.setEmulatedMedia",(features=[(name="prefers-reduced-motion",value="reduce")],))
    try
        tap(2)
        keypress(ws,"End",35)
        wait_offset(limit())
        @test prop(177)==0
    finally
        cdp(ws,"Emulation.setEmulatedMedia",(features=[],))
    end
end

function run_settings_regression()
    run_replays(ARGS;check=(ws,page)->begin
        for (width,height) in ((1920,936),(840,700),(390,480))
            @testset "$width × $height" check_settings_scrolling(ws,page,width,height)
        end
    end)
end

if abspath(PROGRAM_FILE)==@__FILE__
    run_settings_regression()
end
end
