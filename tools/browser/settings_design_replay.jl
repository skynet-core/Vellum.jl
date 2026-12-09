# Run against the normal desktop export on Canvas, WebGL2 and WebGPU.
# Pass --consumer to check mounted-panel exports only.
# Set VELLUM_DESIGN_CAPTURES to a directory to keep the Chromium screenshots.
include("window_chrome_wasm_replay.jl")

design_rect(rect) = Tuple(round(Int, rect[key]) for key in ("x","y","w","h"))

function design_capture(ws, name, x, y, width, height)
    haskey(ENV,"VELLUM_DESIGN_CAPTURES") || return
    clip=(;x,y,width,height,scale=1)
    bytes=base64decode(cdp(ws,"Page.captureScreenshot",(format="png",clip))["data"])
    directory=mkpath(ENV["VELLUM_DESIGN_CAPTURES"])
    write(joinpath(directory,name*".png"),bytes)
end

function design_frames(ws)
    attrs=cdp(ws,"DOM.getAttributes",(nodeId=node(ws,"main"),))["attributes"]
    return parse(Int,attrs[findfirst(==("data-frames"),attrs)+1])
end

rgb_distance(a,b)=abs(Int(a.r)-Int(b.r))+abs(Int(a.g)-Int(b.g))+abs(Int(a.b)-Int(b.b))

function replay_widget_design(ws,path)
    cdp(ws,"Emulation.setEmulatedMedia",(features=[(name="prefers-color-scheme",value="light")],))
    url=startswith(path,"http://") ? path : "file://"*abspath(path)
    cdp(ws,"Page.navigate",(;url))
    @test timedwait(()->try node(ws,"main[data-state=ready][data-frames]:not([data-frames='0'])")!=0 catch; false end,30)==:ok

    property(id)=wasm_property(ws,id)
    gallery_id=Int(only(window_values(ws,"gallery",["interactionId"])))
    settings_id=Int(only(window_values(ws,"settings",["interactionId"])))
    gallery_box(kind,id)=wasm_input_bounds(ws,gallery_id,kind,id)
    function click_box(kind,id;fraction=0.5)
        left,top,width,height=design_rect(gallery_box(kind,id))
        pointer(ws,left+fraction*width,top+height/2)
    end
    function settings(id)
        point=control_point(ws,id)
        frames=design_frames(ws)
        pointer(ws,point...)
        @test timedwait(()->design_frames(ws)>frames && node(ws,"main[data-pending='0']")!=0,8)==:ok
    end

    settings(10) # Keep color scheme explicit throughout the replay.
    @test wasm_input_bounds(ws,settings_id,14,149)["h"]>=20
    originals=property.((4,6,9))
    click_box(8,2)
    click_box(9,4;fraction=0.8)
    click_box(8,7)
    changed=property.((4,6,9))
    @test changed[1]!=originals[1]
    @test changed[2]!=originals[2]
    @test changed[3]==originals[3]+1

    button=design_rect(gallery_box(8,7))
    button_x,button_y,button_w,button_h=button
    gx,gy,gw,gh=Int.(window_values(ws,"gallery",["x","y","w","h"]))
    sx,sy,sw,sh=Int.(window_values(ws,"settings",["x","y","w","h"]))
    gallery()=shot(ws,gx+8,gy+38,gw-16,gh-52)
    button_image()=shot(ws,button_x-4,button_y-2,button_w+8,button_h+4)
    name=splitext(basename(path))[1]
    function save_crops(suffix)
        design_capture(ws,name*"-"*suffix*"-gallery",gx-9,gy-9,gw+18,gh+18)
        design_capture(ws,name*"-"*suffix*"-settings",sx-9,sy-9,sw+18,sh+18)
    end

    # Move focus out of the Gallery for both captures so focus art cannot
    # account for the appearance change.
    settings(10)
    classic=gallery()
    classic_button=button_image()
    classic_design=property(249)
    save_crops("classic-light")
    settings(149)
    glass=gallery()
    glass_button=button_image()
    glass_design=property(249)
    save_crops("glass-light")
    @test glass_design!=classic_design
    @test changed==property.((4,6,9))
    @test button==design_rect(gallery_box(8,7))
    @test count(i->classic.data[i]!=glass.data[i],eachindex(glass.data))>1000

    # A transparent rounded corner exposes the same row background as the
    # neighboring pixel outside the button. Sample away from the caption.
    corner_gap(image)=rgb_distance(image[5,7],image[5,3])
    @test corner_gap(glass_button)<corner_gap(classic_button)
    bevel(image)=maximum(rgb_distance(image[row,button_w÷2],image[8,button_w÷2]) for row in 4:7)
    @test bevel(glass_button)>bevel(classic_button)

    settings(9)
    @test property(249)==glass_design
    dark_glass=gallery()
    @test dark_glass.data!=glass.data
    save_crops("glass-dark")
    settings(149)
    @test property(249)==classic_design
    @test gallery().data!=dark_glass.data
    settings(149)
    @test gallery().data==dark_glass.data
    settings(10)
    @test gallery().data==glass.data
    settings(149)
    @test gallery().data==classic.data
    @test changed==property.((4,6,9))
    @test (gx,gy,gw,gh)==Tuple(window_values(ws,"gallery",["x","y","w","h"]))

    frames=design_frames(ws)
    sleep(.35)
    @test frames==design_frames(ws)

    if property(46)=="canvas"
        function scroll_settings(deltaY)
            cdp(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=sx+sw/2,y=sy+sh/2,deltaX=0,deltaY))
            sleep(.4)
        end
        settings(149)
        scroll_settings(1000)
        property(55) || settings(5)
        scroll_settings(1000)
        for (action,target) in ((18,"webgl2"),(19,"webgpu"),(17,"canvas"))
            settings(action)
            @test timedwait(()->property(46)==target && node(ws,"main[data-pending='0']")!=0,20)==:ok
            @test property(249)==glass_design
            @test property.((4,6,9))==changed
            @test corner_gap(button_image())<corner_gap(classic_button)
        end
        scroll_settings(-1000)

        # Keep About behind the Gallery and compare the same overlapping
        # windows in both materials.
        pointer(ws,gx+130,gy+15;dx=470-gx,dy=52-gy)
        moved_x,moved_y=window_values(ws,"gallery",["x","y"])
        @test (moved_x,moved_y)==(470,52)
        overlap=(320,44,520,620)
        glass_overlap=shot(ws,overlap...)
        design_capture(ws,name*"-glass-overlap",overlap...)
        settings(149)
        classic_overlap=shot(ws,overlap...)
        design_capture(ws,name*"-classic-overlap",overlap...)
        @test classic_overlap.data!=glass_overlap.data
        # Between the Gallery's row label and value, the background is flat
        # unless lettering from About shows through the foreground surface.
        function background_letters(image)
            maximum(51:66) do y
                low,high=extrema(x->Int(image[y,x].r),195:228)
                high-low
            end
        end
        @test background_letters(glass_overlap)>background_letters(classic_overlap)+8
        @test (moved_x,moved_y)==Tuple(window_values(ws,"gallery",["x","y"]))
    end

    settings(149)
    click_box(8,7)
    @test property(9)==changed[3]+1
end

struct InsetControlDesign <: AbstractDesign end
VellumUI.surface_recipe(::InsetControlDesign, role::Symbol) =
    role===:control ? (radius=0.0,inset=6.0,highlight=0.0,fill_opacity=1.0) :
    surface_recipe(ClassicDesign(),role)

function run_consumer_design_replays(targets)
    size=(300,200)
    layout=BoxLayout(:apply=>(0.05,0.05,0.40,0.24), :level=>(0.05,0.4,0.90,0.22),
                     :summary=>(0.05,0.75,0.90,0.20))
    panel=mount(Button(:apply,"Apply"),Slider(:level,0:100;value=25),
                Label(:summary,(:apply,:level),(count::Int,level::Int)->string(count," ",level));size,layout)
    mktempdir() do dir
        try
            classic=[Vellum.savehtml(joinpath(dir,"classic-$target.html"),panel;target)
                     for target in targets]
            @test design!(panel,InsetControlDesign())
            custom=[Vellum.savehtml(joinpath(dir,"inset-$target.html"),panel;target)
                    for target in targets]
            fixture=Dict(zip(custom,classic))
            function replay_consumer(ws,path)
                cdp(ws,"Emulation.setDeviceMetricsOverride",(width=500,height=320,deviceScaleFactor=1,mobile=false))
                function load(file)
                    cdp(ws,"Page.navigate",(url="file://"*file,))
                    @test timedwait(()->try node(ws,"main[data-state=ready] canvas")!=0 catch; false end,30)==:ok
                    edges=cdp(ws,"DOM.getBoxModel",(nodeId=node(ws,"canvas"),))["model"]["border"]
                    return round.(Int,(edges[1],edges[2],edges[3]-edges[1],edges[6]-edges[2]))
                end
                function control_box(canvas,key)
                    canvas_x,canvas_y,canvas_w,canvas_h=canvas
                    left,top,width,height=layout.boxes[key]
                    content_w,content_h=canvas_w-16,canvas_h-16
                    return round.(Int,(canvas_x+8+left*content_w,canvas_y+8+top*content_h,width*content_w,height*content_h))
                end
                crop(canvas,key)=shot(ws,control_box(canvas,key)...)
                classic_origin=load(fixture[path])
                name=splitext(basename(path))[1]
                design_capture(ws,name*"-before",classic_origin...)
                original=crop(classic_origin,:apply)
                classic_background=shot(ws,classic_origin[1]+10,classic_origin[2]+10,3,3)
                origin=load(path)
                design_capture(ws,name*"-after",origin...)
                inset=crop(origin,:apply)
                @test original.data!=inset.data
                @test rgb_distance(inset[12,3],inset[12,8]) >
                    rgb_distance(original[12,3],original[12,8])
                @test shot(ws,origin[1]+10,origin[2]+10,3,3).data==classic_background.data

                # Click through the original hit bounds and confirm the dependent
                # label updates while the button keeps its configured material.
                before=crop(origin,:summary)
                x,y,w,h=control_box(origin,:apply)
                pointer(ws,x+w/2,y+h/2)
                design_capture(ws,name*"-clicked",origin...)
                clicked=crop(origin,:summary)
                @test clicked.data!=before.data
                x,y,w,h=control_box(origin,:level)
                pointer(ws,x+0.8w,y+h/2)
                @test crop(origin,:summary).data!=clicked.data
                @test crop(origin,:apply).data==inset.data
            end
            run_replays(custom;check=replay_consumer)
        finally
            close(panel)
        end
    end
end

if abspath(PROGRAM_FILE)==@__FILE__
    targets=(:canvas,:webgl2,:webgpu)
    if !isempty(ARGS) && first(ARGS)=="--consumer"
        run_consumer_design_replays(length(ARGS)==1 ? targets : Tuple(Symbol.(ARGS[2:end])))
    else
        run_replays(ARGS;check=replay_widget_design)
        isempty(ARGS) && run_consumer_design_replays(targets)
    end
end
