"""Draw the diagnostics whose interaction is handled by the browser host."""
const desktop_diagnostic_draw = Vellum.@browser (p,win,state)->begin
    if !state.diagnostic
        state.diagnostic = d(events=[],clipText="Example text you can copy and paste",clipStatus="Use the keyboard shortcuts or Copy.",gridColumns=3,spacing=8,manualX=20,manualY=20,svgZoom=1,svgPixels=nothing,svgLoading=false,svgError=false,tess=4)
    end
    @var x = win.x+10
    @var y = win.y+win.titleHeight+20
    @var w = Math.max(0,win.w-20)
    if win.key==="cursor-test"
        p.text("Move the pointer across each sample.",x,y,13,p.c.text,w)
        ;["default","pointer","text","crosshair","move","grab","wait","not-allowed","ew-resize","ns-resize"].forEach((cursor,i)->begin
            @var row = Math.floor(i/2)
            @var col = i%2
            @var cell = Math.max(0,(w-8)/2)
            @var xx = x+col*(cell+8)
            @var yy = y+12+row*30
            p.round(xx,yy,cell,25,3,p.c.control)
            p.text(cursor,xx+6,yy+17,12,p.c.text,cell-12)
            @var hit = p.hit("cursor-"+cursor,"button","",cursor+" cursor",xx,yy,cell,25)
            hit.cursor = cursor
        end)
        return true
    elseif win.key==="svg-test" || win.key==="tessellation-test"
        @var svg = win.key==="svg-test"
        @var model = state.diagnostic
        @var caption = svg ? "SVG zoom: "+String(model.svgZoom)+"x" : "Triangle divisions: "+String(model.tess)
        p.text(caption,x,y,13,p.c.text,w)
        p.hit("diagnostic-drawing-value","output",caption,"Drawing value",x,y-15,w,20)
        ;["−","+"].forEach((label,i)->begin
            @var xx = x+i*50
            p.round(xx,y+9,42,24,3,p.c.control)
            p.text(label,xx+15,y+26,14,p.c.text,25)
            p.hit("diagnostic-"+(svg ? "svg-zoom" : "tess")+(i===0 ? "-down" : "-up"),"button","",(i===0 ? "Decrease " : "Increase ")+(svg ? "SVG zoom" : "triangle divisions"),xx,y+9,42,24)
        end)
        @var top = y+45
        @var areaH = Math.max(0,win.h-win.titleHeight-80)
        p.rect(x,top,w,areaH,p.c.control)
        if svg
            if !model.svgLoading
                model.svgLoading = true
                @var image = @new Image()
                image.onload = ()->begin
                    @var canvas = document.createElement("canvas")
                    canvas.width = 64
                    canvas.height = 64
                    @var context = canvas.getContext("2d",d(willReadFrequently=true))
                    context.drawImage(image,0,0,64,64)
                    @var data = context.getImageData(0,0,64,64).data
                    @var pixels = []
                    @var yy = 0
                    while yy<64
                        @var xx = 0
                        while xx<64
                            @var index = (yy*64+xx)*4
                            @var run = 1
                            @var same = true
                            while xx+run<64 && same
                                @var next = (yy*64+xx+run)*4
                                same = data[next]===data[index] && data[next+1]===data[index+1] && data[next+2]===data[index+2] && data[next+3]===data[index+3]
                                if same
                                    run = run+1
                                end
                            end
                            if data[index+3]>0
                                pixels.push(d(x=xx,y=yy,w=run,r=data[index],g=data[index+1],b=data[index+2],a=data[index+3]))
                            end
                            xx = xx+run
                        end
                        yy = yy+1
                    end
                    model.svgPixels = pixels
                    state.diagnosticInvalidate()
                end
                image.onerror = ()->begin
                    model.svgError = true
                    model.svgPixels = []
                    state.diagnosticInvalidate()
                end
                image.src = "data:image/svg+xml,"+encodeURIComponent("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 64 64'><rect x='2' y='2' width='60' height='60' rx='12' fill='#438bd2'/><circle cx='32' cy='32' r='21' fill='#ffdb72'/><path d='M14 44L32 10 50 44Z' fill='#e65f58'/><circle cx='32' cy='32' r='6' fill='#ffffff'/></svg>")
            end
            p.hit("diagnostic-svg-status","output",model.svgError ? "SVG failed to load" : model.svgPixels ? "SVG loaded" : "SVG loading","SVG status",x,top,w,20)
            if model.svgPixels
                @var scale = Math.min(w,areaH)/64*model.svgZoom
                model.svgPixels.forEach(pixel->begin
                    @var alpha = pixel.a/255
                    @var bg = p.c.control
                    @var red = Math.round(pixel.r*alpha+(Math.floor(bg/65536)%256)*(1-alpha))
                    @var green = Math.round(pixel.g*alpha+(Math.floor(bg/256)%256)*(1-alpha))
                    @var blue = Math.round(pixel.b*alpha+(bg%256)*(1-alpha))
                    p.rect(x+pixel.x*scale,top+pixel.y*scale,pixel.w*scale+0.1,scale+0.1,red*65536+green*256+blue)
                end)
            else
                p.text("Loading SVG…",x+8,top+20,12,p.c.text,w-16)
            end
        else
            @var n = model.tess
            @var side = Math.max(0,Math.min(w-16,areaH-16))
            @var step = side/n
            @var row = 0
            while row<n
                @var col = 0
                while col<n-row
                    @var xx = x+8+col*step+row*step/2
                    @var yy = top+8+row*step
                    @var line = 0
                    while line<step
                        @var half = (step-line)/2
                        p.rect(xx+step/2-half,yy+line,half*2,1,((row+col)%2)===0 ? 0x5c9dd3 : 0xe6a55b)
                        line = line+1
                    end
                    col = col+1
                end
                row = row+1
            end
        end
        return true
    elseif win.key==="grid-test" || win.key==="layout-test" || win.key==="manual-layout-test"
        @var grid = win.key==="grid-test"
        @var layout = win.key==="layout-test"
        @var name = grid ? "Columns: "+String(state.diagnostic.gridColumns) : layout ? "Spacing: "+String(state.diagnostic.spacing) : "Position: "+String(state.diagnostic.manualX)+", "+String(state.diagnostic.manualY)
        p.text(name,x,y,13,p.c.text,w)
        p.hit("diagnostic-layout-value","output",name,"Layout value",x,y-15,w,20)
        ;["−","+"].forEach((label,i)->begin
            @var xx = x+i*50
            p.round(xx,y+9,42,24,3,p.c.control)
            p.text(label,xx+15,y+26,14,p.c.text,25)
            p.hit("diagnostic-"+(grid ? "grid" : layout ? "spacing" : "manual-x")+(i===0 ? "-down" : "-up"),"button","",(i===0 ? "Decrease " : "Increase ")+(grid ? "grid columns" : layout ? "layout spacing" : "horizontal position"),xx,y+9,42,24)
        end)
        if !grid && !layout
            ;["↑","↓"].forEach((label,i)->begin
                @var xx = x+110+i*50
                p.round(xx,y+9,42,24,3,p.c.control)
                p.text(label,xx+15,y+26,14,p.c.text,25)
                p.hit("diagnostic-manual-y"+(i===0 ? "-down" : "-up"),"button","",i===0 ? "Move up" : "Move down",xx,y+9,42,24)
            end)
        end
        @var top = y+45
        @var areaH = Math.max(0,win.h-win.titleHeight-80)
        p.rect(x,top,w,areaH,p.c.control)
        if grid
            @var columns = state.diagnostic.gridColumns
            @var cell = Math.max(1,(w-12)/columns)
            ;[0,1,2,3,4,5,6,7,8,9,10,11].forEach(i->begin
                @var xx = x+4+(i%columns)*cell
                @var yy = top+4+Math.floor(i/columns)*29
                p.round(xx,yy,Math.max(0,cell-4),24,2,p.c.panel)
                p.text(String(i+1),xx+4,yy+16,12,p.c.text,Math.max(0,cell-8))
            end)
        elseif layout
            @var gap = state.diagnostic.spacing
            ;["First","Second","Third"].forEach((label,i)->begin
                @var yy = top+8+i*(25+gap)
                p.round(x+8,yy,Math.max(0,w-16),25,2,p.c.panel)
                p.text(label,x+14,yy+17,12,p.c.text,w-28)
            end)
        else
            @var xx = x+Math.min(Math.max(0,w-60),state.diagnostic.manualX)
            @var yy = top+Math.min(Math.max(0,areaH-30),state.diagnostic.manualY)
            p.round(xx,yy,60,30,3,p.c.selection)
            p.text("Item",xx+8,yy+20,12,p.c.text,48)
        end
        return true
    elseif win.key==="clipboard-test"
        p.text("Copy and paste using your browser clipboard.",x,y,13,p.c.text,w)
        p.round(x,y+10,w,28,3,p.c.control)
        p.text(state.diagnostic.clipText,x+5,y+29,13,p.c.text,w-10)
        p.hit("diagnostic-clipboard-text","text",state.diagnostic.clipText,"Clipboard text",x,y+10,w,28)
        p.round(x,y+45,100,25,3,p.c.control)
        p.text("Copy",x+8,y+62,12,p.c.text,85)
        p.hit("diagnostic-clipboard-copy","button","","Copy clipboard text",x,y+45,100,25)
        p.text(state.diagnostic.clipStatus,x,y+95,12,p.c.text,w)
        p.hit("diagnostic-clipboard-status","output",state.diagnostic.clipStatus,"Clipboard status",x,y+78,w,24)
        return true
    elseif win.key==="window-resize-test"
        p.text("Drag the window edges to resize it.",x,y,13,p.c.text,w)
        @var dimensions = "Width: "+String(Math.round(win.w))+"  Height: "+String(Math.round(win.h))
        p.text(dimensions,x,y+27,13,p.c.text,w)
        p.hit("diagnostic-size","output",dimensions,"Window size",x,y+10,w,25)
        p.round(x,y+40,Math.max(0,w-10),Math.max(0,win.h-win.titleHeight-75),3,p.c.control)
        return true
    elseif win.key==="input-event-history"
        p.text("Pointer and keyboard events in this window:",x,y,13,p.c.text,w)
        p.round(x,y+10,90,24,3,p.c.control)
        p.text("Clear",x+7,y+27,12,p.c.text,78)
        p.hit("diagnostic-clear","button","","Clear event history",x,y+10,90,24)
        p.hit("diagnostic-events","output",state.diagnostic.events.join("\n"),"Input event history",x,y+39,w,Math.max(0,win.h-win.titleHeight-65))
        state.diagnostic.events.slice(0,Math.max(0,Math.floor((win.h-win.titleHeight-65)/18))).forEach((line,i)->p.text(line,x,y+55+i*18,12,p.c.text,w))
        return true
    end
    return false
end

"""Handle diagnostic activation while the browser user gesture is current."""
const desktop_diagnostic_action = Vellum.@browser (state,hit,text,invalidate)->begin
    if !state.diagnostic
        state.diagnostic = d(events=[],clipText="Example text you can copy and paste",clipStatus="Use the keyboard shortcuts or Copy.",gridColumns=3,spacing=8,manualX=20,manualY=20,svgZoom=1,svgPixels=nothing,svgLoading=false,svgError=false,tess=4)
    end
    if hit.key==="diagnostic-clear"
        state.diagnostic.events = []
    elseif hit.key.startsWith("diagnostic-svg-zoom-")
        state.diagnostic.svgZoom = Math.min(4,Math.max(1,state.diagnostic.svgZoom+(hit.key.endsWith("up") ? 1 : -1)))
    elseif hit.key.startsWith("diagnostic-tess-")
        state.diagnostic.tess = Math.min(12,Math.max(1,state.diagnostic.tess+(hit.key.endsWith("up") ? 1 : -1)))
    elseif hit.key.startsWith("diagnostic-grid-")
        state.diagnostic.gridColumns = Math.min(6,Math.max(1,state.diagnostic.gridColumns+(hit.key.endsWith("up") ? 1 : -1)))
    elseif hit.key.startsWith("diagnostic-spacing-")
        state.diagnostic.spacing = Math.min(40,Math.max(0,state.diagnostic.spacing+(hit.key.endsWith("up") ? 2 : -2)))
    elseif hit.key.startsWith("diagnostic-manual-x-")
        state.diagnostic.manualX = Math.min(300,Math.max(0,state.diagnostic.manualX+(hit.key.endsWith("up") ? 10 : -10)))
    elseif hit.key.startsWith("diagnostic-manual-y-")
        state.diagnostic.manualY = Math.min(300,Math.max(0,state.diagnostic.manualY+(hit.key.endsWith("up") ? 10 : -10)))
    elseif hit.key==="diagnostic-clipboard-text"
        state.diagnostic.clipText = text
    elseif hit.key==="diagnostic-clipboard-copy"
        if !navigator.clipboard || !navigator.clipboard.writeText
            state.diagnostic.clipStatus = "Clipboard API unavailable in this context."
        else
            navigator.clipboard.writeText(state.diagnostic.clipText).then(()->begin
                state.diagnostic.clipStatus = "Copied to clipboard."
                invalidate()
            end).catch(error->begin
                state.diagnostic.clipStatus = "Copy failed: "+String(error.message || error)
                invalidate()
            end)
        end
    else
        return false
    end
    invalidate()
    return true
end

"""Record real browser input for the event-history window, without polling."""
const desktop_diagnostic_event = Vellum.@browser (state,ev,invalidate)->begin
    if !state.diagnostic
        state.diagnostic = d(events=[],clipText="Example text you can copy and paste",clipStatus="Use the keyboard shortcuts or Copy.",gridColumns=3,spacing=8,manualX=20,manualY=20,svgZoom=1,svgPixels=nothing,svgLoading=false,svgError=false,tess=4)
    end
    @var target = ev.target && ev.target.closest ? ev.target.closest("[data-window=input-event-history]") : nothing
    if !target
        return
    end
    @var detail = ev.type.startsWith("key") ? ev.key : ev.type.startsWith("pointer") ? ev.pointerType+" "+String(Math.round(ev.clientX))+", "+String(Math.round(ev.clientY)) : ""
    state.diagnostic.events.unshift(ev.type+" "+detail)
    if state.diagnostic.events.length>100
        state.diagnostic.events.pop()
    end
    invalidate()
end

"""Mount the portable input diagnostics; the caller owns the returned panel."""
function diagnostic_panel(key)
    definitions = (
        ("id-test","ID Test",Widget[
            Label(:instructions,"Edit fields, resize, and observe the keyed values."),
            TextField(:first_stable_id; text="First stable ID"),
            TextField(:second_stable_id; text="Second stable ID"),
            Label(:first_value,(:first_stable_id,),x->string("First: ",x)),
            Label(:second_value,(:second_stable_id,),x->string("Second: ",x))]),
        ("input-test","Input Test",Widget[
            Label(:instructions,"Type, select text, and use the keyboard."),
            TextField(:input_text; text="Edit this text"),
            CheckBox(:input_checkbox,"Checkbox"),
            Slider(:input_slider,0:100;value=50),
            Label(:input_value,(:input_text,:input_checkbox,:input_slider),
                  (text,checked,amount)->string("Input: ",text," / ",checked," / ",amount))]),
    )
    match = findfirst(definition -> definition[1] == key, definitions)
    isnothing(match) && throw(ArgumentError("unknown diagnostic panel"))
    return mount(definitions[match][3]...;size=(400,300))
end

"""Serialize the implemented diagnostic windows with independent retained geometry."""
function browser_diagnostic_windows()
    windows = Any[browser_desktop_windows((
        floating_window("svg-test", "SVG Test", (400, 100, 400, 340); open=false),
        floating_window("tessellation-test", "Tessellation Test", (410, 110, 400, 340); open=false),
        floating_window("grid-test", "Grid Test", (410, 90, 400, 340); open=false),
        floating_window("layout-test", "Layout Test", (420, 100, 400, 340); open=false),
        floating_window("manual-layout-test", "Manual Layout Test", (430, 110, 400, 340); open=false),
        floating_window("clipboard-test", "Clipboard Test", (420, 90, 400, 210); open=false),
        floating_window("window-resize-test", "Window Resize Test", (480, 140, 400, 300); open=false),
        floating_window("cursor-test", "Cursor Test", (440, 100, 400, 260); open=false),
        floating_window("input-event-history", "Input Event History", (460, 120, 440, 340); open=false),
    ))...]
    for (key,title) in (("id-test","ID Test"),("input-test","Input Test"))
        panel = diagnostic_panel(key)
        try
            append!(windows,browser_desktop_windows((floating_window(key,title,(450,120,420,340);open=false,body=panel),)))
        finally
            close(panel)
        end
    end
    return windows
end
