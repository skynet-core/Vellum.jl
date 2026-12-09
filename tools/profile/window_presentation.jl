using Statistics, Vellum

# Benchmark native window presentation for OpenGL and the owned Vulkan queue on
# X11 and Wayland. Each workload opens a real GLFW window for ~4 s at 60 Hz and
# records the wall-clock interval of every `present` call. Reports median, p95
# and effective FPS so a 60 Hz refresh target can be checked on this machine.
#
# Usage: julia --project=tools/profile/window tools/profile/window_presentation.jl

percentile(values,p) = sort(values)[cld(length(values)*p,100)]

"""Build a workshop-like frame: dark background, column strip, band strip."""
function workload_frame(size, offset::Int=0)
    w,h = size
    shift = (offset % 16) * 2
    return drawing(size=size) do edit
        rectangle!(edit,0,0,w,h;fill=Solid(0.12,0.16,0.22))
        for i in 0:15
            rectangle!(edit,w÷16*i+4,h÷8,w÷16-8,h÷2;fill=Solid(i/16,0.5,1-i/16))
        end
        for i in 0:7
            rectangle!(edit,w÷4+shift,h÷8*i+4,w÷2,h÷16;fill=Solid(0.8,1-i/8,0.2))
        end
    end
end

"""Summarize host presentation intervals given in seconds."""
function summarize(intervals_s)
    sort!(intervals_s)
    median_s = median(intervals_s)
    p95_s = percentile(intervals_s,95)
    return (;median_ms=median_s*1e3,p95_ms=p95_s*1e3,mean_ms=mean(intervals_s)*1e3,
        fps=median_s>0 ? 1/median_s : 0,frames=length(intervals_s))
end

function vulkan_queue_telemetry(platform;nframes=60)
    Vellum.GLHost.with_window(1024,768,"Vellum $platform queue probe";platform,client_api=:none,libdecor=platform !== :wayland) do window
        backend = Vellum.VulkanBackend.QueueBackend()
        frame = workload_frame((1024,768))
        surface = Vellum.VulkanBackend.window_surface(frame,backend,window;size=Vellum.GLHost.framebuffer_size(window))
        present_ns = Float64[]
        mode = nothing
        try
            for i in 1:nframes
                f = workload_frame((1024,768),i)
                plan = Vellum.prepare(backend,f)
                try
                    wait(Vellum.submit!(backend,surface,plan);timeout=30)
                finally
                    close(plan)
                end
                extent = Vellum.GLHost.framebuffer_size(window)
                while Vellum.present!(surface,extent;wait=0.05) === :busy
                    Vellum.GLHost.poll_events(window)
                end
                st = Vellum.VulkanBackend.window_statistics(surface)
                mode = st.present_mode
                push!(present_ns,st.queue_present_ns/1e6)
            end
        finally
            close(surface)
        end
        sort!(present_ns)
        return (;present_mode=mode,queue_present_median_ms=median(present_ns),queue_present_p95_ms=percentile(present_ns,95))
    end
end

function bench(platform,target; nframes=240, paced=true, changing=false)
    frames = changing ? [workload_frame((1024,768),i) for i in 0:15] : [workload_frame((1024,768))]
    intervals = Float64[]
    Vellum.GLHost.with_frame_window(nothing,1024,768,"Vellum $platform $target";platform,target) do window,present
        present(frames[1])  # warm-up: first frame builds atlases and prepares plans
        for i in 1:nframes
            paced && sleep(1/60)
            f = frames[mod1(i,length(frames))]
            push!(intervals,@elapsed present(f))
            Vellum.GLHost.poll_events(window)
        end
    end
    stats = summarize(intervals)
    tag = (paced ? "" : " unpaced") * (changing ? " changing" : "")
    extra = ""
    if target === :vulkan_queue && paced && !changing
        try
            t = vulkan_queue_telemetry(platform)
            extra = " [mode=$(t.present_mode) queue_present=$(round(t.queue_present_median_ms,digits=2))ms]"
        catch
        end
    end
    println(rpad("$platform/$target$tag",38),
        " median=$(round(stats.median_ms,digits=2))ms",
        " p95=$(round(stats.p95_ms,digits=2))ms",
        " mean=$(round(stats.mean_ms,digits=2))ms",
        " ≈$(round(stats.fps,digits=1))fps (n=$(stats.frames))$extra")
    return stats
end

function main()
    println("Vellum native window presentation benchmark · Julia $(VERSION)")
    results = NamedTuple[]
    for platform in (:x11,:wayland)
        for target in (:opengl,:vulkan_queue)
            try
                push!(results,(platform=platform,target=target,stats=bench(platform,target)))
                bench(platform,target;paced=false,changing=true,nframes=120)
            catch e
                println(rpad("$platform/$target",26)," SKIPPED ($(typeof(e)): $(sprint(showerror,e)))")
            end
        end
    end
    if !isempty(results)
        threshold = 16.0
        ok = all(r -> r.stats.p95_ms < threshold, results)
        println(ok ? "PASS: every backend keeps p95 under 16 ms (60 fps budget)"
                   : "ATTENTION: at least one backend exceeds the 16 ms p95 budget")
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    main()
end