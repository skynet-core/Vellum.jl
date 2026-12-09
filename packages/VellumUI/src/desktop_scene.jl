"""Create the ordered Wasm drawing program used for the desktop and every floating window."""
function desktop_drawing(size=(1920,936),title="Vellum · UI demos";font=Vellum.FontData("Ubuntu Light",read(joinpath(@__DIR__,"..","assets","Ubuntu-Light.ttf"))))
    commands = Vellum.drawing_layer(:ops) do e,r,_
        Vellum.draw_runtime_mesh!(e)
        Vellum.draw_dynamic_image!(e,r.imageid,r.tx,r.ty,r.px,r.limit)
        Vellum.draw_shadow!(e,r.tx,r.ty,r.px,r.limit,r.color,r.ink,r.shadow)
        Vellum.draw_round!(e,r.tx,r.ty,r.px,r.limit,r.color,r.ink,r.cx,r.cy,r.cw,r.ch,r.roundflag)
        Vellum.rectangle!(e,r.x,r.y,r.w,r.h;fill=r.color)
        Vellum.draw_label!(e,r.text,r.tx,r.ty;size=r.px,fill=r.ink,max_width=r.limit,font_variant=r.mono)
    end
    mono = font.data.bytes == UI_FONT_DATA.data.bytes ? UI_FALLBACKS[4] : font
    return Vellum.DataDrawing(String(title),ceil.(Int,size),font,[commands];alternate_font=mono)
end

"""Initial wide-screen arrangement in logical pixels, adapted to smaller viewports."""
const desktop_specs = Vellum.@browser (w,h,base)->begin
    @var s = Math.max(1,Math.min(1.35,w/1920))*(base || 1)
    @var narrow = w<840
    @var spec = (key,title,x,y,width,height,open)->begin
        @var ww = narrow ? Math.min(w-16,width+24) : width*s
        return d(key=key,title=title,x=narrow ? 8 : x*w/1920,y=narrow ? 66 : Math.min(y*s,h*0.22),
            w=ww,h=Math.max(110,Math.min(narrow && key==="settings" ? h-92 : height*s,h-(narrow ? 80 : y*s)-12)),open=open,
            collapsed=false,minWidth=Math.min(174*s,ww),minHeight=84*s,titleHeight=34*s,
            resizeSize=14*s,closable=true,collapsible=true,movable=true,resizable=true,scaledText=true)
    end
    return [spec("about","About Vellum",327,84,319,543,!narrow),
            spec("gallery","Widget Gallery",695,65,360,596,true),
            spec("scene","Scene",1089,88,279,601,!narrow),
            spec("settings","Settings",1381,154,371,420,!narrow),
            spec("inspection","Inspection",895,207,310,245,false),
            spec("sliders","Sliders",644,160,364,240,false),
            spec("rendering","Rendering test",692,197,340,260,false)]
end

"""Apply content actions. The window manager owns stacking, placement and pointer capture."""
const desktop_action_base = Vellum.@browser (s,hit,fraction,text)->begin
    @var key = hit.key
    @var group = hit.win==="scene" ? s.scene : s.gallery
    if hit.appField
        s[hit.appField] = text
    elseif key==="app-clock-settings"
        s.clockSettings = !s.clockSettings
    elseif key==="app-clock-pause"
        s.clockPaused = !s.clockPaused
    elseif key==="app-clock-reset"
        s.clockKernel.reset()
    elseif key==="app-render-color"
        s.renderPalette = !s.renderPalette
    elseif hit.clockNumberField
        @var number = Number(text)
        if text.trim()!=="" && Number.isFinite(number)
            s[hit.clockNumberField] = Math.round(Math.max(hit.min,Math.min(hit.max,number))/hit.step)*hit.step
        end
    elseif hit.clockField
        @var v = hit.min+Math.max(0,Math.min(1,fraction))*(hit.max-hit.min)
        s[hit.clockField] = Math.round(v/hit.step)*hit.step
    elseif key==="app-render-count"
        @var setting = Math.round(hit.min+Math.max(0,Math.min(1,fraction))*(hit.max-hit.min))
        s.renderCount = setting
    elseif key==="notes-text"
        s.notes = text
    elseif hit.kind==="text"
        group.text = text
    elseif hit.kind==="slider" && key==="text-scale"
        @var next = s.scaleMin+Math.round((Math.max(0,Math.min(1,fraction))*(s.scaleMax-s.scaleMin))/s.scaleStep)*s.scaleStep
        if next===s.fontScale
            return false
        end
        s.fontScale = next
    elseif hit.kind==="slider"
        @var val = Math.round(hit.min+Math.max(0,Math.min(1,fraction))*(hit.max-hit.min))
        if key==="low"
            val = Math.min(val,group.high)
        elseif key==="high"
            val = Math.max(val,group.low)
        end
        group[key] = val
    elseif key.startsWith("theme-")
        if s.theme===hit.value && s.sync===(hit.value==="system")
            return false
        end
        s.theme = hit.value
        s.sync = hit.value==="system"
    elseif key==="sync-theme"
        s.sync = !s.sync
        if s.sync
            s.theme = "system"
        else
            s.theme = window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light"
        end
    elseif key.startsWith("text-align-")
        if s.textAlign===hit.value
            return false
        end
        s.textAlign = hit.value
    elseif key==="reset-alignment"
        if s.textAlign===s.alignDefault
            return false
        end
        s.textAlign = s.alignDefault
    elseif key==="reset-text-scale"
        if s.fontScale===s.scaleDefault
            return false
        end
        s.fontScale = s.scaleDefault
    elseif key==="reactive" || key==="continuous"
        s.continuous = key==="continuous"
    elseif key==="picker" || key==="file"
        s[key] = !s[key]
    elseif key==="reset-view"
        s.zoom = 0.70
        s.panX = 0
        s.panY = 0
    elseif hit.win==="settings" || key==="scrollZoom"
        s[key] = !s[key]
    elseif key==="click" || key==="click-image"
        group.count = group.count+1
    elseif key.startsWith("radio") || key.startsWith("select") || key.startsWith("option")
        group.selected = Number(hit.value)
        group.combo = false
    elseif key==="date-open"
        group.dateDraft = group.date
        group.dateOpen = true
        group.dateSelect = ""
    elseif key==="date-select-month" || key==="date-select-year"
        @var mode = key==="date-select-month" ? "month" : "year"
        group.dateSelect = group.dateSelect===mode ? "" : mode
    elseif key==="date-cancel"
        group.dateOpen = false
    elseif key==="date-save"
        group.date = group.dateDraft
        group.dateOpen = false
    elseif key.startsWith("date-")
        @var parts = group.dateDraft.split("-")
        @var year = Number(parts[0])
        @var month = Number(parts[1])
        @var day = Number(parts[2])
        if key==="date-move"
            @var target = @new Date(Date.UTC(year,month-1,day+Number(hit.value)))
            year = target.getUTCFullYear()
            month = target.getUTCMonth()+1
            day = target.getUTCDate()
        elseif key==="date-prev-month"
            month = month-1
        elseif key==="date-next-month"
            month = month+1
        elseif key==="date-prev-year"
            year = year-1
        elseif key==="date-next-year"
            year = year+1
        elseif key.startsWith("date-day-")
            day = Number(hit.value)
        elseif key.startsWith("date-month-")
            month = Number(hit.value)
            group.dateSelect = ""
        elseif key.startsWith("date-year-")
            year = Number(hit.value)
            group.dateSelect = ""
        end
        if month<1
            month = 12
            year = year-1
        elseif month>12
            month = 1
            year = year+1
        end
        if year<1000 || year>9999
            return false
        end
        @var last = (@new Date(Date.UTC(year,month,0))).getUTCDate()
        day = Math.min(day,last)
        group.dateDraft = String(year)+"-"+String(month+100).slice(1)+"-"+String(day+100).slice(1)
    elseif key.startsWith("color-")
        group.color = Number(hit.value)
        group.colorOpen = false
    elseif key==="drag"
        group.angle = (group.angle+1)%361
    elseif key==="interactive" || key==="visible" || key==="check" || key==="toggle" ||
            key==="combo" || key==="expanded" || key==="colorOpen"
        group[key] = !group[key]
    else
        return false
    end
    return true
end

include("desktop_demos.jl")
include("desktop_code_editor.jl")
include("desktop_canvas_demos.jl")
const desktop_action_factory = Vellum.@browser (base,demo)->(s,hit,fraction,text)->demo(s,hit,fraction,text) || base(s,hit,fraction,text)
const desktop_editor_demo_action = "(" * desktop_action_factory * ")(" * desktop_demo_action * "," * desktop_code_editor_action * ")"
const desktop_combined_demo_action = "(" * desktop_action_factory * ")(" * desktop_editor_demo_action * "," * desktop_canvas_demo_action * ")"
const desktop_action = "(" * desktop_action_factory * ")(" * desktop_action_base * "," * desktop_combined_demo_action * ")"

include("desktop_body.jl")
include("diagnostic_windows.jl")
include("desktop_apps.jl")
include("desktop_content.jl")
