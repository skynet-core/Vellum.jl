"""Event-driven host for floating-window input, semantic controls and Vellum's active renderer."""
const desktop_host = Vellum.@browser (host,windows,specs,initial,scene,action,body_action,diagnostic_event,diagnostic_action,canvas_event)->begin
    @var stage = host.stage
    @var interaction = host.interactionStore
    @var interactionNextId = 1
    @var interactionSeeded = false
    @var state = initial(host.config.renderer,host.config.name,host.config.settings)
    state.measure = document.createElement("canvas").getContext("2d")
    state.hostTextSize = host.defaultTextSize || 16
    stage.dataset.defaultTextSize = String(state.hostTextSize)
    state.galleryLink = host.config.galleryLink
    state.demo = !host.config.consumer
    state.panelOnly = Boolean(host.config.panelOnly)
    state.studio = Boolean(host.config.studio)
    state.rendererMessage = ""
    host.onRendererChange(target->begin
        state.renderer = target
        state.rendererMessage = ""
        samples.length = 0
        sampleSum = 0
        state.frames = 0
        state.frameMs = 0
        timingRefresh = true
        invalidate()
    end)
    @var manager = nothing
    @var controls = @new Map()
    @var gesture = nothing
    @var sceneBackgroundClick = false
    @var suppressedTouchClick = nothing
    @var previousTop = nothing
    @var restoreWindow = nothing
    @var focusTable = nothing
    @var focusPicker = false
    @var focusPopup = ""
    @var focusDate = ""
    @var focusDateId = nothing
    @var focusWelcome = false
    @var studio = nothing
    @var frame = 0
    @var dirty = true
    @var count = 0
    @var samples = []
    @var sampleSum = 0
    @var timingRefresh = true
    @var lastModel = nothing
    @var lastPublish = 0
    @var clockTimer = 0
    @var width = 0
    @var height = 0
    @var density = 0
    @var hidden = document.hidden
    if state.panelOnly
        stage.style.cssText = "position:relative;isolation:isolate;width:100%;max-width:"+String(host.config.panelWidth)+"px;aspect-ratio:"+String(host.config.panelWidth)+" / "+String(host.config.panelHeight)+";margin:auto;overflow:hidden"
    else
        document.documentElement.style.overflow = "hidden"
        document.body.style.cssText = "margin:0;padding:0;overflow:hidden;background:#181818"
        stage.style.cssText = "position:relative;isolation:isolate;width:100%;height:100dvh;max-width:none;margin:0;overflow:hidden"
    end
    stage.setAttribute("aria-label",state.panelOnly ? host.config.panelTitle : host.config.consumer ? "Vellum desktop" : "Vellum demo desktop")
    host.canvas.style.setProperty("height","100%","important")
    host.canvas.style.cursor = "default"
    host.canvas.setAttribute("aria-label",host.config.consumer ? "Rendered windows" : "Rendered demo windows")
    stage.dataset.pending = "0"
    stage.dataset.frames = "0"
    @var css = document.createElement("style")
    css.textContent = ".vd-hit{position:absolute;box-sizing:border-box;margin:0;padding:0;border:0}.vd-hit{opacity:0;background:transparent;color:transparent;font:13px VellumView,sans-serif}.vd-hit:focus-visible{opacity:1;outline:2px solid #77b6f4;outline-offset:-2px}.vd-hit[type=text]:focus,.vd-hit[data-kind=textarea]:focus{opacity:1;background:var(--input-bg);color:var(--input-fg);caret-color:var(--input-fg);padding:0 4px}.vd-hit[data-code-editor=true]:focus{opacity:0}.vd-hit[hidden]{display:none}"
    document.head.append(css)
    @var point = ev->begin
        @var rect = stage.getBoundingClientRect()
        return d(x=ev.clientX-rect.left,y=ev.clientY-rect.top)
    end
    @var requestFrame = ()->begin
        if !frame && !hidden && !document.hidden && !studio && stage.clientWidth && stage.clientHeight
            frame = requestAnimationFrame(paint)
            stage.dataset.pending = "1"
        end
    end
    @var invalidate = ()->begin
        dirty = true
        requestFrame()
    end
    state.diagnosticInvalidate = invalidate
    @var endGesture = cancelled->begin
        if gesture
            @var current = gesture
            gesture = nothing
            if current.part==="canvas-demo"
                Object.keys(current.ids).forEach(id->begin
                    if cancelled
                        canvas_event(state,current.hit,"cancel",current.x,current.y,Number(id))
                    end
                    if stage.hasPointerCapture(Number(id))
                        stage.releasePointerCapture(Number(id))
                    end
                end)
            elseif current.part==="clock" && state.clockKernel
                state.clockKernel.drag(cancelled ? 3 : 2,current.x)
                invalidate()
            elseif cancelled && current.part==="window"
                manager.pointer("cancel",current.x,current.y,current.id)
            end
            if stage.hasPointerCapture(current.id)
                stage.releasePointerCapture(current.id)
            end
            if current.second && stage.hasPointerCapture(current.second.id)
                stage.releasePointerCapture(current.second.id)
            end
        end
    end
    @var openStudio = ()->begin
        if !host.config.studio || studio
            return
        end
        endGesture(true)
        @var origin = document.activeElement
        studio = document.createElement("dialog")
        studio.style.cssText = "position:fixed;inset:0;margin:0;width:100vw;height:100dvh;max-width:none;max-height:none;padding:0;border:0;background:#17292e"
        studio.setAttribute("aria-label","Component studio")
        @var back = document.createElement("button")
        back.textContent = "Back to demo windows"
        back.style.cssText = "height:36px;padding:0 16px;background:#17292e;color:white;border:0;cursor:pointer"
        @var app = document.createElement("iframe")
        app.title = "Component studio"
        app.style.cssText = "display:block;border:0;width:100%;height:calc(100% - 36px)"
        app.srcdoc = host.config.studio
        studio.append(back,app)
        document.body.append(studio)
        back.addEventListener("click",()->studio.close())
        studio.addEventListener("close",()->begin
            studio.remove()
            studio = nothing
            origin.focus(d(preventScroll=true))
            invalidate()
        end)
        studio.showModal()
        back.focus()
    end
    @var viewportScale = w->Math.max(1,Math.min(1.35,w/1920))*state.hostTextSize/16
    @var insetFor = w->host.config.consumer && !state.panelOnly ? 28*state.hostTextSize/16*Math.ceil(host.config.extraWindows.length/Math.max(1,Math.floor(w/(110*state.hostTextSize/16)))) : 0
    @var initialSpecs = (w,h)->host.config.consumer ? [] : specs(w,h,state.hostTextSize/16)
    @var extraSpecs = ()->host.config.extraWindows.map(spec->begin
        @var copy=Object.assign(d(),spec)
        @var factor=state.panelOnly ? 1 : state.hostTextSize/16
        ;["x","y","w","h","titleHeight","resizeSize","minWidth","minHeight"].forEach(key->(copy[key]=copy[key]*factor))
        return copy
    end)
    @var apply = (hit,fraction,text)->begin
        if hit.kind==="apptab"
            if clockTimer
                clearTimeout(clockTimer)
                clockTimer = 0
            end
            state.picker = width<840 && hit.value==="demos" ? (state.app==="demos" ? !state.picker : true) : false
            state.app = hit.value
            if state.app==="clock"
                if state.clockKernel && !state.clockPaused
                    state.clockKernel.tick(host.clockNow())
                end
                if !state.clockKernel && !state.clockLoading
                    state.clockLoading = true
                    host.loadClock().then(kernel->begin
                        state.clockKernel = kernel
                        host.attachClock(state,kernel)
                        kernel.tick(host.clockNow())
                        state.clockLoading = false
                        invalidate()
                    end).catch(err->begin
                        state.clockError = String(err)
                        state.clockLoading = false
                        invalidate()
                    end)
                end
            end
            invalidate()
            return

        end
        if hit.key.startsWith("window-option-")
            @var win = manager.get(hit.win)
            win[hit.value] = !win[hit.value]
            invalidate()
            return
        elseif hit.key==="sync-theme"
            return
        elseif diagnostic_action(state,hit,text,invalidate)
            return
        elseif hit.kind==="continue"
            if state.welcome
                state.welcome = false
                state.picker = true
                focusPicker = true
                invalidate()
            end
        elseif hit.kind==="window"
            if manager.get(hit.value).open
                manager.close(hit.value)
            else
                manager.open(hit.value)
                restoreWindow = hit.value
            end
            if state.demo && width<840
                state.picker = false
            end
            invalidate()
        elseif hit.kind==="organize"
            @var arranged = initialSpecs(width,height).concat(extraSpecs())
            arranged.forEach(spec->begin
                @var old = manager.get(spec.key)
                if old
                    spec.open = old.open
                    spec.collapsed = old.collapsed
                end
            end)
            manager = windows(arranged,invalidate)
            manager.resize(width,height,insetFor(width))
            invalidate()
        elseif hit.key==="canvas-screenshot"
            state.canvasDemos.screenshotStatus = "Preparing image…"
            host.captureScreenshot(result->begin
                state.canvasDemos.screenshotStatus = result ? "PNG saved." : "Screenshot unavailable."
                invalidate()
            end)
            invalidate()
        elseif hit.kind==="renderer"
            host.switchRenderer(hit.value).then(result->begin
                if !result.superseded
                    state.rendererMessage = result.ok ? "" : result.error
                    invalidate()
                end
            end)
        elseif hit.kind==="backend"
            state.backend = !state.backend
            invalidate()
        elseif hit.kind==="studio"
            openStudio()
        elseif hit.kind==="openurl"
            if hit.bodyIndex!==undefined
                body_action(manager.get(hit.win).body,hit,fraction,text)
                invalidate()
            end
            window.open(hit.value,"_blank","noopener,noreferrer")
        elseif hit.bodyIndex!==undefined
            @var body = manager.get(hit.win).body
            if hit.datePart
                @var date = body.widgets[hit.bodyIndex]
                if hit.datePart==="open"
                    body.widgets.forEach(other->begin
                        if other.kind==="date"
                            other.open = false
                            other.draft = other.text
                            other.select = ""
                        end
                    end)
                end
                @var model = d(date=date.text,dateDraft=date.draft,dateOpen=date.open,dateSelect=date.select)
                @var key = hit.datePart==="move" ? "date-move" : hit.datePart==="prev" ? "date-prev-month" : hit.datePart==="next" ? "date-next-month" : hit.datePart==="day" ? "date-day-"+String(hit.value) : hit.datePart==="month" ? "date-month-"+String(hit.value) : hit.datePart==="year" ? "date-year-"+String(hit.value) : "date-"+hit.datePart
                action(d(gallery=model),d(key=key,kind="button",win="gallery",value=hit.value),0,"")
                date.text = model.date
                date.draft = model.dateDraft
                date.open = model.dateOpen
                date.select = model.dateSelect
            end
            body_action(body,hit,fraction,text)
            if hit.datePart==="open"
                @var selected = manager.get(hit.win).body.widgets[hit.bodyIndex].draft
                focusDateId = [hit.win,hit.bodyIndex,Number(selected.slice(8,10))]
            elseif hit.datePart==="select-month" || hit.datePart==="select-year"
                @var model = manager.get(hit.win).body.widgets[hit.bodyIndex]
                @var choice = model.select==="month" ? 100+Number(model.draft.slice(5,7)) : model.select==="year" ? 10000+Number(model.draft.slice(0,4)) : Number(model.draft.slice(8,10))
                focusDateId = [hit.win,hit.bodyIndex,choice]
            elseif hit.datePart==="month" || hit.datePart==="year" || hit.datePart==="move"
                @var selected = manager.get(hit.win).body.widgets[hit.bodyIndex].draft
                focusDateId = [hit.win,hit.bodyIndex,Number(selected.slice(8,10))]
            elseif hit.datePart==="save" || hit.datePart==="cancel"
                focusDateId = [hit.win,hit.bodyIndex,-1]
            end
            invalidate()
        elseif action(state,hit,fraction,text)
            if hit.key.startsWith("theme-") && interactionSeeded
                interaction.set_i32(manager.get("settings").interactionId,1,0,state.sync ? 1 : 0)
            end
            if hit.key==="demo-popup-toggle"
                focusPopup = state.demos.popup ? "demo-popup-0" : "demo-popup-toggle"
            elseif hit.key.startsWith("demo-popup-")
                focusPopup = "demo-popup-toggle"
            end
            if hit.key==="date-open"
                focusDate = "date-day-"+String(Number(state.gallery.dateDraft.slice(8,10)))
            elseif hit.key==="date-select-month" && state.gallery.dateSelect
                focusDate = "date-month-"+String(Number(state.gallery.dateDraft.slice(5,7)))
            elseif hit.key==="date-select-year" && state.gallery.dateSelect
                focusDate = "date-year-"+String(Number(state.gallery.dateDraft.slice(0,4)))
            elseif hit.key.startsWith("date-month-") || hit.key.startsWith("date-year-") || hit.key.startsWith("date-select-")
                focusDate = "date-day-"+String(Number(state.gallery.dateDraft.slice(8,10)))
            elseif hit.key==="date-move"
                focusDate = "date-day-"+String(Number(state.gallery.dateDraft.slice(8,10)))
            elseif hit.key==="date-save" || hit.key==="date-cancel"
                focusDate = "date-open"
            end
            invalidate()
        end
    end
    # Keep the scene-space point below the gesture midpoint fixed while
    # allowing that midpoint itself to translate. Scene offsets use stage pixels.
    @var zoomScene = (el,oldX,oldY,newX,newY,factor)->begin
        @var rect = el.getBoundingClientRect()
        @var stageRect = stage.getBoundingClientRect()
        @var scale = manager.get("scene").titleHeight/34
        @var originX = rect.left-stageRect.left+8*scale
        @var originY = rect.top-stageRect.top+8*scale
        @var zoom = Math.min(2,Math.max(0.1,state.zoom*factor))
        @var ratio = zoom/state.zoom
        state.panX = newX-originX-(oldX-originX-state.panX)*ratio
        state.panY = newY-originY-(oldY-originY-state.panY)*ratio
        state.zoom = zoom
        invalidate()
    end
    @var makeControl = (hit,parent)->begin
        @var type = hit.kind
        @var field = type==="text" || type==="textarea" || type==="checkbox" || type==="radio" || type==="slider"
        @var el = document.createElement(type==="output" ? "output" : type==="openurl" ? "a" : type==="textarea" ? "textarea" : field ? "input" : "button")
        el.className = "vd-hit"
        if type==="openurl"
            el.href = hit.value
            el.target = "_blank"
            el.rel = "noopener noreferrer"
        elseif type==="textarea"
            el.spellcheck = true
        elseif type!=="output"
            el.type = type==="slider" ? "range" : field ? type : "button"
        else
            el.style.pointerEvents = "none"
            el.setAttribute("aria-live",hit.quiet ? "off" : "polite")
        end
        el.dataset.key = hit.key
        el.dataset.kind = type
        el.style.cursor = (type==="text" || type==="textarea") ? "text" : type==="sceneview" ? "grab" : "pointer"
        parent.append(el)
        @var entry = d(el=el,hit=hit)
        el.addEventListener("focus",()->begin
            if entry.hit.key==="sync-theme" && interactionSeeded
                interaction.focus_set(manager.get("settings").interactionId,1)
            end
            if entry.hit.win
                Module.overlayFocus(manager.get(entry.hit.win),el)
                manager.raise(entry.hit.win)
            end
        end)
        @var syncCodeSelection = nothing
        if hit.codeEditor
            el.dataset.codeEditor = "true"
            el.wrap = "off"
            el.spellcheck = false
            el.style.fontFamily = "VellumMono, monospace"
            el.style.padding = "0 5px"
            el.style.resize = "none"
            syncCodeSelection = ()->begin
                state.demos.codeSelectionStart = el.selectionStart
                state.demos.codeSelectionEnd = el.selectionEnd
                state.demos.codeCaret = el.selectionDirection==="backward" ? el.selectionStart : el.selectionEnd
                state.demos.codeScrollX = el.scrollLeft
                state.demos.codeScrollY = el.scrollTop
                invalidate()
            end
            el.addEventListener("focus",()->begin state.demos.codeFocused=true; syncCodeSelection() end)
            el.addEventListener("blur",()->begin state.demos.codeFocused=false; invalidate() end)
            el.addEventListener("select",syncCodeSelection)
            el.addEventListener("keyup",syncCodeSelection)
            el.addEventListener("click",syncCodeSelection)
            el.addEventListener("scroll",syncCodeSelection)
            el.addEventListener("keydown",ev->begin
                if ev.key==="Tab"
                    ev.preventDefault()
                    el.setRangeText("    ",el.selectionStart,el.selectionEnd,"end")
                    apply(entry.hit,0,el.value)
                    syncCodeSelection()
                end
            end)
        end
        if hit.tooltip
            el.addEventListener("pointerenter",()->begin state.demos.tooltip=true; invalidate() end)
            el.addEventListener("pointerleave",()->begin state.demos.tooltip=false; invalidate() end)
            el.addEventListener("focus",()->begin state.demos.tooltip=true; invalidate() end)
            el.addEventListener("blur",()->begin state.demos.tooltip=false; invalidate() end)
        end
        if type==="welcome-scroll"
            el.addEventListener("keydown",ev->begin
                @var step = ev.key==="ArrowDown" ? 48 : ev.key==="ArrowUp" ? -48 : ev.key==="PageDown" ? height*0.8 : ev.key==="PageUp" ? -height*0.8 : 0
                if ev.key==="Home"
                    state.welcomeScroll = 0
                elseif ev.key==="End"
                    state.welcomeScroll = state.welcomeMax
                elseif step
                    state.welcomeScroll = Math.max(0,Math.min(state.welcomeMax,state.welcomeScroll+step))
                else
                    return
                end
                ev.preventDefault()
                invalidate()
            end)
        elseif type==="picker-scroll"
            el.addEventListener("keydown",ev->begin
                @var step = ev.key==="ArrowDown" ? 26 : ev.key==="ArrowUp" ? -26 : ev.key==="PageDown" ? 104 : ev.key==="PageUp" ? -104 : 0
                if ev.key==="Home"
                    state.compactPickerScroll=0
                elseif ev.key==="End"
                    state.compactPickerScroll=state.compactPickerMax
                elseif step
                    state.compactPickerScroll=Math.max(0,Math.min(state.compactPickerMax,state.compactPickerScroll+step))
                else
                    return
                end
                ev.preventDefault()
                invalidate()
            end)
        elseif type==="settings-scroll"
            el.addEventListener("keydown",ev->begin
                @var before = state.settingsScroll
                @var step = ev.key==="ArrowDown" ? 40 : ev.key==="ArrowUp" ? -40 : ev.key==="PageDown" ? 160 : ev.key==="PageUp" ? -160 : 0
                if ev.key==="Home"
                    state.settingsScroll = 0
                elseif ev.key==="End"
                    state.settingsScroll = state.settingsMax
                elseif step
                    state.settingsScroll = Math.max(0,Math.min(state.settingsMax,state.settingsScroll+step))
                else
                    return
                end
                ev.preventDefault()
                if before!==state.settingsScroll
                    invalidate()
                end
            end)
        elseif type==="text" || type==="textarea"
            el.autocomplete = "off"
            if hit.numericText
                el.inputMode = "numeric"
            end
            el.addEventListener("input",ev->begin
                if !ev.isComposing || entry.hit.codeEditor
                    apply(entry.hit,0,el.value)
                    if syncCodeSelection
                        syncCodeSelection()
                    end
                    if entry.hit.numericText
                        el.value = manager.get(entry.hit.win).body.widgets[entry.hit.bodyIndex].text
                    end
                end
            end)
            el.addEventListener("compositionend",()->begin
                apply(entry.hit,0,el.value)
                if syncCodeSelection
                    syncCodeSelection()
                end
                if entry.hit.numericText
                    el.value = manager.get(entry.hit.win).body.widgets[entry.hit.bodyIndex].text
                end
            end)
            if hit.numericText
                el.addEventListener("blur",()->begin
                    @var model = manager.get(entry.hit.win).body.widgets[entry.hit.bodyIndex]
                    if !model.text || Number(model.text)!==model.number
                        model.text = String(model.number)
                        el.value = model.text
                        invalidate()
                    end
                end)
            end
        elseif type==="slider"
            if hit.numericDrag
                el.style.touchAction = "none"
                @var moveNumber = ev->begin
                    @var rect = el.getBoundingClientRect()
                    apply(entry.hit,(ev.clientX-rect.left)/Math.max(1,rect.width),"")
                end
                el.addEventListener("pointerdown",ev->begin
                    ev.preventDefault()
                    el.focus(d(preventScroll=true))
                    el.setPointerCapture(ev.pointerId)
                    moveNumber(ev)
                end)
                el.addEventListener("pointermove",ev->begin
                    if el.hasPointerCapture(ev.pointerId)
                        moveNumber(ev)
                    end
                end)
            end
            if hit.table==="resize"
                el.style.touchAction = "none"
                @var move = ev->begin
                    @var h = entry.hit
                    @var localX = ev.clientX-stage.getBoundingClientRect().left
                    apply(h,((localX-h.tableLeft)/h.tableWidth-0.15)/0.7,"")
                end
                el.addEventListener("pointerdown",ev->begin
                    ev.preventDefault()
                    el.setPointerCapture(ev.pointerId)
                    move(ev)
                end)
                el.addEventListener("pointermove",ev->begin
                    if el.hasPointerCapture(ev.pointerId)
                        move(ev)
                    end
                end)
            end
            el.addEventListener("input",()->begin
                @var span = Number(el.max)-Number(el.min)
                apply(entry.hit,span ? (Number(el.value)-Number(el.min))/span : 0,"")
            end)
        elseif type==="clockview"
            el.style.touchAction = "none"
            el.addEventListener("keydown",ev->begin
                if state.clockKernel && ["ArrowLeft","ArrowRight"].includes(ev.key)
                    ev.preventDefault()
                    state.clockRotation=state.clockRotation+(ev.key==="ArrowLeft" ? -0.1 : 0.1)
                    invalidate()
                end
            end)
        elseif type==="sceneview"
            el.addEventListener("wheel",ev->begin
                ev.preventDefault()
                if state.scrollZoom || ev.ctrlKey || ev.metaKey
                    @var cursor = point(ev)
                    zoomScene(el,cursor.x,cursor.y,cursor.x,cursor.y,Math.exp(-ev.deltaY*0.002))
                else
                    state.panY = state.panY-ev.deltaY
                    state.panX = state.panX-ev.deltaX
                end
                invalidate()
            end,d(passive=false))
            el.addEventListener("dblclick",()->begin
                state.zoom = 0.70
                state.panX = 0
                state.panY = 0
                invalidate()
            end)
        elseif type!=="output"
            el.addEventListener("click",ev->begin
                if entry.hit.key==="sync-theme" && interactionSeeded
                    ev.preventDefault()
                    if ev.detail===0
                        interaction.focus_set(manager.get("settings").interactionId,1)
                        if interaction.key(1,32,0)
                            applyInteractionSync()
                        end
                        interaction.key(2,32,0)
                    end
                    return
                end
                if suppressedTouchClick===entry && ev.detail!==0
                    suppressedTouchClick = nothing
                    ev.preventDefault()
                    return
                end
                if type==="openurl"
                    ev.preventDefault()
                end
                apply(entry.hit,0,"")
            end)
            if hit.table==="row"
                el.addEventListener("keydown",ev->begin
                    if ["ArrowUp","ArrowDown","Home","End"].includes(ev.key)
                        ev.preventDefault()
                        @var h = entry.hit
                        @var body = manager.get(h.win).body
                        body_action(body,Object.assign(d(),h,d(table="keyboard")),0,ev.key)
                        focusTable = d(win=h.win,index=h.bodyIndex,id=body.widgets[h.bodyIndex].state.selected)
                        invalidate()
                    end
                end)
            end
        end
        if type==="text" && hit.anchor!==undefined
            el.value = hit.value
            el.setSelectionRange(Math.min(hit.anchor,hit.caret),Math.max(hit.anchor,hit.caret),hit.anchor>hit.caret ? "backward" : "forward")
        end
        return entry
    end
    @var syncControl = (hit,seen)->begin
        @var id = JSON.stringify([hit.win,hit.bodyIndex===undefined ? hit.key : hit.bodyIndex,hit.bodyChoice])
        @var win = hit.win ? manager.get(hit.win) : nothing
        if win && (win.collapsed || !win.open)
            return
        end
        seen.add(id)
        @var entry = controls.get(id)
        if !entry
            entry = makeControl(hit,stage)
            controls.set(id,entry)
        end
        entry.hit = hit
        @var el = entry.el
        el.hidden = false
        if hit.kind==="text" || hit.kind==="textarea"
            @var textWindow = hit.win ? manager.get(hit.win) : nothing
            @var textBase = textWindow && textWindow.scaledText ? textWindow.titleHeight/34 : state.hostTextSize/16
            @var textSize = hit.codeEditor || hit.kind==="textarea" ? 13 : 12
            el.style.fontSize = String(textSize*textBase*state.fontScale/100)+"px"
            if hit.codeEditor
                el.style.lineHeight = String(18*textBase*state.fontScale/100)+"px"
            end
        end
        if hit.kind!=="output"
            el.tabIndex = win && manager.top()!==win ? -1 : hit.kind==="radio" && !hit.checked ? -1 : 0
        end
        if hit.pressed!==undefined
            el.setAttribute("aria-pressed",String(hit.pressed))
        end
        if hit.expanded!==undefined
            el.setAttribute("aria-expanded",String(hit.expanded))
        end
        if hit.tab
            el.setAttribute("role","tab")
            el.setAttribute("aria-selected",String(hit.selected))
        end
        el.disabled = Boolean(hit.disabled)
        el.setAttribute("aria-label",hit.label || hit.key)
        if hit.canvasDemo
            el.dataset.canvasDemo = hit.canvasDemo
            el.style.touchAction = "none"
        end
        if hit.table
            el.dataset.table = hit.table
            el.dataset.tableIndex = String(hit.bodyIndex)
            if hit.rowId!==undefined
                el.dataset.rowId = String(hit.rowId)
                el.setAttribute("aria-pressed",String(hit.selected))
            end
        end
        el.style.cursor = hit.cursor || ((hit.kind==="text" || hit.kind==="textarea") ? "text" : hit.kind==="sceneview" ? "grab" : "pointer")
        Module.overlayPlace(win,state,stage,hit,el)
        if hit.kind==="text" || hit.kind==="textarea"
            if document.activeElement!==el && el.value!==String(hit.value)
                el.value = String(hit.value)
            end
        elseif hit.kind==="slider"
            el.style.writingMode = hit.vertical ? "vertical-lr" : ""
            el.min = String(hit.min)
            el.max = String(hit.max)
            el.step = String(hit.step || "any")
            el.value = String(hit.current)
            el.setAttribute("aria-valuetext",String(hit.valueText===undefined ? hit.current : hit.valueText))
            if hit.numericValue!==undefined
                el.setAttribute("aria-valuenow",String(hit.numericValue))
                el.setAttribute("aria-valuemin",String(hit.numericMin))
                el.setAttribute("aria-valuemax",String(hit.numericMax))
            end
        elseif hit.kind==="openurl"
            el.href = hit.value
        elseif hit.kind==="output"
            el.textContent = String(hit.value)
        elseif hit.kind==="radio" || hit.kind==="checkbox"
            el.checked = Boolean(hit.checked)
            if hit.kind==="radio"
                el.name = JSON.stringify([hit.win,hit.group || "options"])
            end
        elseif hit.kind==="window"
            el.dataset.value = hit.value
            el.setAttribute("aria-pressed",String(manager.get(hit.value).open))
        elseif hit.kind==="backend"
            el.setAttribute("aria-expanded",String(state.backend))
        end
    end
    @var recordFrame = started->begin
        @var elapsed = performance.now()-started
        samples.push(elapsed)
        sampleSum = sampleSum+elapsed
        if samples.length>60
            sampleSum = sampleSum-samples.shift()
        end
        state.frames = samples.length
        state.frameMs = sampleSum/samples.length
        stage.dataset.cpuSamples = String(samples.length)
        stage.dataset.cpuMean = String(state.frameMs)
        stage.dataset.mode = state.continuous ? "continuous" : "reactive"
    end
    @var scheduleContinuous = ()->begin
        @var animated = manager && state.demo && state.app==="demos" && manager.get("dancing-strings") && manager.get("dancing-strings").open && !manager.get("dancing-strings").collapsed
        if animated
            dirty = true
            requestFrame()
        elseif state.demo && state.continuous && !(state.app==="clock" && state.clockPaused)
            if performance.now()-lastPublish>=250
                lastPublish = performance.now()
                dirty = true
            end
            requestFrame()
        end
    end
    @var applyInteractionSync = ()->begin
        @var settings = manager.get("settings")
        state.sync = Boolean(interaction.get_i32(settings.interactionId,1,0))
        state.theme = state.sync ? "system" : window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light"
        invalidate()
    end
    @var inputMods = ev->(ev.shiftKey ? 1 : 0)+(ev.ctrlKey ? 2 : 0)+(ev.altKey ? 4 : 0)+(ev.metaKey ? 8 : 0)
    @var paint = ()->begin
        frame = 0
        stage.dataset.pending = "0"
        if hidden || document.hidden || studio || (!dirty && !(state.demo && state.continuous))
            return
        end
        if manager && state.demo
            @var popupWindow = manager.get("popups")
            if state.demos.popup && (!popupWindow || !popupWindow.open || popupWindow.collapsed)
                state.demos.popup=false
            end
        end
        if !dirty && lastModel && stage.clientWidth===width && stage.clientHeight===height && density===window.devicePixelRatio
            @var started = performance.now()
            host.update(lastModel)
            recordFrame(started)
            count = count+1
            stage.dataset.frames = String(count)
            scheduleContinuous()
            return
        end
        @var w = stage.clientWidth
        @var h = stage.clientHeight
        if !w || !h
            return
        end
        dirty = false
        @var started = state.demo ? performance.now() : 0
        if !manager || width!==w || height!==h || density!==window.devicePixelRatio
            if manager && state.demo && width>=840 && w<840
                # The narrow layout has no Backend panel to turn animation off.
                state.continuous = false
                if !state.welcome
                    state.picker = true
                end
            end
            width = w
            height = h
            density = window.devicePixelRatio
            host.resize(w,h)
            if !manager
                manager = windows(initialSpecs(w,h).concat(extraSpecs()),invalidate)
                state.welcome = state.demo && w<840
                state.welcomeScroll = 0
                state.welcomeMax = 0
                focusWelcome = state.welcome
                if host.config.pickerOrder
                    host.config.pickerOrder.forEach((key,i)->manager.pickerOrder[i]=key)
                end
                @var firstTop = manager.top()
                if firstTop && firstTop.body && typeof(firstTop.body)==="object" && firstTop.body.focus>=0
                    restoreWindow = firstTop.key
                end
            end
            if state.panelOnly
                @var panelWin = manager.windows[0]
                panelWin.x = 0
                panelWin.y = 0
                panelWin.w = w
                panelWin.h = h
            end
            manager.resize(w,h,insetFor(w))
        end
        @var dark = state.theme==="dark" || (state.theme==="system" && window.matchMedia("(prefers-color-scheme: dark)").matches)
        stage.style.setProperty("--input-bg",dark ? "#303030" : "#ffffff")
        stage.style.setProperty("--input-fg",dark ? "#e5e5e5" : "#333333")
        stage.style.touchAction = state.demo && state.welcome && width<840 ? "none" : ""
        @var model = scene(manager,state,width,height)
        interaction.frame_begin()
        manager.windows.forEach((win,i)->begin
            if !win.interactionId
                win.interactionId = interactionNextId
                interactionNextId = interactionNextId+1
            end
            @var shown = win.open && (!state.demo || state.app==="demos" && !(state.welcome && width<840))
            interaction.window_put(win.interactionId,i,win.x,win.y,win.w,manager.visibleHeight(win),shown ? 1 : 0)
        end)
        if state.demo
            @var settings = manager.get("settings")
            if settings && !interactionSeeded
                interaction.control_put(settings.interactionId,1,0,0,0,0,0,1,0)
                interaction.set_i32(settings.interactionId,1,0,state.sync ? 1 : 0)
                interactionSeeded = true
            end
            model.hits.forEach(hit->begin
                if hit.win==="settings" && hit.key==="sync-theme"
                    interaction.control_put(settings.interactionId,1,1,hit.x,hit.y,hit.w,hit.h,1,hit.disabled ? 0 : 1)
                end
            end)
        end
        interaction.frame_end()
        lastModel = d(ops=model.ops)
        host.update(lastModel)
        @var seen = @new Set()
        model.hits.forEach(hit->syncControl(hit,seen))
        controls.forEach((entry,id)->begin
            if !seen.has(id)
                if entry.hit.table==="row"
                    if document.activeElement===entry.el
                        @var scroll = controls.get(JSON.stringify([entry.hit.win,entry.hit.bodyIndex,-102]))
                        if scroll && !scroll.el.hidden
                            scroll.el.focus(d(preventScroll=true))
                        else
                            host.canvas.focus(d(preventScroll=true))
                        end
                    end
                    entry.el.remove()
                    controls.delete(id)
                else
                    entry.el.hidden = true
                end
            end
        end)
        if focusPopup
            @var popupControl = controls.get(JSON.stringify(["popups",focusPopup,undefined]))
            if popupControl && !popupControl.el.hidden
                popupControl.el.focus(d(preventScroll=true))
            end
            focusPopup = ""
        end
        if focusDateId
            @var dateTarget = controls.get(JSON.stringify(focusDateId))
            if dateTarget && !dateTarget.el.hidden
                dateTarget.el.focus(d(preventScroll=true))
            end
            focusDateId = nothing
        end
        if focusDate
            @var dateControl = controls.get(JSON.stringify(["gallery",focusDate,undefined]))
            if dateControl && !dateControl.el.hidden
                dateControl.el.focus(d(preventScroll=true))
            end
            focusDate = ""
        end
        @var currentTop = manager.top()
        if !state.demo && previousTop && !currentTop && !previousTop.open
            controls.forEach(entry->begin
                if entry.hit.kind==="window" && entry.hit.value===previousTop.key && !entry.el.hidden
                    entry.el.focus(d(preventScroll=true))
                end
            end)
        end
        if previousTop && previousTop!==currentTop && (!previousTop.open || previousTop.collapsed || Module.overlayLastFocus(previousTop)===document.activeElement)
            restoreWindow = currentTop ? currentTop.key : nothing
        end
        previousTop = currentTop
        if restoreWindow
            @var restore = manager.get(restoreWindow)
            restoreWindow = nothing
            if restore && restore.open && (!state.demo || state.app==="demos" && !(state.welcome && width<840))
                @var lastFocus = Module.overlayLastFocus(restore)
                if !restore.collapsed && lastFocus && lastFocus.isConnected && !lastFocus.hidden && !lastFocus.disabled
                    lastFocus.focus(d(preventScroll=true))
                elseif !restore.collapsed && restore.body && typeof(restore.body)==="object" && restore.body.focus>=0
                    @var target = controls.get(JSON.stringify([restore.key,restore.body.focus,-1]))
                    @var widget = restore.body.widgets[restore.body.focus]
                    if !target && widget && widget.kind==="table"
                        @var selected = widget.state.selected
                        @var first = widget.state.reversed ? widget.state.count-widget.state.first_row+1 : widget.state.first_row
                        target = controls.get(JSON.stringify([restore.key,restore.body.focus,selected || first])) ||
                                 controls.get(JSON.stringify([restore.key,restore.body.focus,-102]))
                    end
                    if target && !target.el.hidden
                        target.el.focus(d(preventScroll=true))
                    else
                        host.canvas.focus(d(preventScroll=true))
                        if restore.body && typeof(restore.body)==="object" && restore.body.focus>=0 && Module.inputFocusWidget
                            Module.inputFocusWidget(restore.key,restore.body.focus)
                        end
                    end
                else
                    host.canvas.focus(d(preventScroll=true))
                end
            end
        end
        if focusWelcome
            @var welcome = stage.querySelector("[data-key=welcome-scroll]")
            focusWelcome = false
            if welcome
                welcome.focus(d(preventScroll=true))
            end
        end
        if focusPicker
            @var picker = stage.querySelector("[data-key=picker]")
            focusPicker = false
            if picker
                picker.focus(d(preventScroll=true))
            end
        end
        if focusTable
            @var target = controls.get(JSON.stringify([focusTable.win,focusTable.index,focusTable.id]))
            focusTable = nothing
            if target && !target.el.hidden
                target.el.focus(d(preventScroll=true))
            end
        end
        if state.demo
            # Time only the callback, including submission; never wait for GPU completion.
            recordFrame(started)
            if timingRefresh
                timingRefresh = false
                invalidate()
            end
        end
        count = count+1
        stage.dataset.frames = String(count)
        if state.demo && state.app==="clock" && state.clockKernel && !state.clockPaused && !document.hidden
            state.clockKernel.tick(host.clockNow())
            invalidate()
        end
        scheduleContinuous()
    end
    stage.addEventListener("wheel",ev->begin
        @var p = point(ev)
        @var scale = viewportScale(width)
        @var table = ev.target.closest("[data-table]")
        @var group = Module.overlayEventWindow(manager,state,stage,ev)
        if state.demo && state.welcome && width<840
            ev.preventDefault()
            state.welcomeScroll = Math.max(0,Math.min(state.welcomeMax,state.welcomeScroll+ev.deltaY))
            invalidate()
        elseif state.demo && state.picker && width<840 && Module.compactPickerContains(p.y,height) && !group
            ev.preventDefault()
            state.compactPickerScroll = Math.max(0,Math.min(state.compactPickerMax,state.compactPickerScroll+ev.deltaY))
            invalidate()
        elseif state.demo && group && group.key==="settings"
            ev.preventDefault()
            @var nextScroll = Math.max(0,Math.min(state.settingsMax,state.settingsScroll+ev.deltaY))
            if nextScroll!==state.settingsScroll
                state.settingsScroll = nextScroll
                invalidate()
            end
        elseif table && group
            ev.preventDefault()
            @var win = group
            body_action(win.body,d(bodyIndex=Number(table.dataset.tableIndex),table="wheel"),0,String(Math.sign(ev.deltaY)*Math.max(1,Math.round(Math.abs(ev.deltaY)/24))))
            invalidate()
        elseif state.demo && width>=840 && p.x>=width-state.dockRightPixels && !Module.overlayEventWindow(manager,state,stage,ev)
            ev.preventDefault()
            state.pickerScroll = Math.max(0,Math.min(state.pickerMax/scale,state.pickerScroll+ev.deltaY/scale))
            invalidate()
        end
    end,d(passive=false))
    stage.addEventListener("click",ev->begin
        if state.demo && state.demos.popup && !Module.overlayEventIn(manager,state,stage,ev,"popups")
            state.demos.popup=false
            invalidate()
        end
    end,true)
    stage.addEventListener("keydown",ev->begin
        if state.demo && state.demos.popup && ev.key==="Escape" && manager.top() && manager.top().key==="popups"
            ev.preventDefault()
            apply(d(key="demo-popup-toggle",kind="button",win="popups"),0,"")
            return
        end
        if interactionSeeded
            @var changed = interaction.key(1,ev.keyCode || 0,inputMods(ev))
            if ev.key===" " && ev.target.dataset.key==="sync-theme"
                ev.preventDefault()
            end
            if changed
                applyInteractionSync()
            end
        end
        diagnostic_event(state,ev,invalidate)
        if ["ArrowLeft","ArrowRight","ArrowUp","ArrowDown"].includes(ev.key)
            @var dayEntry = nothing
            controls.forEach(entry->begin
                if entry.el===document.activeElement && (entry.hit.datePart==="day" || entry.hit.key.startsWith("date-day-"))
                    dayEntry = entry
                end
            end)
            if dayEntry
                ev.preventDefault()
                @var offset = ev.key==="ArrowLeft" ? -1 : ev.key==="ArrowRight" ? 1 : ev.key==="ArrowUp" ? -7 : 7
                @var change = dayEntry.hit.bodyIndex===undefined ? d(key="date-move",value=offset) : d(datePart="move",value=offset)
                apply(Object.assign(d(),dayEntry.hit,change),0,"")
                return
            end
        end
        if ev.key==="Escape"
            @var dateEntry = nothing
            controls.forEach(entry->begin
                if entry.el===document.activeElement && entry.hit.datePart && entry.hit.bodyIndex!==undefined
                    dateEntry = entry
                end
            end)
            if dateEntry && manager.get(dateEntry.hit.win).body.widgets[dateEntry.hit.bodyIndex].open
                ev.preventDefault()
                apply(Object.assign(d(),dateEntry.hit,d(datePart="cancel")),0,"")
                return
            end
        end
        if ev.key==="Escape" && state.demo && state.gallery.dateOpen && manager.top() && manager.top().key==="gallery"
            ev.preventDefault()
            apply(d(key="date-cancel",kind="button",win="gallery"),0,"")
        end
    end)
    stage.addEventListener("focusin",ev->begin
        if interactionSeeded && ev.target.dataset.key!=="sync-theme"
            interaction.focus_set(0,0)
        end
    end)
    stage.addEventListener("keyup",ev->begin
        if interactionSeeded
            interaction.key(2,ev.keyCode || 0,inputMods(ev))
        end
    end)
    stage.addEventListener("pointerdown",ev->begin
        @var raw = point(ev)
        interaction.pointer(1,ev.pointerId,raw.x,raw.y,ev.buttons,inputMods(ev))
        diagnostic_event(state,ev,invalidate)
        # A second touch on the same Scene participates in the current pinch;
        # other gestures retain their existing one-pointer ownership.
        if gesture && gesture.part==="scene" && gesture.touch && !gesture.second && ev.pointerType==="touch" && ev.pointerId!==gesture.id
            @var sceneGroup = Module.overlayEventIn(manager,state,stage,ev,"scene")
            @var sceneBounds = gesture.el.getBoundingClientRect()
            if sceneGroup && ev.clientX>=sceneBounds.left && ev.clientX<sceneBounds.right && ev.clientY>=sceneBounds.top && ev.clientY<sceneBounds.bottom
                ev.preventDefault()
                @var secondPoint = point(ev)
                gesture.second = d(id=ev.pointerId,x=secondPoint.x,y=secondPoint.y)
                stage.setPointerCapture(ev.pointerId)
            end
            return
        end
        if gesture && gesture.part==="canvas-demo" && gesture.hit.canvasDemo==="multi-touch" && ev.pointerType==="touch" && !gesture.ids[String(ev.pointerId)]
            @var extra = point(ev)
            if extra.x<gesture.hit.x || extra.x>=gesture.hit.x+gesture.hit.w || extra.y<gesture.hit.y || extra.y>=gesture.hit.y+gesture.hit.h
                return
            end
            gesture.ids[String(ev.pointerId)] = true
            canvas_event(state,gesture.hit,"down",extra.x,extra.y,ev.pointerId)
            stage.setPointerCapture(ev.pointerId)
            ev.preventDefault()
            invalidate()
            return
        end
        if !ev.isPrimary || ev.button!==0 || !manager || gesture
            return
        end
        suppressedTouchClick = nothing
        @var p = point(ev)
        @var owned = state.demo && (state.app!=="demos" || state.welcome && width<840) ? false : manager.pointer("down",p.x,p.y,ev.pointerId)
        @var entry = ev.target.closest("[data-kind]")
        sceneBackgroundClick = !owned && Boolean(entry && entry.dataset.kind==="sceneview")
        if !owned && entry && entry.dataset.canvasDemo
            @var canvasControl = nothing
            controls.forEach(item->begin
                if item.el===entry
                    canvasControl = item
                end
            end)
            if canvasControl
                ev.preventDefault()
                entry.focus(d(preventScroll=true))
                @var ids = d()
                ids[String(ev.pointerId)] = true
                gesture = d(part="canvas-demo",id=ev.pointerId,hit=canvasControl.hit,ids=ids,x=p.x,y=p.y)
                canvas_event(state,gesture.hit,"down",p.x,p.y,ev.pointerId)
                stage.setPointerCapture(ev.pointerId)
                invalidate()
            end
        elseif state.demo && state.app==="clock" && entry && entry.dataset.kind==="clockview" && state.clockKernel
            ev.preventDefault()
            entry.focus(d(preventScroll=true))
            state.clockKernel.drag(0,ev.clientX)
            gesture = d(part="clock",id=ev.pointerId,x=ev.clientX,y=ev.clientY)
            stage.setPointerCapture(ev.pointerId)
        elseif state.demo && state.welcome && width<840 && entry && ["continue","openurl"].includes(entry.dataset.kind) && ev.pointerType==="touch"
            ev.preventDefault()
            @var control = nothing
            controls.forEach(item->begin
                if item.el===entry
                    control = item
                end
            end)
            if control
                entry.focus(d(preventScroll=true))
                gesture = d(part="welcome-control",id=ev.pointerId,x=p.x,y=p.y,startY=p.y,startScroll=state.welcomeScroll,entry=control,moved=false)
                stage.setPointerCapture(ev.pointerId)
            end
        elseif state.demo && state.welcome && width<840 && (!entry || entry.dataset.kind==="welcome-scroll")
            ev.preventDefault()
            gesture = d(part="welcome",id=ev.pointerId,x=p.x,y=p.y,startY=p.y,startScroll=state.welcomeScroll)
            stage.setPointerCapture(ev.pointerId)
        elseif !owned && state.demo && state.picker && width<840 && entry && ev.pointerType==="touch" && !Module.overlayEventWindow(manager,state,stage,ev) && Module.compactPickerContains(p.y,height)
            @var pickerControl = nothing
            controls.forEach(item->begin
                if item.el===entry
                    pickerControl = item
                end
            end)
            if pickerControl
                ev.preventDefault()
                entry.focus(d(preventScroll=true))
                gesture = d(part="compact-picker",id=ev.pointerId,x=p.x,y=p.y,startY=p.y,startScroll=state.compactPickerScroll,entry=pickerControl,moved=false)
                stage.setPointerCapture(ev.pointerId)
            end
        elseif !owned && state.demo && entry && ev.pointerType==="touch" &&
               Module.overlayEventIn(manager,state,stage,ev,"settings") && entry.dataset.kind!=="slider"
            @var settingsControl = nothing
            controls.forEach(item->begin
                if item.el===entry
                    settingsControl = item
                end
            end)
            if settingsControl
                ev.preventDefault()
                entry.focus(d(preventScroll=true))
                gesture = d(part="settings",id=ev.pointerId,x=p.x,y=p.y,startY=p.y,
                            startScroll=state.settingsScroll,entry=settingsControl,moved=false)
                stage.setPointerCapture(ev.pointerId)
            end
        elseif !owned && entry && entry.dataset.table==="row" && ev.pointerType==="touch"
            @var tableHit = nothing
            controls.forEach(item->begin
                if item.el===entry
                    tableHit = item.hit
                end
            end)
            if tableHit
                ev.preventDefault()
                entry.focus(d(preventScroll=true))
                @var tableState = manager.get(tableHit.win).body.widgets[tableHit.bodyIndex]
                gesture = d(part="table",id=ev.pointerId,x=p.x,y=p.y,startY=p.y,startRow=tableState.state.first_row,
                            rowHeight=tableState.rowHeight,hit=tableHit,moved=false)
                stage.setPointerCapture(ev.pointerId)
            end
        elseif !owned && ev.pointerType==="touch" && entry && ["button","checkbox","radio"].includes(entry.dataset.kind) && Module.overlayEventIn(manager,state,stage,ev,"scene")
            # Preserve taps on nested controls while letting a second contact
            # turn the same gesture into a Scene pinch.
            @var sceneView = stage.querySelector("[data-key=sceneview]")
            @var tapControl = nothing
            controls.forEach(item->begin
                if item.el===entry
                    tapControl = item
                end
            end)
            if sceneView && tapControl
                ev.preventDefault()
                entry.focus(d(preventScroll=true))
                gesture = d(part="scene",id=ev.pointerId,x=p.x,y=p.y,startX=p.x,startY=p.y,
                            touch=true,el=sceneView,second=nothing,tap=entry.disabled ? nothing : tapControl,moved=false)
                stage.setPointerCapture(ev.pointerId)
            end
        elseif owned || (entry && entry.dataset.kind==="sceneview")
            ev.preventDefault()
            gesture = d(part=owned ? "window" : "scene",id=ev.pointerId,x=p.x,y=p.y,
                        touch=ev.pointerType==="touch",el=entry,second=nothing)
            stage.setPointerCapture(ev.pointerId)
        end
    end,true)
    stage.addEventListener("pointermove",ev->begin
        @var raw = point(ev)
        interaction.pointer(2,ev.pointerId,raw.x,raw.y,ev.buttons,inputMods(ev))
        if gesture && gesture.part==="canvas-demo" && gesture.ids[String(ev.pointerId)]
            @var p = point(ev)
            gesture.x=p.x
            gesture.y=p.y
            canvas_event(state,gesture.hit,"move",p.x,p.y,ev.pointerId)
            invalidate()
            return
        end
        if gesture && gesture.part==="clock" && gesture.id===ev.pointerId
            gesture.x=ev.clientX
            gesture.y=ev.clientY
            state.clockKernel.drag(1,ev.clientX)
            invalidate()
            return
        end
        diagnostic_event(state,ev,invalidate)
        if gesture && gesture.part==="scene" && gesture.second && (gesture.id===ev.pointerId || gesture.second.id===ev.pointerId)
            @var oldX = (gesture.x+gesture.second.x)/2
            @var oldY = (gesture.y+gesture.second.y)/2
            @var oldDistance = Math.hypot(gesture.x-gesture.second.x,gesture.y-gesture.second.y)
            @var p = point(ev)
            if gesture.id===ev.pointerId
                gesture.x = p.x
                gesture.y = p.y
            else
                gesture.second.x = p.x
                gesture.second.y = p.y
            end
            @var newX = (gesture.x+gesture.second.x)/2
            @var newY = (gesture.y+gesture.second.y)/2
            @var newDistance = Math.hypot(gesture.x-gesture.second.x,gesture.y-gesture.second.y)
            if oldDistance>=1 && newDistance>=1
                zoomScene(gesture.el,oldX,oldY,newX,newY,newDistance/oldDistance)
            end
            return
        end
        if gesture && gesture.id===ev.pointerId
            @var p = point(ev)
            if gesture.part==="window"
                manager.pointer("move",p.x,p.y,ev.pointerId)
            elseif gesture.part==="welcome" || gesture.part==="welcome-control"
                if Math.abs(p.y-gesture.startY)>4
                    gesture.moved = true
                    state.welcomeScroll = Math.max(0,Math.min(state.welcomeMax,gesture.startScroll+gesture.startY-p.y))
                    invalidate()
                end
            elseif gesture.part==="compact-picker"
                if Math.abs(p.y-gesture.startY)>4
                    gesture.moved = true
                    state.compactPickerScroll = Math.max(0,Math.min(state.compactPickerMax,gesture.startScroll+gesture.startY-p.y))
                    invalidate()
                end
            elseif gesture.part==="settings"
                if Math.abs(p.y-gesture.startY)>4
                    gesture.moved = true
                    @var nextScroll = Math.max(0,Math.min(state.settingsMax,gesture.startScroll+gesture.startY-p.y))
                    if nextScroll!==state.settingsScroll
                        state.settingsScroll = nextScroll
                        invalidate()
                    end
                end
            elseif gesture.part==="table"
                if Math.abs(p.y-gesture.startY)>4
                    gesture.moved = true
                    @var hit = gesture.hit
                    body_action(manager.get(hit.win).body,Object.assign(d(),hit,d(table="touch")),0,
                                String(gesture.startRow+Math.round((gesture.startY-p.y)/gesture.rowHeight)))
                    invalidate()
                end
            else
                if gesture.tap && (Math.abs(p.x-gesture.startX)>4 || Math.abs(p.y-gesture.startY)>4)
                    gesture.moved = true
                end
                if !gesture.tap || gesture.moved
                    state.panX = state.panX+p.x-gesture.x
                    state.panY = state.panY+p.y-gesture.y
                    invalidate()
                end
            end
            gesture.x = p.x
            gesture.y = p.y
        end
    end)
    stage.addEventListener("pointerup",ev->begin
        @var raw = point(ev)
        if interaction.pointer(3,ev.pointerId,raw.x,raw.y,ev.buttons,inputMods(ev))
            applyInteractionSync()
        end
        if gesture && gesture.part==="canvas-demo" && gesture.ids[String(ev.pointerId)]
            @var p = point(ev)
            canvas_event(state,gesture.hit,"up",p.x,p.y,ev.pointerId)
            Reflect.deleteProperty(gesture.ids,String(ev.pointerId))
            @var remaining = Object.keys(gesture.ids)
            if remaining.length
                gesture.id=Number(remaining[0])
            else
                gesture=nothing
            end
            if stage.hasPointerCapture(ev.pointerId)
                stage.releasePointerCapture(ev.pointerId)
            end
            invalidate()
            return
        end
        diagnostic_event(state,ev,invalidate)
        if gesture && gesture.part==="scene" && gesture.second && (gesture.id===ev.pointerId || gesture.second.id===ev.pointerId)
            # End the pinch when either contact lifts. A later pan starts with
            # a new contact rather than inheriting a stale position.
            if gesture.tap
                suppressedTouchClick = gesture.tap
            end
            endGesture(false)
            return
        end
        if gesture && gesture.id===ev.pointerId
            @var p = point(ev)
            if gesture.part==="window"
                manager.pointer("up",p.x,p.y,ev.pointerId)
            elseif gesture.part==="compact-picker"
                @var h = gesture.entry.hit
                suppressedTouchClick = gesture.entry
                if !gesture.moved && h.kind==="window" && p.x>=h.x && p.x<h.x+h.w && p.y>=h.y && p.y<h.y+h.h
                    apply(h,0,"")
                end
            elseif gesture.part==="settings"
                @var h = gesture.entry.hit
                suppressedTouchClick = gesture.entry
                if !gesture.moved && h.kind!=="settings-scroll" && p.x>=h.x && p.x<h.x+h.w && p.y>=h.y && p.y<h.y+h.h
                    apply(h,0,"")
                end
            elseif gesture.part==="table" && !gesture.moved
                apply(gesture.hit,0,"")
            elseif gesture.part==="scene" && gesture.tap
                suppressedTouchClick = gesture.tap
                if !gesture.moved
                    apply(gesture.tap.hit,0,"")
                end
            elseif gesture.part==="welcome-control"
                @var h = gesture.entry.hit
                suppressedTouchClick = gesture.entry
                if !gesture.moved && p.x>=h.x && p.x<h.x+h.w && p.y>=h.y && p.y<h.y+h.h
                    apply(h,0,"")
                end
            end
            endGesture(false)
        end
    end)
    # Pointer capture retargets a background double-click to the stage. Only
    # that background gesture resets the view; nested controls keep their clicks.
    stage.addEventListener("dblclick",ev->begin
        if sceneBackgroundClick && ev.target===stage
            @var element = stage.querySelector("[data-key=sceneview]")
            if element && !element.hidden
                @var rect = element.getBoundingClientRect()
                if ev.clientX>=rect.left && ev.clientX<rect.right && ev.clientY>=rect.top && ev.clientY<rect.bottom
                    state.zoom = 0.70
                    state.panX = 0
                    state.panY = 0
                    invalidate()
                end
            end
        end
    end)
    @var cancel = ev->begin
        if gesture && gesture.part==="canvas-demo" && (ev.pointerId===undefined || gesture.ids[String(ev.pointerId)])
            @var active = gesture
            gesture = nothing
            Object.keys(active.ids).forEach(id->begin
                canvas_event(state,active.hit,"cancel",active.x,active.y,Number(id))
                if stage.hasPointerCapture(Number(id))
                    stage.releasePointerCapture(Number(id))
                end
            end)
            invalidate()
            return
        end
        if gesture && (ev.pointerId===undefined || gesture.id===ev.pointerId || (gesture.second && gesture.second.id===ev.pointerId))
            endGesture(true)
        end
    end
    stage.addEventListener("pointercancel",ev->begin
        @var raw = point(ev)
        interaction.pointer(4,ev.pointerId,raw.x,raw.y,ev.buttons,inputMods(ev))
        cancel(ev)
    end)
    stage.addEventListener("lostpointercapture",cancel)
    window.addEventListener("blur",cancel)
    @var observer = @new ResizeObserver(invalidate)
    observer.observe(stage)
    host.onDensityChange(invalidate)
    host.onTextSizeChange(size->begin
        @var factor = size/state.hostTextSize
        state.hostTextSize = size
        stage.dataset.defaultTextSize = String(size)
        if manager && !state.panelOnly
            manager.windows.forEach(win->begin
                ;["x","y","w","h","titleHeight","resizeSize","minWidth","minHeight"].forEach(key->(win[key]=win[key]*factor))
            end)
            manager.resize(width,height,insetFor(width))
        end
        invalidate()
    end)
    window.matchMedia("(prefers-color-scheme: dark)").addEventListener("change",()->begin
        if state.theme==="system"
            invalidate()
        end
    end)
    @var suspend = ()->begin
        hidden = true
        if clockTimer
            clearTimeout(clockTimer)
            clockTimer = 0
        end
        endGesture(true)
        if frame
            cancelAnimationFrame(frame)
            frame = 0
            stage.dataset.pending = "0"
        end
    end
    @var resume = ()->begin
        if !document.hidden
            hidden = false
            invalidate()
        end
    end
    document.addEventListener("visibilitychange",()->document.hidden ? suspend() : resume())
    window.addEventListener("pagehide",suspend)
    window.addEventListener("pageshow",resume)
    invalidate()
end

"""Serialize window bodies and their independent retained state."""
function browser_desktop_windows(windows)
    extra = map(w -> w isa WindowSpec ? window_named_tuple(w) : w, collect(windows))
    all(w -> w isa NamedTuple && all(k -> haskey(w,k), (:key,:title,:x,:y,:w,:h,:body)), extra) ||
        throw(ArgumentError("windows must contain floating_window specifications"))
    return map(extra) do w
        if w.body isa Panel
            require_open(w.body)
            w.body.text_font.source.data.bytes == default_font().data.bytes ||
                throw(ArgumentError("desktop panel bodies currently require the default panel font"))
            focus = isnothing(w.body.focus) ? -1 : w.body.rows[w.body.focus]-1
            widgets = browser_widgets(w.body;desktop_picker=true)
            workspace = browser_workspace(w.body)
            if w.body.has_views && !isnothing(workspace)
                widgets,workspace = scoped_workspace_captions(widgets,workspace)
            end
            merge(w, (;body=(;widgets, workspace, focus)))
        elseif w.body isa AbstractString
            w
        else
            throw(ArgumentError("window body must be text or a mounted Panel"))
        end
    end
end

"""Build the shared Wasm-backed desktop driver and its standalone kernels."""
function desktop_browser_runtime(; portable_demos=false)
    desktop_scene = desktop_scene_program(;portable_demos)
    desktop_scene = "Module.bindScene(" * desktop_scene * ")"
    initial_state = "Module.initDesktop"
    rest = join((desktop_specs,initial_state,desktop_scene,desktop_action,desktop_body_action,desktop_diagnostic_event,desktop_diagnostic_action,desktop_canvas_demo_event),",")
    window_factory = "Module.wmCreate"
    host_factory = desktop_host
    driver = "(host=>Promise.all([host.config.resizeKernel,host.config.interactionKernel].map(x=>WebAssembly.instantiate(Uint8Array.from(atob(x),c=>c.charCodeAt(0)),{}))).then(r=>{const f=r[0].instance.exports.resize_axis;host.interactionStore=r[1].instance.exports;host.clockNow=()=>{const d=new Date();return d.getHours()*3600+d.getMinutes()*60+d.getSeconds()+d.getMilliseconds()/1000};host.attachClock=(s,k)=>{['clockZoom','clockWidth','clockDepth','clockLength','clockLuminance','clockWidthFactor','clockPaused','clockSettings','clockRotation'].forEach((name,i)=>Object.defineProperty(s,name,{configurable:true,get:()=>i===6||i===7?!!k.get(i):k.get(i),set:v=>k.set(i,Number(v))}));Object.defineProperty(s,'clockTime',{configurable:true,get:()=>k.time(),set:v=>k.tick(v)})};host.loadClock=()=>host.clockPromise||(host.clockPromise=WebAssembly.instantiate(Uint8Array.from(atob(host.config.clockKernel),c=>c.charCodeAt(0)),{env:{sin:Math.sin,cos:Math.cos}}).then(x=>x.instance.exports));host.stage.dataset.resizeKernel=\"wasm\";host.stage.dataset.interactionKernel=\"wasm\";host.stage.dataset.resizeKernelCalls=\"0\";host.resizeAxis=(...args)=>{host.stage.dataset.resizeKernelCalls=String(Number(host.stage.dataset.resizeKernelCalls)+1);return f(...args)};return (" * host_factory * ")(host," * window_factory * "," * rest * ")}).catch(e=>{host.stage.dataset.state=\"error\";host.stage.dataset.error=String(e)}))"
    driver = "Module.bindHost(" * driver * ")"
    driver = "Module.bindWidgets(" * driver * ")"
    return (;driver,resizeKernel=Vellum.base64encode(resize_axis_wasm()),interactionKernel=Vellum.base64encode(interaction_store_wasm()),clockKernel=Vellum.base64encode(read(joinpath(@__DIR__,"..","assets","wasm","fractal-clock.wasm"))))
end

"""Add visible caption rows to scoped workspaces without changing existing widget indices."""
function scoped_workspace_captions(widgets, workspace)
    result = Any[widgets...]
    owners = copy(workspace.owner)
    slots = copy(workspace.slot)
    used = Set(widget.key for widget in widgets)
    indices = Dict((workspace.owner[i],workspace.slot[i]) => i for i in eachindex(widgets) if workspace.owner[i] >= 0)
    pages = map(enumerate(workspace.pages)) do (pageindex,page)
        captions = String[]
        for (oldslot,caption) in enumerate(page.captions)
            original = get(indices,(pageindex-1,oldslot-1),0)
            original == 0 && throw(ArgumentError("workspace caption has no control"))
            spec = widgets[original]
            duplicate = hasproperty(spec,:caption) && spec.caption == caption
            if !isempty(caption) && !duplicate
                key = "__vellum_caption_$(pageindex)_$(oldslot)"
                while key in used
                    key *= "_"
                end
                push!(used,key)
                push!(result,(;kind="label",key,text=caption,parts=[caption]))
                push!(owners,pageindex-1)
                push!(slots,length(captions))
                push!(captions,"")
            end
            slots[original] = length(captions)
            push!(captions,caption)
        end
        merge(page,(;captions))
    end
    return result,merge(workspace,(;pages,owner=owners,slot=slots))
end

"""Present a table-containing panel directly, without taking ownership or adding window chrome."""
function save_table_panel(path,panel::Panel;target=:canvas,title="Vellum UI",module_path=nothing)
    widgets = browser_widgets(panel;desktop_picker=true)
    focus = isnothing(panel.focus) ? -1 : panel.rows[panel.focus]-1
    workspace = browser_workspace(panel)
    if panel.has_views && !isnothing(workspace)
        widgets,workspace = scoped_workspace_captions(widgets,workspace)
    end
    body = (;widgets,workspace,focus)
    settings=initial_desktop_settings("")
    settings=merge(settings,(;initialState=merge(settings.initialState,(;browserDesign=design_recipe_values(panel.design)))))
    w,h = panel.size
    spec = floating_window(:__panel,"",(0,0,w,h);title_height=0,closable=false,
                           collapsible=false,movable=false,resizable=false,body="")
    # The browser body replaces the Julia one at this serialization boundary,
    # so merge into the portable named-tuple view, not the typed spec.
    spec = merge(window_named_tuple(spec),(;body))
    (;driver,resizeKernel,interactionKernel,clockKernel) = desktop_browser_runtime()
    fontLicense = join((read(joinpath(pkgdir(VellumUI),"assets",name),String) for name in ("UFL.txt","emoji-icon-font-mit-license.txt","NotoEmoji-OFL.txt","egui-gallery-icon-MIT.txt","Hack-Regular.txt")),"\n\n")
    iconFont = Vellum.base64encode(read(joinpath(pkgdir(VellumUI),"assets","egui-icons.ttf")))
    return Vellum.savehtml(path,desktop_drawing(panel.size,title;font=panel.text_font.source);target,module_path,driver,program_bindings=browser_program_bindings(;mesh=true),
        config=(;renderer=String(target),name="",settings,studio=nothing,fontLicense,iconFont,resizeKernel,interactionKernel,clockKernel,uiText=true,extraWindows=[spec],consumer=true,
                 rendererSwitch=true,panelOnly=true,panelWidth=w,panelHeight=h,panelTitle=String(title)))
end

"""Describe the demo settings with the same public widgets available to Julia hosts."""
function desktop_settings_spec(date=nothing)
    scale = Slider(:text_scale,85:5:120;value=100)
    alignment = Choice(:text_align,("Left","Center","Right"))
    sync = CheckBox(:sync_theme,"Sync with system theme";checked=true)
    return (;scale=(;min=first(scale.range),max=last(scale.range),step=step(scale.range),initial=scale.range[scale.initial]),
             alignment=(;options=collect(alignment.options),initial=alignment.initial),
             sync=(;caption=sync.caption,initial=sync.checked),
             codeTheme=(;light=collect(CODE_LIGHT),dark=collect(CODE_DARK)),date)
end

function initial_desktop_settings(name,date=nothing)
    settings=desktop_settings_spec(date)
    return (;settings...,initialState=desktop_initial_model(name,settings))
end

"""
    save_desktop(path; target=:webgl2, title="Vellum demo", module_path=nothing, name="Mira", studio=nothing, windows=(), date=nothing)

Save the standalone demo desktop. Pass floating window specs in `windows` to
add independent text or mounted panel bodies. Their keys must be unique and
distinct from the built-in demo windows. A mounted `studio` panel enables the
embedded component studio. Pass an ISO date string as `date` to freeze the Gallery
date for reproducible fixtures; the default uses the browser’s local date.
Pass `design=LiquidGlassDesign()` or another `AbstractDesign` to choose initial surfaces.
"""
function save_desktop(path; target=:webgl2,title="Vellum demo",module_path=nothing,name="Mira",studio=nothing,windows=(),date=nothing,design::AbstractDesign=ClassicDesign())
    design_recipe = design_recipe_values(design)
    if !isnothing(date)
        date isa AbstractString && occursin(r"^\d{4}-\d{2}-\d{2}$",date) || throw(ArgumentError("date must be an ISO date string"))
        year,month,day = parse.(Int,split(date,'-'))
        1000 <= year <= 9999 && 1 <= month <= 12 || throw(ArgumentError("date outside supported range"))
        leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        days = (31,leap ? 29 : 28,31,30,31,30,31,31,30,31,30,31)
        1 <= day <= days[month] || throw(ArgumentError("invalid calendar date"))
    end
    extra = Any[browser_desktop_windows(windows)...]
    keys = [w.key for w in extra]
    allunique(keys) && all(k -> !(k in ("about","gallery","scene","settings","inspection","sliders","rendering","table","code-example")), keys) ||
        throw(ArgumentError("window keys must be unique and distinct from built-in windows"))
    if !("notes" in keys)
        spec = floating_window(:notes,"Notes",(480,130,380,400);open=false)
        append!(extra,browser_desktop_windows((spec,)))
    end
    append!(extra,filter(spec -> !(spec.key in keys),browser_diagnostic_windows()))
    append!(extra,browser_demo_windows(keys))
    append!(extra,browser_canvas_demo_windows(keys))
    example = code_example()
    try
        spec = floating_window(Symbol("code-example"),"Code Example",(560,105,400,500);open=false,body=example)
        append!(extra,browser_desktop_windows((spec,)))
    finally
        close(example)
    end
    table = mount(Table(:records,10_000;row_counts=(10_000,100_000));size=(520,450))
    try
        spec = floating_window(:table,"Table",(410,100,520,450);open=false,body=table)
        append!(extra,browser_desktop_windows((spec,)))
    finally
        close(table)
    end
    embedded = if isnothing(studio)
        nothing
    else
        mktempdir() do dir
            read(Vellum.savehtml(joinpath(dir,"studio.html"),studio;target,title="Component studio"),String)
        end
    end
    (;driver,resizeKernel,interactionKernel,clockKernel) = desktop_browser_runtime(;portable_demos=true)
    fontLicense = join((read(joinpath(pkgdir(VellumUI),"assets",name),String) for name in ("UFL.txt","emoji-icon-font-mit-license.txt","NotoEmoji-OFL.txt","egui-gallery-icon-MIT.txt","Hack-Regular.txt")),"\n\n")
    iconFont = Vellum.base64encode(read(joinpath(pkgdir(VellumUI),"assets","egui-icons.ttf")))
    program_bindings = browser_program_bindings(;mesh=true)
    settings = initial_desktop_settings(String(name),date)
    settings = merge(settings,(;initialState=merge(settings.initialState,(;browserDesign=design_recipe,browserDesignLabel=design isa ClassicDesign || design isa LiquidGlassDesign ? "builtin" : "custom"))))
    return Vellum.savehtml(path,desktop_drawing((1920,936),title);target,module_path,driver,program_bindings,
                           config=(;renderer=String(target),name=String(name),studio=embedded,fontLicense,iconFont,resizeKernel,interactionKernel,clockKernel,uiText=true,rendererSwitch=true,demoDesktop=true,extraWindows=extra,
                               galleryLink=browser_link(Link(:github,"Vellum on GitHub","https://github.com/skynet-core/Vellum.jl")),
                               settings))
end

"""
    Vellum.savehtml(path, desktop::Desktop; target=:webgl2, title="Vellum desktop", module_path=nothing)

Export a mounted desktop as a self-contained interactive browser document. The
current window geometry, stacking order, panel values and focus are captured at
export; subsequent browser changes are independent of the Julia desktop.
"""
function Vellum.savehtml(path,desktop::Desktop;target=:webgl2,title="Vellum desktop",module_path=nothing)
    require_open(desktop)
    windows = map(desktop.windows) do w
        merge(w.spec,(;x=w.x,y=w.y,w=w.w,h=w.h,open=w.open,collapsed=w.collapsed))
    end
    extra = browser_desktop_windows(windows)
    extra = map(extra,desktop.windows) do spec,w
        if w.spec.body isa Panel && spec.body.focus < 0 && !isnothing(w.last_focus) &&
           onpage(w.spec.body,w.spec.body.rows[w.last_focus]) &&
           visible_input(w.spec.body,w.spec.body.widgets[w.spec.body.rows[w.last_focus]]) &&
           (!(w.spec.body.widgets[w.spec.body.rows[w.last_focus]] isa Button) || enabled(w.spec.body,w.last_focus))
            focus = w.spec.body.rows[w.last_focus]-1
            merge(spec,(;body=merge(spec.body,(;focus))))
        else
            spec
        end
    end
    pickerOrder = [w.spec.key for w in desktop.picker]
    (;driver,resizeKernel,interactionKernel,clockKernel) = desktop_browser_runtime()
    fontLicense = join((read(joinpath(pkgdir(VellumUI),"assets",name),String) for name in ("UFL.txt","emoji-icon-font-mit-license.txt","NotoEmoji-OFL.txt","egui-gallery-icon-MIT.txt","Hack-Regular.txt")),"\n\n")
    iconFont = Vellum.base64encode(read(joinpath(pkgdir(VellumUI),"assets","egui-icons.ttf")))
    settings=initial_desktop_settings("")
    settings=merge(settings,(;initialState=merge(settings.initialState,(;browserDesign=design_recipe_values(desktop.design)))))
    return Vellum.savehtml(path,desktop_drawing(desktop.size,title);target,module_path,driver,program_bindings=browser_program_bindings(;mesh=true),
        config=(;renderer=String(target),name="",settings,studio=nothing,fontLicense,iconFont,resizeKernel,interactionKernel,clockKernel,uiText=true,rendererSwitch=true,extraWindows=extra,consumer=true,pickerOrder))
end
