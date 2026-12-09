# julia --project=public/playground tools/browser/portable_gallery_typography_replay.jl [export path or CLI URL ...]
include("window_chrome_wasm_replay.jl")
using Dates: Date, daysinmonth

# The test reads Wasm's existing control bounds and stable property slots.
function gallery_bounds(ws, key, kind, id)
    owner=Int(only(window_values(ws,key,("interactionId",))))
    bounds=read_property(ws,"Module.inputBounds($owner,$kind,$id)")
    return isnothing(bounds) ? nothing : (;x=bounds["x"],y=bounds["y"],w=bounds["w"],h=bounds["h"])
end

gallery_center(rect)=(rect.x+rect.w/2,rect.y+rect.h/2)
gallery_property(ws,id)=read_property(ws,"Module.readProperty($id)")

function capture_gallery_typography(ws,path,stage)
    haskey(ENV,"VELLUM_GALLERY_SCREENSHOTS") || return
    dir=ENV["VELLUM_GALLERY_SCREENSHOTS"]
    mkpath(dir)
    name=if startswith(path,"http://")
        replace(split(path,'/';keepempty=false)[2],':'=>'-')
    else
        splitext(basename(path))[1]
    end
    bytes=base64decode(cdp(ws,"Page.captureScreenshot",(format="png",))["data"])
    write(joinpath(dir,"$name-$stage.png"),bytes)
end

function check_gallery_choices(ws,key)
    radios=map(i->gallery_bounds(ws,key,1,i),1:3)
    combo=gallery_bounds(ws,key,1,7)
    @test all(!isnothing,radios)
    @test !isnothing(combo)
    if any(isnothing,radios) || isnothing(combo)
        return nothing
    end
    @test maximum(r.y+r.h for r in radios)<combo.y
    @test all(r->r.w>r.h,radios)
    for (first,second) in zip(radios,radios[2:end])
        @test second.y>=first.y+first.h-0.01 ||
              (isapprox(second.y,first.y;atol=0.01) && second.x>=first.x+first.w-0.01)
    end
    return (;radios,combo)
end

function choose_gallery_items(ws,key,choices)
    isnothing(choices) && return
    selected=key=="gallery" ? 5 : 24
    other=key=="gallery" ? 24 : 5
    combo_open=key=="gallery" ? 14 : 33
    previous=gallery_property(ws,other)
    pointer(ws,gallery_center(choices.radios[2])...)
    @test gallery_property(ws,selected)==1
    pointer(ws,gallery_center(choices.radios[3])...)
    @test gallery_property(ws,selected)==2
    first=choices.radios[1]
    last=choices.radios[3]
    pointer(ws,first.x+first.h/2,last.y+last.h+first.h/2)
    @test gallery_property(ws,selected)==0
    @test gallery_property(ws,other)==previous
    pointer(ws,gallery_center(choices.combo)...)
    @test gallery_property(ws,combo_open)
    pointer(ws,gallery_center(choices.combo)...)
    @test !gallery_property(ws,combo_open)
end

function replay_gallery_typography(ws,path)
    url=startswith(path,"http://") ? path : "file://"*abspath(path)
    cdp(ws,"Page.navigate",(;url))
    ready()=node(ws,"main[data-state=ready][data-frames]:not([data-frames='0'])")!=0
    @test timedwait(()->try ready() catch; false end,30)==:ok

    capture_gallery_typography(ws,path,"default")
    default=map(key->check_gallery_choices(ws,key),("gallery","scene"))
    settings_click(id)=pointer(ws,control_point(ws,id)...)
    gallery_property(ws,53) || settings_click(3)
    gallery_property(ws,160) || settings_click(150)
    point=control_point(ws,152)
    body=Int(gallery_property(ws,162))
    for _ in body+1:30
        pointer(ws,point...)
    end
    @test gallery_property(ws,162)==30
    capture_gallery_typography(ws,path,"large-body")

    enlarged=map(key->check_gallery_choices(ws,key),("gallery","scene"))
    for (before,after) in zip(default,enlarged)
        if !isnothing(before) && !isnothing(after)
            @test after.radios[1].h>before.radios[1].h
            @test after.combo.y-after.radios[1].y>before.combo.y-before.radios[1].y
        end
    end
    choose_gallery_items(ws,"gallery",enlarged[1])
    date_button=gallery_bounds(ws,"gallery",13,1)
    scrolled_for_date=false
    if isnothing(date_button)
        gx,gy,gw,gh=window_values(ws,"gallery",("x","y","w","h"))
        cdp(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=gx+gw/2,y=gy+gh/2,deltaX=0,deltaY=60))
        settle_view(ws)
        scrolled_for_date=true
        date_button=gallery_bounds(ws,"gallery",13,1)
    end
    @test !isnothing(date_button)
    if !isnothing(date_button)
        pointer(ws,gallery_center(date_button)...)
        @test gallery_property(ws,20)
        days=daysinmonth(Date(gallery_property(ws,18)))
        @test all(i->!isnothing(gallery_bounds(ws,"gallery",13,i)),2:9+days)
        save=gallery_bounds(ws,"gallery",13,9)
        @test !isnothing(save)
        if !isnothing(save)
            pointer(ws,gallery_center(save)...)
            @test !gallery_property(ws,20)
        end
    end
    if scrolled_for_date
        gx,gy,gw,gh=window_values(ws,"gallery",("x","y","w","h"))
        cdp(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=gx+gw/2,y=gy+gh/2,deltaX=0,deltaY=-120))
        settle_view(ws)
    end
    choose_gallery_items(ws,"scene",enlarged[2])

    gallery_property(ws,172) || settings_click(228)
    sx,sy=control_point(ws,11;kind=15)
    pointer(ws,sx,sy;dx=140)
    @test gallery_property(ws,56)==gallery_property(ws,58)
    capture_gallery_typography(ws,path,"large-scale")
    scaled=gallery_bounds(ws,"gallery",1,1)
    @test !isnothing(scaled)
    if !isnothing(enlarged[1]) && !isnothing(scaled)
        @test scaled.h>enlarged[1].radios[1].h
    end

    gallery=window_path(ws,"gallery")
    x,y,w,h=map(k->read_property(ws,"$gallery.$k"),("x","y","w","h"))
    pointer(ws,x+w-3,y+h-3;dx=-70,dy=180)
    @test read_property(ws,"$gallery.w")<w
    @test read_property(ws,"$gallery.h")>h
    capture_gallery_typography(ws,path,"narrow")
    narrow=check_gallery_choices(ws,"gallery")
    if !isnothing(narrow)
        @test narrow.radios[3].y>narrow.radios[1].y
    end
    choose_gallery_items(ws,"gallery",narrow)

    slider=gallery_bounds(ws,"gallery",9,4)
    @test !isnothing(slider)
    if !isnothing(slider)
        value=gallery_property(ws,6)
        pointer(ws,slider.x+slider.w*0.85,slider.y+slider.h/2)
        @test gallery_property(ws,6)!=value
    end

    limit=gallery_property(ws,248)
    @test limit isa Real && limit>0
    limit isa Real && limit>0 || return
    cdp(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=x+24,y=y+100,deltaX=0,deltaY=2000))
    @test timedwait(()->gallery_property(ws,247)==limit,5)==:ok
    @test timedwait(()->!isnothing(gallery_bounds(ws,"gallery",8,9)),5)==:ok
    @test !isnothing(gallery_bounds(ws,"gallery",8,8))
    capture_gallery_typography(ws,path,"scrolled-footer")

    settings_click(6)
    settings_click(161)
    @test gallery_property(ws,162)==13
    @test gallery_property(ws,56)==gallery_property(ws,60)
    @test 0<=gallery_property(ws,247)<=gallery_property(ws,248)<limit
    @test !isnothing(gallery_bounds(ws,"gallery",1,1))
    capture_gallery_typography(ws,path,"reset")
end

if abspath(PROGRAM_FILE)==@__FILE__
    @testset "Gallery typography browser replay" begin
        run_replays(ARGS;check=replay_gallery_typography)
    end
end
