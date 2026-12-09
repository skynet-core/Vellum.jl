"""Julia-authored DOM host for one retained DataDrawing. Input mutates mounted rows and requests one draw."""
const panel_driver = Vellum.@browser host -> begin
    @var stage = host.stage
    @var canvas = host.canvas
    @var specs = host.config.widgets
    @var workspace = host.config.workspace
    @var activePage = workspace ? workspace.active : -1
    @var nav = nothing
    @var sections = []
    @var layoutDirty = true
    @var model = d(backgrounds=[],sliders=[],captions=[],focus=[])
    @var elements = []
    @var rows = []
    @var focused = -1
    @var width = 0
    @var height = 0
    @var pending = 0
    @var frames = 0
    @var dirty = true
    @var suspended = document.hidden
    @var drawable = true
    @var paintedDensity = window.devicePixelRatio
    @var cancelGesture = nothing
    @var restoreFocus = -1
    @var composing = -1
    @var controlChars = @new RegExp("[\\u0000-\\u001f\\u007f-\\u009f\\u2028\\u2029]","g")
    document.body.style.margin = "0"
    document.body.style.padding = "0"
    # This panel lays every widget inside the viewport. A root scrollbar would
    # reserve a gutter even though the stage already fits the full height.
    document.documentElement.style.overflow = "hidden"
    stage.style.maxWidth = "none"
    stage.style.width = "100%"
    stage.style.height = "100dvh"
    canvas.style.setProperty("height","100%","important")
    canvas.style.cursor = "default"
    canvas.tabIndex = -1
    canvas.setAttribute("aria-hidden","true")
    stage.dataset.frames = "0"
    stage.dataset.pending = "0"

    # Keep semantic page and control nodes mounted across navigation.
    if workspace
        nav = document.createElement("div")
        nav.setAttribute("role","tablist")
        nav.setAttribute("aria-label",workspace.title)
        stage.append(nav)
        workspace.pages.forEach((page,i)->begin
            @var section = document.createElement("div")
            section.id = "vellum-page-"+String(i)
            section.setAttribute("role","tabpanel")
            section.setAttribute("aria-labelledby","vellum-tab-"+String(i))
            if page.description
                section.setAttribute("aria-description",page.description)
            end
            stage.append(section)
            sections.push(section)
        end)
    end
    @var numeric = (s,i)->s.numbers ? s.numbers[i] : s.first+i*s.step
    @var textAt = i->begin
        @var s = specs[i]
        if s.kind==="checkbox" || s.kind==="button"
            return String(s.kind==="checkbox" ? s.checked : s.count)
        end
        return s.kind==="slider" ? (s.strings ? s.strings[s.index] : String(numeric(s,s.index))) : s.text
    end
    @var refreshOutput = i->begin
        @var s = specs[i]
        if s.kind==="swatch"
            @var channels = s.channels.map(k->numeric(specs[k],specs[k].index))
            rows[i].swatch.color = channels[0]*65536+channels[1]*256+channels[2]
            s.text = "#"+rows[i].swatch.color.toString(16).padStart(6,"0").toUpperCase()
        else
            s.text = s.parts.map(p->typeof(p)==="string" ? p : textAt(p)).join("")
        end
        rows[i].caption.text = s.text
        elements[i].textContent = s.text
    end
    @var box = (g,x,y,w,h)->Object.assign(g,d(x=x,y=y,w=w,h=h))
    @var workspaceLayout = ()->begin
        @var page = workspace.pages[activePage]
        @var palette = workspace.theme
        @var wide = width>=620
        @var pad = Math.min(width/24,24)
        @var mast = Math.min(58,height*0.14)
        @var rail = wide ? Math.min(208,Math.max(144,width*0.22)) : 0
        @var tabs = wide ? 0 : Math.min(48,height*0.12)
        @var heading = Math.min(96,height*0.19)
        @var top = mast+tabs+heading
        @var pitch = Math.min(81,(height-top)/page.captions.length)
        @var legend = Math.min(19,pitch*0.27)
        @var left = pad+rail
        @var room = width-left-pad
        model.backgrounds.push(d(x=0,y=0,w=width,h=height,color=palette.paper),
                               d(x=0,y=0,w=width,h=mast,color=palette.ink))
        if wide
            model.backgrounds.push(d(x=0,y=mast,w=rail,h=height-mast,color=palette.rail))
        end
        @var titlePx = Math.min(23,mast*0.46)
        model.captions.push(d(x=pad,y=mast/2+titlePx*0.33,px=titlePx,text=workspace.title,width=width-2*pad,color=palette.paper),
                            d(x=left,y=mast+tabs+heading*0.45,px=Math.min(28,heading*0.38),text=page.title,width=room,color=palette.ink),
                            d(x=left,y=mast+tabs+heading*0.75,px=Math.min(14,heading*0.18),text=page.description,width=room,color=palette.muted))
        nav.setAttribute("aria-orientation",wide ? "vertical" : "horizontal")
        return d(wide=wide,pad=pad,mast=mast,rail=rail,tabs=tabs,top=top,pitch=pitch,legend=legend,left=left,room=room)
    end
    @var workspaceRow = (layout,i,g)->begin
        @var n = workspace.pages.length
        if specs[i].kind==="tab"
            if layout.wide
                @var tabPitch = Math.min(48,(height-layout.mast)/n)
                box(g,8,layout.mast+i*tabPitch,layout.rail-16,tabPitch)
            else
                box(g,i*width/n,layout.mast,width/n,layout.tabs)
            end
        else
            @var top = layout.top+workspace.slot[i]*layout.pitch
            @var title = workspace.pages[activePage].captions[workspace.slot[i]]
            if title
                model.captions.push(d(x=layout.left,y=top+layout.legend*0.77,px=Math.min(13,layout.legend*0.8),
                                      text=title,width=layout.room,color=workspace.theme.muted))
            end
            @var gap = Math.min(10,layout.pitch*0.12)
            box(g,layout.left,top+layout.legend,Math.min(720,layout.room),layout.pitch-layout.legend-gap)
        end
    end
    @var layoutTab = (r,i)->begin
        @var g = r.box
        @var selected = i===activePage
        @var inset = Math.min(12,g.w/10)
        @var line = Math.min(3,g.h/8)
        g.color = selected ? workspace.theme.accent : workspace.theme.rail
        r.caption.color = selected ? workspace.theme.paper : workspace.theme.ink
        r.caption.x = g.x+inset
        r.caption.width = g.w-2*inset
        box(r.focus,g.x,g.y+g.h-line,g.w,line)
        r.focus.color = 0xe8a642
    end
    @var layoutSwatch = r->begin
        @var g = r.box
        @var tile = Math.min(g.w*0.52,Math.max(0,g.w-90))
        @var inset = Math.min(10,g.w/10)
        g.color = workspace ? workspace.theme.rail : 0xe0e8e6
        box(r.swatch,g.x,g.y,tile,g.h)
        r.caption.x = g.x+tile+inset
        r.caption.width = g.w-tile-inset
        r.caption.color = workspace ? workspace.theme.ink : 0x17292e
    end
    @var layoutAction = (r,s)->begin
        @var g = r.box
        @var inset = Math.min(10,g.w/8)
        if s.kind==="button"
            g.color = s.enabled ? 0xc7e0f2 : 0xd1d4d6
            @var line = Math.min(3,g.h/8)
            model.backgrounds.push(d(x=g.x,y=g.y+g.h-line,w=g.w,h=line,color=s.enabled ? 0x125c8c : 0x94999e))
        else
            @var side = Math.min(18,g.h*0.55,g.w*0.22)
            @var border = Math.min(2,side/8)
            @var x = g.x+inset
            @var y = g.y+(g.h-side)/2
            model.backgrounds.push(d(x=x,y=y,w=side,h=side,color=0x125c8c),
                                   d(x=x+border,y=y+border,w=side-2*border,h=side-2*border,color=0xffffff))
            @var mark = 2*border
            box(r.check,x+mark,y+mark,side-2*mark,side-2*mark)
            r.check.color = s.checked ? 0x125c8c : 0xffffff
            model.backgrounds.push(r.check)
            r.caption.x = x+side+Math.min(8,g.w/10)
            r.caption.width = g.w-(r.caption.x-g.x)
        end
    end
    @var caption = (label,g,inset)->begin
        label.px = Math.min(host.defaultTextSize || 16,g.h*0.46)
        label.x = g.x+inset
        label.y = g.y+g.h/2+label.px*0.33
        label.width = Math.max(0,g.w-inset)
    end
    @var updateChoice = (r,s)->begin
        @var g = r.box
        @var span = g.w/s.options.length
        @var gap = Math.min(2,span/8)
        r.choices.forEach((part,j)->begin
            @var selected = s.text===s.options[j]
            box(part.box,g.x+j*span,g.y,span-gap,g.h)
            part.box.color = selected ? 0xc7e0f2 : 0xe8f0f5
            caption(part.caption,part.box,Math.min(10,span/8))
            if selected
                @var line = Math.min(3,g.h/8)
                box(r.underline,part.box.x,g.y+g.h-line,span-gap,line)
            end
        end)
    end
    @var resizeRows = ()->begin
        @var changedSize = width!==stage.clientWidth || height!==stage.clientHeight
        width = stage.clientWidth
        height = stage.clientHeight
        if changedSize || paintedDensity!==window.devicePixelRatio
            host.resize(width,height)
        end
        layoutDirty = false
        model.backgrounds = []
        model.sliders = []
        model.captions = []
        @var margin = Math.min(12,width/12,height/12)
        @var pitch = Math.min(54*(host.defaultTextSize || 16)/16,(height-2*margin)/rows.length)
        @var gap = Math.min(6,pitch/8)
        @var layout = workspace ? workspaceLayout() : nothing
        rows.forEach((r,i)->begin
            @var g = r.box
            @var s = specs[i]
            if !workspace
                box(g,margin,margin+i*pitch,width-2*margin,pitch-gap)
            elseif workspace.owner[i]>=0 && workspace.owner[i]!==activePage
                return
            else
                workspaceRow(layout,i,g)
            end
            @var style = elements[i].style
            style.left = String(g.x)+"px"
            style.top = String(g.y)+"px"
            style.width = String(g.w)+"px"
            style.height = String(g.h)+"px"
            box(r.focus,g.x,g.y,Math.min(3,g.w/8),g.h)
            if !r.choices
                model.backgrounds.push(g)
            end
            if r.choices
                updateChoice(r,s)
                r.choices.forEach(part->begin
                    model.backgrounds.push(part.box)
                    model.captions.push(part.caption)
                end)
                model.backgrounds.push(r.underline)
            elseif r.slider
                @var inset = Math.min(12,g.w/6)
                @var rail = r.slider
                rail.left = g.x+inset
                rail.span = g.w-2*inset
                rail.center = g.y+g.h/2
                rail.rail = Math.min(4,g.h/5)
                rail.thumb = Math.min(12,g.h/2,g.w/6)
                rail.amount = rail.span*(s.index/(s.stops-1))
                model.sliders.push(rail)
            else
                @var label = r.caption
                @var inset = Math.min(10,g.w/8)
                caption(label,g,inset)
                if s.kind==="tab"
                    layoutTab(r,i)
                elseif s.kind==="swatch"
                    layoutSwatch(r)
                    model.backgrounds.push(r.swatch)
                elseif s.kind==="button" || s.kind==="checkbox"
                    layoutAction(r,s)
                elseif s.kind==="text"
                    style.padding = "0 "+String(inset)+"px"
                    style.fontSize = String(label.px)+"px"
                end
                model.captions.push(label)
            end
        end)
    end
    @var draw = ()->begin
        drawable = stage.clientWidth>0 && stage.clientHeight>0
        if dirty && drawable && !suspended && !document.hidden
            if restoreFocus>=0
                if document.activeElement===document.body
                    focusControl(restoreFocus)
                end
                restoreFocus = -1
            end
            # Any focus event delivered by restoration is included in this draw.
            dirty = false
            if layoutDirty || stage.clientWidth!==width || stage.clientHeight!==height
                resizeRows()
            elseif paintedDensity!==window.devicePixelRatio
                host.resize(width,height)
            end
            paintedDensity = window.devicePixelRatio
            host.update(model)
            frames = frames+1
            stage.dataset.frames = String(frames)
        end
        pending = 0
        stage.dataset.pending = "0"
    end
    @var invalidate = ()->begin
        dirty = true
        if pending===0 && drawable && !suspended && !document.hidden
            pending = requestAnimationFrame(draw)
            stage.dataset.pending = "1"
        end
    end
    @var disarm = ()->begin
        if pending!==0
            cancelAnimationFrame(pending)
            pending = 0
            stage.dataset.pending = "0"
        end
        if cancelGesture
            cancelGesture()
        end
        dirty = true
    end
    @var setFocus = i->begin
        if focused!==i
            if focused>=0 && specs[focused].kind==="text"
                elements[focused].style.opacity = "0"
                rows[focused].caption.text = specs[focused].text
            end
            if i>=0 && specs[i].kind==="text"
                # The platform editor draws the caret, selection and in-progress composition.
                elements[i].style.opacity = "1"
                rows[i].caption.text = ""
            end
            focused = i
            model.focus = i<0 ? [] : [rows[i].focus]
            invalidate()
        end
    end
    @var changed = i->begin
        specs[i].dependents.forEach(refreshOutput)
        invalidate()
    end
    @var commitText = i->begin
        @var input = elements[i]
        @var value = input.value.replace(controlChars,"")
        if input.value!==value
            input.value = value
        end
        if specs[i].text!==value
            specs[i].text = value
            rows[i].caption.text = focused===i ? "" : value
            changed(i)
        end
    end
    @var syncRange = (s,input)->begin
        input.value = String(s.index)
        input.setAttribute("aria-valuenow",String(numeric(s,s.index)))
        input.setAttribute("aria-valuetext",s.strings ? s.strings[s.index] : String(numeric(s,s.index)))
    end
    @var setIndex = (i,index)->begin
        @var s = specs[i]
        @var next = Math.min(s.stops-1,Math.max(0,index))
        if s.index!==next
            s.index = next
            syncRange(s,elements[i])
            rows[i].slider.amount = rows[i].slider.span*(next/(s.stops-1))
            changed(i)
        end
    end
    @var syncPage = ()->begin
        stage.dataset.page = workspace.pages[activePage].key
        sections.forEach((section,j)->begin
            @var selected = j===activePage
            elements[j].tabIndex = selected ? 0 : -1
            elements[j].setAttribute("aria-selected",String(selected))
            section.hidden = !selected
        end)
    end
    @var selectPage = i->begin
        if i!==activePage
            if cancelGesture
                cancelGesture()
            end
            activePage = i
            focusControl(i)
            syncPage()
            layoutDirty = true
            invalidate()
        end
    end
    @var focusControl = i->begin
        @var el = elements[i]
        if specs[i].kind==="choice"
            el = el.querySelector("input:checked")
        end
        el.focus(d(preventScroll=true))
    end
    specs.forEach((s,i)->begin
        @var label = s.kind==="label"
        @var slider = s.kind==="slider"
        @var swatch = s.kind==="swatch"
        @var choice = s.kind==="choice"
        @var tab = s.kind==="tab"
        @var el = document.createElement(label || swatch ? "output" : choice ? "div" : tab || s.kind==="button" ? "button" : "input")
        el.dataset.key = s.key
        @var legend = workspace && !tab ? workspace.pages[workspace.owner[i]].captions[workspace.slot[i]] : ""
        el.setAttribute("aria-label",legend || s.key)
        el.style.cssText = "position:absolute;display:block;box-sizing:border-box;margin:0;border:0;padding:0;opacity:0"
        @var r = d(box=d(color=label ? 0xf5f7fa : 0xe8f0f5),focus=d(color=0x125c8c))
        rows.push(r)
        elements.push(el)
        @var parent = !workspace ? stage : tab ? nav : sections[workspace.owner[i]]
        parent.append(el)
        if slider
            el.type = "range"
            el.min = "0"
            el.max = String(s.stops-1)
            el.step = "1"
            el.style.touchAction = "none"
            el.setAttribute("aria-valuemin",String(numeric(s,0)))
            el.setAttribute("aria-valuemax",String(numeric(s,s.stops-1)))
            syncRange(s,el)
            r.slider = d()
            @var captured = nothing
            @var drag = ev->begin
                @var rail = r.slider
                @var fraction = Math.min(1,Math.max(0,(ev.clientX-stage.getBoundingClientRect().left-rail.left)/rail.span))
                # Halfway stops follow Julia's round-to-nearest, ties-to-even.
                @var raw = fraction*(s.stops-1)
                @var lower = Math.floor(raw)
                setIndex(i,raw-lower===0.5 ? lower+lower%2 : Math.round(raw))
            end
            @var move = ev->begin
                if captured===ev.pointerId
                    if ev.buttons===0
                        stop()
                    else
                        drag(ev)
                    end
                end
            end
            @var stop = ()->begin
                @var id = captured
                captured = nothing
                cancelGesture = nothing
                document.removeEventListener("pointermove",move,true)
                document.removeEventListener("pointerup",finish,true)
                document.removeEventListener("pointercancel",finish,true)
                window.removeEventListener("blur",stop)
                if id!==nothing && el.hasPointerCapture(id)
                    el.releasePointerCapture(id)
                end
            end
            @var finish = ev->begin
                if captured===ev.pointerId
                    if ev.type==="pointerup"
                        drag(ev)
                    end
                    stop()
                end
            end
            el.addEventListener("pointerdown",ev->begin
                if ev.isPrimary && ev.button===0
                    ev.preventDefault()
                    if cancelGesture
                        cancelGesture()
                    end
                    captured = ev.pointerId
                    cancelGesture = stop
                    # Native range thumbs can retarget capture inside their shadow tree.
                    # Listen on the document during this gesture, even outside the row.
                    document.addEventListener("pointermove",move,true)
                    document.addEventListener("pointerup",finish,true)
                    document.addEventListener("pointercancel",finish,true)
                    window.addEventListener("blur",stop)
                    el.setPointerCapture(captured)
                    drag(ev)
                end
            end)
            el.addEventListener("input",()->setIndex(i,Number(el.value)))
        elseif choice
            el.setAttribute("role","radiogroup")
            r.choices = []
            r.underline = d(color=0x125c8c)
            s.options.forEach((option,j)->begin
                @var radio = document.createElement("input")
                radio.type = "radio"
                radio.name = "vellum-choice-"+String(i)
                radio.value = option
                radio.checked = option===s.text
                radio.setAttribute("aria-label",option)
                radio.style.cssText = "position:absolute;top:0;height:100%;margin:0;cursor:pointer"
                radio.style.left = String(100*j/s.options.length)+"%"
                radio.style.width = String(100/s.options.length)+"%"
                el.append(radio)
                r.choices.push(d(box=d(),caption=d(text=option,color=0x1a2933)))
                radio.addEventListener("input",()->begin
                    if radio.checked && option!==s.text
                        s.text = option
                        updateChoice(r,s)
                        changed(i)
                    end
                end)
                radio.addEventListener("keydown",ev->begin
                    if ev.key==="Home" || ev.key==="End"
                        ev.preventDefault()
                        @var endRadio = ev.key==="Home" ? el.firstElementChild : el.lastElementChild
                        endRadio.focus()
                        endRadio.click()
                    end
                end)
            end)
        elseif s.kind==="button" || s.kind==="checkbox"
            r.caption = d(text=s.caption,color=0x1a2933)
            el.setAttribute("aria-label",s.caption)
            el.style.cursor = "pointer"
            if s.kind==="button"
                el.type = "button"
                el.disabled = !s.enabled
                el.textContent = s.caption
                el.addEventListener("click",()->begin
                    s.count = s.count+1
                    changed(i)
                end)
            else
                r.check = d()
                el.type = "checkbox"
                el.checked = s.checked
                el.addEventListener("input",()->begin
                    s.checked = el.checked
                    r.check.color = s.checked ? 0x125c8c : 0xffffff
                    changed(i)
                end)
            end
        elseif tab
            el.type = "button"
            el.id = "vellum-tab-"+String(i)
            el.setAttribute("role","tab")
            el.setAttribute("aria-label",s.text)
            el.setAttribute("aria-controls",sections[i].id)
            el.style.cursor = "pointer"
            el.textContent = s.text
            r.caption = d(text=s.text,color=0x1a2933)
            el.addEventListener("click",()->selectPage(i))
            el.addEventListener("keydown",ev->begin
                @var order = ["Home","End","ArrowLeft","ArrowRight","ArrowUp","ArrowDown"]
                if order.includes(ev.key)
                    ev.preventDefault()
                    @var n = workspace.pages.length
                    @var prev = ev.key==="ArrowLeft" || ev.key==="ArrowUp"
                    @var next = ev.key==="Home" ? 0 : ev.key==="End" ? n-1 : (i+n+(prev ? -1 : 1))%n
                    focusControl(next)
                    selectPage(next)
                end
            end)
        else
            r.caption = d(text=swatch ? "" : s.text,color=0x1a2933)
            if swatch
                r.swatch = d()
            end
            if label || swatch
                el.style.pointerEvents = "none"
                el.setAttribute("aria-live","polite")
                el.textContent = r.caption.text
            else
                el.type = "text"
                el.autocomplete = "off"
                el.style.background = "transparent"
                el.style.color = "#1a2933"
                el.style.caretColor = "#125c8c"
                el.style.fontFamily = "VellumView, sans-serif"
                el.style.outline = "none"
                el.value = s.text
                el.setSelectionRange(Math.min(s.anchor,s.caret),Math.max(s.anchor,s.caret),s.anchor>s.caret ? "backward" : "forward")
                el.addEventListener("compositionstart",()->begin
                    composing = i
                end)
                el.addEventListener("compositionend",()->begin
                    composing = -1
                    commitText(i)
                end)
                el.addEventListener("input",ev->begin
                    if !ev.isComposing && composing!==i
                        commitText(i)
                    end
                end)
            end
        end
        if !label && !swatch
            el.addEventListener("focusin",()->setFocus(i))
            el.addEventListener("focusout",()->begin
                if suspended || document.hidden || stage.clientWidth===0 || stage.clientHeight===0
                    restoreFocus = i
                else
                    setFocus(-1)
                end
            end)
        end
    end)
    specs.forEach((s,i)->begin
        if s.kind==="swatch"
            refreshOutput(i)
        end
    end)
    if workspace
        syncPage()
    end
    if host.config.focus>=0
        @var initial = elements[host.config.focus]
        focusControl(host.config.focus)
        if initial.contains(document.activeElement)
            setFocus(host.config.focus)
        end
    end
    @var observer = @new ResizeObserver(()->begin
        drawable = stage.clientWidth>0 && stage.clientHeight>0
        if !drawable
            disarm()
        elseif dirty || stage.clientWidth!==width || stage.clientHeight!==height
            invalidate()
        end
    end)
    observer.observe(stage)
    if host.onDensityChange
        host.onDensityChange(()->begin
            # A resize or visibility draw can precede the density media-query event.
            if paintedDensity!==window.devicePixelRatio
                invalidate()
            end
        end)
    end
    if host.onTextSizeChange
        host.onTextSizeChange(()->begin
            layoutDirty = true
            invalidate()
        end)
    end
    @var suspend = ()->begin
        suspended = true
        disarm()
    end
    @var resume = ()->begin
        if suspended && !document.hidden
            suspended = false
            invalidate()
        end
    end
    document.addEventListener("visibilitychange",()->document.hidden ? suspend() : resume())
    window.addEventListener("pagehide",suspend)
    window.addEventListener("pageshow",resume)
    invalidate()
end
