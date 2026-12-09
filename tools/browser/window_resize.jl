"""Verify a real edge drag executes the embedded DOM-free Wasm geometry kernel."""
function check_window_resize_kernel(ws,out,target)
    mktempdir() do dir
        spec = VellumUI.floating_window(:resizecheck,"Resize check",(100,100,280,180);body="Resize")
        desktop = VellumUI.mount_desktop(spec;size=(720,560))
        page = try
            Vellum.savehtml(joinpath(dir,"resize.html"),desktop;target=Symbol(target))
        finally
            close(desktop)
        end
        set_replay_viewport(ws,1;width=720,height=560)
        navigate(ws,"file://"*page)
        @test timedwait(()->evaluate(ws,@browser(document.querySelector("main[data-state=ready]")!==nothing))===true,30)===:ok
        desktop_settle(ws,"resize kernel ready")
        @test evaluate(ws,"document.querySelector('main').dataset.resizeKernel") == "wasm"
        before = desktop_rect(ws,desktop_window("resizecheck"))
        count = parse(Int,evaluate(ws,"document.querySelector('main').dataset.resizeKernelCalls"))
        desktop_gesture(ws,desktop_part("resizecheck","resize-w");dx=20,dy=0)
        desktop_settle(ws,"resize west")
        after = desktop_rect(ws,desktop_window("resizecheck"))
        @test after[1] ≈ before[1]+20 atol=1
        @test after[1]+after[3] ≈ before[1]+before[3] atol=1
        @test after[2] ≈ before[2] atol=1
        @test after[4] ≈ before[4] atol=1
        @test parse(Int,evaluate(ws,"document.querySelector('main').dataset.resizeKernelCalls")) > count
    end
end
