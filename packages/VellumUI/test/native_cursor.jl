@testset "Native resize cursors and full edges" begin
    back = floating_window(:back,"Back",(100,100,300,240);body="")
    front = floating_window(:front,"Front",(250,180,200,160);body="")
    fixed = floating_window(:fixed,"Fixed",(500,100,180,160);body="",resizable=false)
    d=mount_desktop(back,front,fixed;size=(800,600))
    try
        # Corners take precedence over sides; title-bar side edges remain resizable.
        for (point,expected) in (((101,101),:nwse),((230,101),:ns),((398,101),:nesw),
                                 ((101,115),:ew),((398,115),:ew),((101,200),:ew),
                                 ((101,338),:nesw),((200,338),:ns),((398,338),:ns))
            @test VellumUI.native_cursor(d,point...)==expected
        end
        @test VellumUI.native_cursor(d,251,200)==:ew # front window wins the overlap
        @test VellumUI.native_cursor(d,399,200)==:arrow # front content blocks the back edge
        @test VellumUI.native_cursor(d,501,101)==:arrow # fixed window
        @test VellumUI.native_cursor(d,20,10)==:arrow # launcher
        @test VellumUI.native_cursor(d,NaN,10)==:arrow
        pointer!(d,:down,251,200)
        @test VellumUI.native_cursor(d,700,500)==:ew # capture keeps its cursor
        pointer!(d,:cancel,700,500)
        @test VellumUI.native_cursor(d,700,500)==:arrow
        pointer!(d,:down,101,115)
        pointer!(d,:move,91,115)
        pointer!(d,:up,91,115)
        @test d.picker[1].x==90
    finally
        close(d)
    end
end
