"""
    _browser_gallery_host

Build the browser host around a replay module. Own named-scene selection,
control state, accessible values and animation timers.
"""
const _browser_gallery_host = @browser (gallery,program,redraw,display) -> begin
    @var select = document.querySelector("select")
    if select
        gallery.labels.forEach(label -> select.add(@new Option(label)))
    end

    @var selection = stage -> begin
        @var index = gallery.interaction ? program.current() : select.selectedIndex
        @var focus = gallery.interaction && gallery.interaction.feedback.length === 0 ? stage.focus : -1
        return d(index=index,focus=focus)
    end
    @var didDraw = (stage,index) -> begin
        if gallery.interaction
            stage.inputs.forEach((el,i) -> begin
                @var value = gallery.interaction.values[index][i]
                if el.type === "range"
                    el.value = value
                elseif el.getAttribute("role") === "radiogroup"
                    Array.from(el.children).forEach((choice,j) -> begin
                        choice.setAttribute("aria-checked",String(value === j+1))
                        choice.tabIndex = value === j+1 ? 0 : -1
                    end)
                else
                    if el.getAttribute("role") === "switch"
                        el.setAttribute("aria-checked",String(value === 2))
                    end
                end
            end)
        end
    end
    if select
        select.addEventListener("change", redraw)
    end
    @var timer = 0
    @var schedule = () -> begin
        clearTimeout(timer)
        if gallery.interaction
            @var item = gallery.interaction.timers[program.current()]
            if item[0]>0
                timer = setTimeout(()->activate(item[1]-1),item[0])
            end
        end
    end
    @var activate = action -> begin
        program.dispatch(action)
        if gallery.interaction.feedback.length > 0 && window.matchMedia("(prefers-reduced-motion: reduce)").matches
            @var seen = @new Set()
            @var settle = () -> begin
                @var state = program.current()
                @var item = gallery.interaction.timers[state]
                if item[0]>0 && !seen.has(state)
                    seen.add(state)
                    program.dispatch(item[1]-1)
                    settle()
                end
            end
            settle()
        end
        redraw()
        schedule()
    end
    @var mounted = stage -> begin
        if gallery.interaction
            document.title = gallery.interaction.title
            controls(stage,gallery.interaction,gallery.sizes[0],activate,display)
        end
    end
    return d(selection=selection,didDraw=didDraw,mounted=mounted,ready=schedule)
end
