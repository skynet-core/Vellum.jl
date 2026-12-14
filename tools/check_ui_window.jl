using Test, Vellum, VellumUI, GLFW_jll
include("ci_wsi.jl")
include("x11_test_input.jl")

"""Wait while the real panel dispatches native events on the Julia owner thread."""
function await_ui(predicate,description)
    timedwait(predicate,8.0;pollint=0.01) === :ok || error("timed out waiting for $description")
end

"""Send one physical key edge to the private X display, which also drives nested Weston."""
function send_ui_key(display,keysym,down)
    code = ccall((:XKeysymToKeycode,libX11),Cuchar,(Ptr{Cvoid},Culong),display,keysym)
    code != 0 || error("unknown test keysym $keysym")
    # Advance X server event time across consecutive presses of the same keycode.
    ccall((:XTestFakeKeyEvent,"libXtst.so.6"),Cint,(Ptr{Cvoid},Cuint,Cint,Culong),display,code,down,down ? 2 : 0)
end

"""Send a primary button edge to the private server."""
send_ui_button(display,down) = ccall((:XTestFakeButtonEvent,"libXtst.so.6"),Cint,
                                     (Ptr{Cvoid},Cuint,Cint,Culong),display,1,down,0)

"""Exercise real characters, pointer capture, resize and settled presentation on a retained panel."""
function check_ui_window(platform,target;resize_only=false)
    H = Vellum.GLHost
    wake_count = Ref(0)
    panel = mount(TextField(:name),Slider(:level,0:10;value=3),
                  Label(:summary,(:name,:level),(s,n)->"$s $n");size=(200,144),wake=()->(wake_count[] += 1))
    ids = copy(panel.ids)
    window = Ref{Union{Nothing,H.Window}}(nothing)
    frames = Tuple{String,Int,Tuple{Int,Int}}[]
    pixels = Set{UInt}()
    prior = panel.view.wake
    initially_suspended = resize_only
    initially_suspended && Vellum.suspend!(panel.view)
    function capture(w,p,img)
        @test p === panel
        @test (img.width,img.height) == H.framebuffer_size(w)
        @test p.size == H.window_size(w)
        expected = Vellum.rasterize(Vellum.snapshot(p.canvas);size=(img.width,img.height))
        delta = abs.(Int16.(img.data) .- Int16.(expected.data))
        if target === :cpu
            @test iszero(maximum(delta))
        elseif target === :vulkan_queue
            @test maximum(delta) <= 2
        else
            # The native rasterizer uses different sample coverage on glyphs and fractional edges.
            @test maximum(delta) <= 64
            @test sum(delta)/length(delta) <= 1
        end
        push!(frames,(value(p,:name),value(p,:level),(img.width,img.height)))
        push!(pixels,hash(img.data))
        if isnothing(window[])
            @test_throws "panel already has a window" run_window(p;platform,target)
        end
        window[] = w
    end
    try
        with_test_input() do display
            finished = false
            driver = @async begin
                await_ui(()->finished || !isnothing(window[]),"first frame")
                finished && return nothing
                w = window[]
                try
                    if !resize_only
                        width,height = H.window_size(w)
                        destination = move_test_pointer(display,w,(0.5,0.5))
                        focus_test_window(display,destination,platform)
                        sleep(0.15)
                        # The nested compositor may reserve decoration around the client.
                        px,py = H.cursor_position(w)
                        dx,dy = round(Int,width/2)-px,round(Int,height/2)-py
                        move(x,y) = move_test_pointer(display,w,((x+dx)/width,(y+dy)/height))
                        function press(key)
                            send_ui_key(display,key,true)
                            send_ui_key(display,key,false)
                        end
                        left,top,span,h = bounds(panel,:name)
                        move(left+span/2,top+h/2)
                        send_ui_button(display,true)
                        send_ui_button(display,false)
                        # Deliver focus, committed characters and shortcuts in one native burst.
                        press(Int('a'))
                        press(0xff09)  # Tab to slider
                        press(0xff53)  # Right
                        send_ui_key(display,0xffe1,true)
                        press(0xff09)  # Shift+Tab back to the field
                        send_ui_key(display,0xffe1,false)
                        press(Int('b'))
                        press(0xff08)  # Backspace
                        press(Int('c'))
                        ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                        await_ui(()->value(panel,:name)=="ac" && value(panel,:level)==4,"ordered text and traversal")
                        @test value(panel,:summary) == "ac 4" && focused(panel) === :name
                        function shortcut(key)
                            send_ui_key(display,0xffe3,true) # Control
                            press(Int(key))
                            send_ui_key(display,0xffe3,false)
                            ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                        end
                        function clipboard_ready()
                            ptr = ccall(H.symbol(w.library,:glfwGetClipboardString),Ptr{UInt8},(Ptr{Cvoid},),w.handle)
                            if ptr != C_NULL && unsafe_string(ptr)=="ac"
                                return true
                            end
                            H.wake!(w)
                            return false
                        end
                        shortcut('a')
                        await_ui(()->selection(panel,:name) == (anchor=0,caret=2),"select all before copy")
                        shortcut('c')
                        if platform === :wayland
                            await_ui(clipboard_ready,"native selection offer after copy")
                        end
                        press(0xff57) # End
                        ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                        await_ui(()->selection(panel,:name) == (anchor=2,caret=2),"caret at end before paste")
                        shortcut('v')
                        await_ui(()->value(panel,:name)=="acac","native clipboard paste")
                        shortcut('z')
                        await_ui(()->value(panel,:name)=="ac","undo pasted selection")
                        shortcut('y')
                        await_ui(()->value(panel,:name)=="acac","redo pasted selection")
                        send_ui_key(display,0xffe1,true)
                        press(0xff51) # Shift+Left twice
                        press(0xff51)
                        send_ui_key(display,0xffe1,false)
                        ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                        await_ui(()->selected_text(panel,:name)=="ac","keyboard range selection")
                        shortcut('x')
                        await_ui(()->value(panel,:name)=="ac","cut selection")
                        @test selection(panel,:name) == (anchor=2,caret=2)
                        await_ui(clipboard_ready,"native selection offer after cut")
                        left,top,span,h = bounds(panel,:level)
                        move(left+span/3,top+h/2)
                        send_ui_button(display,true)
                        move(left+span-1,top+h/2)
                        send_ui_button(display,false)
                        ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                        await_ui(()->any(f->f[1:2]==("ac",10),frames),"slider release and presentation")
                        @test value(panel,:summary) == "ac 10" && focused(panel) === :name
                        sleep(0.2)
                        n,tickets = length(frames),panel.view.sequence
                        sleep(0.4)
                        @test length(frames)==n && panel.view.sequence==tickets
                        @test length(pixels) >= 2
                    end
                    if resize_only || platform === :x11
                        newsize = (216,152)
                        if platform === :x11
                            # The independent X connection stands in for a window manager.
                            xid = ccall(H.symbol(w.library,:glfwGetX11Window),Culong,(Ptr{Cvoid},),w.handle)
                            ccall((:XResizeWindow,libX11),Cint,(Ptr{Cvoid},Culong,Cuint,Cuint),display,xid,newsize[1],newsize[2])
                            ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                        else
                            ccall(H.symbol(w.library,:glfwSetWindowSize),Cvoid,(Ptr{Cvoid},Cint,Cint),w.handle,newsize[1],newsize[2])
                            H.wake!(w)
                        end
                        await_ui(()->panel.size==newsize && last(frames)[3]==newsize,"resize and physical presentation")
                        @test panel.ids == ids
                    end
                finally
                    w.closed || H.request_close!(w)
                end
            end
            try
                @test run_window(panel;platform,target,before_swap=capture) === nothing
            finally
                finished = true
                wait(driver)
            end
            @test !isempty(frames)
            @test panel.view.wake === prior && wake_count[] > 0 && !panel.closed
            @test panel.view.suspended == initially_suspended
        end
    finally
        close(panel)
    end
end

target = Symbol(get(ENV,"VELLUM_UI_RENDERER","cpu"))
include("check_ui_desktop.jl")
include("check_ui_table_wheel.jl")
include("check_ui_about.jl")
with_private_x11(;extent=(640,480)) do directory,_,environment
    withenv(environment...) do
        run(addenv(`$(Base.julia_cmd()) --project=$(dirname(Base.active_project())) $(joinpath(@__DIR__,"check_gtk_modal.jl"))`,"GDK_BACKEND"=>"x11"))
        @testset "About example on X11" check_about_example(:x11)
        @testset "Retained UI on X11" check_ui_window(:x11,target)
        @testset "Two retained window bodies on X11" check_ui_desktop(target)
        @testset "Table wheel on X11" check_ui_table_wheel(target)
        # Leave room for the 380 × 300 table desktop and its initial window decorations.
        with_nested_weston(directory,environment;extent=(520,400),input=true) do socket
            withenv("WAYLAND_DISPLAY"=>socket) do
                run(addenv(`$(Base.julia_cmd()) --project=$(dirname(Base.active_project())) $(joinpath(@__DIR__,"check_gtk_modal.jl"))`,"GDK_BACKEND"=>"wayland"))
                @testset "Retained UI on Wayland" check_ui_window(:wayland,target)
                @testset "Two retained window bodies on Wayland" check_ui_desktop(target;platform=:wayland)
                @testset "Table wheel on Wayland" check_ui_table_wheel(target;platform=:wayland)
            end
        end
        # Kiosk shell fixes clients to its output. Use a floating toplevel for the resize check.
        with_nested_weston(directory,environment;extent=(320,240),shell="desktop-shell.so") do socket
            withenv("WAYLAND_DISPLAY"=>socket) do
                @testset "Wayland retained UI resize" check_ui_window(:wayland,target;resize_only=true)
            end
        end
    end
end
