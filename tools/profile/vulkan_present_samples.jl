using Statistics, Profile, Vellum, VellumUI
using VellumUI: Page, TextField, Slider, Label, mount

# Sample where a native Vulkan-queue title-bar drag spends its frame time.
# Usage: PLATFORM=wayland STEPS=200 julia --threads=1 --project=@vellum-examples tools/profile/vulkan_present_samples.jl
# The sampler also sees time blocked inside vkWaitForFences, attributed to its Julia caller.

function run(platform;steps=200)
    code_panel = mount(TextField(:name;text="Mira"),Slider(:age,0:120;value=42),
        Label(:greeting,(:name,:age),(name,age)->"Hello, $name. Age $age."))
    studio = mount(Page(:editor,"Text editor",TextField(:name;text="Mira"),Slider(:level,0:100;value=100));title="Component studio",size=(486,392))
    windows = (
        VellumUI.floating_window(:code_example,"Code Example",(112,108,338,208);body=code_panel),
        VellumUI.floating_window(:studio_gallery,"Widget Gallery",(380,178,486,420);body=studio),
    )
    desktop = VellumUI.mount_desktop(windows...;size=(900,640))
    target = :vulkan_queue
    times = Float64[]; gc_times = Float64[]; allocs = Int[]
    try
        Vellum.GLHost.with_frame_window(nothing,900,640,"phases";platform,target) do window,present
            for _ in 1:5
                present(VellumUI.native_presentation(desktop,Vellum.snapshot(desktop),target))
            end
            x,y = 620.0,192.0
            VellumUI.pointer!(desktop,:down,x,y)
            # Warm every method on the drag path so the samples exclude JIT compilation.
            for i in 1:60
                VellumUI.pointer!(desktop,:move,x-(i%200)*2,y+(i%20))
                present(VellumUI.native_presentation(desktop,Vellum.snapshot(desktop),target))
            end
            Profile.clear()
            Profile.init(n=10^7,delay=0.0005)
            Profile.start_timer()
            for i in 1:steps
                VellumUI.pointer!(desktop,:move,x-(i%200)*2,y+(i%20))
                stats = @timed present(VellumUI.native_presentation(desktop,Vellum.snapshot(desktop),target))
                push!(times,stats.time*1e3)
                push!(gc_times,stats.gctime*1e3)
                push!(allocs,stats.bytes)
            end
            Profile.stop_timer()
            VellumUI.pointer!(desktop,:up,x,y)
        end
    finally
        close(desktop); close(studio); close(code_panel)
    end
    slow = findall(>(20),times)
    println("frames over 20 ms: ",length(slow)," of ",length(times),"; GC share of those: ",
        isempty(slow) ? 0.0 : round(sum(gc_times[slow])/sum(times[slow]),digits=2),
        "; allocated per frame (median MiB): ",round(median(allocs)/2^20,digits=2))
    println("worst frames (ms, gc ms): ",join(("$(round(times[i],digits=1))/$(round(gc_times[i],digits=1))" for i in sortperm(times;rev=true)[1:min(6,end)]),", "))
    sort!(times)
    println("present ms: median=",round(median(times),digits=2)," p95=",round(times[cld(95length(times),100)],digits=2)," max=",round(times[end],digits=2))
    Profile.print(stdout;format=:flat,sortedby=:count,mincount=max(5,steps÷10),C=true,noisefloor=0,maxdepth=40)
end

run(Symbol(get(ENV,"PLATFORM","wayland"));steps=parse(Int,get(ENV,"STEPS","200")))
