# julia --project=public/playground tools/browser/settings_gallery_alignment_replay.jl [export ...]
include("portable_gallery_typography_replay.jl")

# Read actual glyph pixels from the welcome value column. The first ink-free
# row supplies the panel color. Exclude the frame and the label column.
function welcome_ink(ws, key, height, scale)
    x,y,w,title=window_values(ws,key,("x","y","w","titleHeight"))
    if key=="scene"
        x+=13
        y+=143+65scale
        w=350scale
    else
        y+=5
    end
    split=min(148scale,max(40scale,w*0.42))
    image=shot(ws,ceil(Int,x+split),round(Int,y+title),floor(Int,w-split-7scale),height)
    light_panel=image.data[1]>0x80
    return map(1:image.height) do row
        findall(1:image.width) do column
            ink=image.data[4*((row-1)*image.width+column-1)+1]
            light_panel ? ink<0x70 : ink>0x90
        end
    end
end

function check_welcome_alignment(ws, key; wrapped=false, path="")
    scale=key=="scene" ? gallery_property(ws,64) : 1
    row(value)=round(Int,value*scale)
    height=row(wrapped ? 39 : 24)
    positions=map(zip(12:14,("Left","Center","Right"))) do (id,label)
        pointer(ws,control_point(ws,id)...)
        @test gallery_property(ws,61)==label
        wrapped && capture_gallery_typography(ws,path,"$key-alignment-"*lowercase(label))
        rows=welcome_ink(ws,key,height,scale)
        bands=wrapped ? (1:row(19),row(26):height) : (1:height,)
        map(bands) do band
            columns=reduce(vcat,rows[band])
            @test !isempty(columns)
            isempty(columns) ? (0,0) : extrema(columns)
        end
    end
    shifts=map(zip(positions...)) do line
        left,center,right=line
        @test left[1]<=center[1]<=right[1]
        @test isapprox(center[1]-left[1],right[1]-center[1];atol=3)
        @test maximum(p[2]-p[1] for p in line)-minimum(p[2]-p[1] for p in line)<=3
        right[1]-left[1]
    end
    @test maximum(shifts)>5
end

function replay_gallery_alignment(ws,path)
    cdp(ws,"Page.navigate",(url="file://"*abspath(path),))
    ready()=node(ws,"main[data-state=ready][data-frames]:not([data-frames='0'])")!=0
    @test timedwait(()->try ready() catch; false end,30)==:ok
    settings_click(id)=pointer(ws,control_point(ws,id)...)
    gallery_property(ws,53) || settings_click(3)
    gallery_property(ws,172) || settings_click(228)
    @test gallery_property(ws,242)==0

    # Scroll the whole circle into view before sampling its center.
    sx,sy,sw,sh=window_values(ws,"settings",("x","y","w","h"))
    cdp(ws,"Input.dispatchMouseEvent",(type="mouseWheel",x=sx+sw/2,y=sy+sh/2,deltaX=0,deltaY=100000))
    sleep(.3)
    function radio_dot(id)
        x,y=control_point(ws,id)
        image=shot(ws,x-30,y-2,2,2)
        return image.data
    end
    settings_click(12)
    left,center=radio_dot(12),radio_dot(13)
    settings_click(13)
    @test radio_dot(12)!=left
    @test radio_dot(13)!=center
    settings_click(7)
    @test gallery_property(ws,61)==gallery_property(ws,62)
    @test radio_dot(12)==left
    @test radio_dot(13)==center

    bounds(key)=window_values(ws,key,("x","y","w","h","titleHeight"))
    function move_resize(key,dx,dw)
        x,y,w,h,title=bounds(key)
        pointer(ws,x+w/2,y+title/2;dx)
        x,y,w,h,title=bounds(key)
        pointer(ws,x+w-3,y+h-3;dx=dw)
    end
    move_resize("gallery",-280,120)
    check_welcome_alignment(ws,"gallery")
    x,y,w,h,title=bounds("gallery")
    pointer(ws,x+w-3,y+h-3;dx=-190)
    @test bounds("gallery")[3]<w-100
    x,y=control_point(ws,11;kind=15)
    pointer(ws,x,y;dx=145)
    @test gallery_property(ws,56)>gallery_property(ws,60)
    check_welcome_alignment(ws,"gallery";wrapped=true,path)
    check_welcome_alignment(ws,"scene";wrapped=true,path)
end

if abspath(PROGRAM_FILE)==@__FILE__
    @testset "Gallery alignment browser replay" begin
        run_replays(ARGS;check=replay_gallery_alignment)
    end
end
