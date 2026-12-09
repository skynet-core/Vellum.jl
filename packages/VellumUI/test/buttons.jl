@testset "Button activation and checkbox state" begin
    @test_throws ArgumentError Button(:send,"")
    @test_throws ArgumentError CheckBox(:enabled,"\n")
    panel = mount(CheckBox(:lighting,"Lighting";checked=true), Button(:apply,"Apply"),
                  Label(:status,(:lighting,:apply),(lit,n)->string(lit," · ",n));
                  size=(300,162))
    try
        @test value(panel,:status) == "true · 0"
        @test key!(panel,:tab)
        @test focused(panel) === :lighting
        initial = present(panel,0)
        @test !key!(panel,:enter)
        @test key!(panel,:space)
        @test value(panel,:lighting) === false
        @test value(panel,:status) == "false · 0"
        after = present(panel,1)
        x,y,w,h = bounds(panel,:lighting)
        side = min(18,h*0.55,w*0.22)
        left = round(Int,x+min(10,w/8))
        top = round(Int,y+(h-side)/2)
        @test any(after[row,col] != initial[row,col] for row in top+2:top+round(Int,side)-2, col in left+2:left+round(Int,side)-2)
        for (key,target) in ((:lighting,true),(:apply,1))
            x,y,w,h = bounds(panel,key)
            left,center = x+w/4,y+h/2
            before = value(panel,key)
            for (phase,end_x) in ((:cancel,left),(:up,x+w+8))
                pointer!(panel,:down,left,center)
                changed = pointer!(panel,phase,end_x,center)
                @test changed == (key === :apply)
                @test value(panel,key) === before
            end
            pointer!(panel,:down,left,center)
            @test pointer!(panel,:up,left,center)
            @test value(panel,key) === target
            @test !pointer!(panel,:up,left,center)
        end
        @test focused(panel) === :apply
        @test key!(panel,:space)
        @test key!(panel,:enter)
        @test value(panel,:status) == "true · 3"
        # GLFW space press, repeat and release comprise one activation.
        events = [(:glfwSetKeyCallback,(32,0,action,0)) for action in (1,2,0)]
        VellumUI.native_inputs!(panel,nothing,events,Ref((0.0,0.0)))
        @test value(panel,:apply) === 4
        @test resize!(panel,(162,300))
        @test value(panel,:status) == "true · 4"
        present(panel,2)
        @test !pointer!(panel,:move,50,50)
        @test Views.request_work!(panel.view,3) === nothing
    finally
        close(panel)
    end
end

@testset "Button commands, disabling, and static labels" begin
    calls = Int[]
    panel = mount(Button(:run,"Run";enabled=false,command=p -> push!(calls,value(p,:run))),
                  Label(:title,"Hello"))
    try
        @test value(panel,:title) == "Hello"
        @test !enabled(panel,:run)
        @test !key!(panel,:tab)
        @test !activate!(panel,:run)
        @test isempty(calls)
        @test set_enabled!(panel,:run,true)
        @test key!(panel,:tab)
        @test key!(panel,:enter)
        @test calls == [1]
        x,y,w,h = bounds(panel,:run)
        pointer!(panel,:down,x+w/2,y+h/2)
        pointer!(panel,:cancel,0,0)
        @test calls == [1]
        pointer!(panel,:down,x+w/2,y+h/2)
        @test pointer!(panel,:up,x+w/2,y+h/2)
        @test calls == [1,2]
        pointer!(panel,:down,x+w/2,y+h/2)
        @test set_enabled!(panel,:run,false)
        @test !pointer!(panel,:up,x+w/2,y+h/2)
        @test calls == [1,2]
        @test focused(panel) === nothing
        work = Views.request_work!(panel.view,0)
        Views.complete!(panel.view,work); Views.take_ready!(panel.view)
        @test Views.request_work!(panel.view,1) === nothing
        mktempdir() do dir
            err = try
                Vellum.savehtml(joinpath(dir,"bad.html"),panel)
                nothing
            catch e
                e
            end
            @test err isa ArgumentError
            @test occursin("filesystem",sprint(showerror,err))
        end
    finally
        close(panel)
    end
    browser = mount(Button(:disabled,"Disabled";enabled=false),Label(:title,"Hello"))
    try
        specs = VellumUI.browser_widgets(browser)
        @test !specs[1].enabled
        @test specs[2].parts == ["Hello"]
    finally
        close(browser)
    end
end

@testset "Failed button changes preserve state" begin
    fail_layout = Ref(false)
    layout = (key,size) -> fail_layout[] ? error("layout failed") : (10.0,10.0,100.0,30.0)
    panel = mount(Button(:run,"Run");layout)
    try
        focus!(panel,:run)
        pointer!(panel,:down,20,20)
        before = Vellum.snapshot(panel.canvas)
        fail_layout[] = true
        @test_throws ErrorException set_enabled!(panel,:run,false)
        @test enabled(panel,:run)
        @test focused(panel) === :run
        @test panel.capture === :run
        @test Vellum.snapshot(panel.canvas) === before
        @test_throws ErrorException set_caption!(panel,:run,"Changed")
        @test panel.widgets[panel.rows[:run]].caption == "Run"
        @test Vellum.snapshot(panel.canvas) === before
    finally
        close(panel)
    end
end

@testset "Button command re-entry and exceptions" begin
    callback = _ -> nothing
    typed = @inferred Button(:typed,"Typed";command=callback)
    @test typeof(typed).parameters[1] === typeof(callback)
    typed_panel = mount(typed)
    try
        @test (@inferred activate!(typed_panel,typed))
    finally
        close(typed_panel)
    end
    observed = Int[]
    p = mount(Button(:once,"Once";command=panel -> begin
        push!(observed,value(panel,:once))
        @test !activate!(panel,:once)
    end))
    try
        @test activate!(p,:once)
        @test observed == [1]
        @test activate!(p,:once)
        @test observed == [1,2]
        @test isempty(p.commanding)
    finally
        close(p)
    end
    attempts = Ref(0)
    p = mount(Button(:fail,"Fail";command=_ -> begin
        attempts[] += 1
        error("command failed")
    end))
    try
        @test_throws ErrorException activate!(p,:fail)
        @test value(p,:fail) == 1
        @test isempty(p.commanding)
        @test_throws ErrorException activate!(p,:fail)
        @test value(p,:fail) == 2
        @test attempts[] == 2
    finally
        close(p)
    end
end

@testset "Button press keeps shaped captions" begin
    p = mount(Button(:first,"First"),Button(:second,"Second"))
    try
        focus!(p,:first)
        old = Vellum.snapshot(p.canvas)
        x,y,w,h = bounds(p,:first)
        pointer!(p,:down,x+w/2,y+h/2)
        pressed = Vellum.snapshot(p.canvas)
        for key in (:first,:second)
            id = nodeid(p,key)
            @test only(n for n in old.nodes if n.id == id) === only(n for n in pressed.nodes if n.id == id)
        end
        @test Vellum.rasterize(old).data != Vellum.rasterize(pressed).data
        @test pointer!(p,:cancel,0,0)
        @test Vellum.rasterize(Vellum.snapshot(p.canvas)).data == Vellum.rasterize(old).data
    finally
        close(p)
    end
end

@testset "Button capture replacement and failed activation" begin
    p = mount(Button(:first,"First"),Button(:second,"Second"))
    try
        focus!(p,:first)
        x,y,w,h = bounds(p,:first)
        pointer!(p,:down,x+w/2,y+h/2)
        x2,y2,w2,h2 = bounds(p,:second)
        pointer!(p,:down,x2+w2/2,y2+h2/2)
        @test p.capture === :second
        first_overlay = only(n for n in Vellum.snapshot(p.canvas).nodes if n.id == p.button_overlays[:first])
        @test isempty(first_overlay.operation.nodes)
        pointer!(p,:cancel,0,0)
    finally
        close(p)
    end
    p = mount(Button(:fail,"Fail"),Label(:dependent,(:fail,),n -> n == 0 ? "ready" : error("format failed")))
    try
        focus!(p,:fail)
        x,y,w,h = bounds(p,:fail)
        pointer!(p,:down,x+w/2,y+h/2)
        @test_throws ErrorException pointer!(p,:up,x+w/2,y+h/2)
        @test value(p,:fail) == 0
        @test p.capture === nothing
        overlay = only(n for n in Vellum.snapshot(p.canvas).nodes if n.id == p.button_overlays[:fail])
        @test isempty(overlay.operation.nodes)
    finally
        close(p)
    end
end

@testset "Checkbox mark is centered in its indicator" begin
    for side in (13.0,16.0,18.0)
        segments = VellumUI.checkbox_mark_segments(20.0,30.0,side)
        xs = [p for (x1,y1,x2,y2) in segments for p in (x1,x2)]
        ys = [p for (x1,y1,x2,y2) in segments for p in (y1,y2)]
        stroke = max(1,0.10side)
        @test abs((minimum(xs)+maximum(xs))/2-(20+side/2)) < side*0.02
        @test abs((minimum(ys)+maximum(ys))/2-(30+side/2)) < side*0.02
        @test minimum(xs)-stroke/2 > 20 && maximum(xs)+stroke/2 < 20+side
        @test minimum(ys)-stroke/2 > 30 && maximum(ys)+stroke/2 < 30+side
    end
    panel = mount(CheckBox(:check,"Check");size=(160,50))
    try
        before = Vellum.rasterize(Vellum.snapshot(panel))
        VellumUI.activate!(panel,panel.widgets[panel.rows[:check]])
        after = Vellum.rasterize(Vellum.snapshot(panel))
        x,y,w,h = bounds(panel,:check)
        side = min(18,h*0.55,w*0.22)
        left,top = x+min(10,w/8),y+(h-side)/2
        changed = [(col,row) for row in 1:after.height, col in 1:after.width if before[row,col] != after[row,col]]
        @test !isempty(changed)
        xs = first.(changed); ys = last.(changed)
        @test abs((minimum(xs)+maximum(xs)-2)/2-(left+side/2)) <= 1.5
        @test abs((minimum(ys)+maximum(ys)-2)/2-(top+side/2)) <= 1.5
    finally
        close(panel)
    end
end
