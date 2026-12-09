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

with_private_x11(;extent=(800,700)) do directory,_,environment
    withenv(environment...) do
        @testset "Code Example native X11 CPU" begin
            H = Vellum.GLHost
            opened = String[]
            panel = code_example(opener=u->push!(opened,u))
            desktop = mount_desktop(floating_window(:code,"Code Example",(20,40,400,500);body=panel);size=(600,600))
            window = Ref{Union{Nothing,H.Window}}(nothing)
            frames = UInt[]
            capture(w,d,image) = (window[]=w; push!(frames,hash(image.data)); nothing)
            try
                with_test_input() do display
                    finished = false
                    driver = @async begin
                        await_ui(()->finished || !isnothing(window[]),"initial frame")
                        finished && return
                        w = window[]
                        try
                            width,height = H.window_size(w)
                            focus_test_window(display,move_test_pointer(display,w,(0.5,0.5)),:x11)
                            sleep(0.1)
                            px,py = H.cursor_position(w)
                            dx,dy = round(Int,width/2)-px,round(Int,height/2)-py
                            move(x,y) = move_test_pointer(display,w,((x+dx)/width,(y+dy)/height))
                            function click(x,y)
                                move(x,y)
                                await_ui(()->begin px,py=H.cursor_position(w); abs(px-x)<=1 && abs(py-y)<=1 end,"pointer")
                                send_ui_button(display,true); send_ui_button(display,false)
                                ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                            end
                            function row(key)
                                x,y,span,h = bounds(panel,key)
                                return (20+x+span/2,40+28+y+h/2)
                            end
                            click(row(:plus)...)
                            await_ui(()->value(panel,:age)==43,"increment")
                            @assert value(panel,:message)=="Arthur is 43"
                            ax,ay,aw,ah = bounds(panel,:age)
                            click(20+ax+aw/2,40+28+ay+ah/2)
                            await_ui(()->focused(panel)===:age,"age focus")
                            send_ui_key(display,0xffe3,true)
                            send_ui_key(display,Int('a'),true); send_ui_key(display,Int('a'),false)
                            send_ui_key(display,0xffe3,false)
                            for ch in "12"
                                send_ui_key(display,Int(ch),true); send_ui_key(display,Int(ch),false)
                            end
                            ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                            await_ui(()->value(panel,:age)==12,"set age")
                            click(20+ax+20+10+9,40+28+ay+ah/2)
                            send_ui_key(display,Int('0'),true); send_ui_key(display,Int('0'),false)
                            ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                            await_ui(()->value(panel,:age)==102,"insert at clicked age caret")
                            @assert value(panel,:message)=="Arthur is 102"
                            click(row(:name)...)
                            await_ui(()->focused(panel)===:name,"name focus")
                            send_ui_key(display,Int('x'),true); send_ui_key(display,Int('x'),false); ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                            await_ui(()->occursin('x',value(panel,:name)),"name edit")
                            saved = value(panel,:message)
                            click(row(:theme)...)
                            await_ui(()->value(panel,:theme)===true,"expand theme")
                            await_ui(()->length(frames)>=4,"light theme presentation")
                            before = last(frames)
                            tx,ty,tw,th = bounds(panel,:code_theme)
                            click(20+tx+3tw/4,40+28+ty+th/10)
                            await_ui(()->code_theme_palette(panel,:code_theme)==:dark,"dark theme")
                            await_ui(()->last(frames)!=before,"dark theme presentation")
                            click(row(:source)...)
                            await_ui(()->length(opened)==1 && focused(panel)===:source,"source link activation")
                            @assert only(opened) == "https://github.com/skynet-core/Vellum.jl"
                            @assert panel.link_return === :source && !panel.link_awaiting
                            root = ccall((:XDefaultRootWindow,libX11),Culong,(Ptr{Cvoid},),display)
                            focus_test_window(display,root,:x11)
                            ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                            await_ui(()->focused(panel)===nothing,"focus lost after navigation")
                            @assert panel.link_return === :source && panel.link_awaiting
                            xid = ccall(H.symbol(w.library,:glfwGetX11Window),Culong,(Ptr{Cvoid},),w.handle)
                            focus_test_window(display,xid,:x11)
                            ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                            await_ui(()->focused(panel)===:source,"link focus restored")
                            click(row(:name)...)
                            await_ui(()->focused(panel)===:name,"name focus before close")
                            click(410,50)
                            await_ui(()->!desktop.windows[1].open,"close")
                            click(10,10)
                            await_ui(()->desktop.windows[1].open && focused(panel)===:name,"reopen and restore focus")
                            @assert value(panel,:message)==saved
                            @assert code_theme_palette(panel,:code_theme)==:dark
                            sleep(0.2); present,seq=length(frames),desktop.view.sequence; sleep(0.3)
                            @assert length(frames)==present && desktop.view.sequence==seq
                        finally
                            w.closed || H.request_close!(w)
                        end
                    end
                    try
                        @test run_window(desktop;platform=:x11,target=:cpu,before_swap=capture) === nothing
                    finally
                        finished=true; wait(driver)
                    end
                    @test length(unique(frames)) >= 3
                end
            finally
                close(desktop); close(panel)
            end
        end
        @testset "Displayed Julia example on X11" begin
            model = code_example()
            source = join([model.widgets[model.rows[Symbol("line",i)]].text for i in 1:8],"\n")
            close(model)
            presented = Ref(0)
            function inspect(window,panel,image)
                @test value(panel,:message) == "Arthur is 42"
                presented[] += 1
                Vellum.GLHost.request_close!(window)
            end
            sandbox = Module(:DisplayedCodeExample)
            Core.eval(sandbox,:(const inspect = $inspect))
            controlled = replace(source,"run_window(p)" => "run_window(p;platform=:x11,before_swap=inspect)")
            Base.include_string(sandbox,controlled,"Code Example")
            @test presented[] > 0
        end
    end
end
