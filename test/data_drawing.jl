"""Check data-driven drawing arithmetic, row order, labels, colors and the shared module interface."""
function test_data_drawing()
    font = FontData("Liberation Sans",read(fontfile))
    layer = drawing_layer(:items) do e,row,model
        x = max(1,row.pos*2+model.offset)
        rectangle!(e,x,2,min(6,row.width),4;fill=row.fill)
        draw_label!(e,row.label,x,23;size=14,fill=0xffffff)
    end
    view = DataDrawing("Test",(48,26),font,[layer])
    model = (offset=1,items=[(pos=0,width=6,fill=0xff0000,label="B8"),
                             (pos=4,width=9,fill=0x00ff00,label="")])
    image = rasterize(drawing(view,model))
    @test image[4,4] == rgbx(255,0,0,255)
    @test image[4,12] == rgbx(0,255,0,255)
    @test image[4,18].a == 0
    @test any(image[y,x].a>128 for x in 1:22,y in 10:24)
    @test isempty(drawing(view,(offset=1,items=[])).nodes)
    @test_throws ArgumentError draw_label!(layer,1,0,0)
    @test_throws ArgumentError savehtml("unused",view;target=:invalid,driver="")
    prog = Vellum.data_program(view)
    @test prog.layers == ["items"]
    @test "pos" in prog.fields && "label" in prog.fields
    @test wasm_export_names(prog.bytes) == Set(["render"])
    clipped_layer = drawing_layer(:items) do edit,row,_
        draw_label!(edit,"MMMMMM",6,21;size=16,max_width=row.width)
    end
    clipped_view = DataDrawing("Clipped label",(96,28),font,[clipped_layer])
    bounded = rasterize(drawing(clipped_view,(items=[(width=15,)],)))
    @test any(bounded[y,x].a > 0 for y in 1:28,x in 7:21)
    @test all(bounded[y,x].a == 0 for y in 1:28,x in 22:96)
    @test isempty(drawing(clipped_view,(items=[(width=0,)],)).nodes)
    @test_throws ModelError drawing(clipped_view,(items=[(width=-1,)],))
    @test_throws ModelError draw_label!(clipped_layer,"x",0,0;max_width=Inf)
    clipped_program = Vellum.data_program(clipped_view)
    @test "width" in clipped_program.fields
    @test wasm_export_names(clipped_program.bytes) == Set(["render"])
    alt = FontData("Hack",read(joinpath(@__DIR__,"..","packages","VellumUI","assets","Hack-Regular.ttf")))
    variants = drawing_layer(:items) do e,row,_
        draw_label!(e,"iiiiWWWW",2,22;size=16,fill=0xffffff,max_width=90,font_variant=row.variant)
    end
    variant_view = DataDrawing("Variants",(100,28),font,[variants];alternate_font=alt)
    normal = rasterize(drawing(variant_view,(items=[(variant=0,)],)))
    monospace = rasterize(drawing(variant_view,(items=[(variant=1,)],)))
    @test normal.data != monospace.data
    @test "variant" in Vellum.data_program(variant_view).fields
    @test_throws ArgumentError draw_label!(variants,"x",0,0;font_variant=1)
    shadow = Vellum.data_shadow(80.0,28.0,6.0,15.0,25.0)
    alpha(x,y) = shadow.data[4*((y-1)*shadow.width+x)]
    profile = [alpha(40,y) for y in 1:10]
    @test issorted(profile) && length(unique(profile)) >= 6
    @test alpha(40,15) == 25 && alpha(1,1) == 0
    @test_throws ArgumentError Vellum.data_shadow(Inf,28,6,15,25)
    shadows = drawing_layer(:items) do e,row,_
        Vellum.draw_shadow!(e,row.x,row.y,row.w,row.h,6,15,25)
    end
    shadow_view = DataDrawing("Shadow",(140,80),font,[shadows])
    frame = drawing(shadow_view,(items=[(x=20,y=15,w=80,h=28)],))
    @test any(r -> r.reference.kind === :image,frame.resources)
    @test wasm_export_names(Vellum.data_program(shadow_view).bytes) == Set(["render"])
    shapes = drawing_layer(:items) do e,row,_
        Vellum.draw_round!(e,row.x,row.y,row.w,row.h,row.radius,row.color,row.cx,row.cy,row.cw,row.ch,row.mode)
    end
    shape_view = DataDrawing("Clipped rounded geometry",(40,40),font,[shapes])
    round_row = (x=5,y=5,w=20,h=20,radius=5,color=0xffffff,cx=10,cy=0,cw=20,ch=40,mode=1)
    rounded = rasterize(drawing(shape_view,(items=[round_row],)))
    @test all(rounded[y,x].a == 0 for x in 1:10,y in 1:40)
    @test rounded[15,15].a > 0
    diagonal = merge(round_row,(x=5,y=5,w=20,h=20,radius=1,cx=0,mode=4))
    line_image = rasterize(drawing(shape_view,(items=[diagonal],)))
    @test line_image[15,15].a > 0 && line_image[8,8].a == 0
    frames = [drawing(view,model)]
    controls = [(label="Next",kind=:button,rect=(0,0,8,8),steps=1)]
    @test_throws ArgumentError InteractiveDrawing("timed",frames,controls,ones(Int,1,1),ones(Int,1,1);timers=[(-1,1)])
    actions = feedback_action(controls,0,:tick)
    @test_throws DimensionMismatch InteractiveDrawing("feedback",frames,controls,ones(Int,1,1),ones(Int,1,1);feedback=true)
    @test_throws ArgumentError feedback_action(controls,2,:hover)
    @test_throws ArgumentError feedback_action(controls,1,:unknown)
    app = InteractiveDrawing("feedback",frames,controls,ones(Int,1,actions),ones(Int,1,1);feedback=true)
    input = Vellum.GLHost.InputState()
    emptykeys = Set{Int}()
    input_at(x,held,keys=emptykeys;focused=true) = Vellum.GLHost.input_actions!(input,app,1,x,4,held,keys;focused)
    column(phase) = feedback_action(controls,1,phase)
    @test input_at(4,false) == [column(:hover)]
    @test input_at(4,true) == [column(:press)]
    @test isempty(input_at(4,true))
    @test input_at(16,true) == [feedback_action(controls,0,:idle)]
    @test isempty(input_at(16,false))
    @test input_at(4,true) == [column(:press)]
    @test input_at(4,false) == [column(:hover),1]
    @test input_at(16,false,Set([258])) == [column(:focus)]
    @test input_at(16,false,Set([32])) == [column(:press)]
    @test input_at(16,false) == [column(:focus),1]
    @test input_at(16,false;focused=false) == [feedback_action(controls,0,:idle)]
end
