export code_example

"""
    code_example(;size=(400,500), opener=nothing)

Mount an independent example panel with an editable name, an integer age in
`0:120` and an Increment button. The example’s runnable Julia program stays visible while Theme controls are collapsed. Use `value(panel, :message)` to read the live
sentence. The source link opens on native user activation; pass `opener=url -> ...`
to integrate with another host or test navigation. The caller owns the panel
and closes it after use.

# Examples

```julia
using VellumUI
panel = code_example()
try
    activate!(panel, :plus)
    @assert value(panel, :message) == "Arthur is 43"
finally
    close(panel)
end
```
"""
function code_example(;size=(400,500),opener=nothing)
    rows = Widget[]
    boxes = Pair[]
    function add(widget,rect)
        push!(rows,widget)
        push!(boxes,widget.key=>rect)
    end
    add(Label(:heading,"Example"),(0.02,0.02,0.52,0.07))
    add(Link(:source,"Vellum repository","https://github.com/skynet-core/Vellum.jl";opener),(0.56,0.02,0.42,0.07))
    add(Label(:name_code,"TextField(:name)"),(0.02,0.11,0.55,0.07))
    add(TextField(:name;text="Arthur"),(0.59,0.11,0.39,0.07))
    add(Label(:age_code,"NumberField(:age, 0:120)"),(0.02,0.20,0.55,0.07))
    add(NumberField(:age,0:120;value=42),(0.59,0.20,0.39,0.07))
    add(Label(:button_code,"Button(:plus)"),(0.02,0.29,0.55,0.07))
    add(Button(:plus,"Increment";command=Increment(:age)),(0.59,0.29,0.39,0.07))
    add(Label(:label_code,"Label(:message)"),(0.02,0.38,0.55,0.07))
    add(Label(:message,(:name,:age),(name,age)->string(name," is ",age)),(0.59,0.38,0.39,0.07))
    add(Label(:state,(:name,:age),(name,age)->string("name = ",name,"; age = ",age)),(0.02,0.46,0.96,0.04))
    add(CheckBox(:theme,"Theme"),(0.02,0.50,0.40,0.04))
    add(CodeTheme(:code_theme;visible=:theme),(0.02,0.54,0.96,0.17))
    add(CodeLine(:line1,:code_theme,"using VellumUI # offline example"),(0.04,0.711,0.92,0.035))
    add(CodeLine(:line2,:code_theme,"n = TextField(:name; text=\"Arthur\")"),(0.04,0.747,0.92,0.035))
    add(CodeLine(:line3,:code_theme,"a = NumberField(:age, 0:120; value=42)"),(0.04,0.783,0.92,0.035))
    add(CodeLine(:line4,:code_theme,"b = Button(:plus, \"Increment\";"),(0.04,0.819,0.92,0.035))
    add(CodeLine(:line5,:code_theme,"    command=Increment(:age))"),(0.04,0.855,0.92,0.035))
    add(CodeLine(:line6,:code_theme,"l = Label(:message, (:name, :age),"),(0.04,0.891,0.92,0.035))
    add(CodeLine(:line7,:code_theme,"    (n,a)->string(n, \" is \", a))"),(0.04,0.927,0.92,0.035))
    add(CodeLine(:line8,:code_theme,"p = mount(n, a, b, l); run_window(p); close(p)"),(0.04,0.963,0.92,0.035))
    return mount(rows...;size,layout=BoxLayout(boxes...))
end
