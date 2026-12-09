# Exercise the normal desktop export with pointer input and canvas pixel comparisons.
include("window_chrome_wasm_replay.jl")

function check_style_palette(ws,page)
    cdp(ws,"Page.navigate",(url="file://"*abspath(page),))
    @test timedwait(()->try node(ws,"main[data-state=ready][data-frames]:not([data-frames='0'])")!=0 catch;false end,30)==:ok
    sleep(.5)
    click(id;kind=14)=pointer(ws,control_point(ws,id;kind)...)
    click(10) # Light theme.
    click(63) # Visuals.
    window_before=shot(ws,327,84,319,542);dock_before=shot(ws,0,500,270,400)
    x,y=control_point(ws,96;kind=15);pointer(ws,x,y;dx=-90);sleep(.3)
    light=shot(ws,327,84,319,542);dock_light=shot(ws,0,500,270,400)
    @test count(i->window_before.data[i]!=light.data[i],eachindex(light.data))>10000
    @test dock_before.data==dock_light.data
    click(9) # Dark has an independent palette.
    dark_before=shot(ws,327,84,319,542);dock_before=shot(ws,0,500,270,400)
    x,y=control_point(ws,96;kind=15);pointer(ws,x,y;dx=90);sleep(.3)
    dark=shot(ws,327,84,319,542);dock_dark=shot(ws,0,500,270,400)
    @test count(i->dark_before.data[i]!=dark.data[i],eachindex(dark.data))>10000
    @test dock_before.data==dock_dark.data
    click(10);sleep(.3)
    @test shot(ws,327,84,319,542).data==light.data
    click(9);sleep(.3)
    @test shot(ws,327,84,319,542).data==dark.data
end

if abspath(PROGRAM_FILE)==@__FILE__
    run_replays(ARGS;check=check_style_palette)
end
