using Vellum, VellumUI, SHA, Test

function run(row_count)
    table = Table(:stations, row_count; prefix="Station", columns=("ID", "Station"),
                  row_counts=(10_000, 100_000))
    panel = mount(table; size=(480, 420))
    renderer = Vellum.CPUBackend.Renderer()
    surface = Vellum.make_surface(renderer, (480, 420))
    previous = nothing

    function update(frame)
        Vellum.CPUBackend.update_surface!(renderer, surface, frame, previous)
        Vellum.readback(surface)
    end

    try
        for sample in 1:35
            select_row!(panel, :stations, nothing)
            table_state(panel, :stations).reversed && reverse_rows!(panel, :stations)
            scroll_rows!(panel, :stations, 1)
            resize_column!(panel, :stations, 0.35)
            reset = Vellum.snapshot(panel.canvas)
            Vellum.CPUBackend.update_surface!(renderer, surface, reset, previous)
            previous = reset

            edit = @timed begin
                select_row!(panel, :stations, 3)
                reverse_rows!(panel, :stations)
                reveal_row!(panel, :stations, 3)
                resize_column!(panel, :stations, 0.6)
            end
            frame = Vellum.snapshot(panel.canvas)
            paint = @timed update(frame)
            previous = frame

            state = table_state(panel, :stations)
            rows = visible_rows(table, state, 396)
            @test state.selected == 3 && state.reversed && state.width == 0.6
            @test collect(row_count .- rows .+ 1) == collect(15:-1:1)
            @test paint.value.data == Vellum.rasterize(frame; target=:cpu).data
            if sample > 5
                record = (row_count, sample - 5, round(Int, edit.time * 1e9), edit.bytes,
                          round(Int, paint.time * 1e9), paint.bytes, length(rows),
                          bytes2hex(sha256(paint.value.data)))
                println(join(record, '\t'))
            end
        end
    finally
        close(surface)
        close(panel)
    end
end

println("# Julia ", VERSION, " ", Sys.CPU_NAME, " ", Sys.MACHINE, " threads=", Threads.nthreads())
println("records\tsample\tedit_ns\tedit_B\trender_readback_ns\trender_B\tvisible\timage_sha256")
@testset "Station CPU" begin
    run(10_000)
    run(100_000)
end
