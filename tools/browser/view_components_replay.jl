# julia --project=public/playground tools/browser/view_components_replay.jl [target ...]
using Test, Base64, Vellum, VellumUI
import HTTP, JSON
include("raw_cdp.jl")
include("../../packages/VellumUI/examples/label_profiles.jl")

function controls(name, color, count)
    View(name) do key
        (RGBPicker(key,:color;value=color),
         NumberStepper(key,:count,0:9;value=count),
         Label(key(:total),(viewkey(key,:count,:field),),(n::Int)->string("Total ",n)),
         Label(key(:snapshot),(viewkey(key,:color,:red),),(r::Int)->string("Red ",r);on=viewkey(key,:count,:increment)))
    end
end

function fixture()
    first = controls(:first,(42,120,200),7)
    second = controls(:second,(175,26,75),3)
    layout = BoxLayout((viewkey(view,child...) => (x+(row==8 ? 0.23 : 0),0.04+0.13*(min(row,7)-1),row>=7 ? 0.20 : 0.43,0.10)
                        for (view,x) in ((first,0.04),(second,0.53))
                        for (row,child) in pairs(((:color,:red),(:color,:green),(:color,:blue),(:color,:swatch),
                                                  (:count,:field),(:count,:increment),(:total,),(:snapshot,))))...)
    return mount(first,second;size=(650,500),layout),first,second
end

function capture(ws,rect)
    x,y,w,h = rect
    clip = (x=round(x),y=round(y),width=round(w),height=round(h),scale=1)
    result = cdp(ws,"Page.captureScreenshot",(format="png",clip=clip))
    return Vellum.decode_png(base64decode(result["data"])).data
end

function click(ws,x,y)
    for (type,buttons) in (("mouseMoved",0),("mousePressed",1),("mouseReleased",0))
        cdp(ws,"Input.dispatchMouseEvent",(;type,x,y,button="left",buttons,clickCount=1))
    end
end

function click_control(ws,key)
    id = node(ws,"[data-key=" * JSON.json(String(key)) * "]")
    id != 0 || error("Missing browser control $key")
    quad = only(cdp(ws,"DOM.getContentQuads",(nodeId=id,))["quads"])
    click(ws,(quad[1]+quad[5])/2,(quad[2]+quad[6])/2)
end

function browser_key(ws,key,code;modifiers=0)
    for type in ("keyDown","keyUp")
        cdp(ws,"Input.dispatchKeyEvent",(;type,key,code=key,windowsVirtualKeyCode=code,modifiers))
    end
end

function canvas_box(ws,path)
    cdp(ws,"Page.navigate",(url="file://"*path,))
    timedwait(()->try node(ws,"main[data-state=ready] canvas")!=0 catch; false end,30)==:ok ||
        error("Component preview failed to become ready at $path")
    id = node(ws,"canvas")
    return cdp(ws,"DOM.getBoxModel",(nodeId=id,))["model"]["border"]
end

rgb(hex) = [parse(UInt8,hex[i:i+1];base=16) for i in (2,4,6)]
matches(pixel,hex) = all(abs.(Int.(pixel).-Int.(rgb(hex))) .<= 2)

function replay(ws,dir,target)
    panel,first,second = fixture()
    desktop = mount_desktop(floating_window(:sample,"Mix and count",(100,70,650,534);title_height=34,body=panel);size=(900,690))
    try
        path = Vellum.savehtml(joinpath(dir,"components-$target.html"),desktop;target)
        box = canvas_box(ws,path)
        # The fixture window starts at (100,70) and leaves an 8 px body inset
        # beneath the 34 px title bar.
        x,y,w,h = box[1]+108,box[2]+112,634,484
        point(column,row,fraction=0.5) = (x+w*(column+0.43*fraction),y+h*(0.09+0.13*(row-1)))
        function swatch(column)
            sx,sy = point(column,4,0.1)
            return capture(ws,(sx,sy,1,1))[1:3]
        end
        function label_pixels(column)
            sx,sy = point(column,7,0)
            return capture(ws,(sx,sy-12,100,24))
        end
        snapshot() = label_pixels(0.04+0.23)
        native_hex(view) = value(panel,viewkey(view,:color,:swatch))
        @test timedwait(()->matches(swatch(0.04),native_hex(first)),5)==:ok
        @test matches(swatch(0.53),native_hex(second))

        original_snapshot = snapshot()
        snapshot_key = viewkey(first,:snapshot)
        red = viewkey(first,:color,:red)
        focus!(panel,red)
        key!(panel,:end)
        click(ws,point(0.04,1)...)
        browser_key(ws,"End",35)
        @test timedwait(()->matches(swatch(0.04),native_hex(first)),5)==:ok
        @test native_hex(first)=="#FF78C8"
        @test matches(swatch(0.53),native_hex(second))

        @test value(panel,snapshot_key)=="Red 42"
        @test snapshot()==original_snapshot
        old_first,old_second = label_pixels(0.04),label_pixels(0.53)
        increment = viewkey(first,:count,:increment)
        focus!(panel,increment)
        key!(panel,:enter)
        click(ws,point(0.04,6)...)
        @test timedwait(()->label_pixels(0.04)!=old_first,5)==:ok
        @test value(panel,snapshot_key)=="Red 255"
        @test timedwait(()->snapshot()!=original_snapshot,5)==:ok
        incremented = label_pixels(0.04)
        key!(panel,:enter)
        click(ws,point(0.04,6)...)
        @test timedwait(()->label_pixels(0.04)!=incremented,5)==:ok
        saturated = label_pixels(0.04)
        key!(panel,:enter)
        click(ws,point(0.04,6)...)
        sleep(0.25)
        @test value(panel,viewkey(first,:total))=="Total 9"
        @test value(panel,viewkey(second,:total))=="Total 3"
        @test label_pixels(0.04)==saturated
        @test label_pixels(0.53)==old_second
    finally
        close(desktop)
        close(panel)
    end
end

function workspace_geometry(ws,tabs; viewport=true)
    id = node(ws,"canvas")
    quad = only(cdp(ws,"DOM.getContentQuads",(nodeId=id,))["quads"])
    x,y = quad[1]+8,quad[2]+8
    if !viewport
        scroll = cdp(ws,"Page.getLayoutMetrics")["cssLayoutViewport"]
        x += scroll["pageX"]
        y += scroll["pageY"]
    end
    w,h = quad[5]-quad[1]-16,quad[6]-quad[2]-16
    tab_height = tabs ? min(30,h*0.20) : 0
    return (;x,y,w,h,tab_height)
end

function workspace_row(g,index,count)
    pitch = min(54,(g.h-g.tab_height)/count)
    return (;x=g.x,y=g.y+g.tab_height+(index-1)*pitch,w=g.w,h=pitch-min(5,pitch/8))
end

function click_tab(ws,tab,count)
    g = workspace_geometry(ws,true)
    click(ws,g.x+g.w*(tab-0.5)/count,g.y+g.tab_height/2)
end

function row_pixels(ws,index,count)
    r = workspace_row(workspace_geometry(ws,true;viewport=false),index,count)
    return capture(ws,(r.x+2,r.y+2,min(170,r.w-4),r.h-4))
end

function has_caption(ws,index,count)
    pixels = row_pixels(ws,index,count)
    return any(i -> maximum(@view pixels[i:i+2]) < 100,1:4:length(pixels))
end

function field_value(ws,key)
    id = node(ws,"input[type=text][data-key=" * JSON.json(String(key)) * "]:not([hidden])")
    id != 0 || return nothing
    result = cdp(ws,"Accessibility.getPartialAXTree",(nodeId=id,fetchRelatives=false))
    return only(result["nodes"])["value"]["value"]
end

function replay_example(ws,dir)
    cdp(ws,"Emulation.setDeviceMetricsOverride",(width=440,height=650,deviceScaleFactor=1,mobile=false))
    cdp(ws,"Emulation.setEmulatedMedia",(features=[(name="prefers-color-scheme",value="light")],))
    panel = label_profiles()
    try
        path = Vellum.savehtml(joinpath(dir,"label-profiles.html"),panel;target=:canvas)
        canvas_box(ws,path)
        # Both profiles have seven controls and six visible captions.
        @test timedwait(()->has_caption(ws,1,13),5)==:ok
        @test has_caption(ws,12,13)
        function profile_swatch()
            r = workspace_row(workspace_geometry(ws,true;viewport=false),13,13)
            return capture(ws,(r.x+25,r.y+r.h/2,1,1))[1:3]
        end
        @test matches(profile_swatch(),"#204C7D")
        address = viewkey(ViewScope((:address,)),:text)
        inventory = viewkey(ViewScope((:inventory,)),:text)
        @test field_value(ws,address)=="Ada Lovelace"
        click_tab(ws,1,3)
        browser_key(ws,"ArrowRight",39)
        @test timedwait(()->field_value(ws,inventory)=="Warehouse A",5)==:ok
        browser_key(ws,"ArrowLeft",37)
        @test timedwait(()->field_value(ws,address)=="Ada Lovelace",5)==:ok
        click_control(ws,address)
        browser_key(ws,"End",35)
        cdp(ws,"Input.insertText",(text=" Jr.",))
        @test field_value(ws,address)=="Ada Lovelace Jr."
        add_copy() = begin
            r = workspace_row(workspace_geometry(ws,true),5,13)
            click(ws,r.x+r.w/2,r.y+r.h/2)
        end
        add_copy()
        click_tab(ws,2,3)
        @test timedwait(()->field_value(ws,inventory)=="Warehouse A",5)==:ok
        @test matches(profile_swatch(),"#8C3824")
        click_tab(ws,3,3)
        @test timedwait(()->has_caption(ws,1,4),5)==:ok
        @test has_caption(ws,3,4)
        address_summary = row_pixels(ws,2,4)
        inventory_summary = row_pixels(ws,4,4)
        click_tab(ws,1,3)
        @test timedwait(()->field_value(ws,address)=="Ada Lovelace Jr.",5)==:ok
        add_copy()
        click_tab(ws,3,3)
        @test timedwait(()->row_pixels(ws,2,4)!=address_summary,5)==:ok
        @test row_pixels(ws,4,4)==inventory_summary
        frame_count() = begin
            attrs = cdp(ws,"DOM.getAttributes",(nodeId=node(ws,"main"),))["attributes"]
            return parse(Int,attrs[findfirst(==("data-frames"),attrs)+1])
        end
        sleep(0.25)
        before_idle = frame_count()
        sleep(0.5)
        @test frame_count()==before_idle
    finally
        close(panel)
    end
end

function replay_panel(ws,dir; paged)
    first = RGBPicker(:first;value=(42,120,200))
    second = RGBPicker(:second;value=(175,26,75))
    size = (650,275)
    panel = paged ? mount(Page(:mix1,"First",first),Page(:mix2,"Second",second);size) : mount(first;size)
    try
        path = Vellum.savehtml(joinpath(dir,"scoped-panel-$paged.html"),panel;target=:canvas)
        canvas_box(ws,path)
        count = paged ? 8 : 4
        function swatch()
            r = workspace_row(workspace_geometry(ws,paged;viewport=false),count,count)
            return capture(ws,(r.x+40,r.y+r.h/2,1,1))[1:3]
        end
        native_hex(view) = value(panel,viewkey(view,:swatch))
        @test timedwait(()->matches(swatch(),native_hex(first)),5)==:ok
        if paged
            click_tab(ws,2,2)
            @test timedwait(()->matches(swatch(),native_hex(second)),5)==:ok
            click_tab(ws,1,2)
            @test timedwait(()->matches(swatch(),native_hex(first)),5)==:ok
        end
        focus!(panel,viewkey(first,:red))
        key!(panel,:end)
        row = workspace_row(workspace_geometry(ws,paged),paged ? 2 : 1,count)
        click(ws,row.x+row.w/2,row.y+row.h/2)
        browser_key(ws,"End",35)
        @test timedwait(()->matches(swatch(),native_hex(first)),5)==:ok
        @test native_hex(first)=="#FF78C8"
        if paged
            click_tab(ws,2,2)
            @test timedwait(()->matches(swatch(),native_hex(second)),5)==:ok
            click_tab(ws,1,2)
            @test timedwait(()->matches(swatch(),native_hex(first)),5)==:ok
            browser_key(ws,"ArrowLeft",37)
            @test timedwait(()->matches(swatch(),native_hex(second)),5)==:ok
            browser_key(ws,"ArrowRight",39)
            @test timedwait(()->matches(swatch(),native_hex(first)),5)==:ok
            browser_key(ws,"End",35)
            @test timedwait(()->matches(swatch(),native_hex(second)),5)==:ok
            browser_key(ws,"Home",36)
            @test timedwait(()->matches(swatch(),native_hex(first)),5)==:ok

            # One Tab from the current page tab reaches red, skipping the inactive tab.
            browser_key(ws,"Tab",9)
            browser_key(ws,"Home",36)
            @test timedwait(()->matches(swatch(),"#0078C8"),5)==:ok
            browser_key(ws,"Tab",9;modifiers=8)
            browser_key(ws,"End",35)
            @test timedwait(()->matches(swatch(),native_hex(second)),5)==:ok
        end
    finally
        close(panel)
    end
end

mktempdir() do dir
    browser = get(ENV,"VELLUM_BROWSER","google-chrome")
    profile = joinpath(dir,"profile")
    command = `$browser --headless --no-sandbox --disable-dev-shm-usage --disable-background-networking --remote-debugging-port=0 --user-data-dir=$profile --use-angle=swiftshader --use-vulkan=swiftshader --enable-features=Vulkan --enable-unsafe-webgpu --enable-unsafe-swiftshader about:blank`
    process = run(pipeline(command;stderr=devnull);wait=false)
    try
        portfile = joinpath(profile,"DevToolsActivePort")
        timedwait(()->isfile(portfile),15)==:ok || error("Chromium did not start")
        port = parse(Int,first(readlines(portfile)))
        tabs = JSON.parse(String(HTTP.get("http://127.0.0.1:$port/json/list").body))
        tab = only(filter(t->t["type"]=="page",tabs))
        HTTP.WebSockets.open(tab["webSocketDebuggerUrl"]) do ws
            cdp(ws,"Page.enable")
            cdp(ws,"DOM.enable")
            cdp(ws,"Network.enable")
            cdp(ws,"Network.setBlockedURLs",(urls=["http://*","https://*"],))
            cdp(ws,"Emulation.setDeviceMetricsOverride",(width=900,height=690,deviceScaleFactor=1,mobile=false))
            targets = isempty(ARGS) ? (:canvas,:webgl2,:webgpu) : Symbol.(ARGS)
            for target in targets
                @testset "Scoped views on $target" begin
                    replay(ws,dir,target)
                end
            end
            if :canvas in targets
                @testset "Narrow label profiles" begin
                    replay_example(ws,dir)
                end
                cdp(ws,"Emulation.setDeviceMetricsOverride",(width=900,height=690,deviceScaleFactor=1,mobile=false))
                for paged in (false,true)
                    @testset "Scoped panel with pages = $paged" begin
                        replay_panel(ws,dir;paged)
                    end
                end
            end
        end
    finally
        process_running(process) && kill(process)
        wait(process)
    end
end
