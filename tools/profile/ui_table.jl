# Reproduce with: julia --project=docs tools/profile/ui_table.jl
using VellumUI, Vellum, Statistics
import VellumCanvasViews as Views

function measure_table(n)
    table = Table(:records,n)
    panel = mount(table;size=(480,420))
    try
        viewport = bounds(panel,:records)
        retained = length(panel.ids)
        visible = length(visible_rows(table,table_state(panel,:records),viewport[4]))
        function step(i)
            select_row!(panel,:records,3)
            reverse_rows!(panel,:records)
            reveal_row!(panel,:records,3)
            resize_column!(panel,:records,isodd(i) ? 0.4 : 0.6)
        end
        for i in 1:3
            step(i)
            Vellum.rasterize(Vellum.snapshot(panel.canvas);target=:cpu)
        end
        times = Float64[]; bytes = Int[]
        for i in 1:12
            elapsed = @elapsed begin
                allocated = @allocated begin
                    step(i+3)
                    Vellum.rasterize(Vellum.snapshot(panel.canvas);target=:cpu)
                end
                push!(bytes,allocated)
            end
            push!(times,1000elapsed)
        end
        work = Views.request_work!(panel.view,0.0)
        if work isa Views.ViewWork
            Views.complete!(panel.view,work)
            Views.take_ready!(panel.view)
        end
        idle = Views.next_work_time(panel.view,1.0) === nothing
        return (;count=n,retained,visible,median_bytes=Int(median(bytes)),median_ms=median(times),max_ms=maximum(times),idle)
    finally
        close(panel)
    end
end

rows = [measure_table(n) for n in (10_000,100_000)]
println("# Julia ",VERSION," · ",Sys.KERNEL," ",Sys.ARCH," · 480×420 logical pixels · CPU; 3 warmups + 12 samples")
println("# Each sample selects ID 3, reverses, reveals it, resizes a column and rasterizes the final frame.")
println(join(keys(first(rows)),'\t'))
foreach(row->println(join(values(row),'\t')),rows)
