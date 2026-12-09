include("settings_regression.jl")

module SettingsOptionsReplay
include("settings_options_replay.jl")
end

"""Exercise Settings through pointer and keyboard input in the normal canvas viewer."""
function check_settings_slice(ws,out,target)
    raw=SettingsRegression
    mktempdir() do dir
        page=VellumUI.save_desktop(joinpath(dir,"settings.html");target=Symbol(target))
        raw.cdp(ws,"DOM.enable")
        set_replay_viewport(ws,1;width=1920,height=936)
        SettingsOptionsReplay.check_options(ws,page)
        raw.cdp(ws,"Page.navigate",(url="file://"*page,))
        @test timedwait(()->try raw.node(ws,"main[data-state=ready][data-frames]:not([data-frames='0'])")!=0 catch; false end,30)==:ok
        prop(id)=raw.read_property(ws,"Module.readProperty($id)")
        tap(id;kind=14)=raw.pointer(ws,raw.control_point(ws,id;kind)...)
        @test prop(51)===false && prop(52)===false && prop(53)===true
        desktop_shot(ws,out,target,"settings-initial")
        tap(1);tap(217) # Ubuntu-Light
        before=raw.shot(ws,332,156,305,66)
        for _ in 1:4;tap(209);end
        @test prop(104)≈1.20
        @test raw.shot(ws,332,156,305,66).data!=before.data
        tap(220)
        @test raw.shot(ws,332,156,305,66).data==before.data
        tap(217);tap(1)
        tap(228) # Style > Gallery
        tap(14);@test prop(61)=="Right"
        right=raw.shot(ws,839,101,206,29)
        tap(7);@test prop(61)=="Left"
        @test raw.shot(ws,839,101,206,29).data!=right.data
        x,y=raw.control_point(ws,11;kind=15)
        raw.pointer(ws,x,y);raw.keypress(ws,"End",35)
        @test prop(56)==prop(58)
        tap(6);@test prop(56)==prop(60)
        tap(9);@test prop(1)===false && prop(2)=="dark"
        # Both Settings and Backend expose the shared system-theme action.
        tap(0;kind=10);@test prop(1)===true && prop(2)=="system"
        try
            for theme in ("dark","light")
                raw.cdp(ws,"Emulation.setEmulatedMedia",(features=[(name="prefers-color-scheme",value=theme)],))
                sleep(.25)
                desktop_shot(ws,out,target,"settings-system-"*theme)
            end
        finally
            raw.cdp(ws,"Emulation.setEmulatedMedia",(features=[],))
        end
        for (width,height) in ((1920,936),(840,700),(390,480))
            raw.check_settings_scrolling(ws,page,width,height)
        end
    end
end
