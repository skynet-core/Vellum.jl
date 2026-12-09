"""Qualify fresh About exports and the narrow welcome/picker with offline input."""
function check_about_workflow(ws,out,target)
    mktempdir() do dir
        page = VellumUI.save_desktop(joinpath(dir,"about.html");target=Symbol(target))
        ready = @browser document.querySelector("main[data-state=ready]") !== nothing
        function load_at(width,height)
            set_replay_viewport(ws,1;width,height)
            navigate(ws,"file://"*page)
            timedwait(()->evaluate(ws,ready)===true,30)===:ok || error("About desktop did not load")
            desktop_settle(ws,"About load")
        end
        function tap(selector)
            rect = desktop_rect(ws,selector)
            @test rect !== nothing
            x,y,w,h = rect
            protocol(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=x+w/2,y=y+h/2)]))
            protocol(ws,"Input.dispatchTouchEvent",(type="touchEnd",touchPoints=[]))
            sleep(0.1)
            desktop_settle(ws,selector)
        end
        load_at(1280,800)
        about = desktop_window("about")
        @test desktop_rect(ws,about) !== nothing
        code = desktop_property(ws,desktop_control("about","about-example"),"textContent")
        @test code == "using VellumUI\npanel = mount(\n    Label(:message, \"Hello\"))\nrun_window(panel)\nclose(panel)"
        @test evaluate(ws,"window.openedAbout=''; window.open=(url)=>{window.openedAbout=url}; true") === true
        for (key,url) in (("about-docs","https://github.com/skynet-core/Vellum.jl/wiki"),
                          ("about-source","https://github.com/skynet-core/Vellum.jl"),
                          ("about-julia","https://julialang.org/"),
                          ("about-font","https://github.com/skynet-core/Vellum.jl/blob/main/packages/VellumUI/assets/UFL.txt"))
            @test desktop_rect(ws,desktop_control("about",key)) !== nothing
            @test desktop_property(ws,desktop_control("about",key),"tagName") == "A"
            @test desktop_property(ws,desktop_control("about",key),"href") == url
            desktop_gesture(ws,desktop_control("about",key))
            @test evaluate(ws,"window.openedAbout") == url
        end
        desktop_gesture(ws,desktop_part("about","close")); desktop_settle(ws,"close About")
        @test desktop_rect(ws,about) === nothing
        desktop_gesture(ws,desktop_launcher("about")); desktop_settle(ws,"reopen About")
        @test desktop_rect(ws,about) !== nothing
        @test evaluate(ws,"document.activeElement.closest('[data-window]')?.dataset.window") == "about"
        counters() = evaluate(ws,@browser (() -> d(raf=window.uiTrace.raf,frames=Number(document.querySelector("main").dataset.frames),pending=Number(document.querySelector("main").dataset.pending)))())
        initial = counters(); sleep(0.25)
        @test counters() == initial
        @test initial["pending"] == 0
        set_replay_viewport(ws,1;width=390,height=480)
        @test timedwait(()->desktop_rect(ws,desktop_launcher("scene")) !== nothing,10;pollint=0.02) === :ok
        desktop_settle(ws,"wide-to-narrow picker")
        @test desktop_rect(ws,desktop_launcher("scene")) !== nothing
        @test desktop_rect(ws,"[data-key='welcome-scroll']") === nothing
        load_at(390,480)
        protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,maxTouchPoints=1))
        try
            @test desktop_rect(ws,"[data-key='welcome-scroll']") !== nothing
            @test desktop_rect(ws,"[data-key='welcome-continue']") === nothing
            @test desktop_rect(ws,about) === nothing
            @test desktop_property(ws,"[data-key='welcome-example']","textContent") == code
            @test evaluate(ws,"window.openedAbout=''; window.open=(url)=>{window.openedAbout=url}; true") === true
            tap("[data-key='welcome-docs']")
            @test evaluate(ws,"window.openedAbout") == "https://github.com/skynet-core/Vellum.jl/wiki"
            evaluate(ws,"document.querySelector('[data-key=welcome-scroll]').focus(); true")
            protocol(ws,"Input.dispatchKeyEvent",(type="keyDown",key="End",code="End",windowsVirtualKeyCode=35))
            protocol(ws,"Input.dispatchKeyEvent",(type="keyUp",key="End",code="End",windowsVirtualKeyCode=35))
            desktop_settle(ws,"keyboard scroll to Continue")
            @test desktop_rect(ws,"[data-key='welcome-continue']") !== nothing
            protocol(ws,"Input.dispatchKeyEvent",(type="keyDown",key="Home",code="Home",windowsVirtualKeyCode=36))
            protocol(ws,"Input.dispatchKeyEvent",(type="keyUp",key="Home",code="Home",windowsVirtualKeyCode=36))
            desktop_settle(ws,"keyboard scroll to top")
            @test desktop_rect(ws,"[data-key='welcome-continue']") === nothing
            protocol(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=380,y=380,deltaX=0,deltaY=500))
            desktop_settle(ws,"wheel scroll to Continue")
            @test desktop_rect(ws,"[data-key='welcome-continue']") !== nothing
            protocol(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=380,y=380,deltaX=0,deltaY=-500))
            desktop_settle(ws,"wheel scroll to top")
            evaluate(ws,"window.openedAbout=''; true")
            protocol(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=100,y=360)]))
            protocol(ws,"Input.dispatchTouchEvent",(type="touchMove",touchPoints=[(x=100,y=140)]))
            protocol(ws,"Input.dispatchTouchEvent",(type="touchEnd",touchPoints=[]))
            desktop_settle(ws,"touch scroll to Continue")
            @test desktop_rect(ws,"[data-key='welcome-continue']") !== nothing
            @test evaluate(ws,"window.openedAbout") == ""
            tap("[data-key='welcome-continue']")
            @test desktop_rect(ws,desktop_launcher("about")) !== nothing
            tap(desktop_launcher("scene"))
            @test desktop_rect(ws,desktop_window("scene")) !== nothing
            @test evaluate(ws,"document.activeElement.closest('[data-window]')?.dataset.window") == "scene"
            tap("[data-key='picker']")
            tap(desktop_launcher("about"))
            @test desktop_rect(ws,about) !== nothing
            tap(desktop_part("about","close"))
            @test desktop_rect(ws,about) === nothing
            tap("[data-key='picker']")
            tap(desktop_launcher("about"))
            @test desktop_rect(ws,about) !== nothing
            @test evaluate(ws,"document.activeElement.closest('[data-window]')?.dataset.window") == "about"
            initial = counters(); sleep(0.25)
            @test counters() == initial
            @test initial["pending"] == 0
        finally
            protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=false,))
        end
    end
end
