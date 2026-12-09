using Test, Vellum, VellumUI, VellumMeshIO, VellumScene3D, GLFW_jll
include(joinpath(@__DIR__,"..","..","..","tools","ci_wsi.jl"))
include(joinpath(@__DIR__,"..","..","..","tools","x11_test_input.jl"))

function await_editor(f,description)
    timedwait(f,20;pollint=0.01) === :ok || error("timed out waiting for $description")
end

function key_event(display,keysym,down)
    code = ccall((:XKeysymToKeycode,libX11),Cuchar,(Ptr{Cvoid},Culong),display,keysym)
    code != 0 || error("unknown keysym $keysym")
    # Advance X server event time across consecutive presses of the same keycode.
    ccall((:XTestFakeKeyEvent,"libXtst.so.6"),Cint,(Ptr{Cvoid},Cuint,Cint,Culong),display,code,down,down ? 2 : 0)
end

function check_editor_window(platform)
    host = Vellum.GLHost
    tool = MeshTool(SceneCPU();size=(64,48),camera=Camera((0,0,0),(0,0,2),(0,1,0)))
    editor = mount_mesh_editor(tool;path="triangle.obj",size=(480,280))
    frames = String[]
    center = Vector{UInt8}[]
    window = Ref{Union{Nothing,host.Window}}(nothing)
    function capture(win,model,image)
        @test model === editor
        push!(frames,editor.status)
        r = VellumUI.bounds(editor,:viewport)
        w,h = host.window_size(win)
        x = floor(Int,(r[1]+r[3]/2)*image.width/w)
        y = floor(Int,(r[2]+r[4]/2)*image.height/h)
        index = 4*(image.width*y+x)
        push!(center,image.data[index+1:index+4])
        window[] = win
    end
    try
        with_test_input() do display
            finished = false
            driver = @async begin
                await_editor(()->finished || !isnothing(window[]),"first mesh editor frame")
                finished && return
                win = window[]
                try
                    width,height = host.window_size(win)
                    destination = move_test_pointer(display,win,(0.5,0.5))
                    focus_test_window(display,destination,platform)
                    sleep(0.2)
                    px,py = host.cursor_position(win)
                    dx,dy = round(Int,width/2)-px,round(Int,height/2)-py
                    sync() = ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                    function click(key)
                        x,y,w,h = VellumUI.bounds(editor,key)
                        move_test_pointer(display,win,((x+w/2+dx)/width,(y+h/2+dy)/height))
                        for down in (true,false)
                            ccall((:XTestFakeButtonEvent,"libXtst.so.6"),Cint,(Ptr{Cvoid},Cuint,Cint,Culong),display,1,down,0)
                        end
                        sync()
                    end
                    click(:import)
                    await_editor(()->startswith(last(frames),"Imported"),"native Import")
                    for allowed in (true,false)
                        key_event(display,0xffc3,true)  # F6
                        key_event(display,0xffc3,false)
                        sync()
                        await_editor(()->editor.allow_loss == allowed,"loss-policy shortcut")
                        @test editor.allow_loss == allowed
                    end
                    click(:preview)
                    await_editor(()->startswith(last(frames),"Preview ready"),"native preview")
                    @test last(center) == [204,204,204,255]
                    click(:viewport)
                    await_editor(()->startswith(last(frames),"Object 1"),"native pick")
                    @test tool.selection == (id=1,depth=2.0)
                    click(:path)
                    key_event(display,0xffe3,true)
                    key_event(display,Int('a'),true)
                    key_event(display,Int('a'),false)
                    key_event(display,0xffe3,false)
                    filename = string(platform,".glb")
                    for c in filename
                        key_event(display,Int(c),true)
                        key_event(display,Int(c),false)
                    end
                    sync()
                    await_editor(()->VellumUI.value(editor.panel,:path)==filename,"new export path")
                    click(:export)
                    await_editor(()->startswith(last(frames),"Exported"),"native Export")
                    @test readmesh(filename) isa GLTFAsset
                    sleep(0.15)
                    before = length(frames),editor.panel.view.sequence
                    sleep(0.4)
                    @test (length(frames),editor.panel.view.sequence) == before
                finally
                    win.closed || host.request_close!(win)
                end
            end
            try
                VellumUI.run_window(editor;platform,before_swap=capture)
            finally
                finished = true
                wait(driver)
            end
            @test any(startswith("Exported"), frames)
        end
    finally
        close(editor)
        close(tool)
    end
end

with_private_x11(;extent=(640,480)) do directory,_,environment
    cd(directory) do
        write("triangle.obj","v -1 -1 2\nv 1 -1 2\nv 0 1 2\nf 1 2 3\n")
        withenv(environment...) do
            @testset "Native mesh editor on X11" check_editor_window(:x11)
            with_nested_weston(directory,environment;extent=(600,400),input=true) do socket
                withenv("WAYLAND_DISPLAY"=>socket) do
                    @testset "Native mesh editor on Wayland" check_editor_window(:wayland)
                end
            end
        end
    end
end
