"""Count scheduling and renderer submissions independently of the retained panel's own counters."""
const retained_ui_probe = @browser () -> begin
    window.uiTrace = d(raf=0,canvas=0,webgl2=0,webgpu=0,pointer=-1)
    @var watch = (proto,method,counter)->begin
        proto[method] = @new Proxy(proto[method],d(apply=(fn,self,args)->begin
            if counter==="raf" || counter==="webgpu" || self.canvas.isConnected
                window.uiTrace[counter] = window.uiTrace[counter]+1
            end
            return Reflect.apply(fn,self,args)
        end))
    end
    watch(window,"requestAnimationFrame","raf")
    watch(CanvasRenderingContext2D.prototype,"clearRect","canvas")
    watch(WebGL2RenderingContext.prototype,"drawArraysInstanced","webgl2")
    if window.GPUQueue
        watch(GPUQueue.prototype,"submit","webgpu")
    end
    document.addEventListener("gotpointercapture",ev->begin
        if ev.target.dataset.key==="level" && ev.pointerType==="touch"
            window.uiTrace.pointer = ev.pointerId
        end
    end)
end

"""Exercise the standalone tutorial with native browser input and inspect its composited pixels."""
function check_retained_ui(ws,dir)
    probe = protocol(ws,"Page.addScriptToEvaluateOnNewDocument",(source=retained_ui_probe*"()",))["identifier"]
    protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,))
    try
        for target in ("canvas","webgl2","webgpu")
            @testset "$target live panel" begin
                lesson = run_tutorial("ui_demo",dir;renderer=target)
                panel = Base.invokelatest(getproperty,lesson,:panel)
                Base.invokelatest(check_workspace_browser,ws,joinpath(dir,"ui-demo.html"),target,panel)
                page = joinpath(dir,"editor-fixture.html")
                Base.invokelatest() do
                    ui = lesson.VellumUI
                    fixture = ui.mount(ui.TextField(:name;text="Mira"),ui.Slider(:level,0:100;value=100),
                        ui.Label(:summary,(:name,:level),(n,v)->"$n at $v%"))
                    try
                        ui.focus!(fixture,:name)
                        Vellum.savehtml(page,fixture;target=Symbol(target))
                    finally
                        close(fixture)
                    end
                end
                check_retained_ui_target(ws,page,target)
                Base.invokelatest(check_disabled_browser_button,ws,dir,target,parentmodule(typeof(panel)))
            end
        end
    finally
        protocol(ws,"Page.removeScriptToEvaluateOnNewDocument",(identifier=probe,))
        protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=false,))
        set_replay_viewport(ws,1)
    end
end

"""Use real browser input and the accessibility tree to verify a disabled public Button."""
function check_disabled_browser_button(ws,dir,target,ui;floating=false)
    panel = ui.mount(ui.Button(:start,"Start check"),ui.Button(:stop,"Stop check";enabled=false),
        ui.TextField(:next),ui.Label(:caption,"Actions"),ui.Label(:counts,(:start,:stop),(a,b)->"$a / $b"))
    model = panel
    try
        ui.focus!(panel,:start)
        if floating
            model = ui.mount_desktop(ui.floating_window(:buttons,"Actions",(90,65,340,340);body=panel))
        end
        set_replay_viewport(ws,1;width=900,height=700)
        control(key) = (floating ? desktop_window("buttons")*" " : "")*"[data-key='$key']"
        read_prop(key,property) = desktop_property(ws,control(key),property)
        active_key() = evaluate(ws,"document.activeElement.dataset.key")
        function open_snapshot(state)
            name = "$(floating ? "floating" : "panel")-$state-$target.html"
            path = Vellum.savehtml(joinpath(dir,name),model;target=Symbol(target))
            navigate(ws,"file://"*path)
            selector = JSON.json("main[data-state=ready] "*control("stop"))
            ready = "location.pathname.endsWith('/$name')&&document.querySelector($selector)!==null"
            timedwait(()->evaluate(ws,ready)===true,20) === :ok || error("Could not mount $state $target button")
        end
        open_snapshot("disabled")
        @test read_prop("stop","disabled") === true
        @test read_prop("caption","textContent") == "Actions"
        nodes = protocol(ws,"Accessibility.getFullAXTree")["nodes"]
        stop = filter(nodes) do node
            !node["ignored"] && get(get(node,"role",Dict()),"value",nothing) == "button" &&
                get(get(node,"name",Dict()),"value",nothing) == "Stop check"
        end
        @test length(stop) == 1 && any(p->p["name"]=="disabled" && p["value"]["value"]===true,
                                      get(only(stop),"properties",[]))
        @test active_key() == "start"
        press_browser_key(ws,"Tab","Tab",9)
        @test active_key() == "next"
        desktop_gesture(ws,control("stop"))
        desktop_settle(ws,"click disabled button")
        @test read_prop("counts","textContent") == "0 / 0"
        desktop_gesture(ws,control("start"))
        desktop_settle(ws,"click enabled button")
        @test read_prop("counts","textContent") == "1 / 0"
        @test ui.value(panel,:start) == ui.value(panel,:stop) == 0

        @test ui.set_enabled!(panel,:stop,true)
        ui.focus!(panel,:stop)
        open_snapshot("enabled")
        @test read_prop("stop","disabled") === false
        @test active_key() == "stop"
        protocol(ws,"Input.dispatchKeyEvent",(type="keyDown",key="Enter",code="Enter",windowsVirtualKeyCode=13,text="\r"))
        protocol(ws,"Input.dispatchKeyEvent",(type="keyUp",key="Enter",code="Enter",windowsVirtualKeyCode=13))
        desktop_settle(ws,"activate re-enabled button")
        @test read_prop("counts","textContent") == "0 / 1"
    finally
        model === panel || close(model)
        close(panel)
    end
end

"""Navigate the exported workspace, exercise bindings across pages, and sample the rendered swatch."""
function check_workspace_browser(ws,page,target,panel)
    viewport(w,h) = protocol(ws,"Emulation.setDeviceMetricsOverride",
                             (width=w,height=h,deviceScaleFactor=1,mobile=false))
    viewport(840,520)
    navigate(ws,"file://"*page)
    state() = evaluate(ws,@browser document.querySelector("main").dataset.page)
    ready = @browser document.querySelector("main[data-state=ready][data-page=gallery]")!==nothing
    timedwait(()->evaluate(ws,ready)===true,30)===:ok ||
        error("$target workspace did not start: "*string(evaluate(ws,@browser document.body.innerText)))
    rect(key) = evaluate(ws,"(()=>{const r=document.querySelector('[data-key="*key*"]').getBoundingClientRect();return [r.x,r.y,r.width,r.height]})()")
    output(key) = evaluate(ws,"document.querySelector('[data-key="*key*"]').textContent")
    function click(key,fraction=0.5)
        x,y,w,h = rect(key)
        point=(x=x+w*fraction,y=y+h/2)
        for event in ("mousePressed","mouseReleased")
            protocol(ws,"Input.dispatchMouseEvent",(type=event,button="left",clickCount=1,point...))
        end
    end
    function matches_layout(size,page)
        actual = evaluate(ws,@browser Array.from(document.querySelectorAll("[data-key]"),el->begin
            @var r = el.getBoundingClientRect()
            return [el.dataset.key,r.x,r.y,r.width,r.height]
        end))
        ui = parentmodule(typeof(panel))
        return length(actual)==length(panel.widgets) && all(actual) do row
            index = panel.rows[Symbol(row[1])]
            native = Base.invokelatest(ui.widget_bounds,panel.pages,size,length(actual),index,page)
            all(isapprox.(native,row[2:5];atol=0.04))  # Chromium rounds CSS layout to 1/64 px.
        end
    end
    evaluate(ws,@browser window.savedField=document.querySelector("[data-key=name]"))
    @test timedwait(()->matches_layout((840,520),2),5)===:ok
    @test rect("gallery")[1] < rect("shape")[1]
    @test rect("name")[3]==0
    @test output("style")=="Mira · Bevel · 4 px"
    @test output("history")=="0 · Round · 4 px · Snap true"
    click("shape",0.1)
    @test occursin("Round",output("style"))
    press_browser_key(ws,"End","End",35)
    @test occursin("Square",output("style"))
    click("snap")
    @test evaluate(ws,@browser document.querySelector("[data-key=snap]").checked)===false
    press_browser_key(ws," ","Space",32)
    @test evaluate(ws,@browser document.querySelector("[data-key=snap]").checked)===true
    @test output("history")=="0 · Round · 4 px · Snap true"
    click("apply")
    @test output("history")=="1 · Square · 4 px · Snap true"
    # A real Enter generates a carriage-return keypress in Chromium.
    protocol(ws,"Input.dispatchKeyEvent",(type="keyDown",key="Enter",code="Enter",windowsVirtualKeyCode=13,text="\r"))
    protocol(ws,"Input.dispatchKeyEvent",(type="keyUp",key="Enter",code="Enter",windowsVirtualKeyCode=13))
    @test output("history")=="2 · Square · 4 px · Snap true"
    click("colors")
    @test timedwait(()->state()=="colors" && matches_layout((840,520),3),5)===:ok
    @test output("swatch") == "#2080A0"
    x,y,w,h = rect("swatch")
    patch=(x=x,y=y,width=w,height=h)
    before = capture_replay_pixels(ws,patch)
    click("red",0.999)
    @test timedwait(()->output("swatch")=="#FF80A0",5)===:ok
    swatch_changed(img) = count(p->replay_pixel_error(p,rgbx(255,128,160,255))<=2,img) > w*h/12
    @test swatch_changed(rendered_replay_pixels(swatch_changed,ws,patch))
    @test !swatch_changed(before)
    viewport(390,700)
    @test timedwait(()->rect("editor")[2]==rect("colors")[2] && rect("editor")[1]<rect("colors")[1],5)===:ok
    click("gallery")
    @test timedwait(()->state()=="gallery" && rect("shape")[3]>0,5)===:ok
    @test timedwait(()->matches_layout((390,700),2),5)===:ok
    @test occursin("Square",output("style"))
    @test output("history")=="2 · Square · 4 px · Snap true"
    press_browser_key(ws,"Home","Home",36)
    @test timedwait(()->state()=="editor" && matches_layout((390,700),1),5)===:ok
    @test evaluate(ws,@browser window.savedField===document.querySelector("[data-key=name]"))
    @test evaluate(ws,@browser window.savedField.value)=="Mira"
    @test output("summary")=="Mira at 100%"
    evaluate(ws,@browser window.savedField.focus())
    press_browser_key(ws,"End","End",35)
    protocol(ws,"Input.insertText",(text="!",))
    click("gallery")
    @test timedwait(()->state()=="gallery" && occursin("Mira!",output("style")),5)===:ok
    @test evaluate(ws,@browser document.querySelector("[aria-selected=true][role=tab]").textContent)=="Widget gallery"
    counters = @browser [document.querySelector("main").dataset.frames,document.querySelector("main").dataset.pending]
    @test timedwait(()->last(evaluate(ws,counters))=="0",5)===:ok
    snapshot = evaluate(ws,counters)
    sleep(0.2)
    @test snapshot==evaluate(ws,counters) && last(snapshot)=="0"
end

"""
    check_retained_accessibility(ws, name)

Traverse from the editor to the slider using the keyboard. Read the actual
roles, accessible names, values, live region and focus from Chromium's
accessibility tree after the edit. Shift-tab returns to the same field.
"""
function check_retained_accessibility(ws,name)
    press_browser_key(ws,"Tab","Tab",9)
    press_browser_key(ws,"ArrowRight","ArrowRight",39)
    nodes = protocol(ws,"Accessibility.getFullAXTree")["nodes"]
    value(node,key) = get(get(node,key,Dict()),"value",nothing)
    find(role,name) = only(n for n in nodes if value(n,"role") == role && value(n,"name") == name)
    property(node,key) = only(value(p,"value") for p in node["properties"] if p["name"] == key)
    field = find("textbox","name")
    slider = find("slider","level")
    live = find("status","summary")
    @test value(field,"value") == name
    @test value(slider,"value") == 1
    @test property(slider,"focused") === true
    @test property(live,"live") == "polite"
    @test any(n -> get(n,"parentId",nothing) == live["nodeId"] &&
                   value(n,"name") == "$name at 1%",nodes)
    for kind in ("keyDown","keyUp")
        protocol(ws,"Input.dispatchKeyEvent",(type=kind,key="Tab",code="Tab",windowsVirtualKeyCode=9,modifiers=8))
    end
    @test evaluate(ws,@browser document.activeElement.dataset.key) == "name"
end

"""Run the shared retained interaction on one offline renderer and count activity while settled."""
function check_retained_ui_target(ws,page,target)
    viewport(w,h) = protocol(ws,"Emulation.setDeviceMetricsOverride",
                             (width=w,height=h,deviceScaleFactor=2,mobile=true))
    touch(kind,points=[]) = protocol(ws,"Input.dispatchTouchEvent",(type=kind,touchPoints=points))
    viewport(390,844)
    navigate(ws,"file://"*page)
    ready = @browser document.querySelector("main[data-state=ready] canvas")!==nothing
    if timedwait(()->evaluate(ws,ready)===true,30)!==:ok
        error("$target retained panel did not start: "*string(evaluate(ws,@browser document.body.innerText)))
    end
    evaluate(ws,@browser begin
        window.uiNodes = [document.querySelector("canvas"),document.querySelector("input[type=text][data-key=name]"),
                          document.querySelector("input[type=range][data-key=level]"),document.querySelector("output[data-key=summary]")]
    end)
    rect = @browser i->begin
        @var r = window.uiNodes[i].getBoundingClientRect()
        return [r.x,r.y,r.width,r.height]
    end
    box(i) = NamedTuple{(:x,:y,:width,:height)}(Tuple(evaluate(ws,rect*"($i)")))
    read_state = @browser [window.uiNodes[1].value,window.uiNodes[2].getAttribute("aria-valuenow"),
                           window.uiNodes[3].textContent,document.activeElement===window.uiNodes[1]]
    state() = evaluate(ws,read_state)
    name,level,summary,focus = state()
    @test !isempty(name) && level=="100" && summary=="$name at 100%" && focus
    @test evaluate(ws,@browser window.uiNodes.slice(1).map(node->getComputedStyle(node).opacity))==["1","0","0"]
    @test evaluate(ws,@browser window.uiTrace.raf)>0
    @test all(id->(evaluate(ws,"window.uiTrace.$id")>0)==(id==target),("canvas","webgl2","webgpu"))
    @test evaluate(ws,@browser performance.getEntriesByType("resource").every(r->!r.name.startsWith("http:") && !r.name.startsWith("https:")))
    backing_size = @browser [window.uiNodes[0].width,window.uiNodes[0].height]
    portrait_size = evaluate(ws,backing_size)
    @test portrait_size[1]>=780 && portrait_size[2]>=1688
    field,slider,label = box.(1:3)
    rail = (;x=floor(slider.x+slider.width/2),y=floor(slider.y+slider.height/2),width=1,height=1)
    active,inactive = rgbx(0x12,0x5c,0x8c,0xff),rgbx(0xab,0xba,0xc4,0xff)
    @test replay_pixel_error(capture_replay_pixels(ws,rail)[1,1],active)<=2
    old_label = capture_replay_pixels(ws,label)
    touch("touchStart",[(x=field.x+field.width/2,y=field.y+field.height/2)])
    touch("touchEnd")
    for kind in ("keyDown","keyUp")
        protocol(ws,"Input.dispatchKeyEvent",(type=kind,key="a",code="KeyA",windowsVirtualKeyCode=65,modifiers=2))
    end
    newname = "Júlia λ界"
    @test newname != name
    protocol(ws,"Input.imeSetComposition",(text=newname,selectionStart=length(newname),selectionEnd=length(newname)))
    @test state()[3]==summary
    protocol(ws,"Input.insertText",(text=newname,))
    @test timedwait(()->state()==[newname,"100","$newname at 100%",true],5)===:ok
    press_browser_key(ws,"End","End",35)
    function chord(key,code,vk,modifiers)
        for kind in ("keyDown","keyUp")
            protocol(ws,"Input.dispatchKeyEvent",(;type=kind,key,code,windowsVirtualKeyCode=vk,modifiers))
        end
    end
    chord("ArrowLeft","ArrowLeft",37,8) # Shift selects the final grapheme.
    @test evaluate(ws,@browser window.uiNodes[1].value.slice(window.uiNodes[1].selectionStart,window.uiNodes[1].selectionEnd))=="界"
    protocol(ws,"Input.insertText",(text="B",))
    @test state()[3]=="Júlia λB at 100%"
    chord("z","KeyZ",90,2)
    @test state()[3]=="$newname at 100%"
    chord("z","KeyZ",90,10) # Ctrl+Shift+Z redoes the replacement.
    @test state()[3]=="Júlia λB at 100%"
    chord("z","KeyZ",90,2)
    @test state()[3]=="$newname at 100%"
    label_changed(img) = count(i->old_label.data[i]!=img.data[i],eachindex(img.data))>100
    @test label_changed(rendered_replay_pixels(label_changed,ws,label))
    touch("touchStart",[(x=slider.x+0.7*slider.width,y=slider.y+slider.height/2)])
    # A second sample outside the slider reaches it only while this touch is captured.
    touch("touchMove",[(x=1,y=slider.y+slider.height+12)])
    @test timedwait(()->state()==[newname,"0","$newname at 0%",true],5)===:ok
    @test evaluate(ws,@browser window.uiNodes[2].hasPointerCapture(window.uiTrace.pointer))
    touch("touchEnd")
    grey(img) = replay_pixel_error(img[1,1],inactive)<=2
    @test grey(rendered_replay_pixels(grey,ws,rail))
    viewport(844,390)
    @test timedwait(()->box(2).width>slider.width && box(0).height==390,5)===:ok
    @test state()==[newname,"0","$newname at 0%",true]
    @test evaluate(ws,@browser window.uiNodes.every((node,i)->document.querySelectorAll("canvas,[data-key]")[i]===node))
    @test evaluate(ws,backing_size)==reverse(portrait_size)
    check_retained_accessibility(ws,newname)
    # Reading counters schedules no animation frame in the page under observation.
    counters = @browser target->[window.uiTrace.raf,window.uiTrace[target],Number(document.querySelector("main").dataset.frames),
                                 Number(document.querySelector("main").dataset.pending)]
    observations() = evaluate(ws,counters*"("*JSON.json(target)*")")
    @test timedwait(()->last(observations())==0,5)===:ok
    baseline = observations()
    seconds = parse(Float64,get(ENV,"VELLUM_BROWSER_IDLE_SECONDS","1"))
    isfinite(seconds) && seconds>0 || throw(ArgumentError("VELLUM_BROWSER_IDLE_SECONDS must be positive and finite"))
    sleep(seconds)
    @test observations()==baseline
    @info "Settled retained browser panel" target seconds frames=baseline[3] raf=baseline[1] renderer_calls=baseline[2]
    check_retained_lifecycle(ws,target,box(2),observations,seconds)
    protocol(ws,"Emulation.setDeviceMetricsOverride",(width=260,height=320,deviceScaleFactor=1,mobile=false))
    @test timedwait(()->box(0)==(;x=0,y=0,width=260,height=320),5)===:ok
    @test all(1:3) do i
        r=box(i)
        0<=r.x<r.x+r.width<=260 && 0<=r.y<r.y+r.height<=320
    end
end

"""Suspend the actual tab during a touch and replay model updates while its drawing surface is unavailable."""
function check_retained_lifecycle(ws,target,slider,observations,seconds)
    main = protocol(ws,"Target.getTargetInfo")["targetInfo"]["targetId"]
    other = protocol(ws,"Target.createTarget",(url="about:blank",background=true))["targetId"]
    field = @browser window.uiNodes[1]
    name(text) = evaluate(ws, "(()=>{const el="*field*";el.value="*JSON.json(text)*";el.dispatchEvent(new Event('input',{bubbles:true}));return document.querySelector('[data-key=summary]').textContent})()")
    frames() = observations()[3]
    touch(kind,points=[]) = protocol(ws,"Input.dispatchTouchEvent",(type=kind,touchPoints=points))
    try
        touch("touchStart",[(x=slider.x+0.75*slider.width,y=slider.y+slider.height/2)])
        touch("touchMove",[(x=slider.x+0.73*slider.width,y=slider.y+slider.height/2)])
        @test timedwait(()->evaluate(ws,@browser window.uiNodes[2].hasPointerCapture(window.uiTrace.pointer))===true,5)===:ok
        protocol(ws,"Target.activateTarget",(targetId=other,))
        timedwait(()->evaluate(ws,@browser document.hidden)===true,5)===:ok || error("background tab remained visible")
        @test evaluate(ws,@browser !window.uiNodes[2].hasPointerCapture(window.uiTrace.pointer))
        hidden = observations()
        @test last(hidden)==0
        backing = @browser [window.uiNodes[0].width,window.uiNodes[0].height]
        original_backing = evaluate(ws,backing)
        protocol(ws,"Emulation.setDeviceMetricsOverride",(width=390,height=844,deviceScaleFactor=1,mobile=true))
        level = evaluate(ws,@browser window.uiNodes[2].getAttribute("aria-valuenow"))
        for change in ("First hidden edit", "Latest hidden edit")
            @test name(change)=="$change at $level%"
        end
        # Deliver a late pointer packet bearing the cancelled contact's id.
        evaluate(ws,@browser document.dispatchEvent(@new PointerEvent("pointermove",d(pointerId=window.uiTrace.pointer,
            pointerType="touch",buttons=1,clientX=1,bubbles=true))))
        @test evaluate(ws,@browser window.uiNodes[2].getAttribute("aria-valuenow"))==level
        sleep(seconds)
        @test observations()==hidden
        @test evaluate(ws,backing)==original_backing
        protocol(ws,"Target.activateTarget",(targetId=main,))
        @test timedwait(()->frames()==hidden[3]+1,5)===:ok
        @test evaluate(ws,@browser !document.hidden && document.activeElement===window.uiNodes[1])
        @test evaluate(ws,@browser window.uiNodes[3].textContent)=="Latest hidden edit at $level%"
        @test evaluate(ws,backing)==[780,1688]
        sleep(0.15)
        @test frames()==hidden[3]+1 && last(observations())==0
        touch("touchCancel")
        @info "Hidden retained browser panel" target seconds resume_frames=frames()-hidden[3]
    finally
        protocol(ws,"Target.activateTarget",(targetId=main,))
        protocol(ws,"Target.closeTarget",(targetId=other,))
    end
    # Collapse the stage, edit it, and restore to its original geometry. The
    # backing store dimensions stay identical, so dirty content must wake it.
    x,y,w,h = evaluate(ws,@browser begin
        @var b = window.uiNodes[3].getBoundingClientRect()
        return [b.x,b.y,b.width,b.height]
    end)
    label = (;x,y,width=w,height=h)
    old = capture_replay_pixels(ws,label)
    evaluate(ws,@browser document.querySelector("main").style.display="none")
    sleep(0.15)  # let layout and ResizeObserver observe the zero-area stage
    @test evaluate(ws,@browser document.querySelector("main").clientWidth===0)
    hidden = observations()
    name("Offscreen edit")
    sleep(0.15)
    @test observations()==hidden
    evaluate(ws,@browser document.querySelector("main").style.display="")
    @test timedwait(()->frames()==hidden[3]+1,5)===:ok
    @test evaluate(ws,@browser document.activeElement===window.uiNodes[1])
    changed(img) = count(i->img.data[i]!=old.data[i],eachindex(img.data))>100
    @test changed(rendered_replay_pixels(changed,ws,label))
    @test frames()==hidden[3]+1 && last(observations())==0
end
