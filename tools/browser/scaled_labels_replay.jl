# Run with julia --project=public/playground tools/browser/scaled_labels_replay.jl [exports...]
include("portable_gallery_typography_replay.jl")

function screenshot(ws,name,x,y,w,h)
    clip=(x=floor(Int,x),y=floor(Int,y),width=ceil(Int,w),height=ceil(Int,h),scale=1)
    bytes=base64decode(cdp(ws,"Page.captureScreenshot",(format="png",clip))["data"])
    if haskey(ENV,"VELLUM_LABEL_SCREENSHOTS")
        dir=ENV["VELLUM_LABEL_SCREENSHOTS"]
        mkpath(dir)
        write(joinpath(dir,name*".png"),bytes)
    end
    return Vellum.decode_png(bytes)
end

"""Extract the dark foreground at two physical pixels per CSS pixel."""
function label_ink(image,xs=1:image.width,ys=1:image.height)
    points=Tuple{Int,Int}[]
    for x in xs, y in ys
        c=image[y,x]
        high=max(c.r,c.g,c.b)
        low=min(c.r,c.g,c.b)
        high<130 && Int(high)-Int(low)<12 && push!(points,(x,y))
    end
    isempty(points) && return Set(points)
    left=minimum(first,points)
    top=minimum(last,points)
    return Set((x-left,y-top) for (x,y) in points)
end

function compare_ink(wide,narrow)
    @test !isempty(wide)
    @test !isempty(narrow)
    (isempty(wide) || isempty(narrow)) && return
    @test abs(maximum(first,wide)-maximum(first,narrow))<=2
    @test abs(maximum(last,wide)-maximum(last,narrow))<=2
    matches=maximum(count(p->(p[1]+dx,p[2]+dy) in narrow,wide) for dx in -2:2,dy in -2:2)
    @test 2*matches/(length(wide)+length(narrow))>0.92
end

function gallery_labels(ws,name; under=false)
    gx,gw=window_values(ws,"gallery",("x","w"))
    cx,cy,cw,ch=values(gallery_bounds(ws,"gallery",1,7))
    bx,by,bw,bh=values(gallery_bounds(ws,"gallery",8,7))
    if under
        caption=screenshot(ws,name*"-caption",cx,cy+ch+2,gx+gw-cx,ch-8)
    else
        left=cx+cw+7
        caption=screenshot(ws,name*"-caption",left,cy,gx+gw-left,ch)
    end
    button=screenshot(ws,name*"-button",bx,by,bw,bh)
    return label_ink(caption), label_ink(button), (cx+cw/2,cy+ch/2)
end

# Backend and Demos have a blue selection fill in this scenario.
# Match their horizontal spans from the rendered image, leaving the narrower
# theme icons out of the button discovery.
function active_toolbar_buttons(image)
    blue(c)=c.r in 125:158 && c.g in 195:223 && c.b>=246
    columns=[x for x in 1:image.width if any(y->blue(image[y,x]),11:44)]
    spans=UnitRange{Int}[]
    isempty(columns) && return spans
    left=right=first(columns)
    for x in columns[2:end]
        if x>right+1
            push!(spans,left:right)
            left=x
        end
        right=x
    end
    push!(spans,left:right)
    return filter(span->length(span)>85,spans)
end

function toolbar_word(image,button)
    # Exclude the emoji on the left and the bottom rule underneath the buttons.
    return label_ink(image,first(button)+58:last(button)-4,8:64)
end

function replay_scaled_labels(ws,path)
    url=startswith(path,"http") ? path : "file://"*abspath(path)
    name=splitext(basename(path))[1]
    cdp(ws,"Emulation.setDeviceMetricsOverride",(width=1920,height=1120,deviceScaleFactor=2,mobile=false))
    cdp(ws,"Emulation.setEmulatedMedia",(features=[(name="prefers-color-scheme",value="light")],))
    cdp(ws,"Page.navigate",(;url))
    ready()=node(ws,"main[data-state=ready][data-frames]:not([data-frames='0'])")!=0
    @test timedwait(()->try ready() catch; false end,30)==:ok
    if name in ("ui_demo-canvas","ui_demo-webgl2","ui_demo-webgpu")
        @test gallery_property(ws,46)==last(split(name,'-'))
    end

    settings(id)=pointer(ws,control_point(ws,id)...)
    gallery_property(ws,53) || settings(3)
    gallery_property(ws,172) || settings(228)
    pointer(ws,control_point(ws,11;kind=15)...;dx=140)
    @test gallery_property(ws,56)==120
    gallery_property(ws,160) || settings(150)
    for _ in 1:9
        settings(152)
    end
    gallery_property(ws,51) || settings(1)
    gallery_property(ws,109) || settings(217)
    for _ in 1:6
        settings(209)
    end
    @test gallery_property(ws,162)==22
    @test gallery_property(ws,104)≈1.3

    function resize_gallery(width;dy=0)
        x,y,w,h=window_values(ws,"gallery",("x","y","w","h"))
        pointer(ws,x+w-3,y+h-3;dx=width-w,dy)
        @test only(window_values(ws,"gallery",("w",)))≈width
    end
    resize_gallery(494;dy=270)
    wide_caption,wide_button,_=gallery_labels(ws,name*"-wide")
    resize_gallery(290)
    narrow_caption,narrow_button,combo=gallery_labels(ws,name*"-narrow";under=true)
    compare_ink(wide_caption,narrow_caption)
    compare_ink(wide_button,narrow_button)
    pointer(ws,combo...)
    @test gallery_property(ws,14)
    pointer(ws,combo...)
    @test !gallery_property(ws,14)

    before=screenshot(ws,name*"-wide-toolbar",0,0,660,46)
    buttons=active_toolbar_buttons(before)
    @test length(buttons)==2
    length(buttons)==2 || return
    backend,demos=buttons
    backend_word=toolbar_word(before,backend)
    demos_word=toolbar_word(before,demos)
    @test !isempty(backend_word) && maximum(first,backend_word)>125
    @test !isempty(demos_word) && maximum(first,demos_word)>95
    pointer(ws,(first(backend)+last(backend))/4,12)
    @test !gallery_property(ws,42)
    pointer(ws,(first(backend)+last(backend))/4,12)
    @test gallery_property(ws,42)

    cdp(ws,"Emulation.setDeviceMetricsOverride",(width=405,height=850,deviceScaleFactor=2,mobile=false))
    sleep(.3)
    compact=screenshot(ws,name*"-compact-toolbar",0,0,405,84)
    compact_buttons=active_toolbar_buttons(compact)
    @test length(compact_buttons)==1
    if length(compact_buttons)==1
        compact_demos=only(compact_buttons)
        compare_ink(demos_word,toolbar_word(compact,compact_demos))
        # At this viewport width Render wraps to the row with 3D.
        pointer(ws,78,56)
        @test gallery_property(ws,41)=="rendering"
    end
end

@testset "Scaled desktop labels in Chromium" begin
    run_replays(ARGS;check=replay_scaled_labels)
end
