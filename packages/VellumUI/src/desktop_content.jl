"""Build the floating desktop as ordered drawing operations and semantic hit regions."""
const desktop_scene_factory = Vellum.@browser (chrome,demoChrome,body,diagnostic,app,demo)->(manager,state,width,height)->begin
    @var ops = []
    @var hits = []
    @var measure = state.measure
    @var dark = state.theme==="dark" || (state.theme==="system" && window.matchMedia("(prefers-color-scheme: dark)").matches)
    @var c = Module.drawPalette(dark)
    @var clip = d(x=0,y=0,w=width,h=height)
    @var active = ""
    @var cut = (x,y,w,h)->begin
        @var x1 = Math.max(x,clip.x)
        @var y1 = Math.max(y,clip.y)
        @var x2 = Math.min(x+w,clip.x+clip.w)
        @var y2 = Math.min(y+h,clip.y+clip.h)
        return d(x=x1,y=y1,w=Math.max(0,x2-x1),h=Math.max(0,y2-y1))
    end
    @var rect = (x,y,w,h,color)->begin
        @var r = cut(x,y,w,h)
        if r.w>0 && r.h>0
            ops.push(d(x=r.x,y=r.y,w=r.w,h=r.h,color=color,text="",tx=0,ty=0,px=1,ink=color,limit=0,mono=0,shadow=0,roundflag=0,cx=0,cy=0,cw=0,ch=0))
        end
    end
    @var round = (x,y,w,h,r,color)->begin
        @var bounds = cut(x,y,w,h)
        if bounds.w>0 && bounds.h>0
            ops.push(d(x=0,y=0,w=0,h=0,color=r,text="",tx=x,ty=y,px=w,ink=color,limit=h,mono=0,shadow=0,
                       roundflag=1,cx=clip.x,cy=clip.y,cw=clip.w,ch=clip.h))
        end
    end
    @var triangle = (x,y,w,h,direction,color)->begin
        @var bounds = cut(x,y,w,h)
        if bounds.w>0 && bounds.h>0
            ops.push(d(x=0,y=0,w=0,h=0,color=0,text="",tx=x,ty=y,px=w,ink=color,limit=h,mono=0,shadow=0,
                       roundflag=direction,cx=clip.x,cy=clip.y,cw=clip.w,ch=clip.h))
        end
    end
    @var diagonal = (x,y,w,h,stroke,color)->begin
        @var bounds = cut(x,y,w,h)
        if bounds.w>0 && bounds.h>0
            ops.push(d(x=0,y=0,w=0,h=0,color=stroke,text="",tx=x,ty=y,px=w,ink=color,limit=h,mono=0,shadow=0,
                       roundflag=4,cx=clip.x,cy=clip.y,cw=clip.w,ch=clip.h))
        end
    end
    @var check = (x,y,side,color)->begin
        @var stroke = Math.max(1,side*0.10)
        @var w1 = side*0.20
        @var h1 = side*0.19
        @var left = x+side*0.23
        @var top = y+side*0.51
        @var bounds = cut(left,top,w1,h1)
        if bounds.w>0 && bounds.h>0
            ops.push(d(x=0,y=0,w=0,h=0,color=stroke,text="",tx=left,ty=top,px=w1,ink=color,limit=h1,mono=0,shadow=0,
                       roundflag=5,cx=clip.x,cy=clip.y,cw=clip.w,ch=clip.h))
        end
        diagonal(x+side*0.43,y+side*0.30,side*0.35,side*0.40,stroke,color)
    end
    @var drawText = (value,x,baseline,px,color,maxWidth,mono)->begin
        @var window = active ? manager.get(active) : nothing
        @var base = window && !window.scaledText ? state.hostTextSize/16 : 1
        px = px*state.fontScale/100*base
        if baseline-px>=clip.y && baseline<=clip.y+clip.h && x>=clip.x && x<clip.x+clip.w
            @var limit = Math.max(0,Math.min(maxWidth,clip.x+clip.w-x))
            if limit>0
                ops.push(d(x=0,y=0,w=0,h=0,color=0,text=String(value),tx=x,ty=baseline,px=px,ink=color,limit=limit,mono=mono,shadow=0,roundflag=0,cx=0,cy=0,cw=0,ch=0))
            end
        end
    end
    @var text = (value,x,baseline,px,color,maxWidth)->drawText(value,x,baseline,px,color,maxWidth,0)
    @var code = (value,x,baseline,px,color,maxWidth)->drawText(value,x,baseline,px,color,maxWidth,1)
    @var hit = (key,kind,value,label,x,y,w,h)->begin
        @var r = cut(x,y,w,h)
        @var item = d(key=key,win=active,kind=kind,value=value,label=label,x=r.x,y=r.y,w=r.w,h=r.h,sourceX=x,sourceY=y,sourceW=w,sourceH=h)
        if state.demo && (active==="gallery" || active==="scene") && key!=="interactive" && key!=="visible" && key!=="sceneview" && key!=="reset-view" && key!=="scrollZoom"
            item.disabled = !(active==="scene" ? state.scene.interactive : state.gallery.interactive)
        end
        if r.w>0 && r.h>0
            hits.push(item)
        end
        return item
    end
    @var clipped = (x,y,w,h,draw)->begin
        @var prior = clip
        clip = cut(x,y,w,h)
        draw()
        clip = prior
    end
    @var link = (spec,x,y,w,h,px)->begin
        @var baseline = y+h/2+px*0.33
        text(spec.caption,x,baseline,px,c.link,w)
        rect(x,Math.min(y+h-1,baseline+1),Math.min(w,spec.caption.length*px*state.fontScale/100*(active && manager.get(active) && !manager.get(active).scaledText ? state.hostTextSize/16 : 1)*0.48),1,c.link)
        return hit(spec.key,"openurl",spec.url,spec.caption,x,y,w,h)
    end
    @var shadow = (x,y,w,h,r,blur,alpha)->ops.push(d(x=0,y=0,w=0,h=0,color=r,text="",tx=x,ty=y,px=w,ink=blur,limit=h,mono=0,shadow=alpha,roundflag=0,cx=0,cy=0,cw=0,ch=0))
    @var image = (id,x,y,w,h)->begin
        if id>0 && w>0 && h>0
            ops.push(d(x=0,y=0,w=0,h=0,color=0,text="",tx=x,ty=y,px=w,ink=0,limit=h,mono=0,shadow=0,roundflag=0,cx=0,cy=0,cw=0,ch=0,imageid=id))
        end
    end
    @var mesh = (data,color)->begin
        ops.push(d(x=0,y=0,w=0,h=0,color=0,text="",tx=0,ty=0,px=0,ink=0,limit=0,mono=0,shadow=0,roundflag=0,cx=0,cy=0,cw=0,ch=0,imageid=0,mesh=data,meshColor=color))
    end
    @var measureCode = (value,px)->begin
        measure.font=String(px*state.fontScale/100*state.hostTextSize/16)+"px VellumMono"
        return measure.measureText(value).width
    end
    @var p = d(rect=rect,round=round,check=check,text=text,code=code,measureCode=measureCode,shadow=shadow,image=image,mesh=mesh,hit=hit,link=link,clip=clipped,c=c,fontScale=state.fontScale*state.hostTextSize/16)
    @var scale = state.app==="clock" && width>=840 ? state.hostTextSize/16 : Math.max(1,Math.min(1.35,width/1920))*state.hostTextSize/16
    rect(0,0,width,height,c.bg)
    if state.demo && state.welcome && width<840
        @var left = 20
        @var scroll = state.welcomeScroll || 0
        @var buttonY = 520
        state.welcomeMax = Math.max(0,buttonY+64-height)
        scroll = Math.min(state.welcomeMax,Math.max(0,scroll))
        state.welcomeScroll = scroll
        hit("welcome-scroll","welcome-scroll","","Scroll About Vellum",0,0,width,height)
        text("Welcome to Vellum",left,50-scroll,24,c.text,width-40)
        text("Vellum is a Julia library for",left,86-scroll,15,c.text,width-40)
        text("interactive graphics and interfaces.",left,109-scroll,15,c.text,width-40)
        text("Draw on CPU or in the browser.",left,132-scroll,15,c.muted,width-40)
        text("A retained Julia example:",left,174-scroll,15,c.text,width-40)
        @var example = ["using VellumUI", "panel = mount(", "    Label(:message, \"Hello\"))", "run_window(panel)", "close(panel)"]
        example.forEach((line,i)->text(line,left,202+i*21-scroll,14,0x008866,width-40))
        hit("welcome-example","output","using VellumUI\npanel = mount(\n    Label(:message, \"Hello\"))\nrun_window(panel)\nclose(panel)","Retained Julia example",left,184-scroll,width-40,110)
        text("Install GLFW_jll for native windows.",left,327-scroll,14,c.muted,width-40)
        text("Documentation",left,367-scroll,15,c.link,width-40)
        text("Source and license",left,395-scroll,15,c.link,width-40)
        text("Julia language",left,423-scroll,15,c.link,width-40)
        text("Ubuntu font license",left,451-scroll,15,c.link,width-40)
        text("Vellum contributors · Apache 2.0",left,489-scroll,13,c.muted,width-40)
        hit("welcome-docs","openurl","https://github.com/skynet-core/Vellum.jl/wiki","Vellum documentation",left,350-scroll,width-40,24)
        hit("welcome-source","openurl","https://github.com/skynet-core/Vellum.jl","Vellum source and license",left,378-scroll,width-40,24)
        hit("welcome-julia","openurl","https://julialang.org/","Julia language",left,406-scroll,width-40,24)
        hit("welcome-font","openurl","https://github.com/skynet-core/Vellum.jl/blob/main/packages/VellumUI/assets/UFL.txt","Ubuntu font license",left,434-scroll,width-40,24)
        round(left,buttonY-scroll,Math.max(0,width-40),44,6,c.selection)
        text("Continue to the demos",left+14,buttonY+28-scroll,15,c.text,width-68)
        hit("welcome-continue","continue","","Continue to the demos",left,buttonY-scroll,Math.max(0,width-40),44)
        return d(ops=ops,hits=hits)
    end
    chrome(p,manager,state,width,height,scale)
    demoChrome(p,manager,state,width,height,scale)
    if state.demo && state.app!=="demos"
        hits = hits.filter(item->item.kind!=="window" && item.kind!=="picker" && item.key!=="file")
        app(p,state,width,height,scale)
        return d(ops=ops,hits=hits)
    end
    manager.windows.forEach(win->begin
        if !win.open
            return
        end
        @var x = win.x
        @var y = win.y
        @var w = win.w
        @var h = manager.visibleHeight(win)
        @var z = win.titleHeight/34
        clip = d(x=0,y=0,w=width,h=height)
        active = win.key
        if state.panelOnly
            body(p,win)
            return
        end
        ops.push(d(x=0,y=0,w=0,h=0,color=6*z,text="",tx=x+10*z,ty=y+20*z,px=w,ink=15*z,limit=h,mono=0,shadow=dark ? 96 : 25,roundflag=0,cx=0,cy=0,cw=0,ch=0))
        round(x,y,w,h,6*z,c.border)
        round(x+1*z,y+1*z,w-2*z,h-2*z,5*z,c.window)
        if manager.top()===win
            round(x+1*z,y+1*z,w-2*z,win.titleHeight-2*z,5*z,dark ? 0x383838 : 0xdddddd)
            if !win.collapsed
                rect(x+1*z,y+win.titleHeight-6*z,w-2*z,5*z,dark ? 0x383838 : 0xdddddd)
            end
        end
        if !win.collapsed
            rect(x+1*z,y+win.titleHeight-1*z,w-2*z,1*z,c.border)
        end
        if win.collapsible
            triangle(x+12*z,y+12*z,9*z,9*z,win.collapsed ? 2 : 3,c.text)
        end
        @var titleX = x+w/2-Math.min(w/2-34*z,win.title.length*4*z)
        if state.demo && win.key==="gallery" && typeof(win.body)!=="object"
            text("🗄️",titleX-21*z,y+23*z,17*z,c.text,20*z)
        elseif state.demo && win.key==="settings" && typeof(win.body)!=="object"
            text("🔧",titleX-21*z,y+23*z,17*z,c.text,20*z)
        end
        text(win.title,titleX,y+23*z,17*z,c.text,w-70*z)
        if win.closable
            text("×",x+w-25*z,y+24*z,22*z,c.text,22*z)
        end
        if win.collapsed
            return
        end
        clip = d(x=x+2*z,y=y+win.titleHeight,w=w-4*z,h=Math.max(0,h-win.titleHeight-2*z))
        if diagnostic(p,win,state)
            # Diagnostic content owns this window.
        elseif state.demo && typeof(win.body)!=="object" && demo(p,win,state)
            # Demo content owns this window.
        elseif win.body && typeof(win.body)==="object"
            body(p,win)
        elseif !state.demo || (win.key==="notes" && win.body)
            if win.body
                String(win.body).split("\n").forEach((line,i)->text(line,x+10*z,y+win.titleHeight+(22+i*19)*z,13*z,c.text,w-20*z))
            end
        elseif win.key==="notes"
            round(x+8*z,y+win.titleHeight+8*z,w-16*z,Math.max(0,h-win.titleHeight-16*z),4*z,c.white)
            state.notes.split("\n").forEach((line,i)->text(line,x+14*z,y+win.titleHeight+(28+i*18)*z,13*z,c.text,w-28*z))
            @var noteHit = hit("notes-text","textarea",state.notes,"Notes",x+8*z,y+win.titleHeight+8*z,w-16*z,Math.max(0,h-win.titleHeight-16*z))
            noteHit.textX = x+14*z
            noteHit.textTop = y+win.titleHeight+10*z
            noteHit.textSize = 13*z
            noteHit.lineHeight = 18*z
        elseif win.key==="gallery"
            Module.galleryDraw(p,state,state.gallery,0,x,y+win.titleHeight+5*z,w,z,h-win.titleHeight-7*z)
        elseif win.key==="about"
            text("◈ Vellum",x+w/2-52*z,y+win.titleHeight+32*z,27*z,c.text,150*z)
            @var lines = ["Vellum is a Julia library for", "interactive graphics and interfaces.", "Draw on CPU or in the browser.", "Explore controls and move windows.", "", "A retained Julia example:", "using VellumUI", "panel = mount(", "    Label(:message, \"Hello\"))", "run_window(panel)", "close(panel)", "", "Install GLFW_jll for native windows.", "", "Documentation", "Source and license", "Julia language", "Ubuntu font license", "", "Vellum contributors · Apache 2.0"]
            lines.forEach((line,i)->text(line,x+8*z,y+win.titleHeight+(58+i*16)*z,13*z,i>=14 && i<=17 ? c.link : i>=6 && i<=10 ? 0x008866 : c.text,w-16*z))
            hit("about-example","output","using VellumUI\npanel = mount(\n    Label(:message, \"Hello\"))\nrun_window(panel)\nclose(panel)","Retained Julia example",x+8*z,y+win.titleHeight+150*z,w-16*z,88*z)
            hit("about-docs","openurl","https://github.com/skynet-core/Vellum.jl/wiki","Vellum documentation",x+8*z,y+win.titleHeight+267*z,w-16*z,18*z)
            hit("about-source","openurl","https://github.com/skynet-core/Vellum.jl","Vellum source and license",x+8*z,y+win.titleHeight+283*z,w-16*z,18*z)
            hit("about-julia","openurl","https://julialang.org/","Julia language",x+8*z,y+win.titleHeight+299*z,w-16*z,18*z)
            hit("about-font","openurl","https://github.com/skynet-core/Vellum.jl/blob/main/packages/VellumUI/assets/UFL.txt","Ubuntu font license",x+8*z,y+win.titleHeight+315*z,w-16*z,18*z)
        elseif win.key==="scene"
            text("Scroll to pan; Ctrl-scroll or pinch to zoom.",x+8*z,y+win.titleHeight+18*z,12*z,c.text,w-16*z)
            text("Double-click the view to reset.",x+8*z,y+win.titleHeight+35*z,12*z,c.text,w-16*z)
            round(x+8*z,y+win.titleHeight+46*z,14*z,14*z,3*z,c.control)
            if state.scrollZoom
                check(x+8*z,y+win.titleHeight+46*z,14*z,c.text)
            end
            text("Scroll to zoom instead of pan",x+27*z,y+win.titleHeight+58*z,12*z,c.text,w-35*z)
            @var wheel = hit("scrollZoom","checkbox","","Scroll to zoom",x+8*z,y+win.titleHeight+42*z,w-16*z,23*z)
            wheel.checked = state.scrollZoom
            text("(egui reference)",x+w/2-34*z,y+win.titleHeight+76*z,10*z,c.link,72*z)
            hit("scene-source","openurl","https://github.com/emilk/egui/blob/d617d03e17911a5e54d48f0969ae40470bd10097/crates/egui_demo_lib/src/demo/scene.rs","egui Scene reference",x+w/2-37*z,y+win.titleHeight+63*z,78*z,20*z)
            rect(x+7*z,y+win.titleHeight+82*z,w-14*z,1*z,c.border)
            text("Rect: ["+String(Math.round(-state.panX/state.zoom))+", "+String(Math.round(-state.panY/state.zoom))+"] – ["+String(Math.round((w-10*z-state.panX)/state.zoom))+", "+String(Math.round((h-win.titleHeight-141*z-state.panY)/state.zoom))+"]",x+8*z,y+win.titleHeight+102*z,12*z,c.muted,w-16*z)
            @var viewY = y+win.titleHeight+135*z
            @var sceneclip = d(x=x+5*z,y=viewY,w=w-10*z,h=Math.max(0,h-win.titleHeight-141*z))
            clip = sceneclip
            rect(sceneclip.x,sceneclip.y,sceneclip.w,sceneclip.h,dark ? 0x202020 : 0xf1f1f1)
            hit("sceneview","sceneview","","Pan and zoom scene",sceneclip.x,sceneclip.y,sceneclip.w,sceneclip.h)
            @var gz = z*state.zoom
            @var gx = sceneclip.x+8*z+state.panX
            @var gy = sceneclip.y+8*z+state.panY
            text("You can put a widget anywhere",gx+18*gz,gy+14*gz,9*gz,c.muted,280*gz)
            round(gx+8*gz,gy+26*gz,66*gz,21*gz,3*gz,c.control)
            text("Reset view",gx+13*gz,gy+41*gz,10*gz,c.text,58*gz)
            hit("reset-view","button","","Reset view",gx+8*gz,gy+26*gz,66*gz,21*gz)
            Module.galleryDraw(p,state,state.scene,1,gx,gy+65*gz,350*gz,gz,sceneclip.h)
            clip = d(x=x+2*z,y=y+win.titleHeight,w=w-4*z,h=h-win.titleHeight-2*z)
        elseif win.key==="inspection"
            text("Inspection",x+10*z,y+win.titleHeight+22*z,15*z,c.text,w-20*z)
            text("Reactive drawing",x+10*z,y+win.titleHeight+48*z,12*z,c.text,w-20*z)
            text("Renderer: "+state.renderer,x+10*z,y+win.titleHeight+70*z,12*z,c.text,w-20*z)
        elseif win.key==="sliders"
            text("Angle",x+12*z,y+win.titleHeight+28*z,13*z,c.text,80*z)
            @var xx = x+95*z
            @var yy = y+win.titleHeight+12*z
            round(xx,yy+8*z,w-130*z,6*z,3*z,c.control)
            round(xx+(w-142*z)*state.gallery.angle/360,yy+3*z,12*z,16*z,6*z,c.border)
            @var sh = hit("angle","slider",state.gallery.angle,"Angle",xx,yy,w-130*z,22*z)
            sh.min=0
            sh.max=360
            sh.step=1
            sh.current=state.gallery.angle
        elseif win.key==="rendering"
            text("Rendering test",x+12*z,y+win.titleHeight+27*z,15*z,c.text,w-24*z)
            text("Active renderer: "+state.renderer,x+12*z,y+win.titleHeight+55*z,13*z,c.text,w-24*z)
        elseif win.body
            String(win.body).split("\n").forEach((line,i)->text(line,x+10*z,y+win.titleHeight+(22+i*19)*z,13*z,c.text,w-20*z))
        end
        if win.resizable
            # egui paints the resize affordance after body contents. Its
            # corner offset accounts for the six-pixel rounded frame.
            clip = d(x=x+1*z,y=y+win.titleHeight,w=Math.max(0,w-2*z),h=Math.max(0,h-win.titleHeight-1*z))
            @var offset = (1+(Math.sqrt(2)*(1+6)-6)*Math.SQRT1_2)*z
            ;[2,6,10].forEach(span->begin
                diagonal(x+w-offset-span*z,y+h-offset-span*z,span*z,span*z,1*z,c.border)
            end)
        end
    end)
    return d(ops=ops,hits=hits)
end

const desktop_combined_demo_draw_factory = Vellum.@browser (first,second)->(p,win,state)->first(p,win,state) || second(p,win,state)
const desktop_editor_demo_draw = "(" * desktop_combined_demo_draw_factory * ")(" * desktop_code_editor_draw * "," * desktop_demo_draw * ")"
const desktop_combined_demo_draw = "(" * desktop_combined_demo_draw_factory * ")(" * desktop_editor_demo_draw * "," * desktop_canvas_demo_draw * ")"
function desktop_scene_program(; portable_demos=false)
    demos = desktop_combined_demo_draw
    if portable_demos
        demos = "(" * desktop_combined_demo_draw_factory * ")(Module.drawDemo," * demos * ")"
    end
    app = "Module.bindApp(" * desktop_app * ")"
    return "(" * desktop_scene_factory * ")(" * join((desktop_chrome,"Module.bindDemoChrome(" * desktop_demo_chrome * ")",desktop_body,desktop_diagnostic_draw,app,demos),",") * ")"
end
