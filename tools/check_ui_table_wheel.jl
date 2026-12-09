"""Deliver wheel input through a private X11 display or nested Wayland compositor to an offset floating Table and verify presented rows."""
function check_ui_table_wheel(target;platform=:x11)
    H = Vellum.GLHost
    panel = mount(Table(:rows,100);size=(320,212))
    scroll_rows!(panel,:rows,40); select_row!(panel,:rows,5); focus!(panel,:rows)
    spec = floating_window(:table,"Table",(30,40,320,240);body=panel)
    desktop = mount_desktop(spec;size=(380,300))
    handle = Ref{Union{Nothing,H.Window}}(nothing)
    frames = UInt[]
    capture(w,d,image) = (handle[]=w; push!(frames,hash(image.data)); nothing)
    try
        with_test_input() do display
            finished = false
            driver = @async begin
                await_ui(()->finished || !isnothing(handle[]),"first wheel frame")
                finished && return
                w = handle[]
                try
                    width,height = H.window_size(w)
                    focus_test_window(display,move_test_pointer(display,w,(0.5,0.5)),platform)
                    sleep(0.1)
                    px,py = H.cursor_position(w)
                    dx,dy = round(Int,width/2)-px,round(Int,height/2)-py
                    move(x,y) = move_test_pointer(display,w,((x+dx)/width,(y+dy)/height))
                    function wheel(button)
                        ccall((:XTestFakeButtonEvent,"libXtst.so.6"),Cint,(Ptr{Cvoid},Cuint,Cint,Culong),display,button,1,0)
                        ccall((:XTestFakeButtonEvent,"libXtst.so.6"),Cint,(Ptr{Cvoid},Cuint,Cint,Culong),display,button,0,0)
                        ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                    end
                    x,y,span,h = bounds(panel,:rows)
                    # Window-manager focus can clear the initial programmatic focus.
                    # Focus the table through its inert column header after startup.
                    hx,hy = spec.x+x+20,spec.y+spec.titleHeight+y+36
                    move(hx,hy)
                    await_ui(()->begin px,py=H.cursor_position(w); abs(px-hx)<=1 && abs(py-hy)<=1 end,"pointer over table header")
                    send_ui_button(display,true); send_ui_button(display,false)
                    ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                    await_ui(()->focused(panel) === :rows,"table focus")
                    tx,ty = spec.x+x+span/2,spec.y+spec.titleHeight+y+h/2
                    move(tx,ty)
                    await_ui(()->begin px,py=H.cursor_position(w); abs(px-tx)<=1 && abs(py-ty)<=1 end,"pointer over table")
                    before = last(frames)
                    wheel(4)
                    await_ui(()->table_state(panel,:rows).first_row==39,"wheel up")
                    await_ui(()->last(frames)!=before,"wheel presentation")
                    @assert table_state(panel,:rows).selected == 5 && focused(panel) === :rows
                    move(5,290)
                    await_ui(()->begin px,py=H.cursor_position(w); abs(px-5)<=1 && abs(py-290)<=1 end,"pointer outside table")
                    sleep(0.2); count,sequence = length(frames),desktop.view.sequence
                    wheel(5); sleep(0.3)
                    @assert table_state(panel,:rows).first_row==39
                    @assert length(frames)==count && desktop.view.sequence==sequence
                    move(tx,ty)
                    await_ui(()->begin px,py=H.cursor_position(w); abs(px-tx)<=1 && abs(py-ty)<=1 end,"pointer returned to table")
                    wheel(5)
                    await_ui(()->table_state(panel,:rows).first_row==40,"wheel down")
                finally
                    w.closed || H.request_close!(w)
                end
            end
            try
                @test run_window(desktop;platform,target,before_swap=capture) === nothing
            finally
                finished = true; wait(driver)
            end
            @test length(unique(frames)) >= 2
        end
    finally
        close(desktop); close(panel)
    end
end
