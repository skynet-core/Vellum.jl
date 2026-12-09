"""Exercise the shared Link in retained panels and the demo Gallery without network access."""
function check_links(ws,out,target)
    mktempdir() do dir
        page = VellumUI.save_desktop(joinpath(dir,"link-demo.html");target=Symbol(target))
        set_replay_viewport(ws,1;width=1280,height=800)
        navigate(ws,"file://"*page)
        ready = @browser document.querySelector("main[data-state=ready]") !== nothing
        @test timedwait(()->evaluate(ws,ready)===true,30)===:ok
        desktop_settle(ws,"link demo load")
        evaluate(ws,"window.openedLinks=[]; window.open=(u)=>window.openedLinks.push(u); true")
        gallery = desktop_control("gallery","github")
        @test desktop_property(ws,gallery,"tagName") == "A"
        @test desktop_property(ws,gallery,"href") == "https://github.com/skynet-core/Vellum.jl"
        desktop_gesture(ws,gallery); desktop_settle(ws,"gallery link")
        @test evaluate(ws,"window.openedLinks") == ["https://github.com/skynet-core/Vellum.jl"]
        @test desktop_active(ws)[2] == "github"
        protocol(ws,"Input.dispatchKeyEvent",(type="keyDown",key="Enter",code="Enter",windowsVirtualKeyCode=13))
        protocol(ws,"Input.dispatchKeyEvent",(type="keyUp",key="Enter",code="Enter",windowsVirtualKeyCode=13))
        desktop_settle(ws,"gallery keyboard link")
        @test evaluate(ws,"window.openedLinks.length") == 2
        desktop_gesture(ws,desktop_part("settings","collapse"))
        desktop_settle(ws,"collapse settings")
        for _ in 1:6
            desktop_rect(ws,desktop_launcher("code-example")) !== nothing && break
            protocol(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=1260,y=650,deltaX=0,deltaY=-400))
            desktop_settle(ws,"picker scroll")
        end
        desktop_gesture(ws,desktop_launcher("code-example")); desktop_settle(ws,"open code")
        source = desktop_control("code-example","source")
        @test desktop_property(ws,source,"tagName") == "A"
        @test desktop_property(ws,source,"ariaLabel") == "Vellum repository"
        @test desktop_property(ws,desktop_control("code-example","theme"),"ariaLabel") == "Theme"
        desktop_gesture(ws,desktop_control("code-example","theme")); desktop_settle(ws,"reveal bundled source")
        @test desktop_property(ws,desktop_control("code-example","line1"),"textContent") == "using VellumUI # offline example"
        @test desktop_property(ws,desktop_control("code-example","line8"),"textContent") == "p = mount(n, a, b, l); run_window(p); close(p)"
        @test desktop_property(ws,source,"href") == "https://github.com/skynet-core/Vellum.jl"
        desktop_gesture(ws,source); desktop_settle(ws,"source link")
        @test evaluate(ws,"window.openedLinks.length") == 3
        @test desktop_active(ws)[2] == "source"
        initial = evaluate(ws,@browser (() -> d(raf=window.uiTrace.raf,frames=Number(document.querySelector("main").dataset.frames),pending=Number(document.querySelector("main").dataset.pending)))())
        sleep(0.25)
        @test evaluate(ws,@browser (() -> d(raf=window.uiTrace.raf,frames=Number(document.querySelector("main").dataset.frames),pending=Number(document.querySelector("main").dataset.pending)))()) == initial
        @test initial["pending"] == 0
        set_replay_viewport(ws,1;width=390,height=600)
        navigate(ws,"file://"*page)
        @test timedwait(()->evaluate(ws,ready)===true,30)===:ok
        protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,maxTouchPoints=1))
        try
            evaluate(ws,"window.openedLinks=[]; window.open=(u)=>window.openedLinks.push(u); true")
            function touch(selector)
                r = desktop_rect(ws,selector)
                @test r !== nothing
                x,y,w,h = r
                protocol(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=x+w/2,y=y+h/2)]))
                protocol(ws,"Input.dispatchTouchEvent",(type="touchEnd",touchPoints=[]))
                sleep(0.1); desktop_settle(ws,selector)
            end
            touch("[data-key=welcome-continue]")
            for _ in 1:4
                desktop_rect(ws,desktop_launcher("code-example")) !== nothing && break
                protocol(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=195,y=120)]))
                protocol(ws,"Input.dispatchTouchEvent",(type="touchMove",touchPoints=[(x=195,y=30)]))
                protocol(ws,"Input.dispatchTouchEvent",(type="touchEnd",touchPoints=[]))
                desktop_settle(ws,"scroll compact picker")
            end
            touch(desktop_launcher("code-example"))
            touch(source)
            @test evaluate(ws,"window.openedLinks.length") == 1
            @test desktop_active(ws)[2] == "source"
        finally
            protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=false,))
        end
        p = VellumUI.mount(VellumUI.Link(:site,"Open local test","https://example.test/";opener=u->error("Julia opener must not run in browser")),
                           VellumUI.Label(:count,(:site,),n->string(n)))
        standalone = Vellum.savehtml(joinpath(dir,"standalone-link.html"),p;target=Symbol(target))
        close(p)
        set_replay_viewport(ws,1;width=600,height=400)
        navigate(ws,"file://"*standalone)
        @test timedwait(()->evaluate(ws,ready)===true,30)===:ok
        evaluate(ws,"window.openedLinks=[]; window.open=(u)=>window.openedLinks.push(u); true")
        anchor = desktop_control("__panel","site")
        @test desktop_property(ws,anchor,"tagName") == "A"
        desktop_gesture(ws,anchor); desktop_settle(ws,"standalone link")
        @test evaluate(ws,"window.openedLinks") == ["https://example.test/"]
        @test desktop_property(ws,desktop_control("__panel","count"),"textContent") == "1"
    end
end
