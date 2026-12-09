"""Exercise top-level app state and visible-only animation."""
function check_top_apps(ws,out,target)
    mktempdir() do dir
        page = VellumUI.save_desktop(joinpath(dir,"apps.html");target=Symbol(target))
        set_replay_viewport(ws,1;width=1280,height=800)
        navigate(ws,"file://"*page)
        @test timedwait(()->evaluate(ws,@browser(document.querySelector("main[data-state=ready]")!==nothing))===true,30)===:ok
        desktop_settle(ws,"apps ready")
        hit(key) = "[data-key='"*key*"']:not([hidden])"
        desktop_gesture(ws,hit("app-clock"))
        @test timedwait(()->desktop_rect(ws,hit("app-clock-settings")) !== nothing,15) === :ok
        desktop_gesture(ws,hit("app-clock-settings"))
        @test timedwait(()->desktop_rect(ws,hit("app-clock-pause")) !== nothing,15) === :ok
        desktop_gesture(ws,hit("app-clock-pause")); desktop_settle(ws,"clock paused")
        @test desktop_rect(ws,hit("app-clock-depth")) !== nothing
        @test parse(Int,desktop_property(ws,hit("app-clock-count"),"textContent")) > 0
        before = evaluate(ws,"Number(document.querySelector('main').dataset.frames)")
        sleep(1.2)
        @test evaluate(ws,"Number(document.querySelector('main').dataset.frames)") == before
        desktop_gesture(ws,hit("app-clock-settings")); desktop_settle(ws,"collapse clock settings")
        clock_view = hit("app-clock-view")
        clock_rect = desktop_rect(ws,clock_view)
        clock_before = desktop_shot(ws,out,target,"clock-before-rotation")
        desktop_gesture(ws,clock_view;fx=0.6,fy=0.6,dx=110)
        clock_after = desktop_shot(ws,out,target,"clock-after-rotation")
        @test desktop_changed(clock_before,clock_after,clock_rect) > 100
        desktop_gesture(ws,hit("app-clock-settings")); desktop_settle(ws,"open clock settings")
        desktop_gesture(ws,hit("app-clock-zoom-value"))
        protocol(ws,"Input.dispatchKeyEvent",(type="keyDown",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
        protocol(ws,"Input.dispatchKeyEvent",(type="keyUp",key="a",code="KeyA",modifiers=2,windowsVirtualKeyCode=65))
        protocol(ws,"Input.insertText",(text="0",))
        desktop_settle(ws,"zero clock zoom")
        @test desktop_property(ws,hit("app-clock-count"),"textContent") == "0"
        desktop_gesture(ws,hit("app-clock-reset"))
        @test timedwait(()->desktop_property(ws,hit("app-clock-zoom"),"value") == "0.25",10) === :ok
        desktop_gesture(ws,hit("app-clock-pause")); desktop_settle(ws,"pause reset clock")
        desktop_gesture(ws,hit("app-paint3d")); desktop_settle(ws,"paint")
        canvas = hit("app-paint-canvas")
        old = desktop_shot(ws,out,target,"paint-before")
        rect = desktop_rect(ws,canvas)
        desktop_gesture(ws,canvas;dx=35,dy=18)
        painted = desktop_shot(ws,out,target,"paint-after")
        @test desktop_changed(old,painted,rect) > 5
        desktop_gesture(ws,hit("app-paint-mode")); desktop_settle(ws,"rotate mode")
        desktop_gesture(ws,canvas;dx=25,dy=12)
        rotated = desktop_shot(ws,out,target,"paint-rotated")
        @test desktop_changed(painted,rotated,rect) > 5
        desktop_gesture(ws,hit("app-rendering")); desktop_settle(ws,"rendering")
        @test desktop_rect(ws,hit("app-render-count")) !== nothing
        set_replay_viewport(ws,1;width=320,height=600)
        navigate(ws,"file://"*page)
        @test timedwait(()->evaluate(ws,@browser(document.querySelector("main[data-state=ready]")!==nothing))===true,30)===:ok
        desktop_gesture(ws,"[data-key='welcome-continue']"); desktop_settle(ws,"mobile app tabs")
        for key in ("app-http","app-clock","app-paint3d","app-rendering")
            @test desktop_rect(ws,hit(key)) !== nothing
        end
    end
end
