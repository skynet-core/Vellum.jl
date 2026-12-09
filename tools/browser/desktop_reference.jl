# CSS-pixel measurements of the supplied 3839 × 1872 reference at 2× scale.
const desktop_reference_bounds = (
    about   = (327,84,319,543),
    gallery = (695,65,360,596),
    scene   = (1089,88,279,601),
    settings= (1381,154,371,420),
)

"""Parse a CSS-style desktop selector into a structured Wasm/DOM lookup descriptor."""
function desktop_query_spec(selector::AbstractString)
    val = "(?:'([^']+)'|\"([^\"]+)\"|([^'\"\\]]+))"
    cap(m,i) = something(m.captures[i],m.captures[i+1],m.captures[i+2])
    m = match(Regex("^\\[data-window=$val\\]\$"),selector)
    m !== nothing && return (;kind="window",win=cap(m,1))
    m = match(Regex("^\\[data-window=$val\\] \\[data-part=$val\\]\$"),selector)
    m !== nothing && return (;kind="part",win=cap(m,1),part=cap(m,4))
    m = match(Regex("^\\[data-kind=window\\]\\[data-value=$val\\](?::not\\(\\[hidden\\]\\))?\$"),selector)
    m !== nothing && return (;kind="launcher",target=cap(m,1))
    selector == "[data-kind=studio]" && return (;kind="studio")
    m = match(Regex("^\\[data-window=$val\\] \\[data-key=$val\\](?::not\\(\\[hidden\\]\\))?\$"),selector)
    m !== nothing && return (;kind="control",win=cap(m,1),key=cap(m,4))
    m = match(Regex("^\\[data-window=$val\\] input\\[type=radio\\]\\[aria-label=$val\\]\$"),selector)
    m !== nothing && return (;kind="radio",win=cap(m,1),label=cap(m,4))
    m = match(Regex("^\\[data-window=$val\\] \\[aria-label=$val\\]\$"),selector)
    m !== nothing && return (;kind="label",win=cap(m,1),label=cap(m,4))
    m = match(Regex("^\\[data-window=$val\\] \\[data-row-id=$val\\]\$"),selector)
    m !== nothing && return (;kind="row",win=cap(m,1),rowId=cap(m,4))
    m = match(Regex("^\\[data-window=$val\\] \\[data-table=$val\\]\$"),selector)
    m !== nothing && return (;kind="table",win=cap(m,1),table=cap(m,4))
    m = match(Regex("^\\[data-key=$val\\](?::not\\(\\[hidden\\]\\))?\$"),selector)
    m !== nothing && return (;kind="key",key=cap(m,1))
    m = match(Regex("^\\[aria-label=$val\\]\$"),selector)
    m !== nothing && return (;kind="aria",label=cap(m,1))
    return (;kind="dom")
end

"""JS expression resolving a parsed selector's Wasm hit and/or DOM element."""
function desktop_lookup_js(selector)
    spec = JSON.json(merge(desktop_query_spec(selector),(;selector)))
    """((q) => {
        const mgr = window.Module?._vellumWindowManager;
        const hits = (w) => window.Module?.inputHits?.(w ?? null) ?? [];
        const sr = document.querySelector('main')?.getBoundingClientRect() ?? {left:0, top:0};
        const matchHit = (list) => {
            if (q.kind === 'studio') return list.find(h => h.kind === 'studio') || null;
            if (q.kind === 'launcher') return list.find(h => h.kind === 'window' && h.value === q.target) || null;
            if (q.kind === 'control' || q.kind === 'key') return list.find(h => h.key === q.key) || null;
            if (q.kind === 'radio') return list.find(h => h.kind === 'radio' && h.label === q.label) || null;
            if (q.kind === 'label' || q.kind === 'aria') return list.find(h => h.label === q.label) || null;
            if (q.kind === 'row') return list.find(h => String(h.rowId) === String(q.rowId)) || null;
            if (q.kind === 'table') return list.find(h => h.table === q.table) || null;
            return null;
        };
        const dom = () => {
            let el = document.querySelector(q.selector);
            if (!el && q.kind === 'control') {
                const h = matchHit(hits(q.win));
                if (h) {
                    const w = mgr?.get?.(q.win);
                    const list = Array.from(document.querySelectorAll('[data-key=' + JSON.stringify(q.key) + ']')).filter(e => !e.hidden);
                    const cx = h.x + sr.left + h.w / 2, cy = h.y + sr.top + h.h / 2;
                    el = list.find(e => {
                        if (w && e.style.zIndex !== '' && Number(e.style.zIndex) !== w.z) return false;
                        const r = e.getBoundingClientRect();
                        return r.width > 0 && Math.abs((r.left + r.width / 2) - cx) <= 2 && Math.abs((r.top + r.height / 2) - cy) <= 2;
                    }) || null;
                }
            }
            return el && !el.hidden ? el : null;
        };
        return { mgr, hits, dom, matchHit, q };
    })($spec)"""
end

"""Measure a rendered semantic hit target in browser viewport coordinates."""
function desktop_rect(ws,selector)
    evaluate(ws,"""(() => {
        const ctx = $(desktop_lookup_js(selector));
        const { mgr, hits, dom, matchHit, q } = ctx;
        const sr = document.querySelector('main')?.getBoundingClientRect() ?? {left:0, top:0};
        if (q.kind === 'window') {
            const w = mgr?.get?.(q.win);
            if (w && w.open) return [w.x + sr.left, w.y + sr.top, w.w, mgr.visibleHeight(w)];
            if (mgr) return null;
        } else if (q.kind === 'part') {
            const w = mgr?.get?.(q.win);
            if (!w || !w.open) return null;
            const p = mgr.parts(w)?.[q.part];
            return p && p.w > 0 && p.h > 0 ? [p.x + sr.left, p.y + sr.top, p.w, p.h] : null;
        } else if (q.kind !== 'dom') {
            const h = matchHit(hits(q.win));
            if (h) return [h.x + sr.left, h.y + sr.top, h.w, h.h];
        }
        const el = dom();
        if (!el || !el.getClientRects().length) return null;
        const r = el.getBoundingClientRect();
        return [r.x, r.y, r.width, r.height];
    })()""")
end

"""Deliver a primary pointer click or drag, including an intermediate captured move."""
function desktop_gesture(ws,selector;dx=0,dy=0,fx=0.5,fy=0.5)
    rect = desktop_rect(ws,selector)
    isnothing(rect) && error("Missing desktop hit target: $selector")
    x,y,w,h = rect
    x += w*fx
    y += h*fy
    function event(kind,x,y,pressed)
        protocol(ws,"Input.dispatchMouseEvent",(type=kind,x,y,button="left",buttons=Int(pressed),clickCount=1))
    end
    event("mouseMoved",x,y,false)
    event("mousePressed",x,y,true)
    if dx != 0 || dy != 0
        event("mouseMoved",x+dx/2,y+dy/2,true)
        event("mouseMoved",x+dx,y+dy,true)
    end
    event("mouseReleased",x+dx,y+dy,false)
end

"""Scroll a scrollable window until `selector` enters its visible hit targets."""
function desktop_scroll_into_view(ws,win,selector;max_steps=16)
    rect = desktop_rect(ws,selector)
    rect !== nothing && return rect
    bounds = desktop_rect(ws,desktop_window(win))
    isnothing(bounds) && return nothing
    x,y,w,h = bounds
    cx = x+w/2
    cy = y+h/2
    for delta in (120,-120), _ in 1:max_steps
        protocol(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=cx,y=cy,deltaX=0,deltaY=delta))
        desktop_settle(ws,"scroll $win")
        rect = desktop_rect(ws,selector)
        rect !== nothing && return rect
    end
    return nothing
end

"""Wait for the desktop to apply pending updates before inspecting its rendered state."""
function desktop_settle(ws,state)
    settled = @browser document.querySelector("main[data-state=ready][data-pending='0'][data-frames]") !== nothing
    timedwait(()->evaluate(ws,settled)===true,10)===:ok || error("desktop did not settle after $state")
end

"""Wait for the application and browser compositor, then save the actual viewport."""
function desktop_shot(ws,out,target,state)
    desktop_settle(ws,state)
    wait_replay_frame(ws)
    data = protocol(ws,"Page.captureScreenshot",(format="png",fromSurface=true))["data"]
    path = joinpath(out,"$target-$state.png")
    write(path,base64decode(data))
    return Vellum.read_image(path)
end

"""Count changed pixels inside a CSS rectangle at device pixel ratio one."""
function desktop_changed(before,after,rect;threshold=30)
    x,y,w,h = round.(Int,rect)
    rows = max(1,y+1):min(before.height,y+h)
    columns = max(1,x+1):min(before.width,x+w)
    return sum(replay_pixel_error(before[row,col],after[row,col]) > threshold for row in rows, col in columns)
end

"""Compare the GPU capture to Canvas 2D, allowing localized antialiasing differences."""
function desktop_image_error(reference,actual)
    size(reference) == size(actual) || error("desktop capture dimensions differ")
    total = 0
    large = 0
    @inbounds for i in 1:4:length(reference.data)
        err = maximum(abs(Int(reference.data[i+c])-Int(actual.data[i+c])) for c in 0:3)
        total += err
        large += err > 48
    end
    return (mean=total/length(reference),fraction_over_48=large/length(reference))
end

desktop_window(key) = "[data-window='$key']"
desktop_part(key,role) = desktop_window(key)*" [data-part='$role']"
desktop_control(window,key) = desktop_window(window)*" [data-key='$key']"
desktop_launcher(key) = "[data-kind=window][data-value='$key']:not([hidden])"
function desktop_property(ws,selector,property)
    evaluate(ws,"""(() => {
        const ctx = $(desktop_lookup_js(selector));
        const { mgr, hits, dom, matchHit, q } = ctx;
        const prop = $(JSON.json(property));
        const el = dom();
        if (el && (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA') && (prop === 'value' || prop === 'checked' || prop === 'disabled')) return el[prop];
        const h = q.kind !== 'dom' && q.kind !== 'window' && q.kind !== 'part' ? matchHit(hits(q.win)) : null;
        if (h) {
            if (prop === 'textContent') return h.value === undefined || h.value === null ? '' : String(h.value);
            if (prop === 'value') return h.kind === 'slider' ? String(h.current ?? '') : (h.value === undefined || h.value === null ? '' : String(h.value));
            if (prop === 'checked') return Boolean(h.checked);
            if (prop === 'disabled') return Boolean(h.disabled);
            if (prop === 'tagName') return h.kind === 'openurl' ? 'A' : h.kind === 'output' ? 'OUTPUT' : (h.kind === 'text' || h.kind === 'textarea' || h.kind === 'checkbox' || h.kind === 'radio' || h.kind === 'slider') ? 'INPUT' : 'BUTTON';
            if (prop === 'href') return h.kind === 'openurl' ? String(h.value ?? '') : null;
            if (prop === 'ariaLabel') return String(h.label ?? h.key ?? '');
            if (prop === 'ariaValueText') return h.valueText !== undefined ? String(h.valueText) : (h.current !== undefined ? String(h.current) : null);
            if (prop === 'ariaLive') return h.kind === 'output' ? (h.quiet ? 'off' : 'polite') : null;
            if (prop === 'ariaPressed') {
                if (h.kind === 'window') return String(Boolean(mgr?.get?.(h.value)?.open));
                if (h.table === 'row') return String(Boolean(h.selected));
                return h.pressed === undefined ? null : String(Boolean(h.pressed));
            }
        }
        return el ? el[prop] : null;
    })()""")
end
desktop_top_at(ws,x,y) = evaluate(ws,"(()=>{const sr=document.querySelector('main')?.getBoundingClientRect()??{left:0,top:0};return window.Module?._vellumWindowManager?.hit?.($x-sr.left,$y-sr.top)?.window?.key ?? document.elementFromPoint($x,$y)?.closest('[data-window]')?.dataset.window ?? null})()")
function desktop_active(ws)
    evaluate(ws,"""(() => {
        const el = document.activeElement;
        const domKey = el?.dataset?.key;
        if (domKey) {
            const domWin = el.closest?.('[data-window]')?.dataset?.window ?? null;
            if (domWin) return [domWin, domKey];
            const r = el.getBoundingClientRect();
            const sr = document.querySelector('main')?.getBoundingClientRect() ?? {left:0,top:0};
            const cx = r.left + r.width / 2 - sr.left;
            const cy = r.top + r.height / 2 - sr.top;
            const wh = window.Module?._vellumWindowManager?.hit?.(cx, cy)?.window?.key ?? null;
            return [wh, domKey];
        }
        if (el?.tagName === 'CANVAS' || el?.tagName === 'MAIN') {
            const wf = window.Module?.inputFocus?.();
            if (wf) return [wf.win || null, wf.key || null];
            const top = window.Module?._vellumWindowManager?.top?.();
            return [top?.key ?? null, null];
        }
        return [null, null];
    })()""")
end

"""Test color and surface boundaries measured in the supplied desktop layout."""
function check_desktop_palette(image)
    gray(x,y) = image[y+1,x+1].r
    @test 242 <= gray(1045,850) <= 254
    @test 230 <= gray(24,767) <= 252
    @test 230 <= gray(1918,760) <= 252
    @test gray(0,105) != gray(1045,850)
    @test abs(Int(gray(1250,26))-Int(gray(1250,27))) >= 18
    rows = [gray(805,y) for y in 112:150]
    @test maximum(rows)-minimum(rows) >= 3
end

"""Edit the gallery through Chromium, then inspect its Vellum-rendered pixels."""
function check_desktop_gallery(ws,out,target,before)
    text = desktop_control("gallery","text")
    check = desktop_control("gallery","check")
    angle = desktop_control("gallery","angle")
    original_value = desktop_property(ws,angle,"value")
    desktop_gesture(ws,text)
    for type in ("keyDown","keyUp")
        protocol(ws,"Input.dispatchKeyEvent",(;type,key="a",code="KeyA",windowsVirtualKeyCode=65,modifiers=2))
    end
    name = "Vellum Orbit"
    protocol(ws,"Input.insertText",(text=name,))
    desktop_settle(ws,"type Gallery name")
    @test desktop_property(ws,text,"value") == name
    desktop_gesture(ws,check)
    @test timedwait(()->desktop_property(ws,check,"checked")===true,5)===:ok
    desktop_gesture(ws,angle;fx=0.76,dx=18)
    @test timedwait(()->desktop_property(ws,angle,"value")!=original_value,5)===:ok
    new_angle = desktop_property(ws,angle,"value")
    @test parse(Float64,new_angle) > parse(Float64,original_value)
    desktop_gesture(ws,desktop_part("gallery","title"))
    changed = desktop_shot(ws,out,target,"edited")
    @test desktop_changed(before,changed,desktop_rect(ws,text);threshold=18) > 50
    @test desktop_changed(before,changed,desktop_rect(ws,check);threshold=18) > 12
    @test desktop_changed(before,changed,desktop_rect(ws,angle);threshold=18) > 20
    x,y,w,h = desktop_rect(ws,angle)
    @test desktop_changed(before,changed,(x,y+72,w,h);threshold=18) > 40
    return (;name,angle=new_angle),changed
end

"""Exercise the linked selection, appearance and interactivity of the Gallery."""
function check_desktop_widget_states(ws,out,target,before)
    control(key) = desktop_control("gallery",key)
    desktop_gesture(ws,control("combo"))
    desktop_settle(ws,"open Gallery combo")
    desktop_gesture(ws,control("option2"))
    desktop_settle(ws,"select third Gallery option")
    @test desktop_property(ws,control("radio2"),"checked") === true
    @test desktop_rect(ws,control("option2")) === nothing
    desktop_gesture(ws,control("colorOpen"))
    desktop_settle(ws,"open Gallery color picker")
    desktop_gesture(ws,control("picker-hue"))
    desktop_settle(ws,"choose Gallery color")
    desktop_gesture(ws,control("colorOpen"))
    desktop_settle(ws,"close Gallery color picker")
    desktop_gesture(ws,control("expanded"))
    altered = desktop_shot(ws,out,target,"widget-states")
    @test desktop_changed(before,altered,desktop_rect(ws,control("colorOpen"));threshold=30) > 50
    @test desktop_changed(before,altered,desktop_rect(ws,control("select2"));threshold=30) > 50
    x,y,w,h = desktop_rect(ws,control("expanded"))
    @test desktop_changed(before,altered,(x,y+h,w,h);threshold=18) > 25
    desktop_gesture(ws,control("interactive"))
    desktop_settle(ws,"disable Gallery widgets")
    @test desktop_property(ws,control("check"),"disabled") === true
    @test desktop_property(ws,control("text"),"disabled") === true
    desktop_gesture(ws,control("interactive"))
    desktop_settle(ws,"enable Gallery widgets")
    @test desktop_property(ws,control("check"),"disabled") === false
    desktop_gesture(ws,control("visible"))
    obscured = desktop_shot(ws,out,target,"widget-hidden")
    @test desktop_rect(ws,control("check")) === nothing
    @test desktop_changed(altered,obscured,(x,y-400,w,430);threshold=18) > 500
    desktop_gesture(ws,control("visible"))
    desktop_settle(ws,"show Gallery widgets")
    @test desktop_property(ws,control("radio2"),"checked") === true
end

"""Pan and zoom the Scene, then update its independent gallery via a nested hit target."""
function check_desktop_scene(ws,out,target,before)
    scene = desktop_window("scene")
    view = desktop_control("scene","sceneview")
    check = desktop_control("scene","check")
    bounds = desktop_rect(ws,scene)
    viewport = desktop_rect(ws,view)
    button = desktop_rect(ws,check)
    desktop_gesture(ws,view;fx=0.985,fy=0.95,dx=-14,dy=17)
    panned = desktop_shot(ws,out,target,"pan")
    @test desktop_rect(ws,scene) == bounds
    @test desktop_changed(before,panned,viewport) > 500
    @test desktop_rect(ws,check)[1:2] ≈ button[1:2] .+ [-14,17] atol=1
    sx,sy,sw,_ = bounds
    @test desktop_changed(before,panned,(sx+5,sy+108,sw-65,22);threshold=18) > 15
    wheel = desktop_control("scene","scrollZoom")
    desktop_gesture(ws,wheel)
    desktop_settle(ws,"zoom with the wheel")
    @test desktop_property(ws,wheel,"checked") === true
    scene_section = desktop_control("settings","settingsScene")
    desktop_scroll_into_view(ws,"settings",scene_section)
    desktop_gesture(ws,scene_section)
    desktop_settle(ws,"open Scene settings")
    scene_zoom = desktop_control("settings","scrollZoom")
    desktop_scroll_into_view(ws,"settings",scene_zoom)
    @test desktop_property(ws,scene_zoom,"checked") === true
    x,y,w,h = viewport
    protocol(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=x+0.985*w,y=y+0.96*h,
                                          deltaX=0,deltaY=-100))
    zoomed = desktop_shot(ws,out,target,"zoom")
    @test desktop_rect(ws,scene) == bounds
    @test desktop_changed(panned,zoomed,viewport) > 500
    # The in-scene reset button can leave the viewport after zooming; the
    # background double-click remains available as in the reference.
    x,y,w,h = desktop_rect(ws,view)
    for count in (1,2), type in ("mousePressed","mouseReleased")
        protocol(ws,"Input.dispatchMouseEvent",(;type,x=x+w-5,y=y+h/2,button="left",buttons=type=="mousePressed" ? 1 : 0,clickCount=count))
    end
    desktop_settle(ws,"reset Scene")
    @test desktop_rect(ws,desktop_control("scene","reset-view")) !== nothing
    @test desktop_rect(ws,check) ≈ button atol=1
    @test desktop_property(ws,check,"checked") === false
    desktop_gesture(ws,check)
    edited = desktop_shot(ws,out,target,"scene-edited")
    @test desktop_property(ws,check,"checked") === true
    @test desktop_property(ws,desktop_control("gallery","check"),"checked") === true
    @test desktop_changed(before,edited,button;threshold=18) > 8
end

"""Report the Chromium adapter associated with the rendered page."""
function desktop_renderer(ws,target)
    target == "webgpu" && return evaluate(ws,@browser window.vellumAdapter)
    target == "canvas" && return ["CanvasRenderingContext2D"]
    evaluate(ws,@browser begin
        @var gl = document.querySelector("canvas").getContext("webgl2")
        @var info = gl.getExtension("WEBGL_debug_renderer_info")
        return info ? [gl.getParameter(info.UNMASKED_VENDOR_WEBGL),gl.getParameter(info.UNMASKED_RENDERER_WEBGL)] :
                      [gl.getParameter(gl.VENDOR),gl.getParameter(gl.RENDERER)]
    end)
end

"""Measure main-thread frame callback duration during incremental native mouse input."""
function desktop_drag_profile(ws)
    evaluate(ws,@browser begin
        window.desktopFrameTimes = []
        window.desktopRaf = window.requestAnimationFrame
        window.requestAnimationFrame = callback->window.desktopRaf(timestamp->begin
            @var stage = document.querySelector("main")
            @var before = stage.dataset.frames
            @var start = performance.now()
            callback(timestamp)
            if stage.dataset.frames!==before
                window.desktopFrameTimes.push(performance.now()-start)
            end
        end)
    end)
    x,y,w,h = desktop_rect(ws,desktop_part("gallery","title"))
    x += w/2
    y += h/2
    function event(type,x,y,buttons)
        protocol(ws,"Input.dispatchMouseEvent",(;type,x,y,buttons,button="left",clickCount=1))
    end
    workload = 30
    try
        event("mousePressed",x,y,1)
        desktop_settle(ws,"profile press")
        evaluate(ws,@browser begin
            window.desktopFrameTimes = []
            return true
        end)
        for i in 1:workload
            event("mouseMoved",x+2i,y+i,1)
            desktop_settle(ws,"profile sample $i")
        end
        times = sort(evaluate(ws,@browser window.desktopFrameTimes))
        event("mouseReleased",x+2workload,y+workload,0)
        desktop_settle(ws,"profile release")
        @test length(times) == workload
        return (;samples=length(times),median_ms=times[cld(length(times),2)],
                 p95_ms=times[ceil(Int,0.95*length(times))],max_ms=last(times))
    finally
        evaluate(ws,@browser window.requestAnimationFrame=window.desktopRaf)
    end
end

"""Confirm that system theme follows the browser and explicit Light stays light."""
function check_desktop_theme(ws,out,target)
    bounds = desktop_rect(ws,desktop_window("settings"))
    if bounds !== nothing
        x,y,w,h = bounds
        protocol(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=x+w/2,y=y+h/2,deltaX=0,deltaY=-1000))
        desktop_settle(ws,"scroll Settings to top")
    end
    desktop_scroll_into_view(ws,"settings",desktop_control("settings","theme-system"))
    dark = (features=[(name="prefers-color-scheme",value="dark")],)
    try
        protocol(ws,"Emulation.setEmulatedMedia",dark)
        desktop_gesture(ws,desktop_control("settings","theme-system"))
        system = desktop_shot(ws,out,target,"system-dark")
        @test system[851,1046].r <= 65
        desktop_gesture(ws,desktop_control("settings","theme-light"))
        light = desktop_shot(ws,out,target,"forced-light")
        @test light[851,1046].r >= 242
        style = desktop_control("settings","style")
        desktop_gesture(ws,style)
        compact = desktop_shot(ws,out,target,"settings-compact")
        @test desktop_rect(ws,desktop_control("settings","theme-light")) === nothing
        @test desktop_changed(light,compact,(1390,211,340,120);threshold=20) > 300
        desktop_gesture(ws,style)
        desktop_settle(ws,"expand Settings style")
        @test desktop_property(ws,desktop_control("settings","theme-light"),"checked") === true
    finally
        protocol(ws,"Emulation.setEmulatedMedia",(features=[],))
    end
end

"""Reach the picker, close and edit windows via Chromium's phone-style touch input."""
function check_narrow_desktop(ws,out,target,before)
    function tap(selector)
        x,y,w,h = desktop_rect(ws,selector)
        @test 0<=x<x+w<=390 && 0<=y<y+h<=844
        protocol(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=x+w/2,y=y+h/2)]))
        protocol(ws,"Input.dispatchTouchEvent",(type="touchEnd",touchPoints=[]))
        desktop_settle(ws,selector)
    end
    protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,maxTouchPoints=1))
    try
        if desktop_rect(ws,"[data-key='welcome-scroll']") !== nothing
            @test desktop_rect(ws,"[data-key='welcome-continue']") !== nothing
            tap("[data-key='welcome-continue']")
        end
        @test desktop_rect(ws,desktop_window("scene")) === nothing
        tap(desktop_launcher("scene"))
        @test desktop_rect(ws,desktop_window("scene")) !== nothing
        check_scene_touch(ws,out,target;narrow=true)
        protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,maxTouchPoints=1))
        tap(desktop_part("scene","close"))
        @test desktop_rect(ws,desktop_window("scene")) === nothing
        tap(desktop_control("gallery","check"))
        @test desktop_property(ws,desktop_control("gallery","check"),"checked") === true
        gallery = desktop_rect(ws,desktop_window("gallery"))
        after = desktop_shot(ws,out,target,"narrow-touch")
        @test desktop_changed(before,after,gallery;threshold=18) > 8
        tap(desktop_control("gallery","visible"))
        @test desktop_rect(ws,desktop_control("gallery","check")) === nothing
    finally
        protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=false,))
    end
end

"""Open the embedded component studio and return to the same desktop."""
function check_desktop_studio(ws)
    launcher = "[data-kind=studio]"
    gallery = desktop_rect(ws,desktop_window("gallery"))
    desktop_gesture(ws,launcher)
    ready = @browser begin
        @var frame = document.querySelector("dialog[open] iframe")
        @var doc = frame && frame.contentDocument
        @var win = frame && frame.contentWindow
        @var ws = win && win.Module && win.Module._vellumWindowManager && win.Module._vellumWindowManager.get("__panel") && win.Module._vellumWindowManager.get("__panel").body && win.Module._vellumWindowManager.get("__panel").body.workspace
        return Boolean(doc && doc.querySelector("main[data-state=ready][data-frames]:not([data-frames='0'])") && ws && ws.pages[ws.active] && ws.pages[ws.active].key==="gallery")
    end
    @test timedwait(()->evaluate(ws,ready)===true,20)===:ok
    desktop_gesture(ws,"dialog[open] button")
    closed = @browser document.querySelector("dialog")===nothing
    @test timedwait(()->evaluate(ws,closed)===true,5)===:ok
    desktop_settle(ws,"close studio")
    @test desktop_rect(ws,desktop_window("gallery")) == gallery
end

"""Scroll the right-hand picker while preserving its fixed anchors."""
function check_desktop_picker(ws,out,target)
    about = desktop_launcher("about")
    organize = "[data-key=organize-picker]"
    upper_anchor = desktop_rect(ws,about)
    lower_anchor = desktop_rect(ws,organize)
    @test upper_anchor[1] > 1760
    @test lower_anchor[2] > 880
    before = desktop_shot(ws,out,target,"picker-initial")
    function wheel(delta)
        protocol(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=1850,y=500,deltaX=0,deltaY=delta))
    end
    wheel(-700)
    upper = desktop_shot(ws,out,target,"picker-upper")
    @test desktop_changed(before,upper,(1761,105,159,775)) > 500
    @test desktop_rect(ws,about) == upper_anchor
    @test desktop_rect(ws,organize) == lower_anchor
    wheel(1400)
    lower = desktop_shot(ws,out,target,"picker-lower")
    @test desktop_changed(upper,lower,(1761,105,159,775)) > 500
    @test desktop_rect(ws,about) == upper_anchor
    @test desktop_rect(ws,organize) == lower_anchor
    @test all(key->!isnothing(desktop_rect(ws,desktop_launcher(key))),("grid-test","id-test","input-test"))
    @test desktop_rect(ws,desktop_window("scene")) === nothing
    desktop_gesture(ws,desktop_launcher("scene"))
    desktop_settle(ws,"open Scene from scrolled picker")
    @test desktop_rect(ws,desktop_window("scene")) !== nothing
end

"""Export a Julia-authored floating window and verify its rendered body and geometry."""
function check_desktop_custom(ws,out)
    mktempdir() do dir
        notes = VellumUI.floating_window(:notes,"Notes",(100,95,260,170);body="Hello from Julia")
        page = VellumUI.save_desktop(joinpath(dir,"custom.html");target=:webgl2,windows=(notes,))
        set_replay_viewport(ws,1;width=1920,height=936)
        navigate(ws,"file://"*page)
        ready = "document.querySelector('main[data-state=ready]')!==null && window.Module?._vellumWindowManager?.get('notes')?.open===true"
        timedwait(()->evaluate(ws,ready)===true,30)===:ok || error("custom desktop did not open")
        win = desktop_window("notes")
        initial = desktop_rect(ws,win)
        @test initial == [100,95,260,170]
        original = desktop_shot(ws,out,"webgl2","custom")
        @test sum(original[y,x].r<160 for x in 108:225, y in 140:153) > 25
        desktop_gesture(ws,desktop_part("notes","title");dx=55,dy=34)
        desktop_settle(ws,"drag Notes")
        moved = desktop_rect(ws,win)
        @test moved == initial .+ [55,34,0,0]
        desktop_gesture(ws,desktop_part("notes","close"))
        desktop_settle(ws,"close Notes")
        @test desktop_rect(ws,win) === nothing
        closed = desktop_shot(ws,out,"webgl2","custom-closed")
        desktop_gesture(ws,desktop_launcher("notes"))
        reopened = desktop_shot(ws,out,"webgl2","custom-reopened")
        @test desktop_rect(ws,win) == moved
        @test desktop_changed(closed,reopened,moved;threshold=10) > 1000
    end
end

"""Two consumer panels share their widget keys, but each owns its model, bindings and pages."""
function retained_window_fixture()
    ui = VellumUI
    function panel(name,choice,rgb)
        editor = ui.Page(:editor,"Editor",ui.TextField(:name;text=name),
            ui.Choice(:choice,("Quiet","Loud");value=choice),ui.CheckBox(:enabled,"Enabled"),
            ui.Slider(:red,0:255;value=rgb[1]),ui.Slider(:green,0:255;value=rgb[2]),
            ui.Slider(:blue,0:255;value=rgb[3]),ui.ColorSwatch(:swatch,(:red,:green,:blue)),
            ui.Label(:summary,(:name,:choice,:enabled,:red),(n,c,e,r)->"$n · $c · $e · $r"),
            ui.Button(:save,"Apply"),
            ui.Label(:saved,(:name,:save),(n,k)->"$n · $k";on=:save))
        details = ui.Page(:details,"Details",ui.Label(:identity,(),()->"Alternate page"))
        ui.mount(editor,details;title="Retained controls")
    end
    code = panel("First","Quiet",(208,33,54))
    gallery = panel("Second","Loud",(27,156,200))
    ui.focus!(code,:name)
    ui.focus!(gallery,:name)
    windows = (ui.floating_window(:code,"Code Example",(120,155,420,560);body=code),
               ui.floating_window(:widget_gallery,"Widget Gallery",(260,155,420,560);body=gallery))
    return (;code,gallery,windows)
end

"""Exercise retained widgets on the composited desktop through Chromium's input path."""
function check_desktop_retained_target(ws,out,target,page)
    set_replay_viewport(ws,1;width=1920,height=936)
    navigate(ws,"file://"*page)
    code, gallery = "code", "widget_gallery"
    control = desktop_control
    ready = "document.querySelector('main[data-state=ready]')!==null && Boolean(window.Module?.inputHits?.('widget_gallery')?.some(h=>h.key==='name'))"
    timedwait(()->evaluate(ws,ready)===true,30)===:ok || error("$target did not open the retained windows")
    rect(key,widget) = desktop_rect(ws,control(key,widget))
    prop(key,widget,property) = desktop_property(ws,control(key,widget),property)
    output(key,widget) = prop(key,widget,"textContent")
    top_at(x,y) = desktop_top_at(ws,x,y)
    focus_at() = desktop_active(ws)
    function click(key,widget;fraction=0.5)
        desktop_gesture(ws,control(key,widget);fx=fraction)
        desktop_settle(ws,"click $key/$widget")
    end
    function type_name(name)
        for type in ("keyDown","keyUp")
            protocol(ws,"Input.dispatchKeyEvent",(;type,key="a",code="KeyA",windowsVirtualKeyCode=65,modifiers=2))
        end
        protocol(ws,"Input.insertText",(text=name,))
        desktop_settle(ws,"replace focused text")
    end
    function activate_focused()
        protocol(ws,"Input.dispatchKeyEvent",(type="keyDown",key="Enter",code="Enter",windowsVirtualKeyCode=13,text="\r"))
        protocol(ws,"Input.dispatchKeyEvent",(type="keyUp",key="Enter",code="Enter",windowsVirtualKeyCode=13))
    end
    function tap(selector;fraction=0.5)
        box = desktop_rect(ws,selector)
        isnothing(box) && error("Missing narrow desktop hit target: $selector")
        x,y,w,h = box
        @test 0<=x<x+w<=390 && 0<=y<y+h<=844
        protocol(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(x=x+w*fraction,y=y+h/2)]))
        protocol(ws,"Input.dispatchTouchEvent",(type="touchEnd",touchPoints=[]))
        desktop_settle(ws,selector)
    end
    function rgb_at(image,x,y)
        pixel = image[floor(Int,y)+1,floor(Int,x)+1]
        return Int.((pixel.r,pixel.g,pixel.b))
    end

    toolbar_h = evaluate(ws,"document.querySelector('.vellum-renderer-toolbar')?.getBoundingClientRect()?.height ?? 0")
    @test desktop_rect(ws,desktop_window(code)) == [120,155+toolbar_h,420,560]
    @test desktop_rect(ws,desktop_window(gallery)) == [260,155+toolbar_h,420,560]
    @test evaluate(ws,"""(() => {
        const els = Array.from(document.querySelectorAll('[data-kind=window]'));
        return els.length ? els.map(e => e.ariaLabel) : (window.Module?.inputHits?.(null) ?? []).filter(h => h.kind === 'window').map(h => h.label);
    })()""") ==
        ["Toggle Code Example","Toggle Widget Gallery"]
    @test focus_at() == [gallery,"name"]
    @test output(code,"summary") == "First · Quiet · false · 208"
    @test output(gallery,"summary") == "Second · Loud · false · 27"
    @test output(code,"swatch") == "#D02136"
    @test output(gallery,"swatch") == "#1B9CC8"
    gx,gy,_,gh = rect(gallery,"swatch")
    sx,sy = gx+14,gy+gh/2
    @test top_at(sx,sy) == gallery
    original = desktop_shot(ws,out,target,"retained-initial")
    @test maximum(abs.(rgb_at(original,sx,sy) .- (27,156,200))) <= 2
    @test all(id->(evaluate(ws,"window.uiTrace.$id")>0)==(id==target),("canvas","webgl2","webgpu"))

    click(gallery,"save";fraction=0.15)
    @test output(gallery,"saved") == "Second · 1"
    @test output(code,"saved") == "First · 0"
    click(gallery,"name";fraction=0.15)
    type_name("Second window")
    @test focus_at() == [gallery,"name"]
    @test output(gallery,"summary") == "Second window · Loud · false · 27"
    @test output(gallery,"saved") == "Second · 1"
    @test output(code,"summary") == "First · Quiet · false · 208"

    desktop_gesture(ws,desktop_part(code,"title");fx=0.2)
    raised = desktop_shot(ws,out,target,"retained-raised")
    @test top_at(sx,sy) == code
    @test focus_at() == [code,"name"]
    @test maximum(abs.(rgb_at(raised,sx,sy) .- (208,33,54))) <= 2
    click(code,"enabled";fraction=0.65)
    @test prop(code,"enabled","checked") === true
    @test prop(gallery,"enabled","checked") === false
    desktop_gesture(ws,desktop_window(code)*" input[type=radio][aria-label='Loud']")
    desktop_settle(ws,"select Loud")
    @test output(code,"summary") == "First · Loud · true · 208"
    click(code,"red")
    red = parse(Int,prop(code,"red","ariaValueText"))
    @test red < 255
    press_browser_key(ws,"ArrowRight","ArrowRight",39)
    desktop_settle(ws,"increment red")
    @test parse(Int,prop(code,"red","ariaValueText")) == red+1
    @test output(code,"summary") == "First · Loud · true · $(red+1)"
    @test output(gallery,"swatch") == "#1B9CC8"

    click(code,"name")
    type_name("Júlia Orbit")
    @test focus_at() == [code,"name"]
    @test output(code,"saved") == "First · 0"
    click(code,"save")
    @test output(code,"saved") == "Júlia Orbit · 1"
    activate_focused()
    desktop_settle(ws,"activate Apply by keyboard")
    @test output(code,"saved") == "Júlia Orbit · 2"
    edited = desktop_shot(ws,out,target,"retained-edited")
    @test desktop_changed(raised,edited,rect(code,"summary");threshold=18) > 40
    @test maximum(abs.(rgb_at(edited,sx,sy) .- (red+1,33,54))) <= 2

    click(code,"details")
    @test rect(code,"name") === nothing
    @test output(code,"identity") == "Alternate page"
    @test rect(gallery,"name") !== nothing
    click(code,"editor")
    @test prop(code,"name","value") == "Júlia Orbit"
    @test rect(code,"identity") === nothing

    desktop_gesture(ws,control(code,"name"))
    visited = map(1:15) do _
        press_browser_key(ws,"Tab","Tab",9)
        focus_at()
    end
    @test all(item->isnothing(item[1]) || item[1]==code,visited)
    @test any(item->item==[code,"red"],visited)
    desktop_gesture(ws,desktop_part(code,"title");fx=0.2)
    desktop_settle(ws,"raise Code Example before rotation")
    desktop_gesture(ws,control(code,"name"))
    @test focus_at() == [code,"name"]
    evaluate(ws,"window.savedRetainedField=document.activeElement")
    @test evaluate(ws,"window.savedRetainedField?.tagName==='INPUT' && window.savedRetainedField?.dataset?.key==='name'")
    set_replay_viewport(ws,1;width=844,height=390)
    landscape = desktop_shot(ws,out,target,"retained-landscape")
    @test size(landscape) == (390,844)
    @test focus_at() == [code,"name"]
    set_replay_viewport(ws,1;width=390,height=844)
    narrow = desktop_shot(ws,out,target,"retained-narrow")
    @test size(narrow) == (844,390)
    @test evaluate(ws,@browser document.activeElement===window.savedRetainedField)
    @test evaluate(ws,@browser document.documentElement.scrollWidth<=innerWidth)
    @test prop(code,"name","value") == "Júlia Orbit"
    @test prop(gallery,"name","value") == "Second window"

    protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,maxTouchPoints=1))
    try
        tap(control(code,"enabled"))
        @test prop(code,"enabled","checked") === false
        tap(desktop_window(code)*" input[type=radio][aria-label='Quiet']")
        tap(control(code,"red");fraction=0.75)
        narrow_red = parse(Int,prop(code,"red","ariaValueText"))
        @test red+1 < narrow_red < 255
        tap(control(code,"name"))
        @test focus_at() == [code,"name"]
        type_name("Zoë Orbit")
        @test output(code,"summary") == "Zoë Orbit · Quiet · false · $narrow_red"
        @test output(code,"saved") == "Júlia Orbit · 2"
        tap(control(code,"save"))
        @test output(code,"saved") == "Zoë Orbit · 3"
        tap(control(code,"name"))
        tap(desktop_part(code,"close"))
        @test desktop_rect(ws,desktop_window(code)) === nothing
        @test focus_at() == [gallery,"name"]
        @test prop(gallery,"name","value") == "Second window"
        @test output(gallery,"saved") == "Second · 1"
        tap(desktop_launcher(code))
        @test evaluate(ws,@browser document.activeElement===window.savedRetainedField)
        @test prop(code,"name","value") == "Zoë Orbit"
        @test prop(code,"enabled","checked") === false
        @test output(code,"summary") == "Zoë Orbit · Quiet · false · $narrow_red"
        @test output(code,"saved") == "Zoë Orbit · 3"
        tap(desktop_part(code,"close"))
        tap(desktop_part(gallery,"close"))
        @test desktop_rect(ws,desktop_window(gallery)) === nothing
        @test evaluate(ws,"document.activeElement.matches("*JSON.json(desktop_launcher(gallery))*")")
        activate_focused()
        desktop_settle(ws,"reopen Gallery through its focused launcher")
        @test desktop_rect(ws,desktop_window(gallery)) !== nothing
        @test focus_at() == [gallery,"name"]
        @test output(gallery,"summary") == "Second window · Loud · false · 27"
    finally
        protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=false,))
    end
    settled = desktop_shot(ws,out,target,"retained-reopened")
    gallery_box = desktop_rect(ws,desktop_window(gallery))
    @test gallery_box !== nothing && desktop_changed(narrow,settled,gallery_box;threshold=18) > 100
    counters = @browser [window.uiTrace.raf,window.uiTrace.canvas,window.uiTrace.webgl2,window.uiTrace.webgpu,
                          document.querySelector("main").dataset.frames,document.querySelector("main").dataset.pending]
    before = evaluate(ws,counters)
    sleep(0.25)
    @test evaluate(ws,counters) == before
    @test last(before) == "0"
end

"""Export one consumer declaration for each offline browser renderer."""
function check_desktop_retained(ws,out)
    mktempdir() do dir
        fixture = retained_window_fixture()
        desktop = VellumUI.mount_desktop(fixture.windows...;size=(1920,936))
        try
            for target in ("canvas","webgl2","webgpu")
                @testset "$target retained windows" begin
                    page = Vellum.savehtml(joinpath(dir,"retained-$target.html"),desktop;target=Symbol(target))
                    check_desktop_retained_target(ws,out,target,page)
                    if target != "canvas"
                        for state in ("initial","raised","edited","landscape","narrow","reopened")
                            canvas = Vellum.read_image(joinpath(out,"canvas-retained-$state.png"))
                            actual = Vellum.read_image(joinpath(out,"$target-retained-$state.png"))
                            difference = desktop_image_error(canvas,actual)
                            @test difference.mean <= 2 && difference.fraction_over_48 <= 0.01
                        end
                    end
                    check_disabled_browser_button(ws,dir,target,VellumUI;floating=true)
                end
            end
            @test VellumUI.value(fixture.code,:name) == "First"
            @test VellumUI.value(fixture.gallery,:name) == "Second"
        finally
            close(desktop)
            close(fixture.code)
            close(fixture.gallery)
        end
    end
end

"""Check explicit continuous scheduling, hidden-tab suspension, and idle resumption."""
function check_backend_repaint(ws,target)
    reactive = "[aria-label='Reactive rendering']"
    continuous = "[aria-label='Continuous rendering']"
    @test desktop_property(ws,reactive,"checked") === true
    @test desktop_property(ws,continuous,"checked") === false
    stage = @browser document.querySelector("main")
    frames() = evaluate(ws, "Number("*stage*".dataset.frames)")
    scheduled() = evaluate(ws,@browser window.uiTrace.raf)
    counters = @browser ()->[window.uiTrace.raf,window.uiTrace.canvas,window.uiTrace.webgl2,window.uiTrace.webgpu,
        Number(document.querySelector("main").dataset.frames),Number(document.querySelector("main").dataset.pending)]
    observed() = evaluate(ws,counters*"()")
    seconds = parse(Float64,get(ENV,"VELLUM_BROWSER_IDLE_SECONDS","0.25"))
    isfinite(seconds) && seconds>0 || throw(ArgumentError("VELLUM_BROWSER_IDLE_SECONDS must be positive"))
    @test occursin("Mean update",desktop_property(ws,"[aria-label='Mean main-thread update time']","textContent"))
    @test desktop_property(ws,"[aria-label='Mean main-thread update time']","ariaLive") == "off"
    @test parse(Int,evaluate(ws,stage*".dataset.cpuSamples")) in 1:60
    @test parse(Float64,evaluate(ws,stage*".dataset.cpuMean")) >= 0
    start,raf = frames(),scheduled()
    idle = observed()
    sleep(seconds)
    @test observed() == idle
    @info "Backend reactive idle" target seconds counters=join(idle,",")
    desktop_gesture(ws,continuous)
    @test timedwait(()->frames() >= start+4,5) === :ok
    active = observed()
    @test active[1] > idle[1] && active[5] > idle[5]
    @test active[target=="canvas" ? 2 : target=="webgl2" ? 3 : 4] > idle[target=="canvas" ? 2 : target=="webgl2" ? 3 : 4]
    @test desktop_property(ws,continuous,"checked") === true
    @test evaluate(ws,stage*".dataset.mode") == "continuous"
    if target == "webgl2"
        @test timedwait(()->frames() >= start+70,30) === :ok
        @test evaluate(ws,stage*".dataset.cpuSamples") == "60"
    end
    main = protocol(ws,"Target.getTargetInfo")["targetInfo"]["targetId"]
    other = protocol(ws,"Target.createTarget",(url="about:blank",background=true))["targetId"]
    try
        protocol(ws,"Target.activateTarget",(targetId=other,))
        @test timedwait(()->evaluate(ws,@browser document.hidden)===true,5) === :ok
        @test timedwait(()->evaluate(ws,stage*".dataset.pending")=="0",5) === :ok
        hidden = observed()
        hidden_frames = frames()
        sleep(seconds)
        @test observed() == hidden
        @info "Backend hidden idle" target seconds counters=join(hidden,",")
        protocol(ws,"Target.activateTarget",(targetId=main,))
        @test timedwait(()->!evaluate(ws,@browser document.hidden) && frames()>=hidden_frames+3,5) === :ok
    finally
        protocol(ws,"Target.activateTarget",(targetId=main,))
        protocol(ws,"Target.closeTarget",(targetId=other,))
    end
    desktop_gesture(ws,reactive)
    desktop_settle(ws,"stop continuous mode")
    @test desktop_property(ws,reactive,"checked") === true
    @test desktop_property(ws,continuous,"checked") === false
    @test evaluate(ws,stage*".dataset.mode") == "reactive"
    stopped = observed()
    sleep(seconds)
    @test observed() == stopped
    @info "Backend stopped idle" target seconds counters=join(stopped,",")
    @test parse(Int,evaluate(ws,stage*".dataset.cpuSamples")) <= 60
    # Narrow layouts do not expose Backend controls; stop before hiding them.
    desktop_gesture(ws,continuous)
    @test timedwait(()->evaluate(ws,stage*".dataset.mode")=="continuous",5) === :ok
    set_replay_viewport(ws,1;width=390,height=844)
    @test timedwait(()->desktop_rect(ws,reactive) === nothing,10;pollint=0.02) === :ok
    desktop_settle(ws,"resize from continuous to narrow")
    @test evaluate(ws,stage*".dataset.mode") == "reactive"
    narrow = observed()
    sleep(seconds)
    @test observed() == narrow
    @info "Backend narrow after continuous" target seconds counters=join(narrow,",")
    set_replay_viewport(ws,1;width=1920,height=936)
    @test timedwait(()->desktop_rect(ws,reactive) !== nothing,10;pollint=0.02) === :ok
    desktop_settle(ws,"restore wide Backend")
    @test desktop_property(ws,reactive,"checked") === true
end

"""Check the supplied desktop composition and the visible results of window operations."""
function desktop_reference_target(ws,out,target)
    set_replay_viewport(ws,1;width=1920,height=936)
    page = joinpath(pkgdir(Vellum),"public","playground","previews","ui_demo-$target.html")
    navigate(ws,"file://"*page)
    win = desktop_window
    part = desktop_part
    ready = "document.querySelector('main[data-state=ready]')!==null && window.Module?._vellumWindowManager?.get('gallery')?.open===true"
    timedwait(()->evaluate(ws,ready)===true,30)===:ok || error("$target did not open the floating desktop")
    windows = Dict(String(k)=>desktop_rect(ws,win(k)) for k in keys(desktop_reference_bounds))
    for (k,wanted) in pairs(desktop_reference_bounds)
        actual = windows[String(k)]
        @test actual !== nothing
        @test maximum(abs.(actual .- collect(wanted))) <= 10
    end
    gallery = windows["gallery"]
    for (key,offset) in (("text",98),("check",170),("angle",266))
        x,y,w,h = desktop_rect(ws,desktop_control("gallery",key))
        @test abs(y+h/2-gallery[2]-offset) <= 8
        @test gallery[1]+gallery[3]/3 < x+w/2 < gallery[1]+gallery[3]
    end
    original = desktop_shot(ws,out,target,"wide")
    @test size(original) == (936,1920)
    check_desktop_palette(original)
    @test all(id->(evaluate(ws,"window.uiTrace.$id")>0)==(id==target),("canvas","webgl2","webgpu"))
    @test evaluate(ws,@browser getComputedStyle(document.querySelector("canvas")).opacity==="1" &&
        Array.from(document.querySelectorAll("[data-kind]")).every(el->getComputedStyle(el).opacity==="0"))
    @test evaluate(ws,@browser performance.getEntriesByType("resource").every(r->
        !r.name.startsWith("http:") && !r.name.startsWith("https:")))
    @test evaluate(ws,@browser document.fonts.check("13px VellumView"))
    baseline = @browser ()->d(raf=window.uiTrace.raf,canvas=window.uiTrace.canvas,webgl2=window.uiTrace.webgl2,
        webgpu=window.uiTrace.webgpu,frames=Number(document.querySelector("main").dataset.frames),
        pending=Number(document.querySelector("main").dataset.pending))
    idle_counters() = evaluate(ws,baseline*"()")
    initial_work = idle_counters()
    idle_seconds = parse(Float64,get(ENV,"VELLUM_BROWSER_IDLE_SECONDS","0.25"))
    isfinite(idle_seconds) && idle_seconds>0 ||
        throw(ArgumentError("VELLUM_BROWSER_IDLE_SECONDS must be positive and finite"))
    sleep(idle_seconds)
    @test idle_counters() == initial_work
    @test initial_work["pending"] == 0
    check_backend_repaint(ws,target)
    # The narrow-transition check can reflow windows. Reload the fresh wide
    # fixture before the geometry and editing checks that follow.
    navigate(ws,"file://"*page)
    timedwait(()->evaluate(ws,ready)===true,30)===:ok || error("desktop reload failed")
    desktop_settle(ws,"restore desktop fixture")
    renderer = desktop_renderer(ws,target)
    @test !isnothing(renderer)
    set_replay_viewport(ws,2;width=1920,height=936)
    retina = desktop_shot(ws,out,target,"wide-2x")
    @test size(retina) == (1872,3840)
    @test evaluate(ws,@browser document.querySelector("canvas").width>=3840)
    set_replay_viewport(ws,1;width=1920,height=936)
    desktop_settle(ws,"1× viewport")
    changed,edited = check_desktop_gallery(ws,out,target,original)
    check_desktop_scene(ws,out,target,edited)
    check_scene_touch(ws,out,target)
    check_desktop_widget_states(ws,out,target,edited)
    check_desktop_theme(ws,out,target)

    # The Gallery moves over Scene, then Scene receives focus in its exposed title bar.
    scene = windows["scene"]
    desktop_gesture(ws,part("gallery","title");dx=140,dy=84)
    desktop_settle(ws,"drag")
    moved = desktop_rect(ws,win("gallery"))
    @test maximum(abs.(moved .- (gallery .+ [140,84,0,0]))) <= 2
    top_at(x,y) = desktop_top_at(ws,x,y)
    ox,oy = round.(Int,(scene[1]+18,moved[2]+48))
    @test top_at(ox,oy) == "gallery"
    shifted = desktop_shot(ws,out,target,"drag")
    @test desktop_changed(edited,shifted,gallery) > 1000
    desktop_gesture(ws,part("scene","title"))
    desktop_settle(ws,"raise")
    @test top_at(ox,oy) == "scene"
    raised = desktop_shot(ws,out,target,"raised")
    @test desktop_changed(shifted,raised,(ox-12,oy-28,70,190)) > 50
    tx,ty = round.(Int,(scene[1]+45,scene[2]+8))
    @test shifted[ty+1,tx+1].r >= raised[ty+1,tx+1].r+16
    desktop_gesture(ws,part("gallery","collapse"))
    desktop_settle(ws,"collapse")
    collapsed = desktop_rect(ws,win("gallery"))
    @test collapsed[4] < gallery[4]/3
    @test desktop_rect(ws,desktop_control("gallery","text")) === nothing
    collapsed_shot = desktop_shot(ws,out,target,"collapsed")
    @test desktop_changed(raised,collapsed_shot,(moved[1],moved[2]+70,220,300)) > 500
    desktop_gesture(ws,part("gallery","collapse"))
    desktop_settle(ws,"expand")
    @test abs(desktop_rect(ws,win("gallery"))[4]-gallery[4]) <= 2
    desktop_gesture(ws,part("gallery","resize");dx=30,dy=18,fx=0.75,fy=0.75)
    desktop_settle(ws,"resize")
    resized = desktop_rect(ws,win("gallery"))
    @test maximum(abs.(resized .- (moved .+ [0,0,30,18]))) <= 2
    resized_shot = desktop_shot(ws,out,target,"resized")
    @test desktop_changed(shifted,resized_shot,(moved[1]+moved[3],moved[2],30,moved[4])) > 300
    desktop_gesture(ws,part("gallery","close"))
    desktop_settle(ws,"close")
    @test desktop_rect(ws,win("gallery")) === nothing
    launcher = desktop_launcher("gallery")
    @test desktop_property(ws,launcher,"ariaPressed") == "false"
    closed = desktop_shot(ws,out,target,"closed")
    @test desktop_changed(raised,closed,moved) > 1000
    desktop_gesture(ws,launcher)
    desktop_settle(ws,"reopen")
    @test desktop_rect(ws,win("gallery")) == resized
    @test desktop_property(ws,launcher,"ariaPressed") == "true"
    @test desktop_property(ws,desktop_control("gallery","text"),"value") == changed.name
    @test desktop_property(ws,desktop_control("gallery","check"),"checked") === true
    @test desktop_property(ws,desktop_control("gallery","angle"),"value") == changed.angle
    reopened = desktop_shot(ws,out,target,"reopened")
    @test desktop_changed(closed,reopened,moved) > 1000
    profile = desktop_drag_profile(ws)
    check_desktop_studio(ws)
    desktop_gesture(ws,desktop_launcher("scene"))
    desktop_gesture(ws,part("gallery","collapse"))
    desktop_settle(ws,"collapse before organizing")
    desktop_gesture(ws,"[data-key=organize-picker]")
    desktop_settle(ws,"organize windows")
    @test desktop_rect(ws,win("scene")) === nothing
    @test desktop_rect(ws,win("gallery"))[1:3] == gallery[1:3]
    @test desktop_rect(ws,desktop_control("gallery","text")) === nothing
    desktop_gesture(ws,part("gallery","collapse"))
    desktop_settle(ws,"expand organized Gallery")
    @test desktop_rect(ws,win("gallery")) == gallery
    @test desktop_property(ws,desktop_control("gallery","text"),"value") == changed.name
    check_desktop_picker(ws,out,target)

    set_replay_viewport(ws,1;width=1280,height=800)
    navigate(ws,"file://"*page)
    timedwait(()->evaluate(ws,ready)===true,20)===:ok || error("desktop reload failed")
    medium = desktop_shot(ws,out,target,"medium")
    @test size(medium) == (800,1280)
    set_replay_viewport(ws,1;width=390,height=844)
    navigate(ws,"file://"*page)
    timedwait(()->evaluate(ws,ready)===true,20)===:ok || error("narrow desktop reload failed")
    narrow = desktop_shot(ws,out,target,"narrow")
    @test size(narrow) == (844,390)
    narrow_idle = idle_counters()
    sleep(idle_seconds)
    @test idle_counters() == narrow_idle
    @info "Narrow reactive idle" target seconds=idle_seconds counters=JSON.json(narrow_idle)
    @test evaluate(ws,"document.documentElement.scrollWidth <= innerWidth")
    check_narrow_desktop(ws,out,target,narrow)
    return (;windows,renderer,idle=(;seconds=idle_seconds,counters=initial_work),drag=profile)
end

"""Drive the published previews, retaining screenshots and renderer comparison metrics."""
function check_desktop_reference(ws)
    out = mkpath(joinpath(pkgdir(Vellum),"reports","desktop-ui"))
    probe = protocol(ws,"Page.addScriptToEvaluateOnNewDocument",
                     (source=retained_ui_probe*"();"*replay_adapter_probe*"()",))["identifier"]
    metrics = Dict()
    try
        for target in ("canvas","webgl2","webgpu")
            @testset "$target desktop" begin
                observations = desktop_reference_target(ws,out,target)
                errors = Dict()
                for state in ("wide","wide-2x","edited","pan","zoom","scene-edited","widget-states","widget-hidden",
                              "system-dark","forced-light","settings-compact","drag","raised","collapsed","resized","closed",
                              "reopened","picker-initial","picker-upper","picker-lower","medium","narrow","narrow-touch")
                    target == "canvas" && continue
                    canvas = Vellum.read_image(joinpath(out,"canvas-$state.png"))
                    actual = Vellum.read_image(joinpath(out,"$target-$state.png"))
                    difference = desktop_image_error(canvas,actual)
                    @test difference.mean <= 2 && difference.fraction_over_48 <= 0.01
                    errors[state] = difference
                end
                metrics[target] = (;observations...,errors)
            end
        end
        for target in ("canvas","webgl2","webgpu")
            @testset "Fresh $target About workflow" check_about_workflow(ws,out,target)
            @testset "$target Code Example" check_code_example(ws,out,target)
            @testset "$target window shadow" check_window_shadow(ws,out,target)
            @testset "$target top apps" check_top_apps(ws,out,target)
            @testset "$target resize Wasm kernel" check_window_resize_kernel(ws,out,target)
            @testset "$target populated grip" check_populated_grip(ws,out,target)
            @testset "$target Links" check_links(ws,out,target)
            @testset "$target Settings slice" check_settings_slice(ws,out,target)
        end
        @testset "Julia-authored floating window" check_desktop_custom(ws,out)
        @testset "Julia-authored retained windows" check_desktop_retained(ws,out)
        @testset "Virtual table at two row counts" check_browser_tables(ws,out)
    finally
        protocol(ws,"Page.removeScriptToEvaluateOnNewDocument",(identifier=probe,))
        set_replay_viewport(ws,1)
        write(joinpath(out,"comparison.json"),JSON.json(metrics,2))
    end
end
