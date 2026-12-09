# julia --project=public/playground tools/browser/portable_gallery_color_replay.jl [renderer ...]
using Base64, Test, Vellum, VellumUI
import HTTP, JSON
include("raw_cdp.jl")

function picker_ready(ws, path; width=1920, height=936, density=1)
    cdp(ws,"Emulation.setDeviceMetricsOverride",(;width,height,deviceScaleFactor=density,mobile=false))
    cdp(ws,"Emulation.setEmulatedMedia",(features=[(name="prefers-color-scheme",value="light")],))
    cdp(ws,"Page.navigate",(url="file://"*abspath(path),))
    ready=timedwait(()->try node(ws,"main[data-state=ready] canvas")!=0 catch; false end,30)
    if ready!=:ok
        main=node(ws,"main")
        status=main==0 ? "missing main element" : cdp(ws,"DOM.getAttributes",(nodeId=main,))["attributes"]
        error("Picker preview did not become ready at $path. Browser status $status")
    end
end

function picker_drag(ws,x,y,to_x=x,to_y=y)
    for (type,buttons,t) in (("mouseMoved",0,0.0),("mousePressed",1,0.0),
                             ("mouseMoved",1,0.5),("mouseMoved",1,1.0),("mouseReleased",0,1.0))
        cdp(ws,"Input.dispatchMouseEvent",(;type,buttons,button="left",x=x+t*(to_x-x),y=y+t*(to_y-y),clickCount=1))
    end
    timedwait(()->node(ws,"main[data-pending='0']")!=0,5)==:ok || error("Picker frame did not settle")
end

function picker_key(ws,key,code,virtual; modifiers=0,text="")
    event=(;key,code,windowsVirtualKeyCode=virtual,modifiers)
    cdp(ws,"Input.dispatchKeyEvent",(;event...,type="keyDown",text))
    cdp(ws,"Input.dispatchKeyEvent",(;event...,type="keyUp"))
    timedwait(()->node(ws,"main[data-pending='0']")!=0,5)==:ok || error("Picker key event did not settle")
end

function picker_capture(ws,x,y,width,height)
    clip=(;x,y,width,height,scale=1)
    result=cdp(ws,"Page.captureScreenshot",(format="png",clip=clip))
    return Vellum.decode_png(base64decode(result["data"]))
end

function picker_rgb(image,x,y)
    offset=4*((y-1)*image.width+x-1)
    return ntuple(i->Int(image.data[offset+i]),3)
end

function picker_point(rect,fx=0.5,fy=0.5)
    x,y,w,h=rect
    return (x+fx*w,y+fy*h)
end

function picker_canvas(ws)
    canvas=cdp(ws,"DOM.getBoxModel",(nodeId=node(ws,"canvas"),))["model"]["border"]
    return (;x=canvas[1],y=canvas[2],w=canvas[3]-canvas[1],h=canvas[6]-canvas[2])
end

picker_offset(rect,canvas)=(rect[1]+canvas.x,rect[2]+canvas.y,rect[3],rect[4])

function picker_sample(ws,rect,fx,fy)
    x,y=round.(Int,picker_point(rect,fx,fy))
    return picker_rgb(picker_capture(ws,x,y,1,1),1,1)
end

function picker_color_near(actual,expected; tolerance=6)
    return all(i->abs(actual[i]-expected[i])<=tolerance,1:3)
end

function picker_editor_value(ws,selector)
    input=node(ws,selector)
    input==0 && return ""
    ax=only(cdp(ws,"Accessibility.getPartialAXTree",(nodeId=input,fetchRelatives=false))["nodes"])
    return get(get(ax,"value",Dict{String,Any}()),"value","")
end

function picker_number(ws,rect,text;touch=false)
    if touch
        x,y=picker_point(rect)
        cdp(ws,"Input.dispatchTouchEvent",(type="touchStart",touchPoints=[(;x,y)]))
        cdp(ws,"Input.dispatchTouchEvent",(type="touchEnd",touchPoints=[]))
        editor="textarea[aria-label='Color channel'][inputmode=decimal]:focus"
        @test timedwait(()->node(ws,editor)!=0,5)==:ok
        picker_key(ws,"v","KeyV",86;modifiers=2)
        @test timedwait(()->picker_editor_value(ws,editor)==text,5)==:ok
    else
        picker_drag(ws,picker_point(rect)...)
        for digit in text
            code,virtual=digit=='.' ? ("Period",190) : ("Digit"*digit,Int(digit))
            picker_key(ws,string(digit),code,virtual;text=string(digit))
        end
    end
    picker_key(ws,"Enter","Enter",13)
end

function replay_color_controls(ws; preview, sv, hue, alpha=nothing)
    # At gamma V=3/4 and linear S=1/2 the weaker green components encode
    # as about 140 in sRGB bytes.
    picker_drag(ws,picker_point(hue,1/3)...)
    picker_drag(ws,picker_point(sv,1/4,3/4)...,picker_point(sv,1/2,1/4)...)
    opaque()=picker_sample(ws,preview,0.75,0.5)
    @test picker_color_near(opaque(),(140,191,140))

    if !isnothing(alpha)
        picker_drag(ws,picker_point(alpha,0.20)...)
        transparent=picker_sample(ws,preview,0.25,0.5)
        @test !picker_color_near(transparent,opaque();tolerance=20)
        @test picker_color_near(opaque(),(140,191,140))
    end

    # An out-of-bounds drag clamps saturation. Hue edits while the preview
    # is gray become visible as soon as saturation increases again.
    x,y,_,h=sv
    picker_drag(ws,picker_point(sv,0.1,0.25)...,x-4,y+h/4)
    @test picker_color_near(opaque(),(191,191,191))
    picker_drag(ws,picker_point(hue,2/3)...)
    @test picker_color_near(opaque(),(191,191,191))
    picker_drag(ws,picker_point(sv,0.9,0.2)...)
    r,g,b=opaque()
    @test b>190 && b>r+90 && b>g+90
end

function with_picker_browser(f)
    mktempdir() do dir
        browser=get(ENV,"VELLUM_BROWSER","google-chrome")
        profile=joinpath(dir,"profile")
        process=run(pipeline(`$browser --headless --no-sandbox --disable-dev-shm-usage --remote-debugging-port=0 --user-data-dir=$profile --use-angle=swiftshader --use-vulkan=swiftshader --enable-features=Vulkan --enable-unsafe-webgpu --enable-unsafe-swiftshader about:blank`;stderr=devnull);wait=false)
        try
            port_file=joinpath(profile,"DevToolsActivePort")
            timedwait(()->isfile(port_file),15)==:ok || error("Browser failed to start")
            port=parse(Int,first(readlines(port_file)))
            tabs=JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
            HTTP.WebSockets.open(only(filter(t->t["type"]=="page",tabs))["webSocketDebuggerUrl"]) do ws
                cdp(ws,"Page.enable")
                cdp(ws,"DOM.enable")
                f(ws,dir)
            end
        finally
            process_running(process) && kill(process)
            wait(process)
        end
    end
end

function replay_gallery_picker(ws,dir,target)
    path=VellumUI.save_desktop(joinpath(dir,"gallery-$target.html");target)
    picker_ready(ws,path)
    canvas=picker_canvas(ws)
    anchor=(843.0,418.0,40.0,20.0)
    button=picker_offset(anchor,canvas)
    panel=VellumUI.picker_popup_layout(anchor...,canvas.w,canvas.h,2,false)
    part(i)=picker_offset(VellumUI.picker_part_rect(panel,i,2,false),canvas)
    preview,sv,hue,alpha=part(7),part(10),part(11),part(12)
    rainbow()=picker_sample(ws,hue,1/3,0.35)
    opened()=picker_color_near(rainbow(),(0,255,0);tolerance=35)
    editor="textarea[aria-label='Gallery text']:focus"
    picker_drag(ws,canvas.x+865,canvas.y+164)
    original_text=picker_editor_value(ws,editor)
    picker_key(ws,"a","KeyA",65;modifiers=2)
    cdp(ws,"Input.insertText",(text="0.2",))
    picker_key(ws,"a","KeyA",65;modifiers=2)
    picker_key(ws,"c","KeyC",67;modifiers=2)
    cdp(ws,"Input.insertText",(text=original_text,))
    @test !opened()
    picker_drag(ws,picker_point(button)...)
    @test opened()
    replay_color_controls(ws;preview,sv,hue,alpha)

    # Additive mode removes the alpha strip, and Normal restores it.
    alpha_before=picker_sample(ws,alpha,0.87,0.4)
    picker_drag(ws,picker_point(part(9))...)
    @test picker_sample(ws,alpha,0.87,0.4)!=alpha_before
    picker_drag(ws,picker_point(part(8))...)
    @test picker_color_near(picker_sample(ws,alpha,0.87,0.4),alpha_before)

    red,space=part(3),part(1)
    picker_number(ws,red,"128")
    @test picker_color_near(picker_sample(ws,preview,0.75,0.5),(128,70,204);tolerance=3)
    rx,ry=picker_point(red)
    picker_drag(ws,rx,ry,rx+20,ry)
    @test picker_color_near(picker_sample(ws,preview,0.75,0.5),(138,70,204);tolerance=3)
    left_before=picker_sample(ws,preview,0.25,0.5)
    picker_number(ws,part(6),"127")
    @test picker_sample(ws,preview,0.25,0.5)!=left_before
    @test picker_color_near(picker_sample(ws,preview,0.75,0.5),(138,70,204);tolerance=3)
    picker_drag(ws,picker_point(space)...)
    picker_number(ws,red,"0.5")
    @test picker_color_near(picker_sample(ws,preview,0.75,0.5),(188,70,204);tolerance=3)
    picker_drag(ws,rx,ry,rx+20,ry)
    selected=picker_sample(ws,preview,0.75,0.5)
    @test picker_color_near(selected,(197,70,204);tolerance=3)
    picker_number(ws,part(6),"0.2";touch=true)
    @test picker_color_near(picker_sample(ws,preview,0.75,0.5),selected;tolerance=3)

    picker_key(ws,"Escape","Escape",27)
    @test timedwait(()->!opened(),5)==:ok
    @test picker_color_near(picker_sample(ws,button,0.85,0.5),selected)
    picker_drag(ws,picker_point(button)...)
    @test timedwait(opened,5)==:ok
    @test picker_sample(ws,preview,0.75,0.5)==selected
    if target==:canvas && haskey(ENV,"VELLUM_PICKER_SCREENSHOT")
        report=abspath(ENV["VELLUM_PICKER_SCREENSHOT"])
        mkpath(dirname(report))
        clip=(x=canvas.x+695,y=canvas.y+61,
              width=ceil(Int,panel[1]+panel[3]-695)+28,
              height=ceil(Int,panel[2]+panel[4]-61)+14,scale=1)
        shot=cdp(ws,"Page.captureScreenshot",(format="png",clip=clip))
        write(report,base64decode(shot["data"]))
    end
    picker_drag(ws,picker_point(part(2))...)
    picker_drag(ws,canvas.x+800,canvas.y+425)
    @test !opened()

    # Paste the copied channels into an independent field through the platform.
    picker_drag(ws,canvas.x+865,canvas.y+164)
    @test timedwait(()->node(ws,editor)!=0,5)==:ok
    pasted_channels()=picker_editor_value(ws,editor)
    initial_text=pasted_channels()
    picker_key(ws,"a","KeyA",65;modifiers=2)
    picker_key(ws,"v","KeyV",86;modifiers=2)
    timedwait(()->pasted_channels()!=initial_text,5)
    channels=pasted_channels()
    @test occursin(r"^0\.560, 0\.0\d{2}, 0\.60\d, 0\.200$",channels)
end

function replay_standalone_picker(ws,dir,target,picker,policy,rows)
    panel=mount(picker;size=(650,650))
    try
        path=Vellum.savehtml(joinpath(dir,"standalone-$target-$policy.html"),panel;target)
        picker_ready(ws,path;width=700,height=690)
        canvas=picker_canvas(ws)
        # The swatch is the final automatic row, at a pitch of 54 pixels.
        anchor=(8.0,8.0+(rows-1)*54,634.0,49.0)
        button=picker_offset(anchor,canvas)
        popup=VellumUI.picker_popup_layout(anchor...,650.0,650.0,policy,false)
        part(i)=picker_offset(VellumUI.picker_part_rect(popup,i,policy,false),canvas)
        swatch()=picker_sample(ws,button,policy==0 ? 0.1 : 0.75,0.5)
        @test picker_color_near(swatch(),(42,120,200))
        picker_drag(ws,picker_point(button,0.1)...)
        alpha=policy==0 ? nothing : part(12)
        replay_color_controls(ws;preview=part(7),sv=part(10),hue=part(11),alpha)
        @test picker_color_near(swatch(),(70,70,204))
        picker_key(ws,"Escape","Escape",27)
        @test picker_color_near(swatch(),(70,70,204))
    finally
        close(panel)
    end
end

function replay_independent_pickers(ws,dir,target)
    first=ColorPicker(:first;value=(255,0,0),alpha=:opaque)
    second=ColorPicker(:second;value=(255,255,0),alpha=:opaque)
    panel=mount(first,second;size=(650,650))
    try
        path=Vellum.savehtml(joinpath(dir,"independent-$target.html"),panel;target)
        picker_ready(ws,path;width=700,height=690)
        canvas=picker_canvas(ws)
        anchor(row)=(8.0,8.0+(row-1)*54,634.0,49.0)
        button(row)=picker_offset(anchor(row),canvas)
        function control(row,i)
            popup=VellumUI.picker_popup_layout(anchor(row)...,650.0,650.0,0,false)
            return picker_offset(VellumUI.picker_part_rect(popup,i,0,false),canvas)
        end
        swatch(row)=picker_sample(ws,button(row),0.75,0.5)
        picker_drag(ws,picker_point(button(1))...)
        sv=control(1,10)
        x,y,_,h=sv
        picker_drag(ws,picker_point(sv,0.1,0.25)...,x-4,y+h/4)
        picker_drag(ws,picker_point(control(1,11),2/3)...)
        @test picker_color_near(swatch(1),(191,191,191))
        @test picker_color_near(swatch(2),(255,255,0))
        picker_drag(ws,picker_point(button(2))...)
        picker_drag(ws,picker_point(control(2,11),1/3)...)
        @test picker_color_near(swatch(1),(191,191,191))
        @test picker_color_near(swatch(2),(0,255,0))
        picker_drag(ws,picker_point(button(1))...)
        picker_drag(ws,picker_point(sv,0.9,0.2)...)
        @test picker_color_near(swatch(1),(70,70,204))
        @test picker_color_near(swatch(2),(0,255,0))
    finally
        close(panel)
    end
end

function replay_picker_reference(ws,dir)
    picker=ColorPicker(:orange;value=(255,100,0,255),alpha=:additive)
    box=(0.16,0.08,40/634,20/634)
    panel=mount(picker;size=(650,650),layout=BoxLayout(:orange=>box))
    try
        path=Vellum.savehtml(joinpath(dir,"orange-reference.html"),panel;target=:canvas)
        picker_ready(ws,path;width=720,height=710,density=2)
        canvas=picker_canvas(ws)
        anchor=(8+634box[1],8+634box[2],634box[3],634box[4])
        picker_drag(ws,picker_point(picker_offset(anchor,canvas))...)
        popup=VellumUI.picker_popup_layout(anchor...,650.0,650.0,2,false)
        x,y,w,h=picker_offset(popup,canvas)
        part(i)=picker_offset(VellumUI.picker_part_rect(popup,i,2,false),canvas)
        preview,sv,hue,alpha=part(7),part(10),part(11),part(12)

        @test w≈289 atol=2
        @test h≈403 atol=5
        @test preview[1]-x≈7 atol=1
        @test preview[2]-y≈30 atol=2
        @test sv[2]-y≈76 atol=2
        @test sv[3]≈275 atol=1
        @test sv[4]≈275 atol=1
        @test hue[2]-y≈354 atol=2
        @test alpha[2]-y≈377 atol=2

        orange=(255,100,0)
        @test picker_color_near(picker_sample(ws,preview,0.65,0.5),orange;tolerance=3)
        @test minimum(picker_sample(ws,sv,0.02,0.03))>235
        @test maximum(picker_sample(ws,sv,0.2,0.97))<15
        r,g,b=picker_sample(ws,sv,0.88,0.12)
        @test r>210 && g>80 && g>b+15
        @test picker_color_near(picker_sample(ws,hue,1/3,0.35),(0,255,0);tolerance=28)
        mx,my=sv[1]+sv[3],sv[2]
        @test picker_color_near(picker_sample(ws,(mx+15,my+1,1,1),0,0),orange;tolerance=4)
        @test !picker_color_near(picker_sample(ws,(mx+19,my-19,1,1),0,0),orange;tolerance=30)

        if haskey(ENV,"VELLUM_PICKER_REFERENCE_SCREENSHOT")
            report=abspath(ENV["VELLUM_PICKER_REFERENCE_SCREENSHOT"])
            mkpath(dirname(report))
            renderer=node(ws,"select[aria-label=Renderer]")
            cdp(ws,"DOM.focus",(nodeId=renderer,))
            timedwait(()->node(ws,"main[data-pending='0']")!=0,5)
            clip=(x=floor(Int,x)-14,y=ceil(Int,y),
                  width=ceil(Int,w)+44,height=ceil(Int,h)+20,scale=1)
            shot=cdp(ws,"Page.captureScreenshot",(format="png",clip=clip))
            write(report,base64decode(shot["data"]))
        end
    finally
        close(panel)
    end
end

@testset "Color picker browser replay" begin
    with_picker_browser() do ws,dir
        for target in (isempty(ARGS) ? (:canvas,) : Tuple(Symbol.(ARGS)))
            @testset "Widget Gallery picker on $target" begin
                replay_gallery_picker(ws,dir,target)
            end
            @testset "Standalone RGB picker on $target" begin
                replay_standalone_picker(ws,dir,target,RGBPicker(:accent;value=(42,120,200)),0,4)
            end
            @testset "Standalone RGBA picker on $target" begin
                replay_standalone_picker(ws,dir,target,ColorPicker(:ink;value=(42,120,200,255),alpha=:blend),1,1)
            end
            @testset "Independent pickers on $target" begin
                replay_independent_pickers(ws,dir,target)
            end
            if target==:canvas
                @testset "Orange picker reference at 2×" begin
                    replay_picker_reference(ws,dir)
                end
            end
        end
    end
end
