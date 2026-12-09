"""Convert an RGB code-theme color to HSV components."""
const desktop_code_hsv = Vellum.@browser rgb->begin
    @var r=Math.floor(rgb/65536)%256/255
    @var g=Math.floor(rgb/256)%256/255
    @var b=rgb%256/255
    @var high=Math.max(r,g,b)
    @var low=Math.min(r,g,b)
    @var delta=high-low
    @var hue=0
    if delta>0
        hue=high===r ? ((g-b)/delta)%6 : high===g ? (b-r)/delta+2 : (r-g)/delta+4
        hue=(hue*60+360)%360
    end
    return d(h=hue,s=high ? delta/high : 0,v=high)
end

"""Convert HSV components to a packed RGB code-theme color."""
const desktop_code_rgb = Vellum.@browser (h,s,v)->begin
    @var chroma=v*s
    @var q=chroma*(1-Math.abs((h/60)%2-1))
    @var m=v-chroma
    @var sector=Math.floor(h/60)%6
    @var r=sector===0 || sector===5 ? chroma : sector===1 || sector===4 ? q : 0
    @var g=sector===1 || sector===2 ? chroma : sector===0 || sector===3 ? q : 0
    @var b=sector===3 || sector===4 ? chroma : sector===2 || sector===5 ? q : 0
    return Math.round((r+m)*255)*65536+Math.round((g+m)*255)*256+Math.round((b+m)*255)
end

"""Draw the interactive multiline code editor and palette controls."""
const desktop_code_editor_draw_factory = Vellum.@browser hsv->(p,win,state)->begin
    if win.key!=="code-editor"
        return false
    end
    @var d=state.demos
    @var x=win.x+10
    @var y=win.y+win.titleHeight+10
    @var w=Math.max(0,win.w-20)
    @var h=Math.max(0,win.h-win.titleHeight-20)
    p.text("An example of syntax highlighting in a TextEdit.",x,y+16,12,p.c.text,Math.max(0,w-70))
    p.text("Source",x+w-55,y+16,12,p.c.link,55)
    p.hit("code-source","openurl","https://github.com/emilk/egui/blob/d617d03e17911a5e54d48f0969ae40470bd10097/crates/egui_demo_lib/src/demo/code_editor.rs","Code Editor source",x+w-58,y,58,22)
    p.text(d.codeThemeOpen ? "▾ Theme" : "▸ Theme",x,y+40,13,p.c.text,120)
    @var toggle=p.hit("code-theme-toggle","button","","Toggle code theme",x,y+22,110,24)
    toggle.expanded=d.codeThemeOpen
    @var editorTop=y+50
    if d.codeThemeOpen
        @var colors=d.codeDark ? d.codeDarkColors : d.codeLight
        @var yy=y+49
        ;["Light","Dark"].forEach((label,i)->begin
            @var xx=x+i*75
            p.round(xx,yy,70,22,3,d.codeDark===(i===1) ? p.c.selection : p.c.control)
            p.text(label,xx+5,yy+15,12,p.c.text,60)
            @var hit=p.hit("code-theme-"+label.toLowerCase(),"radio",label,label+" code palette",xx,yy,70,22)
            hit.checked=d.codeDark===(i===1)
            hit.group="code-palette"
        end)
        @var names=["Comment","Call","Keyword","Number","String","Punctuation"]
        names.forEach((name,i)->begin
            @var xx=x+i*w/6
            p.rect(xx,yy+26,w/6-2,22,colors[i])
            if d.codeToken===i
                p.rect(xx,yy+46,w/6-2,2,p.c.text)
            end
            @var token=p.hit("code-theme-token-"+String(i),"radio",i,name+" token",xx,yy+26,w/6-2,22)
            token.checked=d.codeToken===i
            token.group="code-token"
        end)
        @var color=colors[d.codeToken]
        @var hsvValue=hsv(color)
        @var hues=d.codeDark ? d.codeDarkHue : d.codeLightHue
        @var selectedHue=hues[d.codeToken]>=0 ? hues[d.codeToken] : hsvValue.h
        @var values=[Math.round(selectedHue),Math.round(hsvValue.s*100),Math.round(hsvValue.v*100),Math.floor(color/65536)%256,Math.floor(color/256)%256,color%256]
        @var labels=["Hue","Saturation","Value","Red","Green","Blue"]
        @var fields=["hue","saturation","value","red","green","blue"]
        values.forEach((value,i)->begin
            @var col=i%2
            @var row=Math.floor(i/2)
            @var xx=x+col*w/2
            @var sy=yy+53+row*23
            @var span=Math.max(12,w/2-90)
            @var max=i===0 ? 360 : i<3 ? 100 : 255
            p.text(labels[i]+" "+String(value),xx,sy+14,11,p.c.text,88)
            p.rect(xx+88,sy+9,span,4,p.c.border)
            p.round(xx+88+(span-8)*value/max,sy+4,8,14,3,p.c.selection)
            @var hit=p.hit("code-theme-"+fields[i],"slider",value,labels[i],xx+88,sy,span,20)
            hit.min=0
            hit.max=max
            hit.step=1
            hit.current=value
        end)
        p.round(x+w-70,yy+124,70,22,3,p.c.control)
        p.text("Reset",x+w-64,yy+139,12,p.c.text,58)
        p.hit("code-theme-reset","button","","Reset active code palette",x+w-70,yy+124,70,22)
        editorTop=yy+152
    end
    @var editorHeight=Math.max(28,y+h-editorTop)
    p.rect(x,editorTop,w,editorHeight,d.codeDark ? 0x000000 : 0xffffff)
    @var tokens=@new RegExp("#.*|\"(?:\\\\.|[^\"\\\\])*\"|[\\p{L}_][\\p{L}\\p{N}\\p{M}_]*|[0-9]+|.","gu")
    @var numbers=@new RegExp("^[0-9]+\$")
    @var identifiers=@new RegExp("^[\\p{L}_]","u")
    @var punctuation=@new RegExp("^[\\p{P}\\p{S}]+\$","u")
    @var words=["using","function","end","let","if","else"]
    @var colors=d.codeDark ? d.codeDarkColors : d.codeLight
    @var lines=d.code.split("\n")
    @var lineHeight=18*p.fontScale/100
    @var offset=0
    p.clip(x,editorTop,w,editorHeight,()->begin
        lines.forEach((line,i)->begin
            @var baseline=editorTop+14*p.fontScale/100+i*lineHeight-d.codeScrollY
            @var left=x+5-d.codeScrollX
            @var lo=Math.max(0,Math.min(line.length,d.codeSelectionStart-offset))
            @var hi=Math.max(0,Math.min(line.length,d.codeSelectionEnd-offset))
            if d.codeFocused && hi>lo
                @var sx=left+p.measureCode(line.slice(0,lo),13)
                @var sw=p.measureCode(line.slice(lo,hi),13)
                p.rect(sx,baseline-13*p.fontScale/100,sw,lineHeight,p.c.selection)
            end
            @var pieces=line.match(tokens) || []
            @var at=0
            pieces.forEach(piece->begin
                @var color=d.codeDark ? 0xe5e9ef : 0x202a33
                if piece.startsWith("#")
                    color=colors[0]
                elseif piece.startsWith("\"")
                    color=colors[4]
                elseif numbers.test(piece)
                    color=colors[3]
                elseif words.includes(piece)
                    color=colors[2]
                elseif identifiers.test(piece) && line.slice(at+piece.length).trimStart().startsWith("(")
                    color=colors[1]
                elseif punctuation.test(piece)
                    color=colors[5]
                end
                @var advance=p.measureCode(piece,13)
                p.code(piece,left,baseline,13,color,Math.max(0,x+w-left))
                left=left+advance
                at=at+piece.length
            end)
            if d.codeFocused && d.codeCaret>=offset && d.codeCaret<=offset+line.length
                @var cx=x+5-d.codeScrollX+p.measureCode(line.slice(0,d.codeCaret-offset),13)
                p.rect(cx,baseline-13*p.fontScale/100,1,lineHeight,d.codeDark ? 0xffffff : 0x000000)
            end
            offset=offset+line.length+1
        end)
    end)
    @var editor=p.hit("demo-code","textarea",d.code,"Julia code editor",x,editorTop,w,editorHeight)
    editor.codeEditor=true
    editor.textX=x+5
    editor.textTop=editorTop
    editor.textSize=13
    editor.lineHeight=18
    editor.textScrollX=d.codeScrollX
    editor.textScrollY=d.codeScrollY
    return true
end
const desktop_code_editor_draw = "(" * desktop_code_editor_draw_factory * ")(" * desktop_code_hsv * ")"

"""Apply CodeTheme palette edits to the retained editor state."""
const desktop_code_editor_action_factory = Vellum.@browser (toHsv,toRgb)->(s,hit,fraction,text)->begin
    @var d=s.demos
    @var key=hit.key
    if key==="demo-code"
        d.code=text
    elseif key==="code-theme-toggle"
        d.codeThemeOpen=!d.codeThemeOpen
    elseif key==="code-theme-light" || key==="code-theme-dark"
        d.codeDark=key==="code-theme-dark"
    elseif key.startsWith("code-theme-token-")
        d.codeToken=Number(key.slice(17))
    elseif key==="code-theme-reset"
        if d.codeDark
            d.codeDarkColors=d.codeDarkDefault.slice()
            d.codeDarkHue=[-1,-1,-1,-1,-1,-1]
        else
            d.codeLight=d.codeLightDefault.slice()
            d.codeLightHue=[-1,-1,-1,-1,-1,-1]
        end
    elseif key.startsWith("code-theme-") && hit.kind==="slider"
        @var colors=d.codeDark ? d.codeDarkColors : d.codeLight
        @var rgb=colors[d.codeToken]
        @var hues=d.codeDark ? d.codeDarkHue : d.codeLightHue
        @var value=Math.round(hit.min+Math.max(0,Math.min(1,fraction))*(hit.max-hit.min))
        @var field=key.slice(11)
        if ["hue","saturation","value"].includes(field)
            @var hsv=toHsv(rgb)
            if hues[d.codeToken]>=0
                hsv.h=hues[d.codeToken]
            end
            if field==="hue"
                hsv.h=value%360
                hues[d.codeToken]=hsv.h
            elseif field==="saturation"
                hsv.s=value/100
            else
                hsv.v=value/100
            end
            rgb=toRgb(hsv.h,hsv.s,hsv.v)
        else
            @var channel=field==="red" ? 2 : field==="green" ? 1 : 0
            @var factor=Math.pow(256,channel)
            @var old=Math.floor(rgb/factor)%256
            rgb=rgb+(value-old)*factor
            @var updated=toHsv(rgb)
            if updated.s>0
                hues[d.codeToken]=updated.h
            end
        end
        colors[d.codeToken]=rgb
    else
        return false
    end
    return true
end
const desktop_code_editor_action = "(" * desktop_code_editor_action_factory * ")(" * desktop_code_hsv * "," * desktop_code_rgb * ")"
