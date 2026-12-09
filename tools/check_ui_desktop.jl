"""
    check_ui_desktop(target; platform=:x11)

Send real keyboard and pointer events to the private X11 client or its nested
Wayland compositor. Verify focus, preserved values, changed pixels and idle work.
"""
function check_ui_desktop(target;platform=:x11)
    H = Vellum.GLHost
    left = mount(TextField(:name;text="Left"),Slider(:value,0:10;value=4))
    right = mount(TextField(:name;text="Right"),Label(:echo,(:name,),name->"Name $name"))
    a = floating_window(:left,"Code Example",(5,36,170,142);body=left)
    b = floating_window(:right,"Widget Gallery",(90,60,192,146);body=right)
    desktop = mount_desktop(a,b;size=(300,230))
    frames = UInt[]
    handle = Ref{Union{Nothing,H.Window}}(nothing)
    function capture(window,owner,image)
        @test owner === desktop
        handle[] = window
        push!(frames,hash(image.data))
    end
    try
        with_test_input() do display
            finished = false
            driver = @async begin
                await_ui(()->finished || !isnothing(handle[]),"first desktop frame")
                finished && return
                w = handle[]
                try
                    width,height = H.window_size(w)
                    center = (round(Int,width/2),round(Int,height/2))
                    focus_test_window(display,move_test_pointer(display,w,(0.5,0.5)),platform)
                    # The nested compositor can map the decorated client after the first swap.
                    # Two delivered motions establish the client origin without a startup delay.
                    function locate_client()
                        move_test_pointer(display,w,((center[1]-4)/width,center[2]/height))
                        sleep(0.03)
                        first = H.cursor_position(w)
                        move_test_pointer(display,w,(center[1]/width,center[2]/height))
                        sleep(0.03)
                        last = H.cursor_position(w)
                        return last == (first[1]+4,first[2])
                    end
                    await_ui(locate_client,"pointer delivery to the mapped client")
                    dx,dy = center .- H.cursor_position(w)
                    move(x,y) = move_test_pointer(display,w,((x+dx)/width,(y+dy)/height))
                    sync() = ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                    function click(x,y)
                        move(x,y)
                        # Weston delivers the translated motion after XSync has returned.
                        await_ui("pointer over the intended control") do
                            px,py = H.cursor_position(w)
                            abs(px-x) <= 1 && abs(py-y) <= 1
                        end
                        send_ui_button(display,true)
                        send_ui_button(display,false)
                        sync()
                    end
                    function type_key(c)
                        send_ui_key(display,Int(c),true)
                        send_ui_key(display,Int(c),false)
                        sync()
                    end
                    rx,ry,rw,rh = bounds(right,:name)
                    # The right text field occupies this point inside both windows.
                    click(b.x+rx+rw/4,b.y+b.titleHeight+ry+rh/2)
                    await_ui(()->focused(right)===:name,"front field focus")
                    type_key('b')
                    await_ui(()->occursin('b',value(right,:name)),"front field edit")
                    @test value(left,:name) == "Left"
                    @test value(right,:echo) == "Name "*value(right,:name)
                    click(a.x+50,a.y+10)
                    lx,ly,lw,lh = bounds(left,:name)
                    click(a.x+lx+lw/2,a.y+a.titleHeight+ly+lh/2)
                    await_ui(()->focused(left)===:name,"raised field focus")
                    type_key('a')
                    await_ui(()->occursin('a',value(left,:name)),"raised field edit")
                    saved = value(left,:name)
                    click(a.x+a.w-10,a.y+10)
                    await_ui(()->focused(right)===:name,"focus restored after close")
                    click(10,10)
                    await_ui(()->focused(left)===:name,"picker restores left field")
                    type_key('c')
                    await_ui(()->occursin('c',value(left,:name)),"reopened field edit")
                    @test filter(!=('c'),value(left,:name)) == saved
                    # Grab the slider away from its thumb to detect accidental edits.
                    win = only(filter(item -> item.spec.key == a.key, desktop.windows))
                    other = only(filter(item -> item.spec.key == b.key, desktop.windows))
                    other_rect = (other.x, other.y, other.w, other.h)
                    sx, sy, sw, sh = bounds(left,:value)
                    x = round(Int, win.x + sx + sw * 0.8)
                    y = round(Int, win.y + win.spec.titleHeight + sy + sh / 2)
                    origin = (win.x, win.y)
                    level = value(left,:value)
                    move(x,y)
                    await_ui(()->all(abs.(H.cursor_position(w) .- (x,y)) .<= 1),"pointer over slider")
                    send_ui_key(display,0xffe3,true) # Control_L
                    send_ui_button(display,true)
                    sync()
                    try
                        await_ui(()->desktop.capture !== nothing,"Ctrl+drag capture")
                        move(x+24,y+15)
                        await_ui(()->(win.x,win.y) == origin .+ (24,15),"window moved from its slider")
                    finally
                        send_ui_button(display,false)
                        send_ui_key(display,0xffe3,false)
                        sync()
                    end
                    await_ui(()->isnothing(desktop.capture),"release after Ctrl+drag")
                    @test value(left,:value) == level
                    @test (other.x, other.y, other.w, other.h) == other_rect
                    sleep(0.2)
                    presentations,sequence = length(frames),desktop.view.sequence
                    sleep(0.5)
                    @test length(frames)==presentations && desktop.view.sequence==sequence
                finally
                    w.closed || H.request_close!(w)
                end
            end
            try
                @test run_window(desktop;platform,target,before_swap=capture) === nothing
            finally
                finished = true
                wait(driver)
            end
            @test handle[] !== nothing
            @test length(unique(frames)) >= 4
        end
    finally
        close(desktop)
        close(left)
        close(right)
    end
end
