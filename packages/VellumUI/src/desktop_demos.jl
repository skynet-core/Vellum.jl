"""Draw custom demo windows from retained state."""
const desktop_demo_draw = Vellum.@browser (p,win,state)->begin
    @var d = state.demos
    @var x = win.x+10
    @var y = win.y+win.titleHeight+10
    @var w = Math.max(0,win.w-20)
    @var h = Math.max(0,win.h-win.titleHeight-20)
    @var button = (key,label,xx,yy,ww)->begin
        p.round(xx,yy,ww,24,4,p.c.control)
        p.text(label,xx+5,yy+17,12,p.c.text,ww-10)
        return p.hit(key,"button","",label,xx,yy,ww,24)
    end
    @var slider = (key,label,value,min,max,yy)->begin
        p.text(label+": "+String(value),x,yy+15,12,p.c.text,w*0.42)
        p.round(x+w*0.43,yy+8,w*0.53,6,3,p.c.control)
        p.round(x+w*0.43+(value-min)/(max-min)*w*0.50,yy+3,10,16,4,p.c.border)
        @var hit = p.hit(key,"slider",value,label,x+w*0.43,yy,w*0.53,22)
        hit.min=min
        hit.max=max
        hit.step=1
        hit.current=value
    end
    if win.key==="frame"
        p.text("Frame preview",x,y+15,13,p.c.text,w)
        @var py = y+28
        @var ph = Math.max(40,Math.min(105,h*0.31))
        if d.frameShadow>0
            p.shadow(x+12+d.frameShadow/3,py+5+d.frameShadow/3,w-24,ph,Math.min(d.frameRound,ph/2),d.frameShadow,35)
        end
        p.round(x+12,py,w-24,ph,Math.min(d.frameRound,ph/2),p.c.border)
        p.round(x+12+d.frameStroke,py+d.frameStroke,Math.max(0,w-24-2*d.frameStroke),Math.max(0,ph-2*d.frameStroke),Math.max(0,d.frameRound-d.frameStroke),p.c.white)
        p.text("Frame content",x+20+d.frameMargin,py+ph/2+4,12,p.c.text,Math.max(0,w-40-2*d.frameMargin))
        @var sy = py+ph+8
        slider("frame-margin","Margin",d.frameMargin,0,30,sy)
        slider("frame-round","Rounding",d.frameRound,0,30,sy+25)
        slider("frame-stroke","Stroke",d.frameStroke,0,12,sy+50)
        slider("frame-shadow","Shadow",d.frameShadow,0,30,sy+75)
        button("frame-reset","Reset",x,sy+103,75)
        return true
    elseif win.key==="popups"
        p.text("Choose a popup item",x,y+16,13,p.c.text,w)
        @var popupButton = button("demo-popup-toggle",d.popupValue+"  ▾",x,y+26,150)
        popupButton.expanded = d.popup
        if d.popup
            ;["First","Second","Third"].forEach((label,i)->button("demo-popup-"+String(i),label,x,y+52+i*25,150))
        end
        return true
    elseif win.key==="tooltips"
        p.text("Hover, focus or activate the button.",x,y+16,13,p.c.text,w)
        @var target = button("demo-tooltip","Show tooltip",x,y+29,120)
        target.tooltip = true
        if d.tooltip
            p.round(x+6,y+58,Math.max(0,Math.min(w-12,230)),39,4,p.c.border)
            p.round(x+7,y+59,Math.max(0,Math.min(w-14,228)),37,3,p.c.panel)
            p.text("A tooltip follows the control.",x+13,y+83,12,p.c.text,210)
        end
        return true
    elseif win.key==="window-options"
        p.text("Change this window's controls",x,y+16,13,p.c.text,w)
        ;["closable","collapsible","movable","resizable"].forEach((name,i)->begin
            @var yy = y+28+i*28
            p.round(x,yy+3,16,16,3,p.c.control)
            if win[name]
                p.check(x,yy+3,16,p.c.text)
            end
            p.text(name,x+22,yy+16,12,p.c.text,w-22)
            @var hit = p.hit("window-option-"+name,"checkbox",name,name,x,yy,w,24)
            hit.checked = win[name]
        end)
        return true
    elseif win.key==="panels"
        p.text("Toggle panel regions",x,y+16,13,p.c.text,w)
        ;["top","left","right"].forEach((name,i)->begin
            @var xx = x+i*86
            @var selected = d["panel_"+name]
            p.round(xx,y+26,82,24,4,selected ? p.c.selection : p.c.control)
            p.text(name,xx+6,y+43,12,p.c.text,70)
            @var hit = p.hit("demo-panel-"+name,"checkbox",name,name+" panel",xx,y+26,82,24)
            hit.checked=selected
        end)
        @var py = y+62
        @var ph = Math.max(40,Math.min(150,h-70))
        p.rect(x,py,w,ph,p.c.white)
        if d.panel_top
            p.rect(x,py,w,23,p.c.selection)
        end
        if d.panel_left
            p.rect(x,py+23,w*0.2,Math.max(0,ph-23),p.c.control)
        end
        if d.panel_right
            p.rect(x+w*0.8,py+23,w*0.2,Math.max(0,ph-23),p.c.control)
        end
        p.text("Central panel",x+w*0.32,py+ph/2,12,p.c.text,w*0.5)
        return true
    elseif win.key==="strip"
        p.text("Adjust the first cell width",x,y+16,13,p.c.text,w)
        slider("demo-strip-width","Width",d.stripWidth,15,70,y+25)
        @var first = w*d.stripWidth/100
        p.rect(x,y+61,first-2,80,p.c.selection)
        p.rect(x+first,y+61,(w-first)/2-2,80,p.c.control)
        p.rect(x+(w+first)/2,y+61,(w-first)/2,80,p.c.white)
        p.text("First",x+5,y+102,12,p.c.text,first-10)
        p.text("Second",x+first+5,y+102,12,p.c.text,(w-first)/2-10)
        p.text("Third",x+(w+first)/2+5,y+102,12,p.c.text,(w-first)/2-10)
        return true
    elseif win.key==="text-layout"
        p.text("Edit the sample and font size",x,y+16,13,p.c.text,w)
        p.round(x,y+24,w,25,3,p.c.white)
        p.text(d.layoutText,x+5,y+41,12,p.c.text,w-10)
        p.hit("demo-layout-text","text",d.layoutText,"Text layout sample",x,y+24,w,25)
        slider("demo-layout-size","Font size",d.layoutSize,8,36,y+54)
        p.round(x,y+82,w,Math.max(30,h-88),3,p.c.control)
        p.text(d.layoutText,x+8,y+112,d.layoutSize,p.c.text,w-16)
        return true
    elseif win.key==="code-editor" || win.key==="completion"
        @var code = win.key==="code-editor" ? d.code : d.completion
        p.text(win.key==="code-editor" ? "Edit source" : "Type a prefix and choose a completion",x,y+16,13,p.c.text,w)
        p.round(x,y+24,w,Math.max(30,Math.min(110,h-80)),3,p.c.white)
        code.split("\n").forEach((line,i)->p.text(line,x+5,y+42+i*17,12,p.c.text,w-10))
        p.hit(win.key==="code-editor" ? "demo-code" : "demo-completion","textarea",code,win.key==="code-editor" ? "Code editor" : "Completion input",x,y+24,w,Math.max(30,Math.min(110,h-80)))
        if win.key==="completion"
            @var prefix = code.toLowerCase()
            @var matches = ["function","for","while","return","struct"].filter(word->word.startsWith(prefix) && prefix.length>0)
            matches.slice(0,3).forEach((word,i)->button("demo-complete-"+word,word,x+i*100,y+Math.min(142,h-30),95))
        end
        return true
    end
    return false
end

"""Apply edits to independent retained demo state."""
const desktop_demo_action = Vellum.@browser (s,hit,fraction,text)->begin
    @var d = s.demos
    @var key = hit.key
    if key.startsWith("frame-") && hit.kind==="slider"
        d["frame"+key.slice(6,7).toUpperCase()+key.slice(7)] = Math.round(hit.min+Math.max(0,Math.min(1,fraction))*(hit.max-hit.min))
    elseif key==="frame-reset"
        d.frameMargin=8
        d.frameRound=6
        d.frameStroke=2
        d.frameShadow=8
    elseif key==="demo-popup-toggle"
        d.popup=!d.popup
    elseif key.startsWith("demo-popup-")
        d.popupValue=["First","Second","Third"][Number(key.slice(11))]
        d.popup=false
    elseif key==="demo-tooltip"
        d.tooltip=!d.tooltip
    elseif key.startsWith("demo-panel-")
        @var field = "panel_"+key.slice(11)
        d[field]=!d[field]
    elseif key==="demo-strip-width"
        d.stripWidth=Math.round(hit.min+Math.max(0,Math.min(1,fraction))*(hit.max-hit.min))
    elseif key==="demo-layout-size"
        d.layoutSize=Math.round(hit.min+Math.max(0,Math.min(1,fraction))*(hit.max-hit.min))
    elseif key==="demo-layout-text"
        d.layoutText=text
    elseif key==="demo-code"
        d.code=text
    elseif key==="demo-completion"
        d.completion=text
    elseif key.startsWith("demo-complete-")
        d.completion=key.slice(14)
    else
        return false
    end
    return true
end
