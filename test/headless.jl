using Base64, Test, Pkg, Vellum
include("fixtures/drawing_contract.jl")
include("surfaces.jl")

# tools/ci.jl launches this as an ordinary consumer with only Vellum added.
@testset "Headless consumer installation" begin
    test_drawing_contract()
    dependencies = Set(p.name for p in values(Pkg.dependencies()))
    desktop = Set(("GLFW_jll","OpenCV_jll","Wayland_jll","Skia","Skia_jll","Libglvnd_jll","Qt6Base_jll","Vulkan_Loader_jll","VulkanCore","Shaderc_jll"))
    @test isempty(intersect(dependencies,desktop))
    @test !any(name->startswith(name,"Xorg_"),dependencies)
    @test "VellumBrushes" ∉ dependencies
    @test !Vellum.Brushes.COMPATIBILITY_LOADED[]
    @test "VellumScene3D" ∉ dependencies
    @test Vellum.Scene3D.ENGINE[] === nothing
    @test "VellumImagePreviews" ∉ dependencies
    @test Vellum.ImageTiles.PREVIEW_ENGINE[] === nothing
    @test "VellumParagraphs" ∉ dependencies
    @test Vellum.PARAGRAPH_ENGINE[] === nothing
    @test "VellumGallery" ∉ dependencies
    @test "VellumAssetSync" ∉ dependencies
    @test "VellumCanvasViews" ∉ dependencies
    @test isnothing(Base.get_extension(Vellum,:VellumGLXExt))
    @test isnothing(Base.get_extension(Vellum,:VellumVulkanExt))
    @test isnothing(Base.get_extension(Vellum,:VellumOpenCVExt))
    @test isnothing(Base.get_extension(Vellum,:VellumGLFWExt))
    @test !Vellum.GLHost.SYSTEM_HOST_LOADED[]
    if !(Sys.isfreebsd() && Sys.ARCH === :aarch64)
        @test_throws "OpenCV_jll" opencv_provider()
    end
    @test_throws "VulkanCore" Vellum.VulkanBackend.queue_extension()
    @test_throws "HarfBuzz_jll" Vellum._requireHarfBuzz()
    @test_throws "GLFW_jll" Vellum.GLHost.library_path()
    if Sys.islinux()
        @test_throws "Wayland_jll" Vellum.WaylandSHM.client_symbols()
        @test isnothing(Vellum.WaylandSHM.client_table[])
    end
    if Sys.islinux() || Sys.isfreebsd()
        @test_throws ArgumentError Vellum.OpenGLBackend.glx_extension()
    end
    @test !only(filter(p->p.format===:webp,Vellum.ImageCodecs.providers())).available

    source = Image(2,2)
    fill!(source,rgbx(35,82,137,255))
    mktempdir() do dir
        input = joinpath(dir,"source.png")
        write_file!(source,input)
        decoded = read_image(input)
        frame = drawing(size=(5,4)) do edit
            draw_image!(edit,resource!(edit,decoded),(0,0,5,4))
        end
        raster = rasterize(frame)
        output = joinpath(dir,"result.png")
        savepng(output,frame)
        result = read_image(output)
        @test size(result)==(4,5)
        @test result[2,3]==source[1,1]
        @test result.data == raster.data
        @test Vellum.CANVAS_VIEW_ENGINE[] === nothing
        state = Wire.decode_snapshot(Wire.encode_snapshot(frame))
        try
            @test rasterize(state.frame).data == raster.data
            @test Wire.ASSET_SYNC_ENGINE[] === nothing
        finally
            close(state)
        end
        for target in (:canvas,:webgl2,:webgpu)
            html = savehtml(joinpath(dir,"scene-$target.html"),frame;target)
            @test Vellum.GALLERY_ENGINE[] === nothing
            module_script = match(r"<script id=module type=application/wasm>([^<]+)</script>",read(html,String))
            wasm = module_script === nothing ? UInt8[] : base64decode(only(module_script.captures))
            @test first(wasm,8) == UInt8[0x00,0x61,0x73,0x6d,0x01,0x00,0x00,0x00]
        end
    end
end
