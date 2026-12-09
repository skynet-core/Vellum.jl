"""Exercise the retained Code Example in the demo and standalone desktop."""
function check_code_example(ws,out,target)
    mktempdir() do dir
        demo = VellumUI.save_desktop(joinpath(dir,"demo-$target.html");target=Symbol(target))
        set_replay_viewport(ws,1;width=1280,height=800)
        navigate(ws,"file://"*demo)
        @test timedwait(()->evaluate(ws,@browser(document.querySelector("main[data-state=ready]")!==nothing))===true,30)===:ok
        desktop_settle(ws,"demo load")
        @test all(key -> desktop_rect(ws,desktop_window(key)) !== nothing,("about","gallery","scene","settings"))
        @test desktop_rect(ws,desktop_window("code-example")) === nothing
        desktop_gesture(ws,desktop_part("settings","collapse"))
        desktop_settle(ws,"collapse settings")
        for _ in 1:6
            desktop_rect(ws,desktop_launcher("code-example")) !== nothing && break
            protocol(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=1260,y=650,deltaX=0,deltaY=-400))
            desktop_settle(ws,"picker scroll")
        end
        @test desktop_rect(ws,desktop_launcher("code-example")) !== nothing
        desktop_gesture(ws,desktop_launcher("code-example")); desktop_settle(ws,"open code example")
        @test desktop_rect(ws,desktop_window("code-example")) !== nothing
        @test desktop_property(ws,desktop_control("code-example","message"),"textContent") == "Arthur is 42"
        set_replay_viewport(ws,1;width=390,height=600)
        navigate(ws,"file://"*demo)
        @test timedwait(()->evaluate(ws,@browser(document.querySelector("main[data-state=ready]")!==nothing))===true,30)===:ok
        protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,maxTouchPoints=1))
        try
            function touch(selector)
                rect = desktop_rect(ws,selector)
                @test rect !== nothing
                x,y,w,h = rect
                protocol(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=x+w/2,y=y+h/2)]))
                protocol(ws,"Input.dispatchTouchEvent",(type="touchEnd",touchPoints=[]))
                sleep(0.1)
                desktop_settle(ws,selector)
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
            @test desktop_property(ws,desktop_control("code-example","message"),"textContent") == "Arthur is 42"
        finally
            protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=false,))
        end
        p = VellumUI.code_example()
        p_other = VellumUI.code_example()
                        d = VellumUI.mount_desktop(VellumUI.floating_window(:code,"Code Example",(30,50,400,500);body=p),VellumUI.floating_window(:code2,"Second Example",(490,50,400,500);body=p_other);size=(900,800))
        page = Vellum.savehtml(joinpath(dir,"code-$target.html"),d;target=Symbol(target))
        VellumUI.close(d); VellumUI.close(p); VellumUI.close(p_other)
        set_replay_viewport(ws,1;width=900,height=800)
        navigate(ws,"file://"*page)
        @test timedwait(()->evaluate(ws,@browser(document.querySelector("main[data-state=ready]")!==nothing))===true,30)===:ok
        desktop_settle(ws,"code load")
        ctl(key) = desktop_control("code",key)
        output(key) = desktop_property(ws,ctl(key),"textContent")
        @test output("message") == "Arthur is 42"
        desktop_gesture(ws,ctl("plus")); desktop_settle(ws,"increment")
        @test output("message") == "Arthur is 43"
        @test output("state") == "name = Arthur; age = 43"
        @test desktop_rect(ws,ctl("code_theme-1")) === nothing
        collapsed_rect = desktop_rect(ws,ctl("line2"))
        collapsed = desktop_shot(ws,out,target,"theme-collapsed-before")
        @test output("line1") == "using VellumUI # offline example"
        desktop_gesture(ws,ctl("theme")); desktop_settle(ws,"theme")
        @test output("line1") == "using VellumUI # offline example"
        @test output("line8") == "p = mount(n, a, b, l); run_window(p); close(p)"
        code_rect = desktop_rect(ws,ctl("line2"))
        @test code_rect !== nothing
        function syntax_shot(name)
            desktop_settle(ws,name)
            wait_replay_frame(ws)
            data = protocol(ws,"Page.captureScreenshot",(format="png",fromSurface=true))["data"]
            path = joinpath(out,"$target-$name.png")
            write(path,base64decode(data))
            return Vellum.read_image(path)
        end
        light = syntax_shot("code-light")
        x,y,w,h = round.(Int,code_rect)
        pixels = [light[row,col] for row in max(1,y+1):min(light.height,y+h), col in max(1,x+1):min(light.width,x+w)]
        @test any(c -> Int(c.b)>Int(c.r)+20 && Int(c.b)>Int(c.g)+10,pixels)
        @test any(c -> Int(c.g)>Int(c.r)+15 && Int(c.g)>Int(c.b)+15,pixels)
        desktop_gesture(ws,ctl("code_theme-1")); desktop_settle(ws,"dark syntax theme")
        @test desktop_property(ws,ctl("code_theme-1"),"checked") === true
        dark = syntax_shot("code-dark")
        @test desktop_changed(light,dark,code_rect) > 100
        @test output("line2") == "n = TextField(:name; text=\"Arthur\")"
        desktop_gesture(ws,ctl("theme")); desktop_settle(ws,"collapse theme")
        @test desktop_rect(ws,ctl("code_theme-1")) === nothing
        collapsed_again = desktop_shot(ws,out,target,"theme-collapsed-after")
        @test desktop_changed(collapsed,collapsed_again,collapsed_rect) > 0
        desktop_gesture(ws,ctl("theme")); desktop_settle(ws,"reopen theme")
        @test desktop_property(ws,ctl("code_theme-1"),"checked") === true
        target == "canvas" && desktop_shot(ws,out,target,"wide-theme")
        desktop_gesture(ws,ctl("name")); protocol(ws,"Input.dispatchKeyEvent",(type="keyDown",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65)); protocol(ws,"Input.dispatchKeyEvent",(type="keyUp",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65)); protocol(ws,"Input.insertText",(text="Mira",)); desktop_settle(ws,"name edit")
        @test output("message") == "Mira is 43"
                        @test desktop_property(ws,desktop_control("code2","message"),"textContent") == "Arthur is 42"
        desktop_gesture(ws,ctl("age-drag")); desktop_settle(ws,"drag age")
        @test output("message") == "Mira is 60"
        desktop_gesture(ws,ctl("age")); protocol(ws,"Input.dispatchKeyEvent",(type="keyDown",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65)); protocol(ws,"Input.dispatchKeyEvent",(type="keyUp",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65)); protocol(ws,"Input.insertText",(text="a9",)); desktop_settle(ws,"reject mixed text")
        @test output("message") == "Mira is 60"
        desktop_gesture(ws,ctl("age")); protocol(ws,"Input.dispatchKeyEvent",(type="keyDown",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65)); protocol(ws,"Input.dispatchKeyEvent",(type="keyUp",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65)); protocol(ws,"Input.insertText",(text="999",)); desktop_settle(ws,"age clamp")
        @test output("message") == "Mira is 120"
        desktop_gesture(ws,desktop_part("code","close")); desktop_settle(ws,"close")
        @test desktop_rect(ws,desktop_window("code")) === nothing
        desktop_gesture(ws,desktop_launcher("code")); desktop_settle(ws,"reopen")
        @test output("message") == "Mira is 120"
        @test desktop_property(ws,ctl("code_theme-1"),"checked") === true
        @test desktop_active(ws)[1] == "code"
        set_replay_viewport(ws,1;width=390,height=600)
        desktop_settle(ws,"narrow")
        protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,maxTouchPoints=1))
        try
            rect = desktop_rect(ws,ctl("name"))
            @test rect !== nothing
            x,y,w,h = rect
            protocol(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=x+w/2,y=y+h/2)]))
            protocol(ws,"Input.dispatchTouchEvent",(type="touchEnd",touchPoints=[]))
            protocol(ws,"Input.dispatchKeyEvent",(type="keyDown",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
            protocol(ws,"Input.dispatchKeyEvent",(type="keyUp",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
            protocol(ws,"Input.insertText",(text="Nora",))
            desktop_settle(ws,"narrow typing")
            @test output("message") == "Nora is 120"
            target == "canvas" && desktop_shot(ws,out,target,"narrow-theme")
            counters() = evaluate(ws,@browser (() -> d(raf=window.uiTrace.raf,frames=Number(document.querySelector("main").dataset.frames),pending=Number(document.querySelector("main").dataset.pending)))())
            initial = counters(); sleep(0.3)
            @test counters() == initial
            @test initial["pending"] == 0
        finally
            protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=false,))
        end
        p2 = VellumUI.mount(VellumUI.NumberField(:odd,0:5;value=0),VellumUI.NumberField(:bounded,10:20;value=15),VellumUI.Label(:out,(:odd,:bounded),(a,b)->string(a,",",b)))
        d2 = VellumUI.mount_desktop(VellumUI.floating_window(:numeric,"Numeric",(30,50,400,300);body=p2);size=(900,800))
        page2 = Vellum.savehtml(joinpath(dir,"numeric-$target.html"),d2;target=Symbol(target))
        close(d2); close(p2)
        set_replay_viewport(ws,1;width=900,height=800)
        navigate(ws,"file://"*page2)
        @test timedwait(()->evaluate(ws,@browser(document.querySelector("main[data-state=ready]")!==nothing))===true,30)===:ok
        desktop_gesture(ws,desktop_control("numeric","odd-drag")); desktop_settle(ws,"nearest even")
        @test desktop_property(ws,desktop_control("numeric","out"),"textContent") == "2,15"
        desktop_gesture(ws,desktop_control("numeric","bounded"))
        protocol(ws,"Input.dispatchKeyEvent",(type="keyDown",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
        protocol(ws,"Input.dispatchKeyEvent",(type="keyUp",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
        protocol(ws,"Input.insertText",(text="1",)); desktop_settle(ws,"bounded draft")
        @test desktop_property(ws,desktop_control("numeric","out"),"textContent") == "2,10"
        desktop_gesture(ws,desktop_control("numeric","odd-drag")); desktop_settle(ws,"normalize draft")
        @test desktop_property(ws,desktop_control("numeric","bounded"),"value") == "10"
                        desktop_gesture(ws,desktop_control("numeric","bounded"))
                        protocol(ws,"Input.dispatchKeyEvent",(type="keyDown",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
                        protocol(ws,"Input.dispatchKeyEvent",(type="keyUp",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
                        protocol(ws,"Input.imeSetComposition",(text="a9",selectionStart=2,selectionEnd=2))
                        @test desktop_property(ws,desktop_control("numeric","bounded"),"value") == "a9"
                        protocol(ws,"Input.insertText",(text="a9",)); desktop_settle(ws,"invalid composition")
                        @test desktop_property(ws,desktop_control("numeric","bounded"),"value") == "10"
                        @test desktop_property(ws,desktop_control("numeric","out"),"textContent") == "2,10"
                        protocol(ws,"Input.dispatchKeyEvent",(type="keyDown",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
                        protocol(ws,"Input.dispatchKeyEvent",(type="keyUp",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
                        protocol(ws,"Input.imeSetComposition",(text="12",selectionStart=2,selectionEnd=2))
                        protocol(ws,"Input.insertText",(text="12",)); desktop_settle(ws,"valid composition")
                        @test desktop_property(ws,desktop_control("numeric","out"),"textContent") == "2,12"
    end
end
