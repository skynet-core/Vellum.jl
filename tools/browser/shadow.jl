"""Exercise a collapsed window's smooth shadow, rounded silhouette and idle state."""
function check_window_shadow(ws,out,target)
    mktempdir() do dir
        spec = VellumUI.floating_window(:notes,"Notes",(100,100,280,180);body="Hello from Julia")
        desktop = VellumUI.mount_desktop(spec;size=(720,560))
        page = try
            Vellum.savehtml(joinpath(dir,"notes.html"),desktop;target=Symbol(target))
        finally
            close(desktop)
        end
        try
            for mode in ("light","dark")
                protocol(ws,"Emulation.setEmulatedMedia",(features=[(name="prefers-color-scheme",value=mode)],))
                set_replay_viewport(ws,1;width=720,height=560)
                navigate(ws,"file://"*page)
                @test timedwait(()->evaluate(ws,@browser(document.querySelector("main[data-state=ready]")!==nothing))===true,30)===:ok
                desktop_settle(ws,"shadow ready")
                desktop_gesture(ws,desktop_part("notes","collapse")); desktop_settle(ws,"shadow collapsed")
                box = desktop_rect(ws,desktop_window("notes"))
                @test box[4] < 180
                shot = desktop_shot(ws,out,target,"notes-shadow-$mode")
                x,y,w,h = round.(Int,box)
                middle = x+div(w,2)+1
                # Skip the title's antialiased border; the penumbra must contain
                # a gradual ramp instead of the former three opaque slabs.
                profile = [Int(shot[row,middle].r) for row in y+h+3:y+h+20]
                @test length(unique(profile)) >= 6
                @test maximum(abs.(diff(profile))) <= 4
                @test shot[y+h,x+1] != shot[y+h,x+25]
                trace() = evaluate(ws,"[uiTrace.raf,uiTrace.$target,Number(document.querySelector('main').dataset.frames),Number(document.querySelector('main').dataset.pending)]")
                idle = trace(); sleep(0.2)
                @test trace() == idle && idle[end] == 0
            end
        finally
            protocol(ws,"Emulation.setEmulatedMedia",(features=[],))
        end
    end
end
