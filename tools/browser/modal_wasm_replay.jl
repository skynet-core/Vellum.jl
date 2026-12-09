# Exercise the standalone desktop export using physical canvas coordinates and
# browser input. The text bridge exists only while the Name field is edited.
include("window_chrome_wasm_replay.jl")

function replay_modals(ws, path)
    function viewport(w,h)
        cdp(ws,"Emulation.setDeviceMetricsOverride",(width=w,height=h,deviceScaleFactor=1,mobile=false))
        node(ws,"main[data-state=ready] canvas")==0 && return
        function resized()
            canvas = node(ws,"main canvas")
            model = cdp(ws,"DOM.getBoxModel",(nodeId=canvas,))["model"]
            # Account for the border around the standalone stage.
            abs(model["width"]-w)<=2 && abs(model["height"]-h)<=2
        end
        @test timedwait(resized,5)==:ok
    end
    viewport(1920,936)
    cdp(ws,"Emulation.setEmulatedMedia",
        (features=[(name="prefers-color-scheme",value="light")],))
    cdp(ws,"Page.navigate",(url=startswith(path,"http") ? path : "file://"*abspath(path),))
    @test timedwait(()->try node(ws,"main[data-state=ready]")!=0 catch; false end,30)==:ok
    win = window_path(ws,"modals")
    ident = Int(read_property(ws,"$win.interactionId"))
    function click_action(window,kind,id)
        box = wasm_input_bounds(ws,window,kind,id)
        isnothing(box) && error("Missing Wasm action ($window, $kind, $id)")
        pointer(ws,box["x"]+box["w"]/2,box["y"]+box["h"]/2)
    end
    click_action(-1,12,ident)
    @test read_property(ws,"$win.open")
    open_user() = click_action(ident,37,1)
    open_save() = click_action(ident,37,2)
    escape() = keypress(ws,"Escape",27)
    key(key,code) = keypress(ws,key,code)
    luminance(x,y) = Int(shot(ws,x,y,1,1)[1,1].r)
    background() = luminance(300,750)
    base = background()
    @test base>0
    points = ((65,880),(1700,13),(1850,910),(300,750))
    unshaded = map(p->luminance(p...),points)
    app = wasm_property(ws,41)
    open_user()
    @test node(ws,"main [data-key^=modal-open],main [data-key^=demo-modal],main dialog")==0
    shaded = background()
    for (point,original) in zip(points,unshaded)
        @test abs(luminance(point...)-original*(1-100/255))<=2
    end
    @test luminance(960,458)>shaded
    if haskey(ENV,"VELLUM_MODAL_SCREENSHOTS")
        filename = replace(basename(path),r"[^\w.-]"=>"_")*".png"
        write(joinpath(ENV["VELLUM_MODAL_SCREENSHOTS"],filename),
              base64decode(cdp(ws,"Page.captureScreenshot",(format="png",))["data"]))
    end
    picker_scroll = wasm_property(ws,47)
    cdp(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=1850,y=650,deltaX=0,deltaY=220))
    @test wasm_property(ws,47)==picker_scroll
    pointer(ws,296,13) # Dismiss by clicking the HTTP tab under the backdrop.
    @test timedwait(()->background()==base,3)==:ok
    @test wasm_property(ws,41)==app
    key("Enter",13) # The launcher recovers keyboard focus on dismissal.
    @test timedwait(()->background()==shaded,3)==:ok
    viewport(1280,800)
    @test timedwait(()->luminance(640,390)>luminance(300,750),3)==:ok
    pointer(ws,640,387)
    function name_value()
        editor = node(ws,"textarea[aria-label='Name']")
        editor==0 && return nothing
        tree = cdp(ws,"Accessibility.getPartialAXTree",(nodeId=editor,fetchRelatives=false))
        return get(get(first(tree["nodes"]),"value",Dict()),"value",nothing)
    end
    @test name_value()=="John Doe"
    cdp(ws,"Input.insertText",(text="Ada",))
    edited_name = name_value()
    @test edited_name isa String && occursin("Ada",edited_name)
    key("Tab",9)
    key("ArrowDown",40)
    escape() # Close the role list, leaving Edit User open.
    @test luminance(640,390)>luminance(300,750)
    viewport(1920,936)
    pointer(ws,960+95,468+46) # Save, opening a confirmation over the editor.
    @test timedwait(()->background()<shaded,3)==:ok
    escape()
    @test timedwait(()->background()==shaded,3)==:ok
    pointer(ws,960+95,468+46)
    pointer(ws,960+50,468+39) # No Thanks returns to Edit User.
    @test timedwait(()->background()==shaded,3)==:ok
    escape()
    @test timedwait(()->background()==base,3)==:ok
    open_user()
    pointer(ws,960,455)
    @test name_value()==edited_name
    escape()
    open_save()
    pointer(ws,960-51,468+39)
    escape() # Saving owns input until its progress completes.
    @test background()==shaded
    @test timedwait(()->background()==base,6)==:ok
    @test read_property(ws,"$win.open") && wasm_property(ws,41)==app
end

if abspath(PROGRAM_FILE)==@__FILE__
    run_replays(ARGS;check=replay_modals)
end
