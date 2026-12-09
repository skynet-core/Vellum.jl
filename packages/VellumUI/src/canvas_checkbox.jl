"""Canvas-only retained checkbox panel; optional semantics nodes are projections of Wasm state."""
const canvas_checkbox_host = Vellum.@browser (host,store)->begin
    @var stage = host.stage
    @var canvas = host.canvas
    @var specs = host.config.widgets
    @var semantic = host.config.semantics==="dom"
    @var elements = []
    @var width = 0
    @var height = 0
    @var density = 0
    @var initialized = false
    @var dirty = true
    @var frame = 0
    @var hidden = document.hidden
    @var captures = @new Set()
    stage.style.cssText = "position:relative;isolation:isolate;width:100%;height:100dvh;max-width:none;margin:0;overflow:hidden"
    document.body.style.margin = "0"
    document.documentElement.style.overflow = "hidden"
    canvas.style.setProperty("height","100%","important")
    canvas.tabIndex = semantic ? -1 : 0
    if semantic
        canvas.setAttribute("aria-hidden","true")
    else
        canvas.setAttribute("role","checkbox")
        canvas.setAttribute("aria-label",host.config.title)
    end
    stage.dataset.wasmStore = "checkbox-panel"
    stage.dataset.frames = "0"
    stage.dataset.pending = "0"
    @var invalidate = ()->begin
        dirty = true
        if !frame && !hidden && !document.hidden && stage.clientWidth && stage.clientHeight
            frame = requestAnimationFrame(paint)
            stage.dataset.pending = "1"
        end
    end
    if semantic
        specs.forEach((spec,i)->begin
            @var el = document.createElement(spec.kind==="checkbox" ? "input" : "output")
            el.style.cssText = "position:absolute;box-sizing:border-box;opacity:0;margin:0;padding:0;border:0"
            el.dataset.key = spec.key
            if spec.kind==="checkbox"
                el.type = "checkbox"
                el.setAttribute("aria-label",spec.caption)
                el.addEventListener("focus",()->begin
                    store.focus_set(1,i+1)
                    invalidate()
                end)
                el.addEventListener("click",ev->begin
                    ev.preventDefault()
                    if ev.detail===0 && document.activeElement!==el
                        el.focus(d(preventScroll=true))
                    end
                    if ev.detail===0
                        if store.key(1,32,0)
                            invalidate()
                        end
                        store.key(2,32,0)
                    end
                end)
            end
            stage.append(el)
            elements.push(el)
        end)
    end
    @var textAt = i->begin
        @var spec = specs[i]
        if spec.kind==="checkbox"
            return String(Boolean(store.get_i32(1,i+1,0)))
        end
        return spec.parts.map(part->typeof(part)==="string" ? part : textAt(part)).join("")
    end
    @var paint = ()->begin
        frame = 0
        stage.dataset.pending = "0"
        if hidden || document.hidden || !dirty || !stage.clientWidth || !stage.clientHeight
            return
        end
        dirty = false
        width = stage.clientWidth
        height = stage.clientHeight
        if density!==window.devicePixelRatio || host.canvas.width!==Math.round(width*window.devicePixelRatio) || host.canvas.height!==Math.round(height*window.devicePixelRatio)
            density = window.devicePixelRatio
            host.resize(width,height)
        end
        store.frame_begin()
        store.window_put(1,0,0,0,width,height,1)
        @var margin = Math.min(12,width/12,height/12)
        @var pitch = Math.min(54,(height-2*margin)/Math.max(1,specs.length))
        @var gap = Math.min(6,pitch/8)
        @var model = d(backgrounds=[d(x=0,y=0,w=width,h=height,color=0xf6f8f8)],sliders=[],captions=[],focus=[])
        specs.forEach((spec,i)->begin
            @var rect = spec.rect
            @var x = rect ? rect[0]*width : margin
            @var y = rect ? rect[1]*height : margin+i*pitch
            @var w = rect ? rect[2]*width : width-2*margin
            @var h = rect ? rect[3]*height : pitch-gap
            @var inset = Math.min(10,w/8)
            @var px = Math.min(16,h*0.46)
            model.backgrounds.push(d(x=x,y=y,w=w,h=h,color=0xe8f0f5))
            @var caption = spec.kind==="checkbox" ? spec.caption : textAt(i)
            @var textX = x+inset
            if spec.kind==="checkbox"
                store.control_put(1,i+1,i,x,y,w,h,1,1)
                if !initialized
                    store.set_i32(1,i+1,0,spec.checked ? 1 : 0)
                end
                @var side = Math.min(18,h*0.55,w*0.22)
                @var border = Math.min(2,side/8)
                @var by = y+(h-side)/2
                @var checked = Boolean(store.get_i32(1,i+1,0))
                model.backgrounds.push(d(x=x+inset,y=by,w=side,h=side,color=0x125c8c),
                    d(x=x+inset+border,y=by+border,w=side-2*border,h=side-2*border,color=0xffffff))
                if checked
                    model.backgrounds.push(d(x=x+inset+2*border,y=by+2*border,w=side-4*border,h=side-4*border,color=0x125c8c))
                end
                textX = x+inset+side+Math.min(8,w/10)
                if store.focus_window()===1 && store.focus_control()===i+1
                    model.focus.push(d(x=x,y=y,w=Math.min(3,w/8),h=h,color=0xe8a642))
                    if !semantic
                        canvas.setAttribute("aria-label",spec.caption)
                        canvas.setAttribute("aria-checked",String(checked))
                    end
                end
                if semantic
                    elements[i].checked = checked
                end
            elseif semantic
                elements[i].textContent = caption
            end
            model.captions.push(d(x=textX,y=y+h/2+px*0.33,px=px,text=caption,width=Math.max(0,w-(textX-x)),color=0x17292e))
            if semantic
                @var el = elements[i]
                el.style.left = String(x)+"px"
                el.style.top = String(y)+"px"
                el.style.width = String(w)+"px"
                el.style.height = String(h)+"px"
            end
        end)
        store.frame_end()
        if !initialized
            initialized = true
            if host.config.focus>=0 && specs[host.config.focus].kind==="checkbox"
                store.focus_set(1,host.config.focus+1)
                if semantic
                    elements[host.config.focus].focus(d(preventScroll=true))
                else
                    canvas.focus(d(preventScroll=true))
                end
                invalidate()
            end
        end
        host.update(model)
        stage.dataset.frames = String(Number(stage.dataset.frames)+1)
    end
    @var point = ev->begin
        @var r = stage.getBoundingClientRect()
        return d(x=ev.clientX-r.left,y=ev.clientY-r.top)
    end
    @var modifiers = ev->(ev.shiftKey ? 1 : 0)+(ev.ctrlKey ? 2 : 0)+(ev.altKey ? 4 : 0)+(ev.metaKey ? 8 : 0)
    stage.addEventListener("pointerdown",ev->begin
        @var p = point(ev)
        if store.hit(p.x,p.y)>0 && (ev.buttons%2)===1
            ev.preventDefault()
            store.pointer(1,ev.pointerId,p.x,p.y,ev.buttons,modifiers(ev))
            if semantic
                elements[store.focus_control()-1].focus(d(preventScroll=true))
            else
                canvas.focus(d(preventScroll=true))
            end
            stage.setPointerCapture(ev.pointerId)
            captures.add(ev.pointerId)
            invalidate()
        end
    end)
    stage.addEventListener("pointermove",ev->begin
        @var p = point(ev)
        store.pointer(2,ev.pointerId,p.x,p.y,ev.buttons,modifiers(ev))
    end)
    stage.addEventListener("pointerup",ev->begin
        @var p = point(ev)
        if store.pointer(3,ev.pointerId,p.x,p.y,ev.buttons,modifiers(ev))
            invalidate()
        end
        if captures.has(ev.pointerId)
            captures.delete(ev.pointerId)
            if stage.hasPointerCapture(ev.pointerId)
                stage.releasePointerCapture(ev.pointerId)
            end
        end
    end)
    stage.addEventListener("pointercancel",ev->begin
        @var p = point(ev)
        store.pointer(4,ev.pointerId,p.x,p.y,ev.buttons,modifiers(ev))
        captures.delete(ev.pointerId)
    end)
    stage.addEventListener("keydown",ev->begin
        if !semantic && ev.key==="Tab"
            if store.focus_move(1,ev.shiftKey ? -1 : 1)
                ev.preventDefault()
                invalidate()
            end
            return
        end
        if ev.key===" " && store.focus_control()
            ev.preventDefault()
        end
        if store.key(1,ev.keyCode || 0,modifiers(ev))
            invalidate()
        end
    end)
    stage.addEventListener("keyup",ev->store.key(2,ev.keyCode || 0,modifiers(ev)))
    canvas.addEventListener("focus",()->begin
        if !semantic && !store.focus_control()
            store.focus_move(1,1)
            invalidate()
        end
    end)
    stage.addEventListener("focusout",ev->begin
        if !ev.relatedTarget || !stage.contains(ev.relatedTarget)
            store.focus_set(0,0)
            invalidate()
        end
    end)
    @var observer = @new ResizeObserver(invalidate)
    observer.observe(stage)
    host.onDensityChange(invalidate)
    host.onRendererChange(()->invalidate())
    document.addEventListener("visibilitychange",()->begin
        hidden = document.hidden
        if !hidden
            invalidate()
        end
    end)
    invalidate()
end

"""Export a checkbox/label panel using the common Wasm interaction store."""
function save_canvas_checkboxes(path,panel;target,title,module_path,semantics)
    widgets = browser_widgets(panel)
    focus = isnothing(panel.focus) ? -1 : panel.rows[panel.focus]-1
    view = panel_drawing(panel,String(title))
    iconFont = Vellum.base64encode(read(joinpath(pkgdir(VellumUI),"assets","egui-icons.ttf")))
    fontLicense = join((read(joinpath(pkgdir(VellumUI),"assets",name),String) for name in ("UFL.txt","emoji-icon-font-mit-license.txt","NotoEmoji-OFL.txt")),"\n\n")
    interactionKernel = Vellum.base64encode(interaction_store_wasm())
    driver = "(host=>WebAssembly.instantiate(Uint8Array.from(atob(host.config.interactionKernel),c=>c.charCodeAt(0)),{}).then(r=>(" * canvas_checkbox_host * ")(host,r.instance.exports)).catch(e=>{host.stage.dataset.state=\"error\";host.stage.dataset.error=String(e)}))"
    return Vellum.savehtml(path,view;target,module_path,config=(;widgets,focus,title=String(title),semantics=String(semantics),interactionKernel,iconFont,fontLicense,uiText=true,rendererSwitch=true),driver)
end
