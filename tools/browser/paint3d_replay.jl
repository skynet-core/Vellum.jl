# Stock Chromium replay. Run from the checkout with
# julia --project=public/playground tools/browser/paint3d_replay.jl [--fresh] [renderer ...].
# Pass --fresh to test the normal export directly instead of the bundled CLI previews.
using Base64, Test, Vellum, VellumUI
import HTTP, JSON
include("raw_cdp.jl")
include(joinpath(pkgdir(VellumUI),"src","fractal_clock_kernel.jl"))
include(joinpath(pkgdir(VellumUI),"src","paint_geometry_kernel.jl"))

function visible(ws,selector)
    # Navigation can replace the document between the two DOM commands.
    return try
        node(ws,selector)!=0
    catch err
        occursin("Could not find node with given id",sprint(showerror,err)) || rethrow()
        false
    end
end

function rect(ws,key)
    id=node(ws,"[data-key=$key]:not([hidden])")
    id==0 && error("Missing visible control $key")
    q=cdp(ws,"DOM.getBoxModel",(nodeId=id,))["model"]["border"]
    return (;x=q[1],y=q[2],w=q[3]-q[1],h=q[6]-q[2])
end
function drag(ws,x,y,dx=0,dy=0; modifiers=0)
    for (type,buttons,fraction) in (("mouseMoved",0,0),("mousePressed",1,0),
                                    ("mouseMoved",1,0.5),("mouseMoved",1,1),("mouseReleased",0,1))
        cdp(ws,"Input.dispatchMouseEvent",(;type,buttons,modifiers,button="left",
            x=x+dx*fraction,y=y+dy*fraction,clickCount=1))
    end
    @test timedwait(()->node(ws,"main[data-pending='0']")!=0,5)==:ok
end
function wheel(ws,x,y,delta)
    cdp(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=x,y=y,deltaX=0,deltaY=delta))
    @test timedwait(()->node(ws,"main[data-pending='0']")!=0,5)==:ok
end
function paint_key(ws,letter;modifiers=0)
    code=uppercase(letter)
    key=(modifiers&8)==0 ? letter : code
    for type in ("keyDown","keyUp")
        cdp(ws,"Input.dispatchKeyEvent",(;type,key,code="Key"*code,modifiers,
            windowsVirtualKeyCode=Int(only(code))))
    end
    @test timedwait(()->node(ws,"main[data-pending='0']")!=0,5)==:ok
end
function click(ws,key)
    r=rect(ws,key)
    drag(ws,r.x+r.w/2,r.y+r.h/2)
end
function capture(ws,r)
    # Leave a small margin to avoid compositor rounding on fractional boxes.
    clip=(x=ceil(Int,r.x)+1,y=ceil(Int,r.y)+1,
          width=floor(Int,r.w)-4,height=floor(Int,r.h)-4,scale=1)
    result=cdp(ws,"Page.captureScreenshot",(format="png",clip=clip))
    return Vellum.decode_png(base64decode(result["data"]))
end
same_image(a,b)=a.width==b.width && a.height==b.height && a.data==b.data

function ink(image,channel)
    positions=Set{Tuple{Int,Int}}()
    for i in 1:image.width*image.height
        r=Int(image.data[4i-3])
        g=Int(image.data[4i-2])
        b=Int(image.data[4i-1])
        match=channel==:green ? g>r+35 && g>b+16 : r>g+35 && r>b+35
        match && push!(positions,(mod1(i,image.width),cld(i,image.width)))
    end
    return positions
end
function ink_bounds(pixels)
    xmin,xmax=extrema(first,pixels)
    ymin,ymax=extrema(last,pixels)
    return (; center=((xmin+xmax)/2,(ymin+ymax)/2), width=xmax-xmin)
end
function rgb(image,x,y)
    i=4*((y-1)*image.width+x-1)
    return (image.data[i+1],image.data[i+2],image.data[i+3])
end

"""Project the reference pointer path after the browser's orbit and anchored zoom."""
function tilted_path(points,canvas,cx,cy)
    G=PaintGeometryKernel
    memory=zeros(UInt8,G.WORKSPACE_SIZE)
    bounds=Float32.((canvas.x,canvas.y,canvas.w,canvas.h))
    GC.@preserve memory begin
        p=pointer(memory)
        G.paint_render(p,bounds...)
        world=[G.unproject(p,Float32(x),Float32(y)) for (x,y) in points]
        G.paint_set(p,Int32(0),1.0)
        G.paint_pointer(p,Int32(0),Float32(cx),Float32(cy))
        G.paint_pointer(p,Int32(2),Float32(cx+64),Float32(cy+32))
        G.paint_wheel(p,-180.0,Float32(cx),Float32(cy))
        yaw,pitch,zoom,ox,oy,oz=[G.K.f32(p,field) for field in (G.YAW,G.PITCH,G.ZOOM,G.CENTERX,G.CENTERY,G.CENTERZ)]
        return map(world) do (x,y,z)
            px,py,depth=G.camera_point(x-ox,y-oy,z-oz,G.K.sine(yaw),G.K.cosine(yaw),G.K.sine(pitch),G.K.cosine(pitch))
            G.screen_point(px*zoom,py*zoom,depth,bounds...)
        end
    end
end

"""Check coverage inside and outside a thick stroke drawn with rounded pointer coordinates."""
function check_wide_stroke(ws,canvas,toolbar_y)
    track_left=canvas.x+190+51
    track_width=canvas.w-190-34-100
    set_width(w)=drag(ws,track_left+track_width*(w-0.5)/29.5,toolbar_y)
    set_width(17)
    radius=116
    cx=round(Int,canvas.x+canvas.w/2)
    cy=round(Int,canvas.y+canvas.h/2)
    screenshot()=Vellum.decode_png(base64decode(cdp(ws,"Page.captureScreenshot",(format="png",))["data"]))
    brush=rgb(screenshot(),round(Int,canvas.x+canvas.w-14)+1,round(Int,toolbar_y)+1)
    function covered(image,x,y,tolerance=16)
        pixel=rgb(image,x+1,y+1)
        return maximum(abs(Int(pixel[i])-Int(brush[i])) for i in 1:3)<=tolerance
    end
    points=[(cx+round(Int,radius*cosd(angle)),cy+round(Int,radius*sind(angle))) for angle in 0:1.5:360]
    function draw_and_check_ring()
        for (step,(x,y)) in enumerate(points)
            cdp(ws,"Input.dispatchMouseEvent",(type=step==1 ? "mousePressed" : "mouseMoved",
                x,y,buttons=1,button="left",clickCount=1))
        end
        cdp(ws,"Input.dispatchMouseEvent",(type="mouseReleased",x=cx+radius,y=cy,
            buttons=0,button="left",clickCount=1))
        @test timedwait(()->visible(ws,"main[data-pending='0']"),5)==:ok
        image=screenshot()
        # Leave space for rounded pointer positions and antialiasing at the edge.
        for (lo,hi,inside) in ((0,6,true),(11,14,false))
            samples=0
            matching=0
            for y in cy-radius-hi:cy+radius+hi, x in cx-radius-hi:cx+radius+hi
                offset=abs(hypot(x+0.5-cx,y+0.5-cy)-radius)
                lo<=offset<=hi || continue
                samples+=1
                matching+=covered(image,x,y)==inside
            end
            @test matching/samples>=0.995
        end
        return image
    end
    face_on=draw_and_check_ring()
    # Orbit and zoom the existing mark, then probe its projected interior.
    mode()=drag(ws,canvas.x+55,toolbar_y)
    mode()
    drag(ws,cx,cy,64,32)
    wheel(ws,cx,cy,-180)
    tilted=screenshot()
    @test !same_image(face_on,tilted)
    projected=tilted_path(points,canvas,cx,cy)
    # Sample a four-pixel disk at each projected point. The radius leaves a
    # margin inside the 17-pixel brush even after pixel rounding and smoothing.
    # Skip the first/last points where the two round caps meet.
    interior=Set{Tuple{Int,Int}}()
    for (px,py) in projected[4:end-3], dy in -4:4, dx in -4:4
        dx^2+dy^2<=16 && push!(interior,(floor(Int,px)+dx,floor(Int,py)+dy))
    end
    @test length(interior)>3000
    @test count(p->covered(tilted,p...),interior)/length(interior)>=0.99
    @test all(p->covered(tilted,p...,42),interior)
    # A new stroke must still follow the cursor on the rotated, zoomed camera plane.
    mode()
    paint_key(ws,"z";modifiers=2)
    draw_and_check_ring()
    paint_key(ws,"z";modifiers=2)
    mode()
    wheel(ws,cx,cy,180)
    drag(ws,cx+64,cy+32,-64,-32)
    mode()
    set_width(2)
end

function canvas_bounds(ws,width)
    screenshot=cdp(ws,"Page.captureScreenshot",(format="png",))["data"]
    image=Vellum.decode_png(base64decode(screenshot))
    # The center of the lower part samples the reserved drawing background.
    x=round(Int,image.width*0.65)
    y=round(Int,image.height*0.9)
    color=rgb(image,x,y)
    left=findfirst(i->rgb(image,i,y)==color,1:image.width)
    right=findlast(i->rgb(image,i,y)==color,1:image.width)
    # The brush popup can cover most of the right side on a narrow viewport.
    x=left+cld(right-left,8)
    top=findfirst(i->all(xx->rgb(image,xx,i)==color,x-10:x+10),1:y)
    bottom=findlast(i->rgb(image,x,i)==color,y:image.height)+y-1
    ratio=image.width/width
    return (;x=(left-1)/ratio,y=(top-1)/ratio,w=(right-left+1)/ratio,h=(bottom-top+1)/ratio)
end

function attrs(ws,selector)
    id=node(ws,selector)
    id==0 && return Dict{String,String}()
    fields=cdp(ws,"DOM.getAttributes",(nodeId=id,))["attributes"]
    return Dict(fields[i]=>fields[i+1] for i in 1:2:length(fields))
end

function replay(ws,url,renderer,width,height,density; report="")
    cdp(ws,"Emulation.setDeviceMetricsOverride",(;width,height, deviceScaleFactor=density,mobile=false))
    cdp(ws,"Page.navigate",(;url))
    timedwait(()->visible(ws,"main[data-state=ready]"),25)==:ok || error("Preview did not become ready")
    if width<840
        timedwait(()->visible(ws,"[data-key=welcome-continue]:not([hidden])"),8)==:ok || error("Welcome screen did not appear")
        click(ws,"welcome-continue")
    end
    # App tabs and brush controls are rendered and hit-tested in Wasm.
    # Navigate with pointer coordinates and inspect the rendered pixels.
    stage=cdp(ws,"DOM.getBoxModel",(nodeId=node(ws,"main"),))["model"]["border"]
    top=stage[2]
    if width>=840
        file_area=(x=283,y=top+53,w=162,h=30)
        file_closed=capture(ws,file_area)
        drag(ws,300,top+40)
        @test !same_image(capture(ws,file_area),file_closed)
        drag(ws,485,top+14)
        # The selected renderer is the only blue button. Sample after leaving
        # Demos, where a floating window can cover part of the Backend sidebar.
        badges=capture(ws,(x=4,y=top+95,w=266,h=10))
        pixels_per_css=badges.width/262
        samples=[rgb(badges,round(Int,(x-4)*pixels_per_css),2) for x in (85,173,261)]
        @test [b>Int(r)+25 for (r,_,b) in samples]==
              collect(renderer==name for name in ("canvas","webgl2","webgpu"))
        # The old File popover and right-side demo list must not stay
        # painted over the Paint app after changing tabs.
        former_file=capture(ws,(x=419,y=top+54,w=54,h=10))
        @test all(==(rgb(former_file,1,1)),
                  (rgb(former_file,x,y) for x in 1:former_file.width for y in 1:former_file.height))
        right_header=capture(ws,(x=width-150,y=top+29,w=130,h=35))
        @test all(==(rgb(right_header,1,1)),
                  (rgb(right_header,x,y) for x in 1:right_header.width for y in 1:right_header.height))
    else
        drag(ws,286,top+14)
    end
    sidebar_width=width<840 ? 0 : 282
    if width==850
        drag(ws,sidebar_width,top+500,200,0)
        sidebar_width+=200
    end
    canvas=canvas_bounds(ws,width)
    @test canvas.x≈sidebar_width+21 atol=2
    @test canvas.x+canvas.w≈width-21 atol=2
    @test canvas.y>=top+120
    @test canvas.h>200
    tool_left=canvas.x
    tool_right=canvas.x+canvas.w
    mode()=drag(ws,tool_left+55,top+87)
    clear()=drag(ws,tool_left+145,top+87)
    second_row=canvas.w<410
    swatch_y=top+(second_row ? 114 : 87)
    swatch()=drag(ws,tool_right-14,swatch_y)
    anchor=(tool_right-26,swatch_y-top-12,24.0,24.0)
    popup=VellumUI.picker_popup_layout(anchor...,width,height-top,2,false)
    function picker_point(part,fx,fy)
        px,py,pw,ph=VellumUI.picker_part_rect(popup,part,2,false)
        return (px+fx*pw,top+py+fy*ph)
    end
    padding=(x=popup[1]+2,y=top+popup[2]+54,w=5,h=30)
    function drag_popup_padding()
        drag(ws,padding.x+2,padding.y+12,-45,60)
    end

    # An empty drawing surface should render identically on both sides of orbit.
    mode()
    x=canvas.x+canvas.w/2
    y=canvas.y+canvas.h/2
    baseline=capture(ws,canvas)
    drag(ws,x,y,90,45)
    @test same_image(capture(ws,canvas),baseline)
    drag(ws,x+90,y+45,-90,-45)
    mode()

    if width==1280 && density==1
        check_wide_stroke(ws,canvas,top+87)
        @test same_image(capture(ws,canvas),baseline)
    end

    # Place the same screen-space mark at two camera orientations, with different
    # colors. Each mark should face the viewer when returning to its own view.
    drag(ws,x-40,y-24,80,0)
    initial=capture(ws,canvas)
    green_initial=ink(initial,:green)
    @test length(green_initial)>70
    mode()
    drag(ws,x,y,90,45)
    rotated=capture(ws,canvas)
    green_turned=ink(rotated,:green)
    @test length(green_turned)>25
    @test length(intersect(green_initial,green_turned))<length(green_initial)÷2

    swatch()
    @test canvas_bounds(ws,width)==canvas
    # A drag that starts on the popover padding belongs to the popover,
    # even after the pointer moves into the drawing area.
    drag_popup_padding()
    swatch()
    @test same_image(capture(ws,canvas),rotated)
    swatch()
    drag(ws,picker_point(11,0.01,0.5)...)
    drag(ws,picker_point(10,0.97,0.01)...)
    swatch()
    mode()
    swatch()
    drag_popup_padding()
    swatch()
    @test same_image(capture(ws,canvas),rotated)
    closed_padding=capture(ws,padding)
    swatch()
    @test !same_image(capture(ws,padding),closed_padding)
    drag(ws,canvas.x-5,canvas.y+30)
    @test same_image(capture(ws,padding),closed_padding)
    drag(ws,x-40,y-24,80,0)
    red_turned=ink(capture(ws,canvas),:red)
    @test length(red_turned)>70
    @test length(intersect(red_turned,green_initial))>length(green_initial)*0.70
    mode()
    drag(ws,x+90,y+45,-90,-45)
    returned=capture(ws,canvas)
    red_returned=ink(returned,:red)
    @test length(red_returned)>25
    @test length(intersect(red_turned,red_returned))<length(red_turned)÷2
    # Ignore green pixels occluded by the later red stroke and its antialiasing.
    uncovered=filter(green_initial) do (x,y)
        all((x+dx,y+dy) ∉ red_returned for dx in -1:1 for dy in -1:1)
    end
    @test length(uncovered)>length(green_initial)*0.65
    @test length(intersect(ink(returned,:green),uncovered))>length(uncovered)*0.90

    if !isempty(report)
        mkpath(dirname(report))
        screenshot=cdp(ws,"Page.captureScreenshot",(format="png",))["data"]
        write(report,base64decode(screenshot))
    end

    # Undo operates on complete strokes even in orbit mode. The camera stays
    # put, and redo reproduces both colors and the two projected paths.
    alt,control,meta,shift=1,2,4,8
    paint_key(ws,"z")
    @test same_image(capture(ws,canvas),returned)
    paint_key(ws,"z";modifiers=control|alt)
    @test same_image(capture(ws,canvas),returned)
    swatch()
    paint_key(ws,"z";modifiers=control)
    swatch()
    @test same_image(capture(ws,canvas),returned)
    paint_key(ws,"z";modifiers=control)
    only_green=capture(ws,canvas)
    @test isempty(ink(only_green,:red))
    @test length(intersect(ink(only_green,:green),green_initial))>length(green_initial)*0.90
    paint_key(ws,"z";modifiers=meta)
    @test same_image(capture(ws,canvas),baseline)
    paint_key(ws,"z";modifiers=meta)
    @test same_image(capture(ws,canvas),baseline)
    clear()
    @test same_image(capture(ws,canvas),baseline)
    paint_key(ws,"z";modifiers=meta|shift)
    @test same_image(capture(ws,canvas),only_green)
    paint_key(ws,"z";modifiers=control|shift)
    @test same_image(capture(ws,canvas),returned)

    clear()
    @test same_image(capture(ws,canvas),baseline)
    paint_key(ws,"z";modifiers=control)
    @test same_image(capture(ws,canvas),returned)
    paint_key(ws,"y";modifiers=control)
    @test same_image(capture(ws,canvas),baseline)

    paint_key(ws,"z";modifiers=control)
    paint_key(ws,"z";modifiers=control)
    mode()
    # A canceled touch stroke rolls back its preview and preserves redo.
    cdp(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,maxTouchPoints=1))
    try
        touch(type,touchPoints)=cdp(ws,"Input.dispatchTouchEvent",(;type,touchPoints))
        touch("touchStart",[(x=x-32,y=y+30)])
        touch("touchMove",[(x=x+32,y=y+42)])
        @test timedwait(()->node(ws,"main[data-pending='0']")!=0,5)==:ok
        @test length(ink(capture(ws,canvas),:red))>70
        touch("touchCancel",[])
        @test timedwait(()->node(ws,"main[data-pending='0']")!=0,5)==:ok
        @test same_image(capture(ws,canvas),only_green)
    finally
        cdp(ws,"Emulation.setTouchEmulationEnabled",(enabled=false,))
    end
    paint_key(ws,"y";modifiers=control)
    @test same_image(capture(ws,canvas),returned)
    paint_key(ws,"z";modifiers=control)

    # Undo during a stroke discards only that preview. Releasing the mouse
    # afterward must leave both the committed painting and redo intact.
    cdp(ws,"Input.dispatchMouseEvent",(type="mousePressed",x=x-32,y=y+30,
        button="left",buttons=1,clickCount=1))
    cdp(ws,"Input.dispatchMouseEvent",(type="mouseMoved",x=x+32,y=y+42,
        button="left",buttons=1))
    @test timedwait(()->node(ws,"main[data-pending='0']")!=0,5)==:ok
    @test length(ink(capture(ws,canvas),:red))>70
    paint_key(ws,"z";modifiers=control)
    @test same_image(capture(ws,canvas),only_green)
    cdp(ws,"Input.dispatchMouseEvent",(type="mouseReleased",x=x+32,y=y+42,
        button="left",buttons=0,clickCount=1))
    @test timedwait(()->node(ws,"main[data-pending='0']")!=0,5)==:ok
    @test same_image(capture(ws,canvas),only_green)
    paint_key(ws,"y";modifiers=control)
    @test same_image(capture(ws,canvas),returned)
    paint_key(ws,"z";modifiers=control)

    drag(ws,x-32,y+30,64,12)
    branched=capture(ws,canvas)
    @test length(ink(branched,:red))>70
    @test !same_image(branched,returned)
    paint_key(ws,"z";modifiers=control|shift)
    @test same_image(capture(ws,canvas),branched)
    paint_key(ws,"z";modifiers=control)
    @test same_image(capture(ws,canvas),only_green)
    paint_key(ws,"y";modifiers=control)
    @test same_image(capture(ws,canvas),branched)
    mode()

    clear()
    @test same_image(capture(ws,canvas),baseline)

    # At this orientation the original world XY plane is nearly edge-on.
    # A paint drag still tracks its full screen-space path.
    drag(ws,x,y,122,-25)
    mode()
    drag(ws,x-40,y+24,80,0)
    edge_on=ink(capture(ws,canvas),:red)
    @test length(edge_on)>70
    if !isempty(edge_on)
        @test maximum(first,edge_on)-minimum(first,edge_on)>= 70
    end
    clear()

    # Zoom and pan affect existing geometry. Paint and rotation still use the
    # transformed view, and a pan in either mode preserves the stroke shape.
    drag(ws,x-34,y-20,68,0)
    neutral_image=capture(ws,canvas)
    neutral=ink_bounds(ink(neutral_image,:red))
    wheel(ws,x,canvas.y-5,-180)
    @test same_image(capture(ws,canvas),neutral_image)
    swatch()
    wheel(ws,padding.x+2,padding.y+12,-180)
    drag(ws,padding.x+2,padding.y+12,-45,60;modifiers=2)
    swatch()
    @test same_image(capture(ws,canvas),neutral_image)
    anchor_x=x+30
    anchor_y=y-20
    wheel(ws,anchor_x,anchor_y,-180)
    zoomed=ink_bounds(ink(capture(ws,canvas),:red))
    # Measure visible growth with a margin for density and pixel rounding.
    @test zoomed.width>neutral.width*1.10
    # The center of the stroke moves left as the part under the pointer stays put.
    growth=zoomed.width/neutral.width
    @test zoomed.center[1]-neutral.center[1]≈-30*density*(growth-1) atol=2
    @test zoomed.center[2]≈neutral.center[2] atol=2
    wheel(ws,anchor_x,anchor_y,180)
    unzoomed=ink_bounds(ink(capture(ws,canvas),:red))
    @test unzoomed.width≈neutral.width atol=2
    @test unzoomed.center[1]≈neutral.center[1] atol=2
    wheel(ws,anchor_x,anchor_y,-180)
    function check_pan(dx,dy)
        before=ink_bounds(ink(capture(ws,canvas),:red))
        drag(ws,x,y,dx,dy;modifiers=2)
        after=ink_bounds(ink(capture(ws,canvas),:red))
        @test after.width≈before.width atol=2
        @test after.center[1]-before.center[1]≈dx*density atol=3
        @test after.center[2]-before.center[2]≈dy*density atol=3
    end
    check_pan(32,23)
    mode()
    check_pan(-23,16)
    before_orbit=ink(capture(ws,canvas),:red)
    drag(ws,x,y,56,34)
    after_orbit=ink(capture(ws,canvas),:red)
    @test length(after_orbit)>25
    @test after_orbit!=before_orbit
    mode()
    clear()
    empty=capture(ws,canvas)
    drag(ws,x-38,y-8,76,0)
    transformed_ink=ink(capture(ws,canvas),:red)
    @test length(transformed_ink)>70
    expected=round.(Int,((x-(ceil(Int,canvas.x)+1))*density,(y-8-(ceil(Int,canvas.y)+1))*density))
    drawn=ink_bounds(transformed_ink)
    @test drawn.center[1]≈expected[1] atol=4
    @test drawn.center[2]≈expected[2] atol=4
    @test drawn.width>=70*density
    clear()
    @test same_image(capture(ws,canvas),empty)
    drag(ws,x,y,-29,18;modifiers=2)
    panned_empty=capture(ws,canvas)
    @test !same_image(panned_empty,empty)
    wheel(ws,x,y,180)
    @test !same_image(capture(ws,canvas),panned_empty)
    frames=attrs(ws,"main")["data-frames"]
    sleep(0.4)
    @test attrs(ws,"main")["data-frames"]==frames
end

function with_cli(run_replay,renderer,dir)
    root=normpath(joinpath(@__DIR__,"..",".."))
    output=joinpath(dir,"cli-$renderer.log")
    process=run(pipeline(`$(Base.julia_cmd()) --startup-file=no $(joinpath(root,"tools","cli.jl")) serve ui --port 0 --renderer $renderer`;
                         stdout=output,stderr=output);wait=false)
    try
        ready=()->isfile(output) && occursin("Serving Vellum UI at ",read(output,String))
        timedwait(ready,20)==:ok || error(read(output,String))
        url=match(r"http://127\.0\.0\.1:[0-9]+/",read(output,String)).match
        run_replay(url)
    finally
        process_running(process) && kill(process)
        wait(process)
    end
end

mktempdir() do dir
    browser=get(ENV,"VELLUM_BROWSER","google-chrome")
    profile=joinpath(dir,"profile")
    process=run(pipeline(`$browser --headless --no-sandbox --disable-dev-shm-usage
        --remote-debugging-port=0 --user-data-dir=$profile --enable-unsafe-webgpu
        --enable-unsafe-swiftshader --use-angle=swiftshader --enable-features=Vulkan
        --use-vulkan=swiftshader about:blank`;stderr=devnull);wait=false)
    try
        portfile=joinpath(profile,"DevToolsActivePort")
        timedwait(()->isfile(portfile),15)==:ok || error("Chromium did not start")
        port=parse(Int,first(readlines(portfile)))
        tabs=JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
        HTTP.WebSockets.open(only(filter(t->t["type"]=="page",tabs))["webSocketDebuggerUrl"]) do ws
            cdp(ws,"Page.enable")
            cdp(ws,"DOM.enable")
            fresh="--fresh" in ARGS
            targets=filter(!=("--fresh"),ARGS)
            @testset "3D Paint in browser previews" begin
                for renderer in (isempty(targets) ? ["canvas","webgl2","webgpu"] : targets)
                    function check(url)
                        viewports=((1280,768,1),(850,700,1.25),(390,650,1.5))
                        for (width,height,density) in viewports
                            @testset "$renderer $(width)×$(height) at $(density)× density" begin
                                report=renderer=="canvas" && width==1280 ? get(ENV,"VELLUM_PAINT3D_SCREENSHOT","") : ""
                                replay(ws,url,renderer,width,height,density;report)
                            end
                        end
                    end
                    if fresh
                        page=VellumUI.save_desktop(joinpath(dir,"paint-$renderer.html");target=Symbol(renderer))
                        check("file://"*page)
                    else
                        with_cli(check,renderer,dir)
                    end
                end
            end
        end
    finally
        process_running(process) && kill(process)
        wait(process)
    end
end
