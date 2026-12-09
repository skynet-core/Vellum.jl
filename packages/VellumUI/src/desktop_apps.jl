"""Draw mutually exclusive top-level apps using the retained desktop primitives."""
const desktop_app = Vellum.@browser (p,state,width,height,scale)->begin
    @var c = p.c
    @var left = state.dockLeftPixels
    @var x = left+16*scale
    @var bar = Module.desktopToolbarHeight()
    @var y = bar+14*scale
    @var w = Math.max(1,width-left-32*scale)
    @var h = Math.max(1,height-y-16*scale)
    p.rect(left,bar,width-left,height-bar,c.bg)
    @var button = (key,label,bx,by,bw)->begin
        p.round(bx,by,bw,24*scale,4*scale,c.control)
        p.text(label,bx+6*scale,by+16*scale,13*scale,c.text,bw-12*scale)
        return p.hit(key,"button","",label,bx,by,bw,24*scale)
    end
    @var slider = (key,label,value,min,max,sx,sy,sw)->begin
        p.text(label+": "+String(value),sx,sy+14*scale,13*scale,c.text,160*scale)
        @var xx = sx+160*scale
        @var span = Math.max(40*scale,sw-160*scale)
        p.rect(xx,sy+10*scale,span,4*scale,c.border)
        p.round(xx+(value-min)/(max-min)*(span-10*scale),sy+5*scale,10*scale,14*scale,4*scale,c.selection)
        @var hit = p.hit(key,"slider",value,label,xx,sy,span,24*scale)
        hit.min=min
        hit.max=max
        hit.step=1
        hit.current=value
    end
    @var line = (x1,y1,x2,y2,color,thick)->begin
        @var count = Math.max(1,Math.ceil(Math.hypot(x2-x1,y2-y1)/4))
        @var i = 0
        while i<=count
            @var t = i/count
            p.rect(x1+(x2-x1)*t-thick/2,y1+(y2-y1)*t-thick/2,thick,thick,color)
            i=i+1
        end
    end
    if state.app==="clock"
        @var vx = state.dockLeftPixels
        @var vy = bar
        @var vw = Math.max(1,width-vx)
        @var vh = Math.max(1,height-vy)
        p.rect(vx,vy,vw,vh,0x000000)
        vx = vx+2
        vy = vy+3
        vw = Math.max(1,vw-4)
        vh = Math.max(1,vh-5)
        @var seconds = state.clockTime || 0
        if state.clockKernel
            @var cacheKey = JSON.stringify([seconds,vx,vy,vw,vh,state.clockZoom,state.clockWidth,state.clockDepth,state.clockLength,state.clockLuminance,state.clockWidthFactor,state.clockRotation])
            if cacheKey!==state.clockCacheKey
                @var kernel = state.clockKernel
                state.clockLineCount = kernel.render(vx,vy,vw,vh)
                @var ptr = kernel.mesh_ptr()
                @var batches = []
                @var level = 0
                while level<=state.clockDepth
                    @var n = kernel.level_length(level)
                    if n>0
                        @var view = @new Float32Array(kernel.memory.buffer,ptr+4*kernel.level_start(level),n)
                        batches.push(d(mesh=view,color=kernel.level_color(level)))
                    end
                    level = level+1
                end
                state.clockBatches = batches
                state.clockCacheKey = cacheKey
            end
            state.clockBatches.forEach(batch->p.mesh(batch.mesh,batch.color))
        elseif state.clockError
            p.text(state.clockError,vx+10,vy+45,13,0xffffff,vw-20)
        end
        p.hit("app-clock-view","clockview","","Rotate fractal clock",vx,vy,vw,vh)
        @var sx = vx
        @var sy = vy+1
        @var sw = Math.min(state.clockSettings ? 285 : 88,Math.max(1,vw-4))
        @var sh = state.clockSettings ? 283 : 24
        p.round(sx,sy,sw,sh,4,c.bg)
        p.text(state.clockSettings ? "▾ Settings" : "▸ Settings",sx+6,sy+16,13,c.text,sw-12)
        p.hit("app-clock-settings","button","","Settings",sx,sy,sw,23)
        if state.clockSettings
            @var time = String(Math.floor(seconds/3600)%24).padStart(2,"0")+":"+String(Math.floor(seconds/60)%60).padStart(2,"0")+":"+String(Math.floor(seconds)%60).padStart(2,"0")+"."+String(Math.floor((seconds%1)*100)).padStart(3,"0")
            p.text("Local time: "+time,sx+24,sy+39,13,c.text,sw-16)
            p.hit("app-clock-time","output",time,"Clock time",sx+8,sy+24,sw-16,19)
            p.text("Painted line count: "+String(state.clockLineCount),sx+24,sy+58,13,c.text,sw-16)
            p.hit("app-clock-count","output",String(state.clockLineCount),"Painted line count",sx+8,sy+43,sw-16,19)
            p.round(sx+24,sy+65,14,14,2,c.control)
            if state.clockPaused
                p.check(sx+24,sy+65,14,c.text)
            end
            p.text("Paused",sx+44,sy+77,13,c.text,sw-36)
            p.hit("app-clock-pause","checkbox",state.clockPaused,"Paused",sx+24,sy+63,90,19).checked=state.clockPaused
            @var clockSlider = (key,label,field,value,min,max,step,row)->begin
                @var yy=sy+84+row*22
                @var trackX=sx+24
                @var trackW=Math.max(24,Math.min(100,sw-180))
                p.rect(trackX,yy+10,trackW,4,c.border)
                p.round(trackX+(value-min)/(max-min)*(trackW-10),yy+5,10,14,4,c.selection)
                @var display = field==="clockDepth" ? String(value) : value.toFixed(2)
                p.round(sx+132,yy,41,20,3,c.control)
                p.text(display,sx+136,yy+15,13,c.text,37)
                p.text(label,sx+179,yy+15,13,c.text,Math.max(1,sw-181))
                @var input=p.hit(key+"-value","text",display,label+" value",sx+132,yy,41,20)
                input.clockNumberField=field
                input.min=min
                input.max=max
                input.step=step
                @var hit=p.hit(key,"slider",value,label,trackX,yy,trackW,20)
                hit.min=min
                hit.max=max
                hit.step=step
                hit.current=value
                hit.clockField=field
            end
            clockSlider("app-clock-zoom","zoom","clockZoom",state.clockZoom,0,1,0.01,0)
            clockSlider("app-clock-width","Start line width","clockWidth",state.clockWidth,0,5,0.01,1)
            clockSlider("app-clock-depth","depth","clockDepth",state.clockDepth,0,14,1,2)
            clockSlider("app-clock-length","length factor","clockLength",state.clockLength,0,1,0.01,3)
            clockSlider("app-clock-luminance","luminance factor","clockLuminance",state.clockLuminance,0,1,0.01,4)
            clockSlider("app-clock-width-factor","width factor","clockWidthFactor",state.clockWidthFactor,0,1,0.01,5)
            button("app-clock-reset","Reset",sx+8,sy+218,55)
            p.text("Inspired by a screensaver by Rob Mayoff",sx+8,sy+258,13,c.link,sw-16)
            p.hit("app-clock-inspiration","openurl","http://www.dqd.com/~mayoff/programs/FractalClock/","Inspired by a screensaver by Rob Mayoff",sx+8,sy+244,sw-16,18)
            p.text("Source code",sx+8,sy+277,13,c.link,120)
            p.hit("app-clock-source","openurl","https://github.com/emilk/egui/blob/d617d03e17911a5e54d48f0969ae40470bd10097/crates/egui_demo_app/src/apps/fractal_clock.rs","Source code",sx+8,sy+263,100,18)
        end
    elseif state.app==="rendering"
        p.text("Rendering test",x,y+22*scale,20*scale,c.text,w)
        slider("app-render-count","Shapes",state.renderCount,1,100,x,y+35*scale,350*scale)
        button("app-render-color","Change palette",x,y+65*scale,130*scale)
        @var areaY=y+105*scale
        @var cols=Math.max(1,Math.floor(w/(36*scale)))
        @var i=0
        while i<state.renderCount
            @var xx=x+(i%cols)*36*scale
            @var yy=areaY+Math.floor(i/cols)*36*scale
            @var color=state.renderPalette ? (i%2===0 ? 0xffa052 : 0x64ba95) : (i%2===0 ? 0x6aaeff : 0xd280d2)
            if yy+30*scale<y+h
                p.round(xx,yy,28*scale,28*scale,(i%5)*3*scale,color)
            end
            i=i+1
        end
        p.text("Renderer: "+state.renderer,x,y+h-8*scale,12*scale,c.muted,w)
    end
end
