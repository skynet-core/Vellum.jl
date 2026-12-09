"""Exercise real two-contact Scene gestures, anchoring, termination and idle."""
function check_scene_touch(ws,out,target; narrow=false)
    view = desktop_control("scene","sceneview")
    viewport = desktop_rect(ws,view)
    @test viewport !== nothing
    x,y,w,h = viewport
    # The right edge is outside the nested Gallery's controls.
    p1 = (id=11,x=x+w-4,y=y+0.25h)
    p2 = (id=12,x=x+w-4,y=y+0.50h)
    q1 = (id=11,x=p1.x-4,y=p1.y-8)
    q2 = (id=12,x=p2.x+2,y=p2.y+8)
    @test all(p->desktop_top_at(ws,p.x,p.y) == "scene" &&
                 evaluate(ws,"(() => { const sr = document.querySelector('main')?.getBoundingClientRect() ?? {left:0,top:0}; const px = $(p.x)-sr.left, py = $(p.y)-sr.top; const hs = window.Module?.inputHits?.('scene') ?? []; const top = hs.filter(h => px >= h.x && px < h.x+h.w && py >= h.y && py < h.y+h.h).pop(); return top?.key ?? null; })()") == "sceneview",(p1,p2))
    snapshot = @browser ()->begin
        @var stage = document.querySelector("main")
        return [Module.readProperty(64),Module.readProperty(65),Module.readProperty(66),
                Number(stage.dataset.frames),Number(stage.dataset.pending),window.uiTrace.raf,window.uiTrace.canvas,window.uiTrace.webgl2,window.uiTrace.webgpu]
    end
    state() = evaluate(ws,snapshot*"()")
    before = state()
    scale = desktop_rect(ws,desktop_part("scene","title"))[4]/34
    originx=x+8*scale
    originy=y+8*scale
    # Ctrl-wheel uses the same point anchoring as the touch gesture.
    wheel = (x=x+w-8,y=y+0.6h)
    wheel_anchor = ((wheel.x-originx-before[2])/before[1],(wheel.y-originy-before[3])/before[1])
    protocol(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=wheel.x,y=wheel.y,deltaX=0,deltaY=-40,modifiers=2))
    desktop_settle(ws,"anchored Scene wheel")
    wheeled = state()
    @test wheeled[1] > before[1]
    @test (wheel.x-originx-wheeled[2])/wheeled[1] ≈ wheel_anchor[1] atol=1.5
    @test (wheel.y-originy-wheeled[3])/wheeled[1] ≈ wheel_anchor[2] atol=1.5
    for count in (1,2), type in ("mousePressed","mouseReleased")
        protocol(ws,"Input.dispatchMouseEvent",(;type,x=x+w-5,y=y+h/2,button="left",buttons=type=="mousePressed" ? 1 : 0,clickCount=count))
    end
    desktop_settle(ws,"reset Scene before touch")
    before = state()
    zoom,panx,pany = before[1:3]
    oldmid = ((p1.x+p2.x)/2,(p1.y+p2.y)/2)
    newmid = ((q1.x+q2.x)/2,(q1.y+q2.y)/2)
    anchor = ((oldmid[1]-originx-panx)/zoom,(oldmid[2]-originy-pany)/zoom)
    touch(type,points) = protocol(ws,"Input.dispatchTouchEvent",(;type,touchPoints=points))

    protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,maxTouchPoints=2))
    try
        touch("touchStart",[p1])
        touch("touchStart",[p1,p2])
        touch("touchMove",[q1,q2])
        desktop_settle(ws,"pinch Scene")
        after = state()
        @test after[1] > zoom
        @test (newmid[1]-originx-after[2])/after[1] ≈ anchor[1] atol=1.5
        @test (newmid[2]-originy-after[3])/after[1] ≈ anchor[2] atol=1.5
        # End both contacts using the documented CDP touchEnd form.
        touch("touchEnd",[])
        desktop_settle(ws,"end Scene touch")
        stopped = state()
        sleep(0.25)
        @test state() == stopped
        # Cancellation releases both contacts and does not restart on stale moves.
        touch("touchStart",[p1])
        touch("touchStart",[p1,p2])
        touch("touchCancel",[])
        desktop_settle(ws,"cancel Scene touch")
        cancelled = state()
        sleep(0.25)
        @test state() == cancelled
        touch("touchStart",[p1])
        touch("touchMove",[q1])
        desktop_settle(ws,"new Scene pan after cancellation")
        fresh = state()
        @test fresh[1] ≈ cancelled[1] atol=0.001
        @test fresh[2] ≈ cancelled[2]+q1.x-p1.x atol=1.5
        @test fresh[3] ≈ cancelled[3]+q1.y-p1.y atol=1.5
        touch("touchEnd",[])
        desktop_settle(ws,"end new Scene pan")
        stopped_again = state()
        sleep(0.25)
        @test state() == stopped_again
        # A nested checkbox retains tap behavior and can also start a pinch.
        for count in (1,2), type in ("mousePressed","mouseReleased")
        protocol(ws,"Input.dispatchMouseEvent",(;type,x=x+w-5,y=y+h/2,button="left",buttons=type=="mousePressed" ? 1 : 0,clickCount=count))
    end
        desktop_settle(ws,"reset Scene before nested touch")
        checkbox = desktop_control("scene","check")
        cx,cy,cw,ch = desktop_rect(ws,checkbox)
        checked = desktop_property(ws,checkbox,"checked")
        nested = (id=21,x=cx+min(cw/2,8),y=cy+ch/2)
        touch("touchStart",[nested])
        touch("touchEnd",[])
        desktop_settle(ws,"tap nested checkbox")
        @test desktop_property(ws,checkbox,"checked") === !checked
        checked = !checked
        p2nested = (id=22,x=x+w-4,y=y+0.50h)
        zoom_before = state()[1]
        touch("touchStart",[nested])
        touch("touchStart",[nested,p2nested])
        shifted = (id=22,x=p2nested.x,y=p2nested.y+12)
        touch("touchMove",[nested,shifted])
        desktop_settle(ws,"pinch from nested checkbox")
        @test state()[1] > zoom_before
        touch("touchEnd",[])
        desktop_settle(ws,"end nested pinch")
        @test desktop_property(ws,checkbox,"checked") === checked
        # A nested control's double-click must not reset the Scene.
        nested_zoom = state()[1]
        rx,ry,rw,rh = desktop_rect(ws,checkbox)
        for click_count in (1,2), type in ("mousePressed","mouseReleased")
            protocol(ws,"Input.dispatchMouseEvent",(;type,x=rx+min(rw/2,8),y=ry+rh/2,button="left",buttons=type=="mousePressed" ? 1 : 0,clickCount=click_count))
        end
        desktop_settle(ws,"double-click nested checkbox")
        @test state()[1] ≈ nested_zoom atol=0.001
        # Background double-click remains reachable after pointer capture.
        for click_count in (1,2), type in ("mousePressed","mouseReleased")
            protocol(ws,"Input.dispatchMouseEvent",(;type,x=x+w-5,y=y+h/2,button="left",buttons=type=="mousePressed" ? 1 : 0,clickCount=click_count))
        end
        desktop_settle(ws,"double-click Scene background")
        reset = state()
        @test reset[1] ≈ 0.70 atol=0.001
        @test abs(reset[2]) < 0.01 && abs(reset[3]) < 0.01
        interactive = desktop_control("scene","interactive")
        desktop_gesture(ws,interactive)
        desktop_settle(ws,"disable nested Gallery")
        @test desktop_property(ws,checkbox,"disabled") === true
        rx,ry,rw,rh = desktop_rect(ws,checkbox)
        disabled_value = desktop_property(ws,checkbox,"checked")
        disabled_touch = (id=31,x=rx+min(rw/2,8),y=ry+rh/2)
        touch("touchStart",[disabled_touch])
        touch("touchEnd",[])
        desktop_settle(ws,"tap disabled nested checkbox")
        @test desktop_property(ws,checkbox,"checked") === disabled_value
        desktop_gesture(ws,interactive)
        desktop_settle(ws,"reenable nested Gallery")
        @test desktop_property(ws,checkbox,"disabled") === false
    finally
        protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=false,))
    end
    @info "Scene touch completed" target narrow
end
