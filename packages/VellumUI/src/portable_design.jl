# Restyle the shared drawing stream before it reaches Canvas or either GPU backend.
# Geometry and hit regions remain owned by the original scene.
@inline function glass_stream!(scene::Int32,consumer::Bool,width::Float64,height::Float64,dark::Bool,panelonly::Bool)
    ops=child(scene,:ops); count=Base.unsafe_trunc(Int32,num(ops,:length))
    ctor=global_handle(Val(:Array)); styled=BrowserWire.invoke(ctor);release(ctor)
    panel_active=false
    if consumer && panelonly
        radius=P.number_at(P.DESIGN_PANEL);inset=clamp(P.number_at((P.DESIGN_PANEL+Int32(1))),0.0,min(width,height)/2)
        highlight=P.number_at((P.DESIGN_PANEL+Int32(2)));alpha=clamp(P.number_at((P.DESIGN_PANEL+Int32(3))),0.0,1.0)
        if radius>0.0 || inset>0.0 || highlight>0.0 || alpha<1.0
            panel_active=true
            firstop=arrayget(ops,Int32(0));background=num(firstop,:color);release(firstop)
            if alpha<1.0
                marker=PortableGroups.marker(Int32(1),alpha);WM.push(styled,marker);release(marker)
            end
            PickerPaint.rounded!(styled,inset,inset,max(0.0,width-2inset),max(0.0,height-2inset),radius,background)
            surface_sheen!(styled,inset,inset,max(0.0,width-2inset),max(0.0,height-2inset),radius,background,highlight,(0.0,0.0,width,height))
            if alpha<1.0
                marker=PortableGroups.marker(Int32(2),1.0);WM.push(styled,marker);release(marker)
            end
        end
    end
    hits=child(scene,:hits); nh=Base.unsafe_trunc(Int32,num(hits,:length)); cursor=Int32(0)
    darkpalette=P.bool_at(Int32(120))
    palette_window=S.SS.resolved_color(Int32(0),darkpalette)
    palette_panel=S.SS.resolved_color(Int32(1),darkpalette)
    palette_control=S.SS.resolved_color(Int32(2),darkpalette)
    palette_selection=S.SS.resolved_color(Int32(5),darkpalette)
    chrome=Int32(0)
    for i in Int32(0):count-Int32(1)
        op=arrayget(ops,i)
        shadow=num(op,:shadow)
        if shadow>0.0
            chrome=Int32(2)
        end
        chrome_surface=chrome>0 && num(op,:roundflag)==1.0
        grouped=false; matched=false
        if panel_active && i==0 && num(op,:roundflag)==0.0 && num(op,:x)==0.0 && num(op,:y)==0.0 && num(op,:w)>=width && num(op,:h)>=height
            release(op);continue
        end
        if consumer && num(op,:roundflag)==0.0 && num(op,:w)>0.0 && num(op,:h)>0.0
            x=num(op,:x);y=num(op,:y);w=num(op,:w);h=num(op,:h)
            # Skip non-widget hits without limiting how many may precede a control.
            while cursor<nh
                hit=arrayget(hits,cursor)
                eligible=keyeq(hit,:kind,Val(:button)) || keyeq(hit,:kind,Val(:slider)) || keyeq(hit,:kind,Val(:text)) || keyeq(hit,:kind,Val(:checkbox)) || keyeq(hit,:kind,Val(:radio))
                release(hit)
                eligible && break
                cursor+=Int32(1)
            end
            for j in cursor:nh-Int32(1)
                hit=arrayget(hits,j)
                eligible=keyeq(hit,:kind,Val(:button)) || keyeq(hit,:kind,Val(:slider)) || keyeq(hit,:kind,Val(:text)) || keyeq(hit,:kind,Val(:checkbox)) || keyeq(hit,:kind,Val(:radio))
                same=eligible && abs(num(hit,:x)-x)<0.1 && abs(num(hit,:y)-y)<0.1 && abs(num(hit,:w)-w)<0.1 && abs(num(hit,:h)-h)<0.1
                release(hit)
                if same
                    matched=true;cursor=j+Int32(1)
                    inset=clamp(P.number_at((P.DESIGN_CONTROL+Int32(1))),0.0,min(w,h)/2)
                    WM.setnum(op,Val(:tx),x+inset);WM.setnum(op,Val(:ty),y+inset)
                    WM.setnum(op,Val(:px),max(0.0,w-2inset));WM.setnum(op,Val(:limit),max(0.0,h-2inset))
                    WM.setnum(op,Val(:cx),x);WM.setnum(op,Val(:cy),y);WM.setnum(op,Val(:cw),w);WM.setnum(op,Val(:ch),h)
                    WM.setnum(op,Val(:ink),num(op,:color));WM.setnum(op,Val(:color),P.number_at(P.DESIGN_CONTROL))
                    WM.setnum(op,Val(:w),0.0);WM.setnum(op,Val(:h),0.0);WM.setnum(op,Val(:roundflag),1.0)
                    break
                end
            end
        end
        # Demo artwork can also contain rounded geometry. Restrict styling to
        # palette surfaces and recognized chrome, leaving custom-colored art alone.
        ink=num(op,:ink)
        palette_surface=ink==palette_window || ink==palette_panel || ink==palette_control || ink==palette_selection
        if num(op,:roundflag)==1.0 && (chrome_surface || (consumer ? matched : palette_surface))
            w=num(op,:px); h=num(op,:limit); radius=num(op,:color)
            if w>=16.0 && h>=12.0 && isfinite(radius)
                windowrole=chrome_surface || (h>=80.0 && w>=120.0)
                recipe=windowrole ? surface_recipe(LiquidGlassDesign(),:window) : h>=36.0 ? surface_recipe(LiquidGlassDesign(),:panel) : surface_recipe(LiquidGlassDesign(),:control)
                configured=P.bool_at(P.DESIGN_CONFIGURED)
                slot=chrome_surface ? P.DESIGN_WINDOW : consumer ? P.DESIGN_CONTROL : windowrole ? P.DESIGN_WINDOW : h>=36.0 ? P.DESIGN_PANEL : P.DESIGN_CONTROL
                wanted=configured ? P.number_at(slot) : recipe.radius
                highlight=configured ? P.number_at(slot+Int32(2)) : recipe.highlight
                alpha=configured ? P.number_at(slot+Int32(3)) : recipe.fill_opacity
                if chrome_surface && configured
                    inset=clamp(P.number_at(slot+Int32(1)),0.0,min(w,h)/2)
                    WM.setnum(op,Val(:tx),num(op,:tx)+inset);WM.setnum(op,Val(:ty),num(op,:ty)+inset)
                    w=max(0.0,w-2inset);h=max(0.0,h-2inset)
                    WM.setnum(op,Val(:px),w);WM.setnum(op,Val(:limit),h)
                end
                WM.setnum(op,Val(:color),min(min(w,h)*0.5,consumer ? wanted : max(radius,wanted)))
                grouped=chrome_surface ? false : consumer ? alpha<1.0 : windowrole
                if chrome_surface && chrome==2 && alpha<1.0
                    marker=PortableGroups.marker(Int32(1),clamp(alpha,0.0,1.0));WM.push(styled,marker);release(marker)
                end
                if grouped
                    marker=PortableGroups.marker(Int32(1),clamp(alpha,0.0,1.0));WM.push(styled,marker);release(marker)
                end
                WM.push(styled,op)
                x=num(op,:tx);y=num(op,:ty);cx=num(op,:cx);cy=num(op,:cy);cw=num(op,:cw);ch=num(op,:ch)
                ink=num(op,:ink)
                if highlight>0.0 && cw>0.0 && ch>0.0
                    surface_sheen!(styled,x,y,w,h,num(op,:color),ink,highlight,(cx,cy,cw,ch))
                end
                if grouped || (chrome_surface && chrome==1 && alpha<1.0)
                    marker=PortableGroups.marker(Int32(2),1.0);WM.push(styled,marker);release(marker)
                end
                chrome_surface && (chrome-=Int32(1))
                release(op)
                continue
            end
        end
        WM.push(styled,op);release(op)
    end
    setprop(scene,Val(:ops),styled);release(hits);release(styled);release(ops);nothing
end
