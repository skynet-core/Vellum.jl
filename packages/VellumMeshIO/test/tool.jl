@testset "Headless asset document and staged stream export" begin
    tool = MeshTool()
    @test meshcommands(tool) == (:import,)
    @test_throws ArgumentError exportmesh!(tool,IOBuffer();format=:glb)
    obj = "mtllib source.mtl\nv -1 -1 0\nv 1 -1 0\nv 0 1 0\nusemtl blue\nf 1 2 3\n"
    imported = importmesh!(tool,IOBuffer(obj);format=:obj,resolver=n->IOBuffer("newmtl blue\nKd 0 0 1\n"))
    @test imported === tool.asset
    @test meshcommands(tool) == (:import,:export)
    @test_throws ArgumentError importmesh!(tool,IOBuffer(obj);format=:obj)
    @test tool.asset === imported
    @test_throws ArgumentError previewmesh!(tool)
    @test_throws ArgumentError pickmesh!(tool,0,0)
    mktempdir() do directory
        path = joinpath(directory,"triangle.glb")
        @test exportmesh!(tool,path) == path
        original = read(path)
        restored = importmesh!(tool,path)
        @test restored isa GLTFAsset
        @test_throws ArgumentError exportmesh!(tool,path;format=:obj)
        @test read(path) == original
        out = IOBuffer()
        write(out,"prefix")
        @test_throws ArgumentError exportmesh!(tool,out;format=:obj)
        @test String(take!(out)) == "prefix"
        @test_throws EOFError exportmesh!(tool,IOBuffer(;maxsize=4);format=:glb)
        mtl = IOBuffer()
        exportmesh!(tool,out;format=:obj,material_io=mtl,allow_loss=true)
        mtlbytes = take!(mtl)
        @test !isempty(mtlbytes)
        roundtrip = readmesh(seekstart(out);format=:obj,resolver=_ -> mtlbytes)
        @test roundtrip.positions == imported.positions
    end
    close(tool)
    @test isempty(meshcommands(tool))
    @test_throws ArgumentError importmesh!(tool,IOBuffer(obj);format=:obj)
    close(tool)
end
