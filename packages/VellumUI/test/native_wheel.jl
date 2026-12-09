using Test, VellumUI
import Vellum

"""Deliver callback tuples with GLFW's concrete C argument types."""
function wheel_events(owner,position,events...)
    VellumUI.native_inputs!(owner,nothing,collect(events),position)
end
wheel_move(x,y) = :glfwSetCursorPosCallback => (Cdouble(x),Cdouble(y))
wheel_step(y;x=0) = :glfwSetScrollCallback => (Cdouble(x),Cdouble(y))

@testset "Native fractional table wheel" begin
    p = mount(Table(:records,100);size=(300,240))
    try
        scroll_rows!(p,:records,40); select_row!(p,:records,5); focus!(p,:records)
        x,y,w,h = bounds(p,:records)
        pos = Ref((Cdouble(x+w/2),Cdouble(y+h/2)))
        original = Vellum.snapshot(p)
        wheel_events(p,pos,wheel_step(0.5))
        @test table_state(p,:records).first_row == 40
        @test Vellum.snapshot(p) === original
        wheel_events(p,pos,wheel_step(0.5))
        @test table_state(p,:records).first_row == 39
        @test table_state(p,:records).selected == 5 && focused(p) === :records
        @test Vellum.snapshot(p) !== original
        wheel_events(p,pos,wheel_step(-1))
        @test table_state(p,:records).first_row == 40
        last = Vellum.snapshot(p)
        wheel_events(p,pos,wheel_step(0;x=3),wheel_step(0),wheel_move(0,0),wheel_step(5))
        @test Vellum.snapshot(p) === last
        @test table_state(p,:records).first_row == 40
        wheel_events(p,pos,wheel_move(x+w/2,y+h/2),wheel_step(1e300))
        @test table_state(p,:records).first_row == 1
        first = Vellum.snapshot(p)
        wheel_events(p,pos,wheel_step(0.5),wheel_step(-0.5))
        @test Vellum.snapshot(p) === first
        wheel_events(p,pos,wheel_step(-0.5))
        @test table_state(p,:records).first_row == 2
        @test_throws ArgumentError VellumUI.scroll_wheel!(p,x,y,NaN)
    finally
        close(p)
    end
end

@testset "Desktop wheel uses topmost hovered body" begin
    a = mount(Table(:rows,100);size=(260,220))
    b = mount(Table(:rows,100);size=(260,220))
    cover = floating_window(:cover,"Cover",(180,90,140,100);body="Notes")
    wa = floating_window(:a,"A",(50,50,260,220);body=a)
    wb = floating_window(:b,"B",(360,50,260,220);body=b)
    wake = Ref(0)
    d = mount_desktop(wa,wb,cover;size=(700,400),wake=()->(wake[]+=1))
    try
        scroll_rows!(a,:rows,40); scroll_rows!(b,:rows,40); focus!(a,:rows)
        VellumUI.sync_present!(d)
        ax,ay,aw,ah = bounds(a,:rows); bx,by,bw,bh = bounds(b,:rows)
        A = (wa.x+ax+aw/4,wa.y+wa.titleHeight+ay+ah/2)
        B = (wb.x+bx+bw/2,wb.y+wb.titleHeight+by+bh/2)
        pos = Ref((Cdouble(A[1]),Cdouble(A[2])))
        original = Vellum.snapshot(d.canvas); count = wake[]
        wheel_events(d,pos,wheel_step(0.5),wheel_move(B...),wheel_step(0.5))
        @test table_state(a,:rows).first_row == table_state(b,:rows).first_row == 40
        @test Vellum.snapshot(d.canvas) === original && wake[] == count
        wheel_events(d,pos,wheel_move(A...),wheel_step(0.5))
        @test table_state(a,:rows).first_row == 39
        @test table_state(b,:rows).first_row == 40 && focused(a) === :rows
        wheel_events(d,pos,wheel_move(B...),wheel_step(0.5))
        @test table_state(b,:rows).first_row == 39
        blocked = Vellum.snapshot(d.canvas); count = wake[]
        wheel_events(d,pos,wheel_move(200,110),wheel_step(-1),wheel_move(65,55),wheel_step(-1),wheel_move(690,350),wheel_step(-1))
        @test table_state(a,:rows).first_row == table_state(b,:rows).first_row == 39
        @test Vellum.snapshot(d.canvas) === blocked && wake[] == count
        # Click the visible close button center; the outer six pixels resize the window.
        close_x, close_y = cover.x+cover.w-cover.titleHeight/2, cover.y+cover.titleHeight/2
        pointer!(d,:down,close_x,close_y); pointer!(d,:up,close_x,close_y)
        @test !only(filter(w->w.spec.key=="cover",d.windows)).open
        wheel_events(d,pos,wheel_move(200,110),wheel_step(-1))
        @test table_state(a,:rows).first_row == 40
    finally
        close(d); close(a); close(b)
    end
end

@testset "Wheel fraction is transactional" begin
    fail = Ref(false)
    source = TableSource(100,i->i,(i,c)->(fail[] && error("row failure"); string(i)))
    p = mount(Table(:rows,source);size=(300,240))
    try
        scroll_rows!(p,:rows,40)
        x,y,w,h = bounds(p,:rows); x+=w/2; y+=h/2
        @test !VellumUI.scroll_wheel!(p,x,y,0.5)
        prior = Vellum.snapshot(p); fail[] = true
        @test_throws ErrorException VellumUI.scroll_wheel!(p,x,y,0.5)
        @test Vellum.snapshot(p) === prior && table_state(p,:rows).first_row == 40
        fail[] = false
        @test VellumUI.scroll_wheel!(p,x,y,0.5)
        @test table_state(p,:rows).first_row == 39
    finally
        close(p)
    end
end
