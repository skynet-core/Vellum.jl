using Statistics, Profile, Vellum, VellumUI
import GLFW_jll, VulkanCore, Shaderc_jll # load the optional window and Vulkan extensions up front
using VellumUI: Page, TextField, Slider, Label, mount

# Per-phase timing for a title-bar drag on the owned Vulkan queue, mirroring the pipelined
# presenter in ext/glfw/frame_window.jl: prepare, wait for and show the previous frame, then
# pack and submit this one. Also reports GC time, allocation and move-mirror use.
#
# Usage: PLATFORM=wayland STEPS=300 julia --threads=1 --project=@vellum-examples tools/profile/vulkan_drag_phases.jl

# Group sampled allocations by the innermost Vellum/VellumUI source line that made them.
function report_allocations(allocs)
    bytes = Dict{String,Int}(); total = 0
    for a in allocs
        total += a.size
        site = "other"
        for f in a.stacktrace
            file = String(f.file)
            if occursin("Vellum",file) && !occursin("allocs",file)
                site = string(replace(basename(dirname(file)),r"^\.+"=>""),"/",basename(file),":",f.line," ",f.func)
                break
            end
        end
        bytes[site] = get(bytes,site,0)+a.size
    end
    println("sampled allocation sites (share of ",round(total/2^20/0.05,digits=1)," MiB estimated):")
    for (site,b) in sort!(collect(bytes);by=last,rev=true)[1:min(14,end)]
        println("  ",lpad(round(100b/total,digits=1),5),"%  ",site)
    end
end

# A call with a unique type compiles once, so `--trace-compile` lists it in order with the frames' own compilation.
trace_mark(::Val) = nothing

function phases(platform;steps=300,wait_seconds=parse(Float64,get(ENV,"ACQUIRE_WAIT","0.05")))
    code_panel = mount(TextField(:name;text="Mira"),Slider(:age,0:120;value=42),
        Label(:greeting,(:name,:age),(name,age)->"Hello, $name. Age $age."))
    studio = mount(Page(:editor,"Text editor",TextField(:name;text="Mira"),Slider(:level,0:100;value=100));title="Component studio",size=(486,392))
    windows = (
        VellumUI.floating_window(:code_example,"Code Example",(112,108,338,208);body=code_panel),
        VellumUI.floating_window(:studio_gallery,"Widget Gallery",(380,178,486,420);body=studio),
    )
    if get(ENV,"WARM_UI","0") == "1"
        ui_ms = @elapsed VellumUI.warm_drag_path!(get(ENV,"WARM_UI_QUEUE","0") == "1" ? :vulkan_queue : :cpu)
        println("warm_drag_path! took ",round(ui_ms*1e3,digits=1)," ms")
    end
    desktop = VellumUI.mount_desktop(windows...;size=(900,640))
    Base.cumulative_compile_timing(true)
    backend = Vellum.VulkanBackend.QueueBackend()
    ext_glfw = Base.get_extension(Vellum,:VellumGLFWExt)
    gc_budget = parse(Int,get(ENV,"GC_BUDGET_MB","0")) * 2^20
    gc_defer = gc_budget > 0 ? ext_glfw.GCDeferral(gc_budget) : nothing
    names = (:input,:snapshot,:prepare,:drain_wait,:present,:submit,:total,:with_gc)
    rows = Dict(n=>Float64[] for n in names)
    gc_ms = Float64[]; alloc_mb = Float64[]; jit_ms = Float64[]; grown = Bool[]; counters = NTuple{5,Int}[]
    moves = Ref(0); frames = Ref(0)
    try
        Vellum.GLHost.with_window(900,640,"drag phases";platform,client_api=:none,libdecor=platform !== :wayland) do window
            frame0 = Vellum.snapshot(desktop)
            surface = Vellum.VulkanBackend.window_surface(frame0,backend,window;size=Vellum.GLHost.framebuffer_size(window))
            pending = nothing
            # Startup as the application does it: draw and show the initial frame before any drag.
            let plan0 = Vellum.prepare(backend,frame0)
                try
                    wait(Vellum.submit!(backend,surface,plan0);timeout=30)
                finally
                    close(plan0)
                end
                extent0 = Vellum.GLHost.framebuffer_size(window)
                while Vellum.present!(surface,extent0;wait=0.05) === :busy
                    Vellum.GLHost.poll_events(window)
                end
            end
            if get(ENV,"WARM_PATH","0") == "1"
                warm_ms = @elapsed Vellum.VulkanBackend.warm_move_path!(backend)
                println("warm_move_path! took ",round(warm_ms*1e3,digits=1)," ms")
            end
            ms(a,b) = (b-a)/1e6
            try
                x,y = 620.0,192.0
                VellumUI.pointer!(desktop,:down,x,y)
                warm = parse(Int,get(ENV,"WARMUP","60"))
                range = split(get(ENV,"PROFILE_RANGE","0:0"),':')
                prof_from,prof_to = parse(Int,range[1]),parse(Int,range[2]); prof_samples_min = parse(Int,get(ENV,"PROFILE_MIN","20"))
                for i in 1:(warm+steps)
                    measuring = i > warm
                    if i == warm+1 && get(ENV,"ALLOCS","0") == "1"
                        Profile.Allocs.clear(); Profile.Allocs.start(sample_rate=0.05)
                    end
                    if i == prof_from
                        Profile.clear(); Profile.init(n=10^7,delay=0.0002); Profile.start_timer()
                    end
                    get(ENV,"MARK_FRAME","0") == string(i) && trace_mark(Val(:before_frame))
                    get(ENV,"MARK_FRAME","0") == string(i-3) && trace_mark(Val(:after_frame))
                    gc0 = Base.gc_num(); jit0 = Base.cumulative_compile_time_ns()[1]; t0 = time_ns()
                    VellumUI.pointer!(desktop,:move,x-(i%200)*2,y+(i%20))
                    t1 = time_ns()
                    pres = VellumUI.native_presentation(desktop,Vellum.snapshot(desktop),:vulkan_queue)
                    (frame,move) = Vellum.unwrap_move(pres)
                    t2 = time_ns()
                    plan = Vellum.prepare(backend,frame)
                    t3 = time_ns()
                    try
                        if !isnothing(pending)
                            wait(pending;timeout=5)
                        end
                        t4 = time_ns()
                        extent = Vellum.GLHost.framebuffer_size(window)
                        while Vellum.present!(surface,extent;wait=wait_seconds) === :busy
                            Vellum.GLHost.poll_events(window)
                        end
                        t5 = time_ns()
                        before = surface.native.move_draws; plan_before = surface.native.plan.bytes; n0 = surface.native; c0 = (n0.uploaded,n0.atlas_copy_bytes,n0.transfer_waits,n0.split_transfers,n0.combined_uploads)
                        pending = Vellum.submit!(backend,surface,plan;move)
                        t6 = time_ns()
                        if gc_defer !== nothing
                            # Same policy as the presenter: no collection inside frames.
                            Base.invokelatest(ext_glfw.gc_frame!,gc_defer,time_ns())
                        end
                        if measuring
                            frames[] += 1
                            surface.native.move_draws > before && (moves[] += 1)
                            push!(rows[:input],ms(t0,t1)); push!(rows[:snapshot],ms(t1,t2)); push!(rows[:prepare],ms(t2,t3))
                            push!(rows[:drain_wait],ms(t3,t4)); push!(rows[:present],ms(t4,t5)); push!(rows[:submit],ms(t5,t6))
                            push!(rows[:total],ms(t0,t6)); push!(rows[:with_gc],ms(t0,time_ns()))
                            gc = Base.GC_Diff(Base.gc_num(),gc0)
                            push!(gc_ms,gc.total_time/1e6); push!(alloc_mb,gc.allocd/2^20); n1 = surface.native; push!(counters,(n1.uploaded-c0[1],n1.atlas_copy_bytes-c0[2],n1.transfer_waits-c0[3],n1.split_transfers-c0[4],n1.combined_uploads-c0[5])); push!(grown,surface.native.plan.bytes > plan_before); push!(jit_ms,(Base.cumulative_compile_time_ns()[1]-jit0)/1e6)
                        end
                    finally
                        close(plan)
                    end
                end
                if prof_to > 0
                    Profile.stop_timer()
                    println("--- samples for frames ",prof_from,":",prof_to," (Vellum frames, inclusive count) ---")
                    Profile.print(stdout;format=:flat,sortedby=:count,mincount=max(3,prof_samples_min),C=false,noisefloor=0,maxdepth=80)
                end
                if get(ENV,"ALLOCS","0") == "1"
                    Profile.Allocs.stop()
                    report_allocations(Profile.Allocs.fetch().allocs)
                end
                VellumUI.pointer!(desktop,:up,x,y)
            finally
                isnothing(pending) || (try wait(pending;timeout=5) catch end)
                close(surface)
            end
        end
    finally
        close(desktop); close(studio); close(code_panel)
    end
    p95(v) = sort(v)[cld(95length(v),100)]
    println("== $platform/vulkan_queue, acquire wait $(wait_seconds*1e3) ms, $(frames[]) frames ==")
    for n in names
        v = rows[n]
        println(rpad(String(n),12)," median=",lpad(round(median(v),digits=2),7)," p95=",lpad(round(p95(v),digits=2),7)," max=",lpad(round(maximum(v),digits=2),7)," ms")
    end
    gc_defer === nothing || Base.invokelatest(ext_glfw.gc_release!,gc_defer)
    println("first measured frames (ms): ",join(round.(rows[:total][1:min(12,end)];digits=1),", "))
    slow = findall(>(20),rows[:total])
    println("frames over 20 ms: ",length(slow),"; GC in them: ",round(sum(gc_ms[slow];init=0.0),digits=1)," ms of ",round(sum(rows[:total][slow];init=0.0),digits=1)," ms")
    for i in slow
        println("  slow frame ",i,": ",join(("$(n)=$(round(rows[n][i],digits=1))" for n in names)," ")," gc=",round(gc_ms[i],digits=1)," jit=",round(jit_ms[i],digits=1)," plan_buffer_grew=",grown[i]," uploaded/atlas_copy/transfer_waits/split/combined=",counters[i]," alloc=",round(alloc_mb[i],digits=1),"MiB")
    end
    println("plan buffer reallocations: ",count(grown)," of ",length(grown)," frames")
    alloc_sorted = sort(alloc_mb)
    println("GC total ",round(sum(gc_ms),digits=1)," ms, allocated per frame median=",round(median(alloc_sorted),digits=3),
        " p95=",round(p95(alloc_sorted),digits=3)," max=",round(alloc_sorted[end],digits=3)," MiB")
    println("move mirror engaged on ",moves[]," of ",frames[]," frames")
end

phases(Symbol(get(ENV,"PLATFORM","wayland"));steps=parse(Int,get(ENV,"STEPS","300")))
