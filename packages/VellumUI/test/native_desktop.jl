@testset "Retained native desktop" begin
    wakes = Ref(0)
    first = mount(TextField(:name;text="one"),Slider(:level,0:10;value=2);size=(200,120))
    second = mount(TextField(:name;text="two");size=(200,120))
    d = mount_desktop(floating_window(:first,"First",(20,50,220,160);body=first),
                      floating_window(:second,"Second",(100,80,220,160);body=second);
                      size=(450,300),wake=()->(wakes[]+=1))
    try
        ids = (nodeid(first,:name),nodeid(second,:name))
        work = Views.request_work!(d.view,0)
        @test work !== nothing
        image = Vellum.rasterize(work.frame;target=:cpu)
        @test Views.complete!(d.view,work)
        @test Views.take_ready!(d.view) === work
        @test Views.next_work_time(d.view,0) === nothing
        # Click the overlapped content: only the top panel receives the text.
        x,y,w,h = bounds(second,:name)
        pointer!(d,:down,100+x+5,80+28+y+5)
        pointer!(d,:up,100+x+5,80+28+y+5)
        input_text!(d,"X")
        @test value(second,:name) != "two"
        @test value(first,:name) == "one"
        # Raise the rear window through its exposed title and edit it.
        pointer!(d,:down,60,60); pointer!(d,:up,60,60)
        x,y,w,h = bounds(first,:name)
        pointer!(d,:down,20+x+5,50+28+y+5); pointer!(d,:up,20+x+5,50+28+y+5)
        input_text!(d,"Y")
        @test value(first,:name) != "one"
        @test (nodeid(first,:name),nodeid(second,:name)) == ids
        @test Vellum.rasterize(Vellum.snapshot(d.canvas);target=:cpu).data != image.data
        # Close and reopen via the persistent picker.
        pointer!(d,:down,230,60); pointer!(d,:up,230,60)
        @test !d.picker[1].open
        pointer!(d,:down,10,10); pointer!(d,:up,10,10)
        @test d.picker[1].open
        @test value(first,:name) != "one"
        resize!(d,(100,250))
        @test d.picker[1].y >= 56
        focus!(second,:name); input_text!(second,"Z")
        @test d.dirty[]
        VellumUI.sync_present!(d)
        @test !d.dirty[]
        @test wakes[] > 0
    finally
        close(d); close(first); close(second)
    end
end

@testset "Desktop ownership and pending snapshots" begin
    p = mount(TextField(:text);size=(220,130))
    spec = floating_window(:p,"Panel",(10,35,200,120);body=p)
    d = mount_desktop(spec;size=(300,220))
    try
        @test_throws ArgumentError mount_desktop(spec)
        @test_throws ArgumentError run_window(p)
        initial = Vellum.snapshot(d)
        focus!(p,:text); input_text!(p,"changed")
        @test Vellum.snapshot(d).revision > initial.revision
        work = Views.request_work!(d.view,0)
        Views.complete!(d.view,work); Views.take_ready!(d.view)
        settled = Vellum.snapshot(d)
        @test !pointer!(d,:move,0,0)
        @test !pointer!(d,:down,70,45)
        @test !pointer!(d,:move,70,45)
        @test !pointer!(d,:up,70,45)
        @test !key!(d,:unknown)
        @test !resize!(d,d.size)
        @test Vellum.snapshot(d) === settled
        @test Views.request_work!(d.view,1) === nothing
    finally
        close(d)
    end
    d2 = mount_desktop(spec;size=(300,220))
    close(d2); close(p)
end

@testset "Native input publishes one desktop frame per callback batch" begin
    panel = mount(TextField(:name))
    desktop = mount_desktop(floating_window(:editor,"Editor",(10,40,200,140);body=panel);size=(400,300))
    try
        win = only(desktop.windows)
        position = Ref((60.0,52.0))
        initial = Vellum.snapshot(desktop)
        x,y,_,_ = bounds(panel,:name)
        down = :glfwSetMouseButtonCallback => (0,1,0)
        up = :glfwSetMouseButtonCallback => (0,0,0)
        # Drag the title, then click the field at its new position in this same poll.
        events = (down, :glfwSetCursorPosCallback => (80.0,55.0),
                  :glfwSetCursorPosCallback => (90.0,62.0), up,
                  :glfwSetCursorPosCallback => (40+x+4,50+win.spec.titleHeight+y+4), down, up,
                  :glfwSetCharCallback => (Int('a'),), :glfwSetCharCallback => (Int('b'),))
        VellumUI.with_native_input_batch(desktop) do
            VellumUI.native_inputs!(desktop,nothing,events,position)
        end
        @test (win.x,win.y) == (40,50)
        @test value(panel,:name) == "ab"
        frame = Vellum.snapshot(desktop)
        @test frame.revision == initial.revision+1
        VellumUI.with_native_input_batch(desktop) do
            VellumUI.native_inputs!(desktop,nothing,(),position)
        end
        @test Vellum.snapshot(desktop) === frame
        # An explicit snapshot during a callback includes edits already delivered.
        VellumUI.with_native_input_batch(desktop) do
            input_text!(desktop,"c")
            @test Vellum.snapshot(desktop).revision == frame.revision+1
            input_text!(desktop,"d")
        end
        @test Vellum.snapshot(desktop).revision == frame.revision+2
        # Consecutive pointer moves in a Vector batch coalesce while preserving button order.
        vector_events = Pair{Symbol,Tuple}[
            :glfwSetCursorPosCallback => (40+x+4,50+win.spec.titleHeight+y+4),
            down,
            :glfwSetCursorPosCallback => (10.0,10.0),
            :glfwSetCursorPosCallback => (60.0,65.0),
            :glfwSetCursorPosCallback => (45.0,55.0),
            up,
        ]
        VellumUI.apply_native_batch!(desktop,nothing,vector_events,position,(400,300))
        @test position[] == (45.0,55.0)
        wake_hits = Ref(0)
        hook = VellumUI.PanelWindowWake(nothing,() -> (wake_hits[] += 1))
        @atomic hook.muted = true
        hook()
        @test wake_hits[] == 1
    finally
        close(desktop)
        close(panel)
    end
end

@testset "Failed desktop mount restores panel" begin
    p = mount(TextField(:text);size=(180,100))
    focus!(p,:text)
    bad = floating_window(:bad,string(Char(0x10ffff)),(10,40,250,150);body=p)
    refs = Set(keys(p.text_font.references))
    emojis = Set(keys(p.text_font.emoji_references))
    @test_throws ArgumentError mount_desktop(bad;size=(300,240))
    @test Set(keys(p.text_font.references)) == refs
    @test Set(keys(p.text_font.emoji_references)) == emojis
    @test p.size == (180,100)
    @test focused(p) === :text
    d = mount_desktop(floating_window(:good,"Good",(10,40,200,120);body=p);size=(300,240))
    close(d); close(p)
end

@testset "Plain text desktop bodies" begin
    d = mount_desktop(floating_window(:notes,"Notes",(10,40,190,100);body="Hello"),
                      floating_window(:empty,"Empty",(40,80,190,100);body="");size=(320,240))
    try
        @test d.focus === nothing
        @test Vellum.rasterize(Vellum.snapshot(d);target=:cpu) !== nothing
        pointer!(d,:down,70,120)
        @test !pointer!(d,:cancel,0,0)
        @test d.focus === nothing
        pointer!(d,:down,10,10); pointer!(d,:up,10,10)
        @test !d.picker[1].open
        pointer!(d,:down,10,10); pointer!(d,:up,10,10)
        @test d.picker[1].open
    finally
        close(d)
    end
end

@testset "Text window owns focus when raised" begin
    p = mount(TextField(:text))
    d = mount_desktop(floating_window(:panel,"Panel",(10,40,180,130);body=p),
                      floating_window(:notes,"Notes",(60,70,180,130);body="Notes");size=(320,240))
    try
        @test !input_text!(d,"lost")
        pointer!(d,:down,50,50); pointer!(d,:up,50,50)
        x,y,_,_ = bounds(p,:text)
        pointer!(d,:down,10+x+4,40+28+y+4); pointer!(d,:up,10+x+4,40+28+y+4)
        @test focused(p) === :text
        pointer!(d,:down,200,80); pointer!(d,:up,200,80)
        @test !input_text!(d,"lost")
        @test value(p,:text) == ""
        pointer!(d,:down,50,50); pointer!(d,:up,50,50)
        @test focused(p) === :text
        @test input_text!(d,"restored")
    finally
        close(d); close(p)
    end
end

@testset "Standalone host reserves panel against concurrent mounts" begin
    p = mount(TextField(:field))
    spec = floating_window(:field,"Field",(10,40,200,120);body=p)
    entered = Channel{Nothing}(1)
    release = Channel{Nothing}(1)
    task = @async VellumUI.with_standalone_panel(p) do
        put!(entered,nothing)
        take!(release)
    end
    try
        take!(entered)
        @test_throws ArgumentError mount_desktop(spec)
        @test_throws ArgumentError VellumUI.with_standalone_panel(() -> nothing,p)
    finally
        put!(release,nothing)
        wait(task)
    end
    d = mount_desktop(spec)
    @test_throws ArgumentError VellumUI.with_standalone_panel(() -> nothing,p)
    # Exact Real coordinates are accepted without narrowing capture coordinates.
    @test !pointer!(d,:down,big"50.0",big"50.0")
    @test !pointer!(d,:up,big"50.0",big"50.0")
    close(d)
    @test_throws ErrorException VellumUI.with_standalone_panel(() -> error("host failure"),p)
    d = mount_desktop(spec)
    close(d); close(p)
end

@testset "Font resources released on desktop detach" begin
    p = mount(TextField(:text;text="Hello"))
    own = Set(keys(p.text_font.references))
    icons = Set(keys(p.text_font.emoji_references))
    try
        for i in 1:8
            d = mount_desktop(floating_window(:panel,"Panel",(10,40,250,150);body=p);size=(320,240))
            @test length(p.text_font.references) == length(own)+1
            close(d)
            @test Set(keys(p.text_font.references)) == own
            @test Set(keys(p.text_font.emoji_references)) == icons
        end
    finally
        close(p)
    end
end

@testset "Eight-way desktop resize keeps opposite anchors" begin
    for (edge,start,expected) in (
        (:nw,(101,101),(120,115,180,105)), (:n,(200,101),(100,115,200,105)),
        (:ne,(299,101),(100,115,220,105)), (:w,(101,150),(120,100,180,120)),
        (:e,(299,150),(100,100,220,120)), (:sw,(101,219),(120,100,180,135)),
        (:s,(200,219),(100,100,200,135)), (:se,(299,219),(100,100,220,135)))
        panel = mount(Label(:body,"resize"))
        d = mount_desktop(floating_window(:p,"Panel",(100,100,200,120);body=panel);size=(500,400))
        try
            pointer!(d,:down,start...)
            pointer!(d,:move,start[1]+20,start[2]+15)
            pointer!(d,:up,start[1]+20,start[2]+15)
            win = only(d.windows)
            @test (win.x,win.y,win.w,win.h) == expected
        finally
            close(d); close(panel)
        end
    end
    @test VellumUI.resize_axis(100.0,300.0,500.0,80.0,0.0,500.0,1.0,0.0) == (220.0,300.0)
    @test VellumUI.resize_axis(100.0,300.0,-500.0,80.0,0.0,500.0,0.0,1.0) == (100.0,180.0)
    @test !isempty(VellumUI.resize_axis_wasm())
end
