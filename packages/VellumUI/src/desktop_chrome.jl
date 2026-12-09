"""Draw the fixed demo shell and its accessible hit regions into the shared GPU scene."""
const desktop_chrome = Vellum.@browser (p,manager,state,w,h,s)->begin
    @var c = p.c
    if state.panelOnly
        return
    end
    if !state.demo
        @var base = state.hostTextSize/16
        @var cols = Math.max(1,Math.floor(w/(110*base)))
        @var ww = w/cols
        @var bar = 28*base*Math.ceil(manager.pickerOrder.length/cols)
        p.rect(0,0,w,bar,c.panel)
        manager.pickerOrder.forEach((key,i)->begin
            @var win = manager.get(key)
            @var x = (i%cols)*ww
            @var y = Math.floor(i/cols)*28*base
            if win.open
                p.rect(x,y,ww,28*base,c.selection)
            end
            p.text(win.title,x+6*base,y+18*base,12*base,c.text,ww-12*base)
            p.hit("window-"+key,"window",key,"Toggle "+win.title,x,y,ww,28*base)
        end)
        return
    end
    @var bar = Module.desktopToolbarHeight()
    @var narrow = w<840
    @var left = state.dockLeftPixels
    @var right = state.dockRightPixels
    p.rect(0,0,w,h,c.bg)
    Module.paintToolbar(p,state,w)
    if !narrow
        p.rect(0,bar,left,h-bar,c.panel)
        p.rect(left-1,bar,1,h-bar,c.border)
        p.text("💻 Backend",95*s,bar+22*s,16*s,c.text,left-100*s)
        p.rect(8*s,bar+29*s,left-16*s,1,c.border)
        if state.backend
            p.text("Vellum running in your browser",10*s,bar+52*s,13*s,c.text,left-20*s)
            ;["canvas","webgl2","webgpu"].forEach((target,i)->begin
                @var x = (9+i*88)*s
                p.round(x,bar+61*s,84*s,21*s,4*s,state.renderer===target ? c.selection : c.control)
                p.text(target==="canvas" ? "Canvas 2D" : target==="webgl2" ? "WebGL2" : "WebGPU",x+4*s,bar+76*s,12*s,c.text,78*s)
                @var choice = p.hit("renderer-"+target,"renderer",target,"Renderer: "+target,x,bar+61*s,84*s,21*s)
                choice.pressed = state.renderer===target
            end)
            @var rendererStatus = state.rendererMessage || "Drawing:  Vellum Wasm"
            p.text(rendererStatus,10*s,bar+99*s,13*s,state.rendererMessage ? c.link : c.text,left-20*s)
            if state.rendererMessage
                p.hit("renderer-status","output",state.rendererMessage,"Renderer status",10*s,bar+82*s,left-20*s,20*s)
            end
            p.text("Presentation: browser-managed",10*s,bar+122*s,13*s,c.muted,left-20*s)
            p.rect(8*s,bar+135*s,left-16*s,1,c.border)
            p.text("Mode:",10*s,bar+157*s,13*s,c.text,43*s)
            p.text((state.continuous ? "◯ " : "◉ ")+"Reactive",56*s,bar+157*s,13*s,c.text,78*s)
            p.text((state.continuous ? "◉ " : "◯ ")+"Continuous",143*s,bar+157*s,13*s,c.text,110*s)
            @var reactive = p.hit("reactive","radio","","Reactive rendering",54*s,bar+139*s,84*s,24*s)
            reactive.checked = !state.continuous
            reactive.group = "repaint-mode"
            @var continuous = p.hit("continuous","radio","","Continuous rendering",140*s,bar+139*s,115*s,24*s)
            continuous.checked = state.continuous
            continuous.group = "repaint-mode"
            p.text(state.continuous ? "Requests a frame while visible" : "Updates on input or resize",10*s,bar+180*s,13*s,c.muted,left-20*s)
            p.rect(8*s,bar+193*s,left-16*s,1,c.border)
            @var cpuLabel = state.frames ? "Mean update: "+String(Math.round(state.frameMs*100)/100)+" ms (n="+String(state.frames)+")" : "Mean update: awaiting a frame"
            p.text(cpuLabel,10*s,bar+215*s,13*s,c.text,left-20*s)
            @var cpuOutput = p.hit("cpu-mean","output",cpuLabel,"Mean main-thread update time",10*s,bar+198*s,left-20*s,24*s)
            cpuOutput.quiet = true
            p.text("Main thread; no GPU wait",10*s,bar+237*s,12*s,c.muted,left-20*s)
            p.rect(8*s,bar+250*s,left-16*s,1,c.border)
            p.text("Vellum windows",10*s,bar+272*s,14*s,c.text,left-20*s)
            @var sideKeys = ["settings","inspection","sliders","rendering"]
            sideKeys.forEach((key,i)->begin
                @var win = manager.get(key)
                @var yy = bar+(279+i*24)*s
                p.round(10*s,yy+4*s,13*s,13*s,3*s,c.control)
                if win.open
                    p.check(10*s,yy+4*s,13*s,c.text)
                end
                p.text(win.title,28*s,yy+16*s,13*s,c.text,left-38*s)
                p.hit("backend-"+key,"window",key,"Toggle "+win.title,5*s,yy,left-10*s,23*s)
            end)
            p.rect(8*s,bar+384*s,left-16*s,1,c.border)
            p.text("Drag a title bar to move a window",10*s,bar+407*s,12*s,c.muted,left-20*s)
            p.text("Drag any edge or corner to resize",10*s,bar+428*s,12*s,c.muted,left-20*s)
            p.round(8*s,bar+444*s,130*s,23*s,4*s,c.control)
            p.text("Organize windows",14*s,bar+460*s,12*s,c.text,120*s)
            p.hit("organize-side","organize","","Organize windows",8*s,bar+444*s,130*s,23*s)
            if state.studio
                p.text("Component studio",10*s,bar+494*s,13*s,c.link,left-20*s)
                p.hit("studio-side","studio","","Open Component studio",5*s,bar+474*s,left-10*s,25*s)
            end
        end
    elseif state.picker
        # Recovery controls remain above every floating window, even when all overlap.
        @var base = state.hostTextSize/16
        @var cols = Math.max(1,Math.floor(w/(70*base)))
        @var ww = (w-8)/cols
        @var pickerHeight = Math.max(0,Math.min(130*base,h-bar-84))
        state.compactPickerMax = Math.max(0,Math.ceil(manager.pickerOrder.length/cols)*26*base-pickerHeight)
        state.compactPickerScroll = Math.max(0,Math.min(state.compactPickerMax,state.compactPickerScroll))
        p.rect(0,bar,w,pickerHeight,c.panel)
        p.clip(0,bar,w,pickerHeight,()->begin
            p.hit("compact-picker-scroll","picker-scroll","","Scroll demo picker",0,bar,w,pickerHeight)
            manager.pickerOrder.forEach((key,i)->begin
                @var win = manager.get(key)
                @var x = 4+(i%cols)*ww
                @var yy = bar+Math.floor(i/cols)*26*base-state.compactPickerScroll
                p.text(win.title.split(" ")[0],x+3*base,yy+18*base,12*base,c.text,ww-6*base)
                p.hit("window-"+win.key,"window",win.key,"Toggle "+win.title,x,yy,ww,26*base)
            end)
        end)
    end
end

# Existing desktop demo picker; its visibility is owned by the portable driver.
const desktop_demo_chrome = Vellum.@browser (p,manager,state,w,h,s)->begin
    @var c = p.c
    @var bar = Module.desktopToolbarHeight()
    @var left = state.dockLeftPixels
    @var right = state.dockRightPixels
        p.rect(left,bar,w-left-right,25*s,c.panel)
        p.rect(left,bar+24*s,w-left-right,1,c.border)
        p.text("File",left+10*s,bar+18*s,14*s,c.text,45*s)
        p.hit("file","button","","File menu",left,bar,55*s,25*s)
        if state.file
            p.round(left+2*s,bar+25*s,160*s,30*s,3*s,c.panel)
            p.text("Organize windows",left+10*s,bar+45*s,14*s,c.text,140*s)
            p.hit("organize-file","organize","","Organize windows",left+2*s,bar+25*s,160*s,30*s)
        end
        p.rect(w-right,bar,right,h-bar,c.panel)
        p.rect(w-right,bar,1,h-bar,c.border)
        p.text("◆ vellum",w-right+25*s,bar+27*s,23*s,c.text,right-30*s)
        @var row = (label,key,y)->begin
            @var win = key ? manager.get(key) : nothing
            if win && win.open
                p.round(w-right+8*s,y,right-16*s,20*s,5*s,c.selection)
            end
            p.text(label,w-right+16*s,y+15*s,12*s,win ? c.text : c.disabled,right-25*s)
            if win
                p.hit("picker-"+key,"window",key,"Toggle "+win.title,w-right+8*s,y,right-16*s,20*s)
            end
        end
        row("About Vellum","about",bar+40*s)
        @var custom = manager.pickerOrder.filter(key->key!=="about" && key!=="gallery" && key!=="scene" && key!=="settings" && key!=="inspection" && key!=="sliders" && key!=="rendering" && key!=="table" && key!=="code-example" && !["clipboard-test","cursor-test","grid-test","id-test","input-event-history","input-test","layout-test","manual-layout-test","svg-test","tessellation-test","window-resize-test","textedit","undo-redo","scrolling","highlighting","font-book","frame","modals","popups","tooltips","window-options","panels","strip","text-layout","code-editor","completion","band","bezier-curve","dancing-strings","drag-and-drop","interactive-container","misc-demos","multi-touch","painting","screenshot"].includes(key))
        custom.forEach((key,i)->row(manager.get(key).title,key,bar+(63+i*23)*s))
        @var offset = custom.length*23*s
        p.rect(w-right+8*s,bar+65*s+offset,right-16*s,1,c.border)
        @var top = bar+68*s+offset
        @var bottom = Math.max(top,h-32*s)
        @var labels = ["Band","Bézier Curve","Code Editor","Code Example","Completion","Dancing Strings","Drag and Drop","Font Book","Frame","Highlighting","Interactive Container","Misc Demos","Modals","Multi Touch","Painting","Panels","Popups","Scene","Screenshot","Scrolling","Sliders","Strip","Table","TextEdit","Text Layout","Tooltips","Undo Redo","Widget Gallery","Window Options"]
        @var icons = ["〰", "〰️", "⌨️", "⌨️", "😀", "♫", "✋", "🔤", "▣", "✨", "⃣", "✨", "💭", "👌", "🖊️", "📰", "❕", "🔍", "📷", "↕️", "↔️", "▣", "☰", "✏️", "📄", "💬", "⟲", "🗄️", "🔲"]
        @var tests = ["Clipboard Test","Cursor Test","Grid Test","ID Test","Input Event History","Input Test","Layout Test","Manual Layout Test","SVG Test","Tessellation Test","Window Resize Test"]
        @var line = 23*s
        state.pickerMax = Math.max(0,(labels.length+tests.length+2)*line-(bottom-top)+line)
        state.pickerScroll = Math.max(0,Math.min(state.pickerMax/s,state.pickerScroll))
        p.clip(w-right,top,right,Math.max(0,bottom-top),()->begin
            @var start = top-state.pickerScroll*s
            p.text("Demos",w-right+55*s,start+16*s,12*s,c.text,70*s)
            labels.forEach((label,i)->begin
                @var demoKeys = ["band","bezier-curve","code-editor","code-example","completion","dancing-strings","drag-and-drop","font-book","frame","highlighting","interactive-container","misc-demos","modals","multi-touch","painting","panels","popups","scene","screenshot","scrolling","sliders","strip","table","textedit","text-layout","tooltips","undo-redo","gallery","window-options"]
                @var key = demoKeys[i]
                row(icons[i]+" "+label,key,start+(i+1)*line)
            end)
            @var testY = start+(labels.length+1)*line
            p.rect(w-right+8*s,testY,right-16*s,1,c.border)
            p.text("Tests",w-right+60*s,testY+17*s,12*s,c.text,70*s)
            @var testKeys = ["clipboard-test","cursor-test","grid-test","id-test","input-event-history","input-test","layout-test","manual-layout-test","svg-test","tessellation-test","window-resize-test"]
            tests.forEach((label,i)->row(label,testKeys[i],testY+(i+1)*line))
        end)
        p.rect(w-right+8*s,bottom,right-16*s,1,c.border)
        p.text("Organize windows",w-right+10*s,bottom+20*s,12*s,c.link,right-20*s)
        p.hit("organize-picker","organize","","Organize windows",w-right+4*s,bottom,right-8*s,28*s)
end
