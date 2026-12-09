@testset "Virtualized tables retain record identity" begin
    for count in (10_000,100_000)
        ids = Ref(0); cells = Ref(0)
        source = TableSource(count, i->(ids[]+=1; "id-$i"), (i,c)->(cells[]+=1; "cell-$i-$c"))
        panel = mount(Table(:table,source);size=(400,360))
        try
            t = panel.widgets[1]
            state = table_state(panel,:table)
            rows = visible_rows(t,state,bounds(panel,:table)[4])
            @test length(panel.ids)==1 && 0<length(rows)<20
            @test ids[]==length(rows) && cells[]==2length(rows)
            id = "id-3"
            node = nodeid(panel,:table)
            @test select_row!(panel,:table,id)
            @test reverse_rows!(panel,:table)
            @test table_state(panel,:table).selected==id
            @test scroll_rows!(panel,:table,count-2)
            @test count-2 in visible_rows(t,table_state(panel,:table),bounds(panel,:table)[4])
            @test VellumUI.checked_row_id(source,VellumUI.source_index(table_state(panel,:table),count-2))==id
            @test resize_column!(panel,:table,0.6)
            @test nodeid(panel,:table)==node
            @test table_state(panel,:table).width≈0.6
            @test_throws ArgumentError select_row!(panel,:table,typemin(Int64))
            @test_throws ArgumentError select_row!(panel,:table,typemax(UInt64))
            @test ids[] <= 6length(rows)+1 && cells[] <= 12length(rows)
            mktempdir() do dir
                desktop = mount_desktop(floating_window(:table,"Table",(0,30,400,360);body=panel);size=(500,450))
                try
                    path = joinpath(dir,"existing.html")
                    write(path,"existing")
                    @test_throws r"Julia callbacks.*IndexedRows" Vellum.savehtml(path,desktop)
                    @test read(path,String)=="existing"
                finally
                    close(desktop)
                end
            end
        finally
            close(panel)
        end
    end
    panel = mount(Table(:table,10_000;row_counts=(10_000,100_000));size=(400,360))
    try
        @test set_row_count!(panel,:table,100_000)
        @test select_row!(panel,:table,99999)
        @test scroll_rows!(panel,:table,100_000)
        @test set_row_count!(panel,:table,10_000)
        state = table_state(panel,:table)
        @test state.selected === nothing
        @test last(visible_rows(panel.widgets[1],state,bounds(panel,:table)[4]))==10_000
        @test_throws ArgumentError select_row!(panel,:table,10001)
        @test_throws ArgumentError select_row!(panel,:table,"other")
        @test value(panel,:table) == state
        @test_throws ArgumentError select_row!(panel,:table,typemax(UInt64))
        @test scroll_rows!(panel,:table,1)
        @test scroll_rows!(panel,:table,10_000)
        @test resize!(panel,(400,600))
        state = table_state(panel,:table)
        @test last(visible_rows(panel.widgets[1],state,bounds(panel,:table)[4]))==10_000
        @test focus!(panel,:table)
        desktop = mount_desktop(floating_window(:table,"Table",(0,30,400,360);body=panel);size=(500,450))
        try
            mktempdir() do dir
                path = joinpath(dir,"panel.html")
                frame = Vellum.snapshot(panel)
                @test Vellum.savehtml(path,panel;target=:canvas,title="Direct table") == path
                html = read(path,String)
                payload = Vellum.JSON.parse(only(match(r"<script type=application/json id=view>(.*?)</script>"s,html).captures))
                @test payload["title"] == "Direct table"
                @test payload["config"]["panelOnly"] === true
                @test payload["config"]["extraWindows"][1]["body"]["focus"] == 0
                Vellum.savehtml(path,panel;target=:canvas,title="Direct table")
                @test read(path,String) == html
                @test Vellum.snapshot(panel) === frame && !panel.closed
            end
        finally
            close(desktop)
        end
    finally
        close(panel)
    end
end

@testset "Extreme integer table scrolling" begin
    panel = mount(Table(:tiny,1;row_counts=(1,100));size=(320,240))
    try
        @test_throws ArgumentError set_row_count!(panel,:tiny,true)
        @test set_row_count!(panel,:tiny,100)
        @test scroll_rows!(panel,:tiny,big(2)^200)
        last = table_state(panel,:tiny).first_row
        @test last > 1
        @test !scroll_rows!(panel,:tiny,typemax(UInt128))
        @test scroll_rows!(panel,:tiny,-big(2)^200)
        @test table_state(panel,:tiny).first_row == 1
        @test !scroll_rows!(panel,:tiny,typemin(Int128))
        x,y,w,h = bounds(panel,:tiny)
        @test scroll_rows!(panel,x+w/2,y+h/2,typemax(UInt128))
        @test table_state(panel,:tiny).first_row == last
        @test !scroll_rows!(panel,x+w/2,y+h/2,big(2)^200)
        @test scroll_rows!(panel,x+w/2,y+h/2,typemin(Int128))
        @test table_state(panel,:tiny).first_row == 1
        @test !scroll_rows!(panel,x+w/2,y+h/2,-big(2)^200)
    finally
        close(panel)
    end
end

@testset "Table scrolling reuses per-row retained groups" begin
    panel = mount(Table(:rows,500;prefix="Item");size=(400,150))
    local panel_fresh
    try
        row_roots(f) = Any[n.operation.nodes.root for n in Vellum.find_node(f.nodes.root,nodeid(panel,:rows)).operation.nodes
                           if n.operation isa Vellum.CompositeGroup && n.operation.offset != (0.0,0.0)]
        f1 = Vellum.snapshot(panel)
        r1 = row_roots(f1)
        @test length(r1) >= 4
        @test scroll_rows!(panel,:rows,2)
        f2 = Vellum.snapshot(panel)
        r2 = row_roots(f2)
        @test length(r2) == length(r1)
        # Rows 2..N-1 from frame 1 keep the exact same SceneTree root when translated up on scroll.
        for i in 1:length(r1)-1
            @test r2[i] === r1[i+1]
        end
        # Pixels match fresh direct rendering when all visible rows come from cached groups (including bottom clip).
        @test select_row!(panel,:rows,4)
        f3 = Vellum.snapshot(panel)
        lock(VellumUI._TABLE_CACHE_LOCK) do
            empty!(VellumUI._TABLE_CACHE)
        end
        panel_fresh = mount(Table(:rows,500;prefix="Item");size=(400,150))
        @test scroll_rows!(panel_fresh,:rows,2)
        @test select_row!(panel_fresh,:rows,4)
        f3_fresh = Vellum.snapshot(panel_fresh)
        @test Vellum.rasterize(f3).data == Vellum.rasterize(f3_fresh).data
        @test reverse_rows!(panel,:rows)
        @test !isempty(row_roots(Vellum.snapshot(panel)))
    finally
        close(panel)
        @isdefined(panel_fresh) && close(panel_fresh)
    end
end
