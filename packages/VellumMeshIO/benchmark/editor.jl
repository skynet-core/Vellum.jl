# julia --threads=1 --project=@vellum-mesh-editor packages/VellumMeshIO/benchmark/editor.jl [--profile]
using VellumMeshIO, VellumUI, VellumScene3D, Statistics, Profile

"""Time one visible press followed by cancellation, leaving the model ready for the next sample."""
function sample_pointer(editor, count)
    x,y,w,h = VellumUI.bounds(editor,:preview)
    return map(1:count) do _
        elapsed = @timed begin
            VellumUI.pointer!(editor,:down,x+w/2,y+h/2)
            VellumUI.pointer!(editor,:cancel,x+w/2,y+h/2)
        end
        (;ms=elapsed.time*1000, bytes=elapsed.bytes)
    end
end

function main()
    tool = MeshTool(SceneCPU())
    editor = mount_mesh_editor(tool)
    try
        source = IOBuffer("v -1 -1 0\nv 1 -1 0\nv 0 1 0\nf 1 2 3\n")
        importmesh!(editor,source;format=:obj)
        sample_pointer(editor,3)
        GC.gc()
        samples = sample_pointer(editor,50)
        ms = getproperty.(samples,:ms)
        println("Julia ",VERSION," ",Sys.ARCH," ",Sys.CPU_NAME," threads=",Threads.nthreads(),
                " size=",editor.panel.size," samples=",length(samples))
        println("median_ms=",median(ms)," p95_ms=",quantile(ms,0.95),
                " median_allocated_bytes=",median(getproperty.(samples,:bytes)))
        println("sample,ms,bytes")
        for (i,s) in enumerate(samples)
            println(i,",",s.ms,",",s.bytes)
        end
        if "--profile" in ARGS
            Profile.clear()
            @profile sample_pointer(editor,300)
            Profile.print(;format=:flat,sortedby=:count,mincount=3,groupby=:none)
        end
    finally
        close(editor)
        close(tool)
    end
end

main()
