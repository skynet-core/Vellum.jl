using Vellum, SHA, TOML
include(joinpath(@__DIR__,"..","report_html.jl"))

"""
    window_timing_fixtures()

Build three 64 × 32 frames with distinct background colors and an
off-center marker, so stale or flipped frames fail the pixel check.
"""
function window_timing_fixtures()
    return map((Solid(1,0,0),Solid(0,1,0),Solid(0,0,1))) do fill
        drawing(size=(64,32)) do edit
            rectangle!(edit,0,0,64,32;fill)
            rectangle!(edit,4,4,14,11;fill=Solid(1,1,0))
        end
    end
end

"""
    time_window_frame(host, vk, window, backend, surface, frame, reference, sample)

Measure host preparation, submission, fence wait, presentation acceptance
and readback. Collect the reported device and queue intervals. Require the
offscreen frame's pixels to match the CPU reference on every sample.
"""
function time_window_frame(host,vk,window,backend,surface,frame,reference,sample)
    host.poll_events(window)
    started = time_ns()
    plan = prepare(backend,frame)
    prepare_ns = time_ns()-started
    try
        started = time_ns()
        submission = submit!(backend,surface,plan)
        submit_ns = time_ns()-started
        started = time_ns()
        wait(submission;timeout=120)
        fence_wait_ns = time_ns()-started
        draw = vk.statistics(surface)

        started = time_ns()
        status = timedwait(5;pollint=0.005) do
            host.poll_events(window)
            present!(surface,host.framebuffer_size(window)) === :accepted
        end
        present_wait_ns = time_ns()-started
        status === :ok || error("Vulkan window did not accept frame $sample")
        window_stats = vk.window_statistics(surface)
        window_stats.accepted == sample && window_stats.swapchains == 1 ||
            error("Vulkan window counters changed unexpectedly on frame $sample")
        for (label,interval) in ((:draw,draw.gpu_ns),(:blit,window_stats.gpu_ns),
                                 (:queue_present,window_stats.queue_present_ns))
            interval !== nothing && interval > 0 || error("Missing $label timing on frame $sample")
        end
        started = time_ns()
        actual = readback(surface)
        readback_ns = time_ns()-started
        actual.data == reference.data || error("Vulkan window readback differs from CPU frame $sample")
        return (;prepare_ns,submit_ns,fence_wait_ns,draw_gpu_ns=draw.gpu_ns,present_wait_ns,
                blit_gpu_ns=window_stats.gpu_ns,window_stats.queue_present_ns,
                readback_ns,cumulative_transfer_bytes=window_stats.transfer_bytes)
    finally
        close(plan)
    end
end

"""
    window_timing_methods(vk, extension)

Associate each measured interval with its clock and the implementation
responsible for the work. The present wait spans host event polling and
every retry through queue acceptance.
"""
function window_timing_methods(vk,extension)
    return (prepare_ns=("host",which(prepare,(vk.QueueBackend,Frame))),
        submit_ns=("host",which(submit!,(vk.QueueBackend,vk.QueueSurface,Vellum.PreparedFrame))),
        fence_wait_ns=("host",which(wait,(vk.QueueSubmission,))),
        draw_gpu_ns=("device",only(methods(extension.submit_draw!))),
        present_wait_ns=("host",which(present!,(vk.QueueSurface,Tuple{Int,Int}))),
        blit_gpu_ns=("device",which(extension.record_blit!,(extension.Target,extension.VkImage))),
        queue_present_ns=("host",which(extension.offer_image!,(extension.Target,UInt32))),
        readback_ns=("host",only(methods(extension.capture))))
end

"""
    write_window_timings(dir, platform, rows, identity, references, phases, warmups)

Write raw samples, nearest-rank latency summaries, and their hashes. Record
source hashes and the CPU reference hashes for the fixtures.
"""
function write_window_timings(dir,platform,rows,identity,references,phases,warmups)
    mkpath(dir)
    stem = joinpath(dir,"vulkan-window-"*String(platform))
    samples = stem*".samples.tsv"
    open(samples,"w") do io
        println(io,join(keys(first(rows)),'\t'))
        foreach(row->println(io,join(values(row),'\t')),rows)
    end
    root = pkgdir(Vellum)
    sources = Dict(relpath(@__FILE__,root)=>bytes2hex(sha256(read(@__FILE__))))
    revision = profile_revision()
    summary = stem*".tsv"
    count = length(rows)
    open(summary,"w") do io
        println(io,"# Host presentation wait ends at queue acceptance. Device intervals use the Vulkan queue clock.")
        println(io,"# Every frame readback matched the CPU reference.")
        println(io,"interval\tclock\tsource\tline\twarmups\tsamples\tmedian_ns\tp95_ns\trenderer\tdriver_version\trevision\tjulia")
        for (name,(clock,method)) in pairs(phases)
            path = relpath(string(method.file),root)
            sources[path] = bytes2hex(sha256(read(joinpath(root,path))))
            values = sort!([getproperty(row,name) for row in rows])
            println(io,join((name,clock,path,method.line,warmups,count,values[cld(count,2)],
                values[cld(95count,100)],identity.renderer,identity.driver_version,revision,VERSION),'\t'))
        end
    end
    metadata = Dict("revision"=>revision,"source_sha256"=>sources,
        "sample_table_sha256"=>bytes2hex(sha256(read(summary))),
        "raw_samples_sha256"=>bytes2hex(sha256(read(samples))),
        "reference_rgba8_sha256"=>[bytes2hex(sha256(image.data)) for image in references],
        "julia"=>string(VERSION),"os"=>string(Sys.KERNEL),"arch"=>string(Sys.ARCH),
        "platform"=>string(platform),"timing_units"=>"ns","warmups"=>warmups,"sample_count"=>count,
        "pixel_checks"=>warmups+count,"extent"=>collect(identity.extent),
        "timestamp_period_ns"=>identity.timestamp_period_ns,"timestamp_valid_bits"=>identity.timestamp_valid_bits)
    open(io->TOML.print(io,metadata;sorted=true),stem*".metadata.toml","w")
    println("Wrote $summary with ",count," checked Vulkan window samples")
end

"""
    profile_vulkan_window(platform, dir)

Open a 128 × 80 GLFW framebuffer for the requested display system. Measure
51 frames after five pixel-checked warm-ups. Close every plan and the
window surface even if a check fails.
"""
function profile_vulkan_window(platform,dir)
    platform in (:x11,:wayland) || throw(ArgumentError("expected x11 or wayland"))
    vk,host = Vellum.VulkanBackend,Vellum.GLHost
    frames = window_timing_fixtures()
    references = rasterize.(frames)
    warmups,samples = 5,51
    backend = vk.QueueBackend()
    rows,identity = host.with_window(128,80,"Vellum window timing";platform,client_api=:none) do window
        surface = vk.window_surface(first(frames),backend,window)
        rows = NamedTuple[]
        try
            for sample in 1:warmups+samples
                fixture = mod1(sample,length(frames))
                measurements = time_window_frame(host,vk,window,backend,surface,
                    frames[fixture],references[fixture],sample)
                sample>warmups && push!(rows,(;sample=sample-warmups,fixture,measurements...))
            end
            stats = vk.statistics(surface)
            return rows,(;stats.renderer,stats.driver_version,stats.timestamp_period_ns,
                stats.timestamp_valid_bits,extent=host.framebuffer_size(window))
        finally
            close(surface)
        end
    end
    phases = Base.invokelatest(window_timing_methods,vk,vk.queue_extension())
    return write_window_timings(dir,platform,rows,identity,references,phases,warmups)
end

if abspath(PROGRAM_FILE) == @__FILE__
    length(ARGS) == 2 || throw(ArgumentError("pass the display platform and output directory"))
    profile_vulkan_window(Symbol(ARGS[1]),abspath(ARGS[2]))
end
