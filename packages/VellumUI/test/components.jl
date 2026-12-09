using Test, VellumUI

@testset "Picker color model" begin
    ui = VellumUI
    for rgb in ((0,0,0), (255,255,255), (42,120,200), (255,0,255), (12,13,14))
        color = ui.picker_from_srgba(rgb..., 127)
        @test ui.picker_to_srgba(color) == (rgb...,127)
    end
    red = ui.picker_from_srgba(255,0,0)
    @test ui.picker_to_srgba(ui.picker_change(red,:hue,1/3)) == (0,255,0,255)
    @test ui.picker_to_srgba(ui.picker_change(red,:sv,0,0)) == (255,255,255,255)
    @test ui.picker_to_srgba(ui.picker_change(red,:additive,0))[4] == 255
    @test ui.picker_change(ui.picker_change(red,:additive,0),:opaque,0).a == 1
    half = ui.picker_from_srgba(42,120,200,128)
    @test ui.picker_change(ui.picker_change(half,:additive,0),:normal,0).a == half.a
    @test ui.picker_copy_text(half,1,false) == "42, 120, 200, 128"
    @test ui.picker_copy_text(red,0,true) == "1.000, 0.000, 0.000"
    popup = ui.picker_popup_layout(300,150,40,20,320,180,2,false)
    @test popup[1] >= 0 && popup[2] >= 0
    @test popup[1]+popup[3] <= 320 && popup[2]+popup[4] <= 180
    @test ui.picker_part_rect(popup,12,0,false)[3] == 0
    @test ui.picker_part_rect(popup,12,2,true)[3] == 0
    @test ui.picker_part_rect(popup,11,2,false)[3] > ui.picker_part_rect(popup,11,2,false)[4]
    full = ui.picker_popup_layout(0,0,1,1,800,800,2,false)
    @test full[3:4] == (289.0,403.0)
    @test ui.picker_part_rect(full,10,2,false) == (7.0,77.0,275.0,275.0)
    @test ui.picker_popup_layout(0,0,1,1,800,800,0,false)[4] == 357
    @test ui.picker_popup_layout(0,0,1,1,800,800,2,true)[4] == 380
    cached = ui.picker_image(:alpha,half)
    @test ntuple(i -> cached.pixels[i],3) == (0x80,0x80,0x80)
    @test ntuple(i -> cached.pixels[8*cached.row_stride+i],3) == (0x20,0x20,0x20)
    gray = PickerColor(0.73,0.0,0.4,-0.5)
    restored = mount(ColorPicker(:restored;value=gray))
    try
        @test value(restored,:restored) == gray
        @test restored.widgets[1].policy == 2
    finally
        close(restored)
    end
    @test_throws ArgumentError ui.picker_change(red,:sv,NaN)
end

@testset "Native picker interaction" begin
    ui = VellumUI
    picker = RGBPicker(:native;value=(255,0,0))
    p = mount(picker;size=(600,600))
    try
        key = viewkey(picker,:swatch)
        x,y,w,h = bounds(p,key)
        @test pointer!(p,:down,x+1,y+1)
        @test p.picker_states[key].open
        @test any(refs -> haskey(refs,"clipboard"),values(p.text_font.emoji_references))
        popup = ui.picker_popup_layout(x,y,w,h,p.size...,0,false)
        hx,hy,hw,hh = ui.picker_part_rect(popup,11,0,false)
        @test pointer!(p,:down,hx+hw/3,hy+hh/2)
        @test value(p,viewkey(picker,:green)) >= 250
        @test value(p,key) == "#00FF00"
        focus!(p,viewkey(picker,:red)); key!(p,:end)
        @test value(p,key) == "#FFFF00"
    finally
        close(p)
    end
    copied = String[]
    q = mount(ColorPicker(:color;value=(255,0,0,128),alpha=:additive);size=(600,600),clipboard=text -> push!(copied,text))
    try
        x,y,w,h = bounds(q,:color)
        pointer!(q,:down,x+1,y+1)
        popup = ui.picker_popup_layout(x,y,w,h,q.size...,2,false)
        ax,ay,aw,ah = ui.picker_part_rect(popup,9,2,false)
        pointer!(q,:down,ax+aw/2,ay+ah/2)
        @test value(q,:color).a < 0
        popup = ui.picker_popup_layout(x,y,w,h,q.size...,2,true)
        cx,cy,cw,ch = ui.picker_part_rect(popup,2,2,true)
        @test pointer!(q,:down,cx+cw/2,cy+ch/2)
        @test only(copied) == "255, 0, 0"
        nx,ny,nw,nh = ui.picker_part_rect(popup,3,2,true)
        pointer!(q,:down,nx+nw/2,ny+nh/2)
        @test input_text!(q,"42")
        @test ui.picker_to_srgba(value(q,:color))[1] == 42
        @test value(q,:color).a < 0
        pointer!(q,:down,nx+nw/2,ny+nh/2)
        @test pointer!(q,:move,nx+nw/2+10,ny+nh/2)
        pointer!(q,:up,nx+nw/2+10,ny+nh/2)
        @test ui.picker_to_srgba(value(q,:color))[1] == 47
        @test value(q,:color).a ≈ -128/255
        sx,sy,sw,sh = ui.picker_part_rect(popup,1,2,true)
        pointer!(q,:down,sx+sw/2,sy+sh/2)
        gx,gy,gw,gh = ui.picker_part_rect(popup,4,2,true)
        start = ui.picker_to_linear(value(q,:color))[2]
        pointer!(q,:down,gx+gw/2,gy+gh/2)
        @test pointer!(q,:move,gx+gw/2+10,gy+gh/2)
        pointer!(q,:up,gx+gw/2+10,gy+gh/2)
        @test ui.picker_to_linear(value(q,:color))[2] ≈ start+0.03
        @test value(q,:color).a ≈ -128/255
        @test key!(q,:up)
        @test ui.picker_to_linear(value(q,:color))[2] ≈ start+0.033
        @test key!(q,:tab)
        @test q.picker_states[:color].part == 5
        @test key!(q,:escape)
        @test !q.picker_states[:color].open
    finally
        close(q)
    end
end

@testset "Native desktop picker routing" begin
    p = mount(ColorPicker(:gallery_ink;value=(255,100,0,255),alpha=:additive);size=(500,500))
    d = mount_desktop(floating_window(:gallery,"Widget Gallery",(20,40,500,540);body=p);size=(700,700))
    try
        win = only(d.windows)
        x,y,w,h = bounds(p,:gallery_ink)
        @test pointer!(d,:down,win.x+x+1,win.y+win.spec.titleHeight+y+1)
        @test p.picker_states[:gallery_ink].open
        popup = VellumUI.picker_popup_layout(x,y,w,h,p.size...,2,false)
        # Clicking popup padding (part 99) and moving/releasing keeps popup open without capture TypeError.
        @test !pointer!(d,:down,win.x+popup[1]+3,win.y+win.spec.titleHeight+popup[2]+3)
        @test !pointer!(d,:move,win.x+popup[1]+5,win.y+win.spec.titleHeight+popup[2]+3)
        @test !pointer!(d,:up,win.x+popup[1]+5,win.y+win.spec.titleHeight+popup[2]+3)
        @test p.picker_states[:gallery_ink].open
        hx,hy,hw,hh = VellumUI.picker_part_rect(popup,11,2,false)
        @test pointer!(d,:down,win.x+hx+hw/3,win.y+win.spec.titleHeight+hy+hh/2)
        @test picker_to_srgba(value(p,:gallery_ink))[2] >= 250
        # Desktop canvas must render the popup pixels and bound temporary picker image resources.
        img_open = Vellum.rasterize(Vellum.snapshot(d);target=:cpu)
        img_panel = Vellum.rasterize(Vellum.snapshot(p);target=:cpu)
        px = round(Int,win.x+popup[1]+popup[3]/2)
        py = round(Int,win.y+win.spec.titleHeight+popup[2]+popup[4]/2)
        @test img_open[py,px] == img_panel[round(Int,popup[2]+popup[4]/2),round(Int,popup[1]+popup[3]/2)]
        res_open = length(Vellum.snapshot(d).resources)
        for f in 0.1:0.15:0.9
            pointer!(d,:down,win.x+hx+hw*f,win.y+win.spec.titleHeight+hy+hh/2)
        end
        @test length(Vellum.snapshot(d).resources) <= res_open
        @test pointer!(d,:down,win.x+x+1,win.y+win.spec.titleHeight+y+1)
        @test !p.picker_states[:gallery_ink].open
        @test length(Vellum.snapshot(d).resources) < res_open
    finally
        close(d); close(p)
    end

    picker = RGBPicker(:color;value=(32,128,160))
    studio = mount(Page(:colors,"Color mixer",picker);size=(486,392))
    d2 = mount_desktop(floating_window(:studio,"Color Mixer",(100,100,486,420);body=studio);size=(700,600))
    try
        win = only(d2.windows)
        k_swatch = viewkey(picker,:swatch)
        k_red = viewkey(picker,:red)
        focus!(studio,k_swatch)
        sx,sy,sw,sh = bounds(studio,k_swatch)
        # Focused swatch left sample pixels stay pure mixed color (no blue focus bar inside the swatch tile).
        img_focused = Vellum.rasterize(Vellum.snapshot(d2);target=:cpu)
        @test img_focused[round(Int,win.y+win.spec.titleHeight+sy+sh/2),round(Int,win.x+sx+2)] == Vellum.rgbx(32,128,160,255)
        @test img_focused[round(Int,win.y+win.spec.titleHeight+sy+sh/2),round(Int,win.x+sx+sw-1)] == Vellum.rgbx(18,92,140,255)
        # Clicking Swatch opens popup visibly inside the desktop window; title click dismisses; atomic keyboard edits keep saturation intact.
        @test pointer!(d2,:down,win.x+sx+1,win.y+win.spec.titleHeight+sy+1)
        pointer!(d2,:up,win.x+sx+1,win.y+win.spec.titleHeight+sy+1)
        @test studio.picker_states[k_swatch].open
        img_popup = Vellum.rasterize(Vellum.snapshot(d2);target=:cpu)
        popup = VellumUI.picker_popup_layout(sx,sy,sw,sh,studio.size...,0,false)
        @test img_popup[round(Int,win.y+win.spec.titleHeight+popup[2]+popup[4]/2),
                        round(Int,win.x+popup[1]+popup[3]/2)] !=
              img_focused[round(Int,win.y+win.spec.titleHeight+popup[2]+popup[4]/2),
                          round(Int,win.x+popup[1]+popup[3]/2)]
        @test pointer!(d2,:down,win.x+sw/2,win.y+10) # title click dismisses popup
        pointer!(d2,:up,win.x+sw/2,win.y+10)
        @test !studio.picker_states[k_swatch].open
        @test pointer!(d2,:down,win.x+sx+1,win.y+win.spec.titleHeight+sy+1)
        @test studio.picker_states[k_swatch].open
        @test !pointer!(d2,:down,win.x+popup[1]+3,win.y+win.spec.titleHeight+popup[2]+3)
        @test !pointer!(d2,:move,win.x+popup[1]+5,win.y+win.spec.titleHeight+popup[2]+3)
        @test !pointer!(d2,:up,win.x+popup[1]+5,win.y+win.spec.titleHeight+popup[2]+3)
        @test studio.picker_states[k_swatch].open
        studio.picker_states[k_swatch].part = 10
        studio.picker_states[k_swatch].color = VellumUI.PickerColor(0.25,0.6,0.8,1.0)
        @test key!(studio,:right)
        @test studio.picker_states[k_swatch].color.s ≈ 0.61
        @test value(studio,k_red) != 32
    finally
        close(d2); close(studio)
    end
end

@testset "Native picker rounding and compact launcher" begin
    p = mount(ColorPicker(:compact;value=(0,100,0,128));size=(400,200),layout=BoxLayout(:compact=>(0.1,0.1,0.1,0.3)))
    try
        image = Vellum.rasterize(Vellum.snapshot(p);target=:cpu)
        x,y,w,h = bounds(p,:compact)
        @test image[floor(Int,y+h/2),floor(Int,x+w/2)] == Vellum.rgbx(0,100,0,255)
        @test pointer!(p,:down,x+1,y+1)
        popup = VellumUI.picker_popup_layout(x,y,w,h,p.size...,1,false)
        rx,ry,rw,rh = VellumUI.picker_part_rect(popup,3,1,false)
        pointer!(p,:down,rx+rw/2,ry+rh/2)
        @test pointer!(p,:move,rx+rw/2+1,ry+rh/2)
        pointer!(p,:up,rx+rw/2+1,ry+rh/2)
        @test picker_to_srgba(value(p,:compact))[1] == 1
        ax,ay,aw,ah = VellumUI.picker_part_rect(popup,6,1,false)
        pointer!(p,:down,ax+aw/2,ay+ah/2)
        @test pointer!(p,:move,ax+aw/2+1,ay+ah/2)
        pointer!(p,:up,ax+aw/2+1,ay+ah/2)
        @test picker_to_srgba(value(p,:compact))[4] == 129
        state = p.picker_states[:compact]
        state.part = 3
        @test VellumUI.picker_number_value!(p,p.widgets[p.rows[:compact]],42.5)
        @test picker_to_srgba(value(p,:compact))[1] == 43
        state.part = 6
        @test VellumUI.picker_number_value!(p,p.widgets[p.rows[:compact]],128.5)
        @test picker_to_srgba(value(p,:compact))[4] == 129
    finally
        close(p)
    end
end

@testset "Native picker state and resource lifetime" begin
    picker = RGBPicker(:gray;value=(128,128,128))
    p = mount(picker,ColorPicker(:other);size=(600,600))
    q = mount(ColorPicker(:isolated);size=(600,600))
    try
        key = viewkey(picker,:swatch)
        x,y,w,h = bounds(p,key)
        pointer!(p,:down,x+1,y+1)
        popup = VellumUI.picker_popup_layout(x,y,w,h,p.size...,0,false)
        hx,hy,hw,hh = VellumUI.picker_part_rect(popup,11,0,false)
        pointer!(p,:down,hx+hw*0.6,hy+hh/2)
        hue = p.picker_states[key].color.h
        @test hue ≈ 0.6
        @test key!(p,:escape)
        pointer!(p,:down,x+1,y+1)
        @test p.picker_states[key].color.h ≈ hue
        sx,sy,sw,sh = VellumUI.picker_part_rect(popup,1,0,false)
        pointer!(p,:down,sx+sw/2,sy+sh/2)
        @test p.picker_states[key].linear && p.picker_states[:other].linear
        @test !q.picker_states[:isolated].linear
        before = Vellum.snapshot(p)
        resources = length(before.resources)
        for fraction in 0.1:0.1:0.9
            pointer!(p,:down,hx+hw*fraction,hy+hh/2)
        end
        after = Vellum.snapshot(p)
        @test length(after.resources) <= resources
        @test Vellum.rasterize(before;target=:cpu) isa Vellum.Image
        state = p.picker_states[key]
        retained = copy(state.image_refs)
        state.color = VellumUI.picker_change(state.color,:hue,0.37)
        @test_throws ErrorException Vellum.transaction!(p.canvas) do edit
            VellumUI.replace_picker_overlay!(edit,p.picker_overlays[key],state,bounds(p,key),p.size,p.font,p.text_font,0)
            error("rollback")
        end
        @test state.image_refs == retained
        @test Vellum.snapshot(p) === after
        @test VellumUI.picker_redraw!(p,key)
        @test length(Vellum.snapshot(p).resources) <= resources
    finally
        close(p); close(q)
    end
end

@testset "Reusable component views" begin
    @test_throws ArgumentError RGBPicker(:invalid; value=(0,256,0))
    @test_throws ArgumentError RGBPicker(:invalid; value=(0.0,0,0))
    @test_throws ArgumentError NumberStepper(:invalid, -1:10)
    a = RGBPicker(:accent; value=(42,120,200))
    b = RGBPicker(:background; value=(1,2,3))
    n = NumberStepper(:quantity, 0:2; value=1, caption="Add")
    p = mount(a,b,n)
    q = mount(a)
    try
        @test value(p,viewkey(a,:swatch)) == "#2A78C8"
        @test value(p,viewkey(b,:swatch)) == "#010203"
        focus!(p,viewkey(a,:red)); key!(p,:end)
        @test value(p,viewkey(a,:red)) == 255
        @test value(p,viewkey(a,:swatch)) == "#FF78C8"
        @test value(p,viewkey(b,:swatch)) == "#010203"
        @test value(q,viewkey(a,:swatch)) == "#2A78C8"
        activate!(p,viewkey(n,:increment))
        @test value(p,viewkey(n,:field)) == 2
        activate!(p,viewkey(n,:increment))
        @test value(p,viewkey(n,:field)) == 2
        @test value(p,viewkey(n,:increment)) == 2
        set_enabled!(p,viewkey(n,:increment),false)
        @test !activate!(p,viewkey(n,:increment))
        @test value(p,viewkey(n,:increment)) == 2
    finally
        close(p); close(q)
    end
end

@testset "Nested component views" begin
    outer = View(:editor) do scope
        (RGBPicker(scope,:color;value=(7,8,9)),
         NumberStepper(scope,:count,1:3;value=2))
    end
    p = mount(outer)
    try
        @test value(p,viewkey(outer,:color,:swatch)) == "#070809"
        activate!(p,viewkey(outer,:count,:increment))
        @test value(p,viewkey(outer,:count,:field)) == 3
    finally
        close(p)
    end
end

@testset "Scoped view standalone export routing" begin
    picker = RGBPicker(:exported;value=(42,120,200))
    panel = mount(picker)
    channels=map(k->viewkey(picker,k),(:red,:green,:blue))
    workspace = mount(Page(:colors,"Colors",picker,ColorSwatch(:preview,channels)))
    # A caller may use the same Symbol explicitly without constructing a View.
    flat = mount(Slider(viewkey(picker,:red),0:255;value=42))
    checks = mount(View(:checks) do k
        CheckBox(k(:check),"Check")
    end)
    try
        mktempdir() do dir
            for (name,p) in (("flat-view",panel),("page-view",workspace))
                path = joinpath(dir,name*".html")
                Vellum.savehtml(path,p;target=:canvas)
                config = browser_payload(path)["config"]
                @test config["panelOnly"] === true
                specs = only(config["extraWindows"])["body"]["widgets"]
                swatch = only(filter(w -> w["key"] == String(viewkey(picker,:swatch)),specs))
                @test swatch["kind"] == "button" && swatch["picker"] == 1
                @test [specs[i+1]["key"] for i in swatch["channels"]] == collect(String.(channels))
                if p === workspace
                    @test only(filter(w -> w["key"] == "preview",specs))["kind"] == "swatch"
                end
            end
            path = joinpath(dir,"flat.html")
            Vellum.savehtml(path,flat;target=:canvas)
            @test haskey(browser_payload(path)["config"],"widgets")
            Vellum.savehtml(path,panel;target=:canvas,semantics=:dom)
            @test haskey(browser_payload(path)["config"],"widgets")
            @test_throws ArgumentError Vellum.savehtml(path,panel;semantics=:canvas)
            Vellum.savehtml(path,checks;target=:canvas)
            @test !haskey(browser_payload(path)["config"],"panelOnly")
        end
    finally
        close(panel); close(workspace); close(flat); close(checks)
    end
end
