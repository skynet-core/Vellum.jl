"""Verify that switching the table size leaves the visible and accessible work bounded."""
function check_browser_table(ws,out,target,page,host)
    standalone = host == "panel"
    width,height = standalone ? (520,450) : (1920,936)
    set_replay_viewport(ws,1;width,height)
    win_key = standalone ? "__panel" : "table"
    win = desktop_window(win_key)
    row(id) = win*" [data-row-id='$id']"
    handle(part) = win*" [data-table='$part']"
    ids() = sort!(evaluate(ws,"window.Module.inputHits("*JSON.json(win_key)*").filter(h=>h.table==='row').map(h=>Number(h.rowId))"))
    focused_id() = evaluate(ws,"(() => { const el = document.activeElement; if (el?.dataset?.rowId) return String(el.dataset.rowId); const f = window.Module?.inputFocus?.(); return f && f.table === 'row' ? String(f.rowId) : null; })()")
    function gesture(selector;kwargs...)
        desktop_gesture(ws,selector;kwargs...)
        desktop_settle(ws,selector)
    end
    counts = Int[]
    for n in (10_000,100_000)
        navigate(ws,"file://"*page*"?rows=$n")
        ready = "location.search==='?rows=$n'&&document.querySelector('main[data-state=ready]')!==null"
        timedwait(()->evaluate(ws,ready)===true,20) === :ok || error("$target $host table did not start")
        desktop_settle(ws,"initial table desktop")
        if !standalone
            @test desktop_rect(ws,win) === nothing
            gesture(desktop_launcher("table"))
        end
        @test desktop_rect(ws,win) !== nothing
        @test all(id->(evaluate(ws,"window.uiTrace.$id")>0)==(id==target),("canvas","webgl2","webgpu"))
        gesture(win*" [aria-label='Show $n rows']")
        initial = ids()
        @test initial == collect(1:length(initial))
        @test 10 <= length(initial) <= 20
        @test occursin("of $n",desktop_property(ws,handle("scroll"),"ariaValueText"))
        gesture(row(3))
        @test desktop_property(ws,row(3),"ariaPressed") == "true"

        press_browser_key(ws,"End","End",35)
        desktop_settle(ws,"keyboard select last record")
        @test focused_id() == string(n)
        @test desktop_property(ws,row(n),"ariaPressed") == "true"
        @test 3 ∉ ids() && length(ids()) == length(initial)
        press_browser_key(ws,"Home","Home",36)
        desktop_settle(ws,"keyboard select first record")
        @test focused_id() == "1"
        @test ids() == initial

        protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=true,maxTouchPoints=1))
        try
            tx,ty,tw,th = desktop_rect(ws,row(6))
            touch(type,y) = protocol(ws,"Input.dispatchTouchEvent",
                (;type,touchPoints=type=="touchEnd" ? [] : [(x=tx+tw/2,y)]))
            touch("touchStart",ty+th/2)
            touch("touchMove",ty+th/2-72)
            touch("touchEnd",0)
            desktop_settle(ws,"touch scroll table")
            @test first(ids()) > 1 && length(ids()) == length(initial)
        finally
            protocol(ws,"Emulation.setTouchEmulationEnabled",(enabled=false,))
        end
        gesture(handle("scroll"))
        press_browser_key(ws,"Home","Home",36)
        desktop_settle(ws,"return to first visible row")
        gesture(row(3))

        gesture(handle("reverse"))
        @test last(ids()) == n && !(3 in ids())
        gesture(handle("scroll"))
        press_browser_key(ws,"End","End",35)
        desktop_settle(ws,"scroll to selected record")
        visible = ids()
        @test first(visible) == 1 && 3 in visible
        @test length(visible) == length(initial)
        @test desktop_property(ws,row(3),"ariaPressed") == "true"
        selected = desktop_shot(ws,out,target,"table-$host-selected-$n")
        x,y,w,h = desktop_rect(ws,row(3))
        color = selected[round(Int,y+h/2),round(Int,x+w-25)]
        @test maximum(abs.((Int(color.r),Int(color.g),Int(color.b)).-(142,209,255))) <= 3

        resize_handle = handle("resize")
        initial_width = desktop_property(ws,resize_handle,"ariaValueText")
        gesture(resize_handle;dx=70)
        @test desktop_property(ws,resize_handle,"ariaValueText") != initial_width
        @test ids() == visible
        @test desktop_property(ws,row(3),"ariaPressed") == "true"
        resized = desktop_shot(ws,out,target,"table-$host-resized-$n")
        @test desktop_changed(selected,resized,desktop_rect(ws,win);threshold=18) > 100

        counters = @browser [window.uiTrace.raf,window.uiTrace.canvas,window.uiTrace.webgl2,window.uiTrace.webgpu,
            document.querySelector("main").dataset.frames,document.querySelector("main").dataset.pending]
        before = evaluate(ws,counters)
        sleep(0.5)
        @test evaluate(ws,counters) == before
        @test last(before) == "0"
        push!(counts,length(visible))
    end
    @test counts[1] == counts[2]
    return Tuple(counts)
end

"""Replay the demo table and the same public widget exported in a consumer desktop."""
function check_browser_tables(ws,out)
    ui = VellumUI
    mktempdir() do dir
        new_panel() = ui.mount(ui.Table(:records,10_000;row_counts=(10_000,100_000));size=(520,450))
        panel = new_panel()
        standalone_panel = new_panel()
        try
            spec = ui.floating_window(:table,"Table",(410,100,520,450);open=false,body=panel)
            desktop = ui.mount_desktop(spec;size=(1920,936))
            try
                for target in ("canvas","webgl2","webgpu")
                    @testset "$target virtual table" begin
                        demo = ui.save_desktop(joinpath(dir,"demo-table-$target.html");target=Symbol(target))
                        consumer = Vellum.savehtml(joinpath(dir,"consumer-table-$target.html"),desktop;target=Symbol(target))
                        standalone = Vellum.savehtml(joinpath(dir,"panel-table-$target.html"),standalone_panel;target=Symbol(target))
                        @test check_browser_table(ws,out,target,demo,"demo") ==
                            check_browser_table(ws,out,target,consumer,"consumer")
                        check_browser_table(ws,out,target,standalone,"panel")
                    end
                end
            finally
                close(desktop)
            end
        finally
            close(standalone_panel)
            close(panel)
        end
    end
end
