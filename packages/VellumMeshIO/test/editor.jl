using Test, VellumMeshIO
import Vellum as V
import VellumUI as UI

@testset "Asset editor without loading a scene renderer" begin
    @test isnothing(Base.get_extension(VellumMeshIO,:VellumMeshViewportExt))
    @test isnothing(V.Scene3D.ENGINE[])
    tool = MeshTool()
    editor = mount_mesh_editor(tool)
    try
        @test meshcommands(editor) == (:import,)
        @test_throws KeyError UI.bounds(editor,:viewport)
        @test_throws KeyError UI.bounds(editor,:preview)
    finally
        close(editor)
        close(tool)
    end
end

import VellumScene3D as S

@testset "Mesh commands follow the document and scene renderer" begin
    using Vellum.CPUBackend: Renderer
    canvas = V.Canvas(size=(200,140))
    @test meshcommands(canvas) == ()
    @test meshcommands(Renderer()) == ()
    @test_throws ArgumentError MeshTool(Renderer())
    @test_throws MethodError mount_mesh_editor(canvas)
    @test_throws ArgumentError MeshTool(S.SceneCPU();size=(385,32))
    @test_throws ArgumentError MeshTool(S.SceneCPU();size=(32,0))
    tool = MeshTool()
    ed = mount_mesh_editor(tool)
    try
        @test_throws KeyError UI.bounds(ed,:preview)
        @test_throws KeyError UI.bounds(ed,:viewport)
        @test UI.bounds(ed,:import)[3] > 0
        @test meshcommands(ed) == (:import,)
    finally
        close(ed)
        close(tool)
    end
end

"""Send the same press/release sequence used by desktop input at the center of a control."""
function click_control(ed,key)
    x,y,w,h = UI.bounds(ed,key)
    UI.pointer!(ed,:down,x+w/2,y+h/2)
    UI.pointer!(ed,:up,x+w/2,y+h/2)
end

function set_editor_path(ed,path)
    UI.focus!(ed.panel,:path)
    UI.key!(ed,:select_all)
    UI.input_text!(ed,path)
end

@testset "Retained asset controls, atomic errors, source export and real scene picking" begin
    mktempdir() do root
        path = joinpath(root,"triangle.obj")
        output = joinpath(root,"selected.glb")
        write(path,"v -1 -1 2\nv 1 -1 2\nv 0 1 2\nf 1 2 3\n")
        backends = [S.SceneCPU()]
        if get(ENV,"VELLUM_TEST_VULKAN","") == "required"
            backends = [S.SceneCPU(),S.SceneVulkan()]
        end
        results = []
        for backend in backends
            camera = S.Camera((0,0,0),(0,0,2),(0,1,0))
            tool = MeshTool(backend;camera,size=(64,48))
            editor = mount_mesh_editor(tool;path,size=(300,220))
            try
                @test meshcommands(editor) == (:import,)
                @test !UI.enabled(editor.panel,:export)
                @test !click_control(editor,:export)
                @test UI.value(editor.panel,:export) == 0
                click_control(editor,:import)
                @test UI.value(editor.panel,:import) == 1
                @test UI.enabled(editor.panel,:export)
                @test meshcommands(editor) == (:import,:export,:preview)
                UI.focus!(editor.panel,:loss)
                @test UI.key!(editor,:space)
                @test editor.allow_loss
                @test UI.key!(editor,:space)
                @test !editor.allow_loss
                @test UI.value(editor.panel,:loss) == 2
                @test isnothing(tool.viewport.surface)
                bx,by,bw,bh = UI.bounds(editor,:preview)
                before_press = V.snapshot(editor.panel.canvas)
                UI.pointer!(editor,:down,bx+bw/2,by+bh/2)
                pressed_frame = V.snapshot(editor.panel.canvas)
                preview_id = UI.nodeid(editor.panel,:preview)
                @test only(n for n in before_press.nodes if n.id == preview_id).id ==
                      only(n for n in pressed_frame.nodes if n.id == preview_id).id
                @test V.rasterize(before_press).data != V.rasterize(pressed_frame).data
                UI.pointer!(editor,:cancel,bx+bw/2,by+bh/2)
                @test UI.value(editor.panel,:preview) == 0
                @test isnothing(tool.viewport.surface)
                click_control(editor,:preview)
                @test UI.value(editor.panel,:preview) == 1
                @test :pick in meshcommands(editor)
                click_control(editor,:viewport)
                @test tool.selection == (id=1,depth=2.0)
                @test startswith(editor.status,"Object 1")
                pixels = tool.viewport.image.pixels.bytes
                push!(results,(pixels,tool.selection))
                @test codeunits(pixels)[4*(24*64+32)+1:4*(24*64+32)+4] == [204,204,204,255]
                frame = V.snapshot(editor.panel.canvas)
                r = UI.bounds(editor,:viewport)
                x,y = floor.(Int,(r[1]+r[3]/2,r[2]+r[4]/2))
                image = V.rasterize(frame)
                @test image.data[4*(image.width*y+x)+1:4*(image.width*y+x)+4] == [204,204,204,255]
                revision = frame.revision
                @test !UI.pointer!(editor,:move,x,y)
                @test V.snapshot(editor.panel.canvas).revision == revision
                @test pickmesh!(editor,0,0) === nothing
                @test editor.status == "Background."
                @test pickmesh!(editor,32,24).id == 1
                set_editor_path(editor,joinpath(root,"absent.obj"))
                before = tool.asset,tool.viewport.ticket,tool.selection,editor.image_ref
                @test UI.key!(editor,:enter)
                @test !startswith(editor.status,"Imported")
                @test (tool.asset,tool.viewport.ticket,tool.selection,editor.image_ref) === before
                # A failed candidate render preserves the previous pickable publication.
                push!(tool.asset.faces,MeshFace([MeshCorner(1,1),MeshCorner(2),MeshCorner(3)]))
                @test_throws ArgumentError previewmesh!(tool)
                @test tool.viewport.ticket === before[2]
                pop!(tool.asset.faces)
                set_editor_path(editor,output)
                click_control(editor,:export)
                @test readmesh(output) isa GLTFAsset
                click_control(editor,:import)
                @test isnothing(tool.selection) && isnothing(editor.image_ref)
                @test :pick ∉ meshcommands(editor)
                # The generated glTF uses an ordinary PBR material. Flatten only after opt-in.
                click_control(editor,:preview)
                @test :pick ∉ meshcommands(editor)
                click_control(editor,:loss)
                click_control(editor,:preview)
                @test :pick in meshcommands(editor)
                ids = (UI.nodeid(editor.panel,:import),editor.message,editor.preview)
                resize!(editor,(320,240))
                @test ids == (UI.nodeid(editor.panel,:import),editor.message,editor.preview)
                click_control(editor,:viewport)
                @test tool.selection.id == 1
                @test count(r->r.reference.kind===:image,V.snapshot(editor.panel.canvas).resources) == 1
                click_control(editor,:preview)
                @test count(r->r.reference.kind===:image,V.snapshot(editor.panel.canvas).resources) == 1
                ticket = V.request_work!(editor.panel.view,0)
                @test ticket !== nothing
                @test V.complete!(editor.panel.view,ticket)
                @test V.take_ready!(editor.panel.view) === ticket
                @test V.next_work_time(editor.panel.view,1) === nothing
                stream = IOBuffer()
                exportmesh!(editor,stream;format=:glb)
                @test importmesh!(editor,seekstart(stream);format=:glb) isa GLTFAsset
                @test isnothing(editor.image_ref) && :pick ∉ meshcommands(editor)
                if backend isa S.SceneVulkan
                    previewmesh!(editor)
                    @test S.vulkan_statistics(tool.viewport.surface).renders == 1
                end
            finally
                close(editor)
                close(tool)
            end
        end
        @test all(==(first(results)),results)
        # Fit an off-origin asset with the default camera.
        tool = MeshTool(S.SceneCPU();size=(32,48))
        try
            importmesh!(tool,IOBuffer("v 8 9 -3\nv 12 9 -3\nv 10 11 -3\nf 1 2 3\n");format=:obj)
            previewmesh!(tool)
            @test pickmesh!(tool,16,24).id == 1
        finally
            close(tool)
        end
    end
end

@testset "A flat preview retains scan colors and confidence in the original PLY" begin
    tool = MeshTool(S.SceneCPU();size=(48,48))
    ed = mount_mesh_editor(tool)
    try
        scan = importmesh!(ed,IOBuffer("""
            ply
            format ascii 1.0
            comment field scanner
            element vertex 3
            property float x
            property float y
            property float z
            property uchar red
            property uchar green
            property uchar blue
            property float confidence
            element face 1
            property list uchar int vertex_indices
            end_header
            -1 -1 0 255 0 0 0.5
            1 -1 0 0 255 0 0.25
            0 1 0 0 0 255 1
            3 0 1 2
            """);format=:ply)
        @test scan isa PLYAsset && scan.vertices["confidence"] == Float32[0.5,0.25,1]
        @test_throws ArgumentError previewmesh!(ed)
        @test isnothing(ed.image_ref) && :pick ∉ meshcommands(ed)
        @test UI.key!(ed,:toggle_loss) && ed.allow_loss
        previewmesh!(ed)
        @test pickmesh!(ed,24,24).id == 1
        data = IOBuffer()
        exportmesh!(ed,data;format=:ply_big_endian)
        copy = readmesh(seekstart(data);format=:ply)
        @test copy.vertices == scan.vertices && copy.faces == scan.faces && copy.metadata == scan.metadata
        @test copy.vertices["red"] isa Vector{UInt8}
        gltf = IOBuffer()
        exportmesh!(ed,gltf;format=:gltf)
        @test readmesh(seekstart(gltf);format=:gltf) isa GLTFAsset
        empty!(scan.faces)
        points = IOBuffer()
        exportmesh!(ed,points;format=:ply)
        @test isempty(importmesh!(ed,seekstart(points);format=:ply).faces)
        @test meshcommands(ed) == (:import,:export)
        @test_throws ArgumentError previewmesh!(ed)
    finally
        close(ed)
        close(tool)
    end
end
