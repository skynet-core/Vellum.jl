using Test, VellumMeshIO, EzXML, ZipArchives
const MF = Base.get_extension(VellumMeshIO,:Vellum3MFExt)
const uuid_build = "11111111-1111-4111-8111-111111111111"
const uuid_mesh = "22222222-2222-4222-8222-222222222222"
const uuid_assembly = "33333333-3333-4333-8333-333333333333"
const uuid_component = "44444444-4444-4444-8444-444444444444"
const uuid_item = "55555555-5555-4555-8555-555555555555"

"""Wrap one model in the same three-part OPC geometry profile."""
function package_model(xml;extra=false)
    io = IOBuffer()
    types = "<Types xmlns=\"$(MF.TYPES)\"><Default Extension=\"rels\" ContentType=\"$(MF.REL_CONTENT)\"/><Default Extension=\"model\" ContentType=\"$(MF.CONTENT)\"/></Types>"
    rels = "<Relationships xmlns=\"$(MF.RELS)\"><Relationship Id=\"rel0\" Type=\"$(MF.ROOT_MODEL)\" Target=\"/3D/3dmodel.model\"/></Relationships>"
    ZipArchives.ZipWriter(io) do z
        ZipArchives.zip_writefile(z,"[Content_Types].xml",codeunits(types))
        ZipArchives.zip_writefile(z,"_rels/.rels",codeunits(rels))
        ZipArchives.zip_writefile(z,"3D/3dmodel.model",codeunits(xml))
        extra && ZipArchives.zip_writefile(z,"3D/other.model",codeunits(xml))
    end
    return take!(io)
end
read_model_xml(xml) = readmesh(IOBuffer(package_model(xml));format=Symbol("3mf"))

@testset "3MF Production UUID preservation" begin
    vertices = [(0.0,0.0,0.0),(1.0,0.0,0.0),(0.0,1.0,0.0)]
    triangles = [(1,2,3)]
    mesh = ThreeMFObject(1,"triangle","",:surface,vertices,triangles,ThreeMFItem[];uuid=uuid_mesh)
    component = ThreeMFItem(1;uuid=uuid_component)
    assembly = ThreeMFObject(2,"assembly","",:model,NTuple{3,Float64}[],NTuple{3,Int}[],[component];uuid=uuid_assembly)
    item = ThreeMFItem(2;uuid=uuid_item)
    asset = ThreeMFAsset(:millimeter,"en-US",Pair{String,String}[],[mesh,assembly],[item];build_uuid=uuid_build)
    io = IOBuffer(); writemesh(io,asset;format=Symbol("3mf"))
    result = readmesh(seekstart(io);format=Symbol("3mf"))
    @test result.build_uuid == uuid_build
    @test getfield.(result.objects,:uuid) == [uuid_mesh,uuid_assembly]
    @test only(result.objects[2].components).uuid == uuid_component
    @test only(result.build).uuid == uuid_item
    @test result.objects[1].vertices == vertices
    @test result.objects[1].triangles == triangles
    @test meshgeometry(result).positions == meshgeometry(asset).positions
    xml = String(MF.model_xml(asset,MeshLimits()))
    @test occursin("xmlns:p=\"$(MF.PRODUCTION)\"",xml)
    @test !occursin("requiredextensions",xml)
    aliased = replace(xml,"xmlns:p="=>"xmlns:prod=","p:UUID"=>"prod:UUID")
    @test read_model_xml(aliased).build_uuid == uuid_build
    @test only(read_model_xml(aliased).objects[2].components).uuid == uuid_component
    @test_throws ArgumentError read_model_xml(replace(xml,uuid_mesh=>"not-a-uuid"))
    @test_throws ArgumentError read_model_xml(replace(xml,uuid_mesh=>replace(uuid_mesh,"2"=>"A";count=1)))
    @test_throws ArgumentError readmesh(IOBuffer(package_model(xml;extra=true));format=Symbol("3mf"))
    @test_throws ArgumentError read_model_xml(replace(xml,uuid_build=>uuid_build*"&#10;"))
    invalid = ThreeMFAsset(:millimeter,"en-US",Pair{String,String}[],[mesh,assembly],[item];build_uuid=uuid_build*"\n")
    @test_throws ArgumentError writemesh(IOBuffer(),invalid;format=Symbol("3mf"))
    @test_throws ArgumentError read_model_xml(replace(xml,uuid_item=>uuid_mesh))
    @test_throws ArgumentError read_model_xml(replace(xml,"<model "=>"<model requiredextensions=\"p\" "))
    @test_throws ArgumentError read_model_xml(replace(xml,"<component "=>"<component p:path=\"/3D/other.model\" "))
    @test_throws ArgumentError read_model_xml(replace(xml,"<item "=>"<item p:path=\"/3D/other.model\" "))
    @test_throws ArgumentError read_model_xml(replace(xml,"p:UUID=\"$uuid_mesh\""=>"p:unsupported=\"$uuid_mesh\""))
    # Legacy constructors remain valid and emit no Production namespace.
    plain = ThreeMFAsset(:millimeter,"",Pair{String,String}[],[ThreeMFObject(1,"","",:surface,vertices,triangles,ThreeMFItem[])],[ThreeMFItem(1)])
    @test !occursin(MF.PRODUCTION,String(MF.model_xml(plain,MeshLimits())))
    @test ThreeMFItem(1,VellumMeshIO.PRINT_IDENTITY,"").uuid === nothing
    partial = ThreeMFAsset(:millimeter,"",Pair{String,String}[],[mesh],[ThreeMFItem(1)])
    partial_io = IOBuffer(); writemesh(partial_io,partial;format=Symbol("3mf"))
    partial_copy = readmesh(seekstart(partial_io);format=Symbol("3mf"))
    @test partial_copy.objects[1].uuid == uuid_mesh
    @test partial_copy.build_uuid === nothing && partial_copy.build[1].uuid === nothing
end
