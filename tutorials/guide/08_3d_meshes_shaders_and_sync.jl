# Lesson 08 — 3D Rendering, Julia Pixel Shaders (@scene_effect), Mesh IO, and Live AssetSync
# Run: julia --project=@vellum-examples tutorials/guide/08_3d_meshes_shaders_and_sync.jl [output_dir]

using Sockets
import Vellum
import VellumScene3D as Scenes
using VellumScene3D: @scene_effect, effect_red, effect_green, effect_blue, effect_rgb
import VellumMeshIO as MeshIO
import VellumAssetSync as AssetSync
using Vellum: Canvas, ImageTiles, Wire, CPUBackend, transaction!, snapshot, draw_image!, resource!, revise_resource!, remove_node!, release_resource!, configure!, rasterize, savepng, rgbx

out_dir = mkpath(isempty(ARGS) ? get(ENV, "VELLUM_TUTORIAL_OUTPUT", joinpath(pkgdir(Vellum), "tutorials", "output")) : only(ARGS))

# 1. Custom Julia per-pixel effect lowered to CPU and Vulkan SPIR-V via @scene_effect
tint_by_id = @scene_effect function rim_tint(color::UInt32, id::UInt32, x::UInt32, y::UInt32,
                                              p0::UInt32, p1::UInt32, p2::UInt32, p3::UInt32)::UInt32
    boost::UInt32 = UInt32(0)
    if id == UInt32(1)
        boost = min(p0, UInt32(120))
    end
    r::UInt32 = min(effect_red(color) + boost, UInt32(255))
    return effect_rgb(r, effect_green(color), effect_blue(color))
end

# 2. Load and inspect a bundled OBJ+MTL mesh asset, repaint material, convert GLB & STL, and render with SceneCPU (and SceneVulkan if present)
crystal_obj = joinpath(pkgdir(Vellum), "tutorials", "assets", "mesh_paint", "faceted-crystal.obj")
asset = MeshIO.readmesh(crystal_obj)
@assert !isempty(asset.faces) && haskey(asset.materials, "Crown")
painted = deepcopy(asset)
painted.materials["Crown"] = (0.12, 0.72, 0.84)
MeshIO.writemesh(joinpath(out_dir, "08_crystal.glb"), painted)
MeshIO.writemesh(joinpath(out_dir, "08_crystal.stl"), painted; allow_loss=true)
glb_asset = MeshIO.readmesh(joinpath(out_dir, "08_crystal.glb"))
@assert !isempty(MeshIO.meshgeometry(glb_asset).positions)

# Indexed Scene3D scene + @scene_effect + object picking
canvas3d = Canvas(; size=(240, 180))
cam = Scenes.Camera((1.5, 1.25, 3.1), (0.0, -0.18, 0.0), (0.0, 1.0, 0.0); fovy=0.69)
backend3d = Scenes.SceneCPU(faces=2048)
scene = MeshIO.addmesh!(canvas3d, backend3d, painted, cam)
surface3d = Vellum.make_surface(backend3d, (240, 180); effect=tint_by_id)
try
    Scenes.set_effect_params!(surface3d, (40, 0, 0, 0))
    ticket = wait(Vellum.submit!(backend3d, surface3d, scene))
    hit = Scenes.pick(ticket, 120, 90)
    @assert hit === nothing || hit.id >= 1
    img3d = Scenes.detached_image(ticket)
    composited = Vellum.drawing(size=(240, 180)) do edit
        draw_image!(edit, resource!(edit, :image, img3d), (0, 0, 240, 180))
    end
    savepng(joinpath(out_dir, "08_scene3d_cpu.png"), composited)
finally
    close(surface3d)
end

# 3. Synchronize tiled raster revisions between an AssetService and AssetClient (VellumAssetSync + Wire)
mktempdir() do sync_dir
    reg = ImageTiles.RasterRegistry(; namespace=91, source_bytes=65536, max_assets=1, max_revisions=2, max_leases=16)
    sender = Wire.RasterAssetStore(joinpath(sync_dir, "sender"))
    receiver = Wire.RasterAssetStore(joinpath(sync_dir, "receiver"))
    outbound = Wire.RasterAssetResolver(sender)
    inbound = Wire.RasterAssetResolver(receiver)
    requests, replies = Base.BufferStream(), Base.BufferStream()
    try
        tile_a = repeat(UInt8[40, 90, 210, 255], 64 * 4)
        src1 = ImageTiles.OwnedTileRevision(64, 4, [((0, 0), tile_a)]; tile_size=64)
        desc1, pin1 = ImageTiles.publish_revision!(reg, src1)
        pub1, bind1 = Wire.export_asset!(sender, reg, desc1)
        try
            c_sync = Canvas(; size=(64, 4))
            transaction!(c_sync) do edit
                configure!(edit; sampling=:nearest)
                ref = resource!(edit, :image, desc1)
                draw_image!(edit, ref, (0, 0, 64, 4))
            end
            snap_bytes = Wire.encode_snapshot(snapshot(c_sync); assets=outbound)

            service = AssetSync.AssetService(sender; session=3, namespaces=[bind1.descriptor.namespace])
            client = AssetSync.AssetClient(replies, requests; session=3)
            serving = @async try
                while !eof(requests)
                    AssetSync.serve_asset!(service, requests, replies)
                end
            finally
                close(replies)
            end
            try
                imported = AssetSync.import_asset!(receiver, client, bind1)
                state = Wire.decode_snapshot(snap_bytes; assets=inbound)
                r_cpu = CPUBackend.Renderer(; raster_registry=inbound)
                try
                    synced_img = rasterize(state.frame; backend=r_cpu)
                    @assert synced_img[2, 32] == rgbx(40, 90, 210, 255)
                finally
                    close(r_cpu); close(state); close(imported)
                end
            finally
                close(client); close(requests); wait(serving); close(service)
            end
        finally
            close(pub1); close(pin1)
        end
    finally
        close(inbound); close(outbound); close(receiver); close(sender); close(reg)
    end
end

println("Lesson 08 complete -> Scene3D @scene_effect + MeshIO GLB/STL + AssetSync verified in ", out_dir)
