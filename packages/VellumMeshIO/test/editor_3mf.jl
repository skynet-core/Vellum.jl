using Test, VellumMeshIO, VellumScene3D, VellumUI, EzXML, ZipArchives

@testset "The mesh editor keeps the original 3MF print document while picking a preview" begin
    tool = MeshTool(SceneCPU();size=(64,48))
    ed = mount_mesh_editor(tool)
    try
        model = importmesh!(ed,joinpath(@__DIR__,"fixtures","3mf","box.3mf"))
        @test model isa ThreeMFAsset && model.unit === :millimeter
        previewmesh!(ed)
        @test :pick in meshcommands(ed)
        @test pickmesh!(ed,32,24).id == 1
        encoded = IOBuffer()
        exportmesh!(ed,encoded;format=Symbol("3mf"))
        restored = readmesh(seekstart(encoded);format=Symbol("3mf"))
        @test restored.unit === model.unit
        @test restored.objects[1].vertices == model.objects[1].vertices
        @test restored.objects[1].triangles == model.objects[1].triangles
        @test restored.build[1].transform == model.build[1].transform
    finally
        close(ed)
        close(tool)
    end
end
