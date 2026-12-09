"""Draw pointer-driven demo canvases from retained model state."""
const desktop_canvas_demo_draw = Vellum.@browser (p,win,state)->begin
    @var c = state.canvasDemos
    @var key = win.key
    if !["painting","multi-touch","interactive-container","bezier-curve","drag-and-drop","band","screenshot","misc-demos"].includes(key)
        return false
    end
    @var x = win.x+10
    @var y = win.y+win.titleHeight+10
    @var w = Math.max(0,win.w-20)
    @var h = Math.max(0,win.h-win.titleHeight-20)
    @var button = (id,label,xx,yy,ww)->begin
        p.round(xx,yy,ww,24,4,p.c.control)
        p.text(label,xx+5,yy+17,12,p.c.text,ww-10)
        return p.hit(id,"button","",label,xx,yy,ww,24)
    end
    @var point = (xx,yy,r,color)->p.round(xx-r,yy-r,2*r,2*r,r,color)
    @var line = (x1,y1,x2,y2,r,color)->begin
        @var steps = Math.max(1,Math.ceil(Math.hypot(x2-x1,y2-y1)/Math.max(2,r)))
        @var i = 0
        while i<=steps
            point(x1+(x2-x1)*i/steps,y1+(y2-y1)*i/steps,r,color)
            i=i+1
        end
    end
    @var surface = (label)->begin
        @var top = y+31
        @var height = Math.max(0,h-38)
        p.round(x,top,w,height,4,p.c.white)
        @var hit = p.hit("canvas-"+key,"demo-canvas","",label,x,top,w,height)
        hit.canvasDemo = key
        return d(x=x,y=top,w=w,h=height)
    end
    if key==="painting"
        p.text("Draw with mouse or touch",x,y+16,12,p.c.text,w-90)
        button("canvas-paint-clear","Clear",x+w-75,y,75)
        @var area = surface("Painting canvas")
        p.clip(area.x,area.y,area.w,area.h,()->begin
            c.strokes.forEach(stroke->begin
                stroke.forEach((v,i)->begin
                    if i>0
                        @var a=stroke[i-1]
                        line(area.x+a.x*area.w,area.y+a.y*area.h,area.x+v.x*area.w,area.y+v.y*area.h,3,p.c.link)
                    else
                        point(area.x+v.x*area.w,area.y+v.y*area.h,3,p.c.link)
                    end
                end)
            end)
        end)
    elseif key==="multi-touch"
        p.text("Touch or drag to see contacts",x,y+16,12,p.c.text,w)
        @var area = surface("Multi touch canvas")
        Object.keys(c.touches).forEach(id->begin
            @var v=c.touches[id]
            point(area.x+v.x*area.w,area.y+v.y*area.h,18,p.c.selection)
            p.text(id,area.x+v.x*area.w+20,area.y+v.y*area.h,12,p.c.text,60)
        end)
    elseif key==="interactive-container"
        p.text("Drag the blue container",x,y+16,12,p.c.text,w)
        @var area = surface("Interactive container")
        p.round(area.x+c.containerX*area.w-45,area.y+c.containerY*area.h-28,90,56,8,p.c.selection)
        p.text("Drag me",area.x+c.containerX*area.w-26,area.y+c.containerY*area.h+4,12,p.c.text,70)
    elseif key==="bezier-curve"
        p.text("Drag the four control points",x,y+16,12,p.c.text,w)
        @var area = surface("Bezier control points")
        @var pts=c.bezier
        line(area.x+pts[0].x*area.w,area.y+pts[0].y*area.h,area.x+pts[1].x*area.w,area.y+pts[1].y*area.h,1,p.c.muted)
        line(area.x+pts[2].x*area.w,area.y+pts[2].y*area.h,area.x+pts[3].x*area.w,area.y+pts[3].y*area.h,1,p.c.muted)
        @var previous=pts[0]
        @var i=1
        while i<=48
            @var t=i/48
            @var u=1-t
            @var next=d(x=u*u*u*pts[0].x+3*u*u*t*pts[1].x+3*u*t*t*pts[2].x+t*t*t*pts[3].x,y=u*u*u*pts[0].y+3*u*u*t*pts[1].y+3*u*t*t*pts[2].y+t*t*t*pts[3].y)
            line(area.x+previous.x*area.w,area.y+previous.y*area.h,area.x+next.x*area.w,area.y+next.y*area.h,2,p.c.link)
            previous=next
            i=i+1
        end
        pts.forEach(v->point(area.x+v.x*area.w,area.y+v.y*area.h,6,p.c.selection))
    elseif key==="drag-and-drop"
        p.text("Drag rows to reorder",x,y+16,12,p.c.text,w)
        @var area = surface("Drag and drop list")
        c.order.forEach((label,i)->begin
            @var yy=area.y+8+i*32
            p.round(area.x+8,yy,Math.max(0,area.w-16),27,4,i===c.dragIndex ? p.c.selection : p.c.control)
            p.text("≡  "+label,area.x+14,yy+18,12,p.c.text,area.w-28)
        end)
    elseif key==="band"
        p.text("Band amplitude: "+String(c.bandAmplitude),x,y+16,12,p.c.text,w)
        @var rail = p.hit("canvas-band","slider",c.bandAmplitude,"Band amplitude",x,y+22,w,24)
        rail.min=0
        rail.max=100
        rail.step=1
        rail.current=c.bandAmplitude
        @var area = d(x=x,y=y+54,w=w,h=Math.max(0,h-60))
        p.rect(area.x,area.y,area.w,area.h,p.c.white)
        @var i=1
        @var prev=area.y+area.h/2
        while i<=90
            @var yy=area.y+area.h/2+Math.sin(i*0.12)*area.h*0.004*c.bandAmplitude
            line(area.x+(i-1)*area.w/90,prev,area.x+i*area.w/90,yy,2,p.c.link)
            prev=yy
            i=i+1
        end
    elseif key==="screenshot"
        p.text("Save the current desktop as a PNG image.",x,y+16,13,p.c.text,w)
        button("canvas-screenshot","Save PNG",x,y+27,105)
        p.text(c.screenshotStatus,x,y+72,12,p.c.text,w)
        p.hit("canvas-screenshot-status","output",c.screenshotStatus,"Screenshot status",x,y+54,w,24)
    elseif key==="misc-demos"
        p.text("A small collection of controls",x,y+16,13,p.c.text,w)
        button("canvas-misc-count","Count: "+String(c.miscCount),x,y+27,125)
        @var check=p.hit("canvas-misc-check","checkbox","","Toggle color",x,y+61,140,24)
        check.checked=c.miscCheck
        p.text(c.miscCheck ? "✓ Color enabled" : "□ Color disabled",x+3,y+78,12,p.c.text,140)
        p.round(x,y+95,Math.min(w,220),55,8,c.miscCheck ? p.c.selection : p.c.control)
        p.text("Preview",x+12,y+128,13,p.c.text,180)
    end
    return true
end

"""Apply canvas demo control actions."""
const desktop_canvas_demo_action = Vellum.@browser (s,hit,fraction,text)->begin
    @var c=s.canvasDemos
    @var key=hit.key
    if key==="canvas-paint-clear"
        c.strokes=[]
    elseif key==="canvas-band"
        c.bandAmplitude=Math.round(Math.max(0,Math.min(1,fraction))*100)
    elseif key==="canvas-misc-count"
        c.miscCount=c.miscCount+1
    elseif key==="canvas-misc-check"
        c.miscCheck=!c.miscCheck
    else
        return false
    end
    return true
end

"""Apply a captured pointer sample in normalized demo coordinates."""
const desktop_canvas_demo_event = Vellum.@browser (s,hit,phase,x,y,id)->begin
    @var c=s.canvasDemos
    @var key=hit.canvasDemo
    @var px=Math.max(0,Math.min(1,(x-hit.x)/Math.max(1,hit.w)))
    @var py=Math.max(0,Math.min(1,(y-hit.y)/Math.max(1,hit.h)))
    if key==="painting"
        if phase==="down"
            if c.strokes.length>=100
                c.strokes.shift()
            end
            c.strokes.push([d(x=px,y=py)])
        elseif phase==="move" && c.strokes.length && c.strokes[c.strokes.length-1].length<4096
            c.strokes[c.strokes.length-1].push(d(x=px,y=py))
        end
    elseif key==="multi-touch"
        if phase==="up" || phase==="cancel"
            Reflect.deleteProperty(c.touches,String(id))
        else
            c.touches[String(id)]=d(x=px,y=py)
        end
    elseif key==="interactive-container"
        c.containerX=px
        c.containerY=py
    elseif key==="bezier-curve"
        if phase==="down"
            @var best=0
            @var dist=Infinity
            c.bezier.forEach((v,i)->begin
                @var score=(v.x-px)*(v.x-px)+(v.y-py)*(v.y-py)
                if score<dist
                    best=i
                    dist=score
                end
            end)
            c.bezierIndex=best
        end
        if phase==="down" || phase==="move"
            c.bezier[c.bezierIndex]=d(x=px,y=py)
        end
    elseif key==="drag-and-drop"
        @var index=Math.max(0,Math.min(c.order.length-1,Math.floor((y-hit.y-8)/32)))
        if phase==="down"
            c.dragIndex=index
        elseif phase==="up" && c.dragIndex>=0
            @var item=c.order.splice(c.dragIndex,1)[0]
            c.order.splice(index,0,item)
            c.dragIndex=-1
        elseif phase==="cancel"
            c.dragIndex=-1
        end
    end
    return true
end

"""Serialize independent window specs for the canvas demos."""
function browser_canvas_demo_windows(skip=String[])
    entries = (("painting","Painting"),("multi-touch","Multi Touch"),
        ("interactive-container","Interactive Container"),("bezier-curve","Bézier Curve"),
        ("drag-and-drop","Drag and Drop"),("band","Band"),
        ("dancing-strings","Dancing Strings"),("screenshot","Screenshot"),
        ("misc-demos","Misc Demos"))
    return Any[browser_desktop_windows(Tuple(floating_window(key,title,(500,100,460,380);open=false)
        for (key,title) in entries if !(key in skip)))...]
end
