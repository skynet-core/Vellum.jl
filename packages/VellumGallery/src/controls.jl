"""Hit-test the drawing in logical coordinates. Mouse, pen and touch events belong to the canvas."""
const _browser_controls = @browser (stage,app,size,activate,redraw) -> begin
    @var canvas = stage.renderer.canvas
    @var offset = 0
    @var offsets = []
    @var hover = -1
    @var held = -1
    @var focus = -1
    @var key = ""
    @var pointer = -1
    @var last = app.idle
    @var update = () -> begin
        if app.feedback.length > 0
            @var action = app.idle
            if held >= 0 && (held === hover || key !== "")
                action = app.feedback[held].press
            elseif focus >= 0
                action = app.feedback[focus].focus
            elseif hover >= 0
                action = app.feedback[hover].hover
            end
            if action !== last
                last = action
                activate(action)
            end
        elseif focus !== stage.focus
            stage.focus = focus
            redraw(stage)
        end
    end
    @var locate = event -> begin
        @var bounds = canvas.getBoundingClientRect()
        @var x = (event.clientX-bounds.left)*size[0]/bounds.width
        @var y = (event.clientY-bounds.top)*size[1]/bounds.height
        @var i = app.controls.findIndex(c->begin
            @var r = c.rect
            return r[0] <= x && x < r[0]+r[2] && r[1] <= y && y < r[1]+r[3]
        end)
        return d(i=i,x=x)
    end
    @var stopAt = (c,x) -> begin
        @var f = Math.max(0,Math.min(1,(x-c.rect[0])/c.rect[2]))
        return c.kind === "segments" ? Math.min(c.steps-1,Math.floor(f*c.steps)) : Math.round(f*(c.steps-1))
    end
    @var drag = x -> begin
        if held >= 0 && app.controls[held].kind === "range"
            activate(offsets[held]+stopAt(app.controls[held],x))
        end
    end
    stage.inputs = []
    stage.focus = -1
    canvas.setAttribute("aria-label",app.title)
    canvas.addEventListener("pointermove",event -> begin
        if event.isPrimary
            @var point = locate(event)
            hover = point.i
            if pointer === event.pointerId
                if event.pointerType === "mouse" && event.buttons === 0
                    held = -1
                    pointer = -1
                else
                    drag(point.x)
                end
            end
            update()
        end
    end)
    canvas.addEventListener("pointerleave",() -> begin
        hover = -1
        update()
    end)
    canvas.addEventListener("pointerdown",event -> begin
        if event.button === 0 && event.isPrimary
            @var point = locate(event)
            focus = -1
            key = ""
            held = point.i
            hover = held
            if held >= 0
                event.preventDefault()
                pointer = event.pointerId
                canvas.setPointerCapture(pointer)
                @var c = app.controls[held]
                @var el = stage.inputs[held]
                @var target = c.kind === "segments" ? el.children[stopAt(c,point.x)] : el
                target.focus(d(preventScroll=true))
                drag(point.x)
            end
            update()
        end
    end)
    window.addEventListener("pointerup",event -> begin
        if pointer === event.pointerId
            @var point = locate(event)
            @var i = held
            pointer = -1
            held = -1
            hover = event.pointerType === "touch" ? -1 : point.i
            update()
            if point.i === i && i >= 0 && app.controls[i].kind !== "range"
                activate(offsets[i]+stopAt(app.controls[i],point.x))
            end
        end
    end)
    @var clear = () -> begin
        hover = -1
        held = -1
        focus = -1
        pointer = -1
        key = ""
        update()
    end
    canvas.addEventListener("pointercancel",clear)
    canvas.addEventListener("lostpointercapture",event -> begin
        if pointer === event.pointerId
            clear()
        end
    end)
    window.addEventListener("blur",clear)

    # Canvas fallback descendants expose semantics and keyboard actions to the
    # accessibility tree. They have no layout boxes and receive no pointer hits.
    app.controls.forEach((c,i) -> begin
        @var start = offset
        offsets.push(start)
        offset = offset + c.steps
        @var range = c.kind === "range"
        @var segments = c.kind === "segments"
        @var el = document.createElement(range ? "input" : (segments ? "div" : "button"))
        el.setAttribute("aria-label",c.label)
        if range
            el.type = "range"
            el.min = 1
            el.max = c.steps
            el.addEventListener("input",() -> activate(start+Number(el.value)-1))
        elseif segments
            el.setAttribute("role","radiogroup")
            c.labels.forEach((label,j) -> begin
                @var choice = document.createElement("button")
                choice.setAttribute("role","radio")
                choice.setAttribute("aria-label",label)
                choice.addEventListener("click",() -> activate(start+j))
                choice.addEventListener("keydown",event -> begin
                    if event.key === "ArrowRight" || event.key === "ArrowLeft"
                        event.preventDefault()
                        @var next = event.key === "ArrowRight" ? j+1 : j-1
                        next = next < 0 ? c.steps-1 : (next >= c.steps ? 0 : next)
                        el.children[next].focus()
                        activate(start+next)
                    end
                end)
                el.appendChild(choice)
            end)
        else
            if c.kind === "switch"
                el.setAttribute("role","switch")
            end
            el.addEventListener("click",() -> activate(start))
        end
        el.addEventListener("focusin",event -> begin
            if pointer < 0 && event.target.matches(":focus-visible")
                focus = i
                update()
            end
        end)
        el.addEventListener("focusout",() -> begin
            if focus === i
                focus = -1
                if key !== ""
                    held = -1
                    key = ""
                end
                update()
            end
        end)
        el.addEventListener("keydown",event -> begin
            if event.key === "Escape"
                clear()
            elseif el.tagName === "BUTTON" && (event.key === " " || event.key === "Enter")
                event.preventDefault()
                if !event.repeat
                    focus = i
                    held = i
                    key = event.key
                    update()
                end
            end
        end)
        el.addEventListener("keyup",event -> begin
            if event.key === key && held === i
                event.preventDefault()
                held = -1
                key = ""
                update()
                el.click()
            end
        end)
        stage.inputs.push(el)
        canvas.appendChild(el)
    end)
end
