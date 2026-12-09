"""
    profile_equal(a, b)

Compare the result of a timed call with its reference using `isequal`.
"""
profile_equal(a,b) = isequal(a,b)

"""
    profile_equal(a::Image, b::Image)

Compare the dimensions and every owned pixel byte of two timed raster results.
"""
profile_equal(a::Image,b::Image) = size(a)==size(b) && a.data==b.data

"""
    profile_equal(a::CPUBackend.CPUSurface, b::CPUBackend.CPUSurface)

Compare the dimensions and completed pixels of two CPU render targets.
"""
profile_equal(a::CPUBackend.CPUSurface,b::CPUBackend.CPUSurface) =
    profile_equal(readback(a),readback(b))

"""
    profile_equal(a::Path, b::Path)

Check the commands and cursor of two constructed paths.
"""
profile_equal(a::Path,b::Path) = a.commands==b.commands && a.start==b.start && a.at==b.at

"""
    profile_equal(a::Qoi, b::Qoi)

Compare header fields and all straight pixel bytes.
"""
function profile_equal(a::Qoi,b::Qoi)
    return (a.width,a.height,a.channels,a.colorspace,a.data) == (b.width,b.height,b.channels,b.colorspace,b.data)
end

"""
    profile_equal(a::Gif, b::Gif)

Compare every composited frame and the sequence timing and disposal metadata.
"""
function profile_equal(a::Gif,b::Gif)
    return (a.intervals,a.duration,a.disposals,a.loop_count) == (b.intervals,b.duration,b.disposals,b.loop_count) &&
        length(a.frames) == length(b.frames) && all(profile_equal(x,y) for (x,y) in zip(a.frames,b.frames))
end

"""
    profile_equal(a::Vector{Vellum.PortableGeometry.DashRun}, b::Vector{Vellum.PortableGeometry.DashRun})

Compare the vertices and closure of each owned painted interval.
"""
function profile_equal(a::Vector{Vellum.PortableGeometry.DashRun},b::Vector{Vellum.PortableGeometry.DashRun})
    length(a) == length(b) && all(x.points == y.points && x.closed == y.closed for (x,y) in zip(a,b))
end

"""
    profile_equal(a::Wire.RasterManifest, b::Wire.RasterManifest)

Compare parsed metadata, canonical tile digests and the complete root hash.
"""
function profile_equal(a::Wire.RasterManifest,b::Wire.RasterManifest)
    return a.metadata == b.metadata && a.digests == b.digests && a.root == b.root
end

"""
    cpu_batch_timing(f, inputs...) -> NamedTuple

Warm one concrete method and measure 51 calls to `map!` over runtime inputs.
Median and nearest-rank p95 are batch wall-clock nanoseconds divided by the
number of inputs. Allocation counts and bytes are medians per batch. GC
collections and GC time are totals across the timed batches.
"""
function cpu_batch_timing(f::F,inputs::Vararg{Any,N}) where {F,N}
    expected = map(f,inputs...)
    output = similar(expected)
    map!(f,output,inputs...)
    n = length(output)
    times = Vector{Float64}(undef,51)
    allocations = Vector{Int}(undef,length(times))
    bytes = similar(allocations)
    gc_collections = 0
    gc_time_ns = Int64(0)
    for i in eachindex(times)
        sample = @timed map!(f,output,inputs...)
        all(profile_equal(a,b) for (a,b) in zip(output,expected)) || error("unstable results from $f")
        times[i] = 1e9 * sample.time / n
        allocations[i] = Base.gc_alloc_count(sample.gcstats)
        bytes[i] = sample.bytes
        gc_collections += sample.gcstats.pause
        gc_time_ns += sample.gcstats.total_time
    end
    sort!(times)
    return (;inputs=n,samples=length(times),median_ns=times[26],p95_ns=times[49],
            allocations=sort!(allocations)[26],bytes=sort!(bytes)[26],gc_collections,gc_time_ns)
end

"""
    codec_workloads(record)

Register warmed codec, dimension, format detection and conversion workloads
using varied premultiplied images, their encodings and an Exif-oriented JPEG.
"""
function codec_workloads(record)
    images = [Image(17,13) for _ in 1:8]
    for (i,image) in enumerate(images), k in 1:length(image)
        image[k] = rgbx(rgba(mod(k,256),mod(3k,256),mod(k+i,256),mod(5k+i,256)))
    end
    payloads = encode_webp.(images)
    for f in (encode_webp,Vellum._straight_rgba_bytes)
        record(string(nameof(f)),f,images)
    end
    for f in (decode_webp,decode_webp_dimensions,decode_image,decode_image_dimensions,
              ImageCodecs.webp_signature,ImageCodecs.webp_animated)
        record(string(nameof(f)),f,payloads)
    end
    bmp = [collect(codeunits(encodeBMP(image))) for image in images]
    record("BMP pixel decode",decodeBMP,bmp)
    record("BMP dimensions",decodeBMPDimensions,bmp)
    jpeg = encodeJPEG.(images)
    push!(jpeg,read(joinpath(pkgdir(Vellum),"test","fixtures","codecs","oriented.jpg")))
    record("JPEG display dimensions",decodeJPEGDimensions,jpeg)
    qoi = [collect(codeunits(encodeQOI(image))) for image in images]
    record("QOI image encode",encodeQOI,images)
    record("QOI raw decode",decodeQOI,qoi)
    record("QOI dimensions prefix",decodeQOIDimensions,[data[1:12] for data in qoi])
    record("QOI premultiplied image conversion",newImage,decodeQOI.(qoi))
    ppm = [collect(codeunits(encodePPM(image))) for image in images]
    record("PPM image encode",encodePPM,images)
    record("PPM binary decode",decodePPM,ppm)
    record("PPM dimensions",decodePPMDimensions,ppm)
    gif = [read(joinpath(pkgdir(Vellum),"test","fixtures","codecs","animation.gif"))]
    record("GIF composited sequence",decodeGIF,gif)
    record("GIF dimensions",decodeGIFDimensions,gif)

    storage = Vellum.ImageStorage
    buffers = [storage.wrap_buffer(zeros(UInt8,4*(3i+2)),
        storage.PixelDescriptor(i,4;format=isodd(i) ? :bgr8 : :rgb8,row_stride=3i+2)) for i in 4:19]
    try
        record("OpenCV strided layout check",Vellum._opencv_compatible,buffers)
    finally
        foreach(close,buffers)
    end
end

"""
    raster_workloads(record)

Time SVG paths with mixed commands and image sampling, reduction and
resizing over premultiplied thumbnails with odd and even dimensions.
"""
function raster_workloads(record)
    paths = ["M0$i.5 1 C2 4 4 7 8 5 S12 5 15 3 A3 2 0 0117 1 Z m2 3 q2 3 4 0 t4 0"
             for i in 1:8]
    images = [Image(12+i,12) for i in eachindex(paths)]
    for (i,image) in enumerate(images), y in 1:image.height, x in 1:image.width
        image[y,x] = rgbx(rgba(6x,8y,4x+i,mod(5x+7y+i,256)))
    end
    record("SVG path parse",parse_path,paths)
    record("SVG contour flattening",Vellum.commandsToShapes,parse_path.(paths),
           [isodd(i) for i in eachindex(paths)],[1f0+0.25f0*i for i in eachindex(paths)])
    contours = [Vellum.commandsToShapes(parse_path(path),true,1f0) for path in paths]
    edges = [Vellum.shapesToSegments(shape,true) for shape in contours]
    first_edges = first.(edges)
    entries = [Vellum.initPartitionEntry(edge.segment,edge.winding) for edge in first_edges]
    record("Raster contour edges",Vellum.shapesToSegments,contours,trues(length(paths)))
    record("Raster edge bounds",Vellum.computeBoundsOfSegments,edges)
    record("Raster edge crossing",Vellum.solveX,entries,Float32.(eachindex(paths)))
    record("Raster edge antialiasing",Vellum.requiresAASegment,getproperty.(first_edges,:segment))
    record("Raster point containment",Vellum.overlaps,contours,[Vec2(i,3) for i in eachindex(paths)],
        [isodd(i) ? NonZero : EvenOdd for i in eachindex(paths)])
    record("Bilinear image sample",get_rgba_smooth,images,Float32[-0.5,1,1.25,3,6.75,8,12,21],
           Float32[0,-0.5,7,3.25,4,5.5,6,8.5],[isodd(i) for i in eachindex(images)])
    record("Premultiplied image reduction",minify_by2,images,[1+mod(i,2) for i in eachindex(images)])
    record("Image resize",resize,images,[4+i for i in eachindex(images)],fill(9,length(images)))
    svgs = [parse_svg("""
        <svg viewBox="0 0 28 20">
          <g opacity="80%"><rect x="$i" y="2" width="18" height="14" fill="url(#paint)"/></g>
          <defs><linearGradient id="paint" gradientUnits="userSpaceOnUse" x1="1" y1="0" x2="24" y2="0">
            <stop offset="0%" stop-color="#f04020" stop-opacity="$(15+5i)%"/>
            <stop offset="100%" stop-color="#2080e0"/>
          </linearGradient></defs>
        </svg>""") for i in eachindex(paths)]
    record("SVG user-space paint replay",new_image,svgs)
end

"""
    paragraph_geometry_workloads(record)

Time source offsets, grapheme segmentation, font line boxes and positioned
metrics with mixed scripts and different explicit line heights.
"""
function paragraph_geometry_workloads(record)
    texts = ["A\u0301","A\r\nB","👩\u200d💻","\u1100\u1161\u11a8","संगीत","עברית","漢字","©\ufe0f"]
    sequence = collect(eachindex(texts))
    font = read_font(joinpath(pkgdir(Vellum),"test","fixtures","LiberationSans-Regular.ttf"))
    fonts = [copy(font) for _ in texts]
    for (i,face) in pairs(fonts)
        face.size = 10+i
        iseven(i) && (face.lineHeight = 15+i)
    end
    spans = [[new_span(text,face),new_span(" end",face)] for (text,face) in zip(texts,fonts)]
    layouts = [layout_paragraph(new_paragraph("Office text $i",face;width=54)) for (i,face) in pairs(fonts)]
    leading = UInt32.(['A','\r','\u200d','\u1100','\u1161','각','क','Z'])
    trailing = UInt32.(['\u0301','\n','💻','\u1161','\u11a8','\u11a8','\u093e','B'])
    record("Paragraph UTF-8 source offsets",Vellum._charStarts,texts)
    record("Paragraph source grapheme positions",Vellum._clustersInSpan,sequence,texts)
    record("Paragraph multi-span grapheme positions",Vellum._clusters,spans)
    record("Paragraph legacy boundary decision",Vellum._canBreakCluster,leading,trailing)
    record("Paragraph font line box",Vellum._lineBoxOfFont,fonts)
    record("Paragraph positioned metrics",paragraph_metrics,layouts)
    return nothing
end

"""
    image_storage_workloads(record)

Measure byte addressing, scoped reads, pixel conversion and revision queries
with retained padded RGB and grayscale storage.
"""
function image_storage_workloads(record)
    S = Vellum.ImageStorage
    widths = collect(3:10)
    formats = [isodd(w) ? :gray8 : :rgb8 for w in widths]
    row_strides = [w*S.channels(format)+4 for (w,format) in zip(widths,formats)]
    descriptors = [S.PixelDescriptor(w,3;format,row_stride) for (w,format,row_stride) in zip(widths,formats,row_strides)]
    buffers = map(descriptors) do descriptor
        raw = [UInt8(mod(19*i,256)) for i in 1:S.descriptor_extent(descriptor)]
        buffer = S.wrap_buffer(raw,descriptor)
        S.mark_modified!(buffer,(0,0,1,1))
        buffer
    end
    try
        leases = S.borrow_pixels.(buffers)
        try
            rows = [isodd(w) ? 2 : 3 for w in widths]
            channels = fill(1,length(leases))
            pixels = [S.straight_pixel(lease,row,column) for (lease,row,column) in zip(leases,rows,widths)]
            metadata = [S.ImageMetadata(w,3;format=:gray8,color_space=:linear_srgb) for w in widths]
            record("Pixel descriptor extent",S.descriptor_extent,descriptors)
            record("Pixel channel address",S.byte_index,descriptors,rows,widths,channels)
            record("Leased channel read",S.read_channel,leases,rows,widths,channels)
            record("Leased straight pixel decode",S.straight_pixel,leases,rows,widths)
            record("RGBA to linear grayscale",S.converted_pixel,pixels,fill(:srgb,length(pixels)),metadata,
                   fill((0.0,0.0,0.0),length(pixels)))
            record("Pixel allocation revision",S.storage_revision,buffers)
            record("Pixel root-byte damage",S.damage_since,buffers,[Int(iseven(w)) for w in widths])
        finally
            foreach(close,leases)
        end
    finally
        foreach(close,buffers)
    end
    return nothing
end

"""
    cpu_renderer_workloads(record)

Measure CPU surface readback, reference rendering, scratch and cache
inspection, sample coordinates, paint and image filters and composition.
"""
function cpu_renderer_workloads(record)
    C = CPUBackend
    positions = [(0.75+i/2,1.25+i/4) for i in 1:8]
    stops = (GradientStop(0.1,Color(1,0,0,0.5)),GradientStop(0.8,Color(0,0,1)))
    tile = Image(2,2,UInt8[255,0,0,255, 0,128,0,128, 0,0,255,255, 255,255,255,255])
    frames = [drawing(;size=(8+i,7)) do edit
        paint = LinearGradient((0,0),(4+i/2,1),stops)
        rectangle!(edit,0.25,0.5,5,5;fill=paint)
        configure!(edit;sampling=:linear)
        draw_image!(edit,resource!(edit,tile),(1,1,6,5))
    end for i in eachindex(positions)]
    renderers = [C.Renderer(tile_size=4,samples=2) for _ in frames]
    try
        surfaces = map((frame,renderer) -> render(frame;backend=renderer),frames,renderers)
        paints = [first(renderer.cached_nodes).paint for renderer in renderers]
        images = [last(renderer.cached_nodes)::C.Draw for renderer in renderers]
        colors = [(a/2,a/4,0.0,a) for a in range(0.125,1;length=8)]
        blends = [isodd(i) ? :source_over : :multiply for i in eachindex(positions)]
        record("CPU paint sample",C.sample_paint,paints,positions)
        record("CPU dense image sample",C.sample_image,images,positions)
        record("CPU premultiplied composition",C.composite,colors,reverse(colors),blends)
        record("CPU physical sample center",C.sample_coordinate,-3:4,1:8,fill(4,8))
        record("CPU physical filter radius",C.physical_radius,first.(positions),17:24,last.(positions))
        record("CPU surface readback",C.pixels,surfaces)
        record("CPU scratch usage",C.scratch_usage,renderers)
        record("CPU provider usage",C.provider_usage,renderers)
        record("CPU predicate reference render",C.render_reference,frames)
    finally
        foreach(close,renderers)
    end
end

"""
    desktop_image_workloads(record)

Time the production crop, placement and page-identity methods over distinct source rectangles.
Every batch consumes its results. Actual GPU queue and transfer timings use the device profiler.
"""
function desktop_image_workloads(record)
    gl = Vellum.OpenGLBackend
    pages = gl.RasterPages
    crops = [(x,0,x+8,8) for x in 0:63]
    image = Image(72,8)
    for y in 1:8, x in 1:72
        image[y,x] = rgbx(x,y,0,255)
    end
    dense = ImageData(image)
    frame = drawing(size=(72,8)) do e
        source = resource!(e,:image,dense)
        for (l,t,r,b) in crops
            draw_image!(e,source,(l,t,r-l,b-t);source=(l,t,r-l,b-t))
        end
    end
    nodes = collect(frame.nodes)
    ops = [n.operation::ImageRegion for n in nodes]
    record("dense RGBA8 crop",Vellum._dense_crop,fill(dense,length(crops)),crops)
    record("source crop layout",Vellum._image_crop_layout,ops,[n.id for n in nodes],
           fill(72,length(ops)),fill(8,length(ops)))
    record("desktop image placement",gl.image_placement,nodes,fill(frame,length(nodes)),fill(Transform2D(),length(nodes)))
    record("desktop tile bounds",gl.desktop_page_grid,crops)
    metadata = ImageMetadata(72,8;storage=:tiled)
    sources = [RasterReference(1,1,i,metadata) for i in eachindex(crops)]
    packed = pages.PageSource.(sources)
    record("pack source revision",pages.PageSource,sources)
    record("page source dimensions",pages.source_dimensions,packed)
    record("recover source reference",pages.reference,packed)
    keys = [pages.TileKey(src,mod(i,2),0) for (i,src) in pairs(packed)]
    record("edge page dimensions",pages.dimensions,keys)
    record("page cache partition",pages.page_partition,keys)
    maps = [Transform2D(1,0,0.125*(1+i%4),1) for i in eachindex(crops)]
    sample_grids = [(4l,4t,4r-1,4b-1) for (l,t,r,b) in crops]
    record("Tiled affine sample footprint",pages.footprint,maps,fill((0,0,71,7),length(crops)),
           [isodd(i) for i in eachindex(crops)],sample_grids)
end

"""
    desktop_geometry_workloads(record)

Measure desktop contour preparation, shader gradient coordinates and
bounded filter admission using varied physical transforms and scene depths.
"""
function desktop_geometry_workloads(record)
    gl = Vellum.OpenGLBackend
    inputs = 1:8
    path = PathData(((:move,0.5,1.5),(:line,5.25,3.5),(:line,9.5,1.5)))
    transforms = [Transform2D(1+i/8,0,0.125,1,0.5*i,0) for i in inputs]
    strokes = [StrokeStyle(width=1+i/8,cap=:round,join=:round,dashes=(2,1)) for i in inputs]
    windings = fill(:nonzero,length(inputs))
    paths = fill(path,length(inputs))
    outlines = map(gl.device_geometry,paths,transforms,windings,strokes)
    stop_colors = (GradientStop(0,Color(0,0,1)),GradientStop(0.75,Color(1,1,0)))
    gradients = [LinearGradient((0,0),(3+i/2,1),stop_colors;space=isodd(i) ? :local : :canvas) for i in inputs]
    states = [Vellum.DrawingState(;transform) for transform in transforms]
    extent = [(16+i,12+i÷2) for i in inputs]
    logical = fill((16.0,12.0),length(inputs))
    frames = [drawing(;size=logical[i]) do edit
        with_group(edit;effect=BoxBlur(0.5*i,0.25)) do child
            with_group(child;effect=BoxBlur(0.5,0.25*i)) do inner
                rectangle!(inner,1,1,6,5;fill=Solid(1,0,0))
            end
        end
    end for i in inputs]
    nodes = getproperty.(frames,:nodes)
    record("Desktop stroke geometry",gl.device_geometry,paths,transforms,windings,strokes)
    record("Desktop contour orientation",gl.device_contours,outlines)
    record("Desktop gradient axis",gl.gradient_axis,gradients,states,transforms)
    record("Desktop gradient precision",gl.device_gradient,gradients,states,transforms,extent,UInt64.(inputs))
    record("Desktop group depth",gl.desktop_group_depth,nodes)
    record("Desktop group filter halo",gl.desktop_group_halo,nodes,extent,logical)
end

"""
    raster_archive_workloads(record)

Measure canonical shape, edge indexing, tile hashing, manifest
serialization and parsing, and digest indexing across eight rasters.
"""
function raster_archive_workloads(record)
    metadata = [ImageMetadata(256+i,3+i;format=:rgba8,alpha=:premultiplied,storage=:tiled) for i in 1:8]
    indices = [mod(i,2) for i in eachindex(metadata)]
    pixels(m,index,value) = repeat(UInt8[value,0,0,255],prod(Wire.asset_tile_shape(m,index)[3:4]))
    tiles = [pixels(m,index,i) for (i,(m,index)) in enumerate(zip(metadata,indices))]
    digests = [(Wire.tile_digest(m,0,pixels(m,0,i)),Wire.tile_digest(m,1,pixels(m,1,i))) for (i,m) in pairs(metadata)]
    encoded = map(Wire.canonical_manifest,metadata,digests)
    manifests = Wire.parse_manifest.(encoded)
    record("Archive raster shape and byte bounds",Wire.asset_shape,metadata)
    record("Archive tile geometry",Wire.asset_tile_shape,metadata,indices)
    record("Archive tile digest",Wire.tile_digest,metadata,indices,tiles)
    record("Archive manifest serialization",Wire.canonical_manifest,metadata,digests)
    record("Archive manifest parsing",Wire.parse_manifest,encoded)
    record("Archive unique tile index",Wire.asset_unique_tiles,manifests)
    record("Archive packed digest lookup",getindex,getproperty.(manifests,:digests),indices.+1)
end

"""
    queue_kernel_workloads(record)

Register Julia implementations of Vulkan packet, paint and pixel helpers.
Use a real draw packet with a gradient and a sampled image as inputs.
"""
function queue_kernel_workloads(record)
    kernel = Vellum.VulkanBackend.QueueKernel
    image = Image(8,8)
    for i in 1:length(image)
        image[i] = rgbx(i,2i,3i,255)
    end
    gradient = LinearGradient((0,0),(64,0),(GradientStop(0,Color(0.2,0.5,1)),GradientStop(1,Color(1,0.2,0.4))))
    frame = drawing(size=(64,32)) do e
        rectangle!(e,0,0,64,32;fill=gradient)
        configure!(e;sampling=:linear)
        draw_image!(e,resource!(e,image),(8,4,48,24))
    end
    packed = Vellum.OpenGLBackend.pack_frame(frame,(64,32))
    data = (;packed.words,texels=reinterpret(UInt32,image.data),base=UInt32[0])
    t = kernel.packet_tables(data)
    n = 128
    inputs,tables = fill(data,n),fill(t,n)
    pixels = [kernel.PointI(mod(7i,64),mod(3i,32)) for i in 1:n]
    points = [kernel.PointD(p.x+0.125,p.y+0.375) for p in pixels]
    colors = repeat(data.texels,2)
    rgba = kernel.unpack_color.(colors)
    targets = [(32+2mod(i,100),24+2mod(i,123)) for i in 1:n]
    record("Vulkan fit to window",Vellum.VulkanBackend.fitted_rect,fill((80,64),n),targets)
    scale = Sys.islinux() ? 2 : nothing
    scale_label = Sys.islinux() ? "Wayland physical buffer scale" : "Host-managed buffer scale"
    record(scale_label,Vellum.VulkanBackend.window_buffer_scale,fill(scale,n),targets)
    record("Vulkan packet offset read",kernel.at_offset,fill(packed.words,n),mod.(1:n,length(packed.words)))
    record("Vulkan fractional texel",kernel.floor_point,points)
    record("Vulkan decode color",kernel.unpack_color,colors)
    record("Vulkan encode color",kernel.pack_color,rgba)
    record("Vulkan packet integer",kernel.intword,inputs,mod.(1:n,10))
    record("Vulkan packet tables",kernel.packet_tables,inputs)
    record("Vulkan shape coverage",kernel.inside_shape,inputs,tables,mod.(1:n,2),points)
    record("Vulkan gradient stop",kernel.stop_color,inputs,fill(t.stop,n))
    record("Vulkan gradient sample",kernel.paint_color,inputs,tables,fill(10,n),points)
    record("Vulkan dense texel",kernel.texel_color,inputs,tables,fill(t.raster,n),falses(n),pixels)
    record("Vulkan filtered image",kernel.image_color,inputs,tables,fill(24,n),falses(n),points)
    record("Vulkan pixel composition",kernel.composite_pixel,rgba,reverse(rgba),isodd.(1:n))
    record("Vulkan full pixel",kernel.draw_pixel,inputs,pixels)
end

"""
    scene_workloads(record)

Measure scene construction, camera projection, resource resolution and bridge
packing with varied camera and mesh inputs. No device is allocated.
"""
function scene_workloads(record)
    S = Vellum.Scene3D
    engine = S.scene_engine()
    """
        record_engine(name, operation, inputs...)

Resolve a method on the lazily loaded engine before executing its timing workload.
"""
    record_engine(name,operation,inputs...) = Base.invokelatest(() ->
        record(name,getproperty(engine,operation),inputs...))
    n = 64
    eyes = [(i/512,-i/1024,0.0) for i in 1:n]
    looks,ups = fill((0.0,0.0,2.0),n),fill((0.0,1.0,0.0),n)
    basis = [S.sub3(look,eye) for (look,eye) in zip(looks,eyes)]
    record("Scene camera basis dot product",S.dot3,basis,ups)
    record("Scene camera basis cross product",S.cross3,basis,ups)
    record("Scene camera direction",S.sub3,looks,eyes)
    record("Scene direction normalization",S.unit3,basis)
    record("Scene coordinate verification",S.vector3,eyes)
    record("Scene perspective camera",S.Camera,eyes,looks,ups)
    cameras = S.Camera.(eyes,looks,ups)
    widths = [32+mod(i,8) for i in 1:n]
    heights = [24+mod(i,6) for i in 1:n]
    extents = collect(zip(widths,heights))
    record("Scene Vulkan camera block",S.scene_camera,cameras,extents)
    record_engine("Scene bridge camera block",:native_camera,cameras,extents)

    positions = [((-1.0,-0.5,2+i/64),(0.5,-0.5,2.0),(0.0,0.5,2.0)) for i in 1:n]
    faces = fill(((1,2,3),),n)
    record("Scene indexed mesh",S.Mesh,positions,faces)
    record("Scene opaque material",S.Material,collect(1:n),collect(2:2:2n),collect(3:3:3n))
    scene_count = 8
    canvas = Canvas(size=(32,24))
    descriptors = transaction!(canvas) do edit
        map(1:scene_count) do i
            camera = resource!(edit,:camera,cameras[i])
            mesh = resource!(edit,:mesh,S.Mesh(positions[i],faces[i]))
            paint = resource!(edit,:material,S.Material(20i,12i,5i))
            return camera,(S.Instance(i,mesh,paint),)
        end
    end
    assets = snapshot(canvas)
    scenes = [S.Scene(assets,camera,objects) for (camera,objects) in descriptors]
    budgets = fill(512,scene_count)
    record("Scene resource resolution",S.resolve_scene,scenes,budgets)
    record_engine("Scene engine resource resolution",:resolve_scene,scenes,budgets)
    geometry = [last(S.resolve_scene(scene,512)) for scene in scenes]
    record_engine("Scene bridge indexed geometry",:pack_mesh,geometry)

    camera_space = [points[1] for points in positions]
    slopes = [camera.half_height for camera in cameras]
    record_engine("Scene sample projection",:project,camera_space,widths,heights,
        slopes .* widths ./ heights,slopes)
end

"""
    retained_scene_workloads(record)

Measure spatial queries, crop planning, edit damage and tree operations for
varied regions of a retained canvas with a filtered layer.
"""
function retained_scene_workloads(record)
    n = 32
    canvas = Canvas(size=(96,64))
    layer,child = transaction!(canvas) do edit
        for i in 1:n
            rectangle!(edit,2i,i,5,7;fill=Solid(0.2,0.4,0.8))
        end
        child = Ref{UInt64}()
        layer = with_group(edit;effect=BoxBlur(2,3)) do nested
            child[] = rectangle!(nested,2,5,8,5;fill=Solid(1,0,0))
            rectangle!(nested,70,40,8,5;fill=Solid(0,0,1))
        end
        return layer,child[]
    end
    frame = snapshot(canvas)
    changes = map(1:n) do i
        transaction!(canvas) do edit
            Vellum.edit_layer!(edit,layer) do nested
                configure!(nested;fill=Solid(1,0,0))
                replace_node!(nested,child,rectangle_path(2i,5,8,5))
            end
        end
        return Vellum.changes(canvas)
    end
    frames = fill(frame,n)
    rectangles = [(2i,i,8,12) for i in 1:n]
    nodes = frame.nodes[1:n]
    roots = fill(frame.nodes.root,n)
    ids = getproperty.(nodes,:id)
    record("Retained spatial query",Vellum.query_nodes,frames,rectangles)
    record("Retained crop snapshot",Vellum.region_snapshot,frames,rectangles)
    record("Retained edit damage",Vellum.damage,changes)
    record("Retained raster bounds",Vellum.raster_bounds,nodes)
    record("Retained tree position",Vellum.node_at,roots,1:n)
    record("Retained tree lookup",Vellum.find_node,roots,ids)
    record("Retained tree removal",Vellum.delete_node,roots,ids)
    replacements = [Vellum.SemanticNode(node.id,node.revision+1,node.operation) for node in nodes]
    record("Retained tree replacement",Vellum.put_node,roots,replacements)
    record("Portable operation requirements",Vellum.requirements,getproperty.(nodes,:operation))
    prefixes = [Frame(frame.schema_version,frame.canvas,frame.revision,frame.size,Tuple(nodes[1:i]),frame.resources)
                for i in 1:n]
    record("Portable frame description",portable_descriptor,prefixes)
end

"""
    recording_workloads(record)

Measure immediate and recording state queries, text layout, transformed hit
testing, path construction and replay clip masks over varied runtime inputs.
"""
function recording_workloads(record)
    sizes = 24:39
    font = joinpath(pkgdir(Vellum),"test","fixtures","LiberationSans-Regular.ttf")
    immediate = [Context(side,32) for side in sizes]
    recording = [PictureRecorder(side,32).ctx for side in sizes]
    texts = ["Frame $(side)" for side in sizes]
    rectangles = [rect(mod(side,5),2,side÷2,12) for side in sizes]
    paths = Vellum._rectPath.(rectangles)
    transforms = [translate(Vec2(mod(side,3),mod(side,5))) for side in sizes]
    for (contexts,label) in ((immediate,"Immediate"),(recording,"Recording"))
        for (painter,side,path,matrix) in zip(contexts,sizes,paths,transforms)
            painter.font = font
            painter.fontSize = 10+mod(side,6)
            painter.path = path
            Vellum.set_transform!(painter,matrix)
            Vellum.set_line_dash!(painter,Float32[mod(side,3)+1,1])
        end
        record("$label transform",Vellum.get_transform,contexts)
        record("$label dash copy",Vellum.get_line_dash,contexts)
        record("$label text width",Vellum.measure_text,contexts,texts)
    end
    points = [Vec2(4+mod(side,25),6) for side in sizes]
    rules = [isodd(side) ? NonZero : EvenOdd for side in sizes]
    record("Context path flattening",Vellum._ctxPathShapes,immediate,paths)
    record("Context explicit path hit",Vellum.is_point_in_path,immediate,paths,points,rules)
    record("Context current path hit",Vellum.is_point_in_path,immediate,points,rules)
    record("Recording rectangle path",Vellum._rectPath,rectangles)
    record("Recording path bounds",Vellum.compute_bounds,paths)
    clips = [[Vellum.PicClip(path,rule,matrix)] for (path,rule,matrix) in zip(paths,rules,transforms)]
    record("Recording replay clip mask",Vellum._pictureMask,clips,transforms,collect(sizes),fill(32,length(sizes)))

    placements = [matrix*scale(Vec2(side/16,1+mod(side,7)/8)) for (side,matrix) in zip(sizes,transforms)]
    handles = [[Vec2(side/2,8),Vec2(side,8),Vec2(side/2,16)] for side in sizes]
    pictures = map(paths,placements,handles,sizes) do path,matrix,points,side
        paint = newPaint(RadialGradientPaint)
        paint.gradientHandlePositions = points
        paint.gradientStops = [ColorStop(rgba(255,0,0,128),0f0),ColorStop(rgba(0,0,255,255),1f0)]
        operation = Vellum.FillOp(path,paint,matrix,NonZero)
        return Vellum.Picture(Vellum.PicOp[operation],Vec2(side,32))
    end
    record("SVG path data",Vellum._svgPathD,paths)
    record("SVG affine matrix",Vellum._svgMatrix,placements)
    record("SVG gradient transform inverse",Vellum._svgGradientInverse,placements,collect(eachindex(placements)))
    record("SVG radial gradient transform",Vellum._svgRadialTransform,handles,inverse.(placements))
    record("SVG picture validation",Vellum._svgPreScan,pictures)

    vectors = [Vec2(side,-2side) for side in sizes]
    extremes = [Vec2(side*1f19,-side*1f18) for side in sizes]
    record("Vector magnitude",length,vectors)
    record("Vector direction",normalize,vectors)
    record("Extreme vector magnitude",length,extremes)
    record("Extreme vector direction",normalize,extremes)

    opentype = parse_open_type(read(font))
    runes = UInt32.(collect("AVToéƒwmffiÅñベ"))
    faces = fill(opentype,length(runes))
    record("OpenType horizontal advance",get_advance,faces,runes)
    record("OpenType left bearing",get_left_side_bearing,faces,runes)
    record("OpenType kerning adjustment",get_kerning_adjustment,faces,runes,circshift(runes,-1))
    record("OpenType cached glyph outline",get_glyph_path,faces,runes)
end

"""
    stroke_workloads(record)

Time portable stroke expansion, dashed intervals, hit testing, bounds and
vertex rebasing on varied open and closed centerlines.
"""
function stroke_workloads(record)
    G = Vellum.PortableGeometry
    centers = [G.Point[(1,i),(7,i),(10,i+3),(18,i+3)] for i in 2:17]
    closed = [iseven(i) for i in eachindex(centers)]
    paths = map(centers,closed) do points,loop
        commands = [(:move,first(points)...),((:line,xy...) for xy in points[2:end])...]
        PathData(loop ? (commands...,(:close,)) : Tuple(commands))
    end
    lengths = [[3.0+i%3,2.0] for i in eachindex(centers)]
    offsets = [Float64(i%5)-2.0 for i in eachindex(centers)]
    styles = [StrokeStyle(width=2+i%3,cap=closed[i] ? :butt : :round,join=:round,
                         dashes=lengths[i],dash_offset=offsets[i]) for i in eachindex(centers)]
    paints = fill(Solid(0.2,0.4,0.8),length(paths))
    geometry = map(G.lower_stroke,paths,paints,styles)
    # Each input has its own budget with room for the warm-up and every timed batch.
    work = [G.budget(1_000_000) for _ in centers]
    record("Portable stroke expansion",G.lower_stroke,paths,paints,styles)
    record("Stroke dash intervals",G.dash_runs,centers,closed,lengths,offsets,work)
    record("Stroke point containment",G.contains,geometry,[(5.5,i+0.5) for i in 2:17])
    record("Stroke canvas bounds",G.geometry_bounds,geometry)
    record("Stroke vertex rebasing",G.rebase,geometry,[(2.0,Float64(i)) for i in 2:17])
end

"""
    interactive_workloads(record)

Measure logical control selection and, when GLFW is loaded, reduced-motion
settling through timed states and cycles in authored drawings.
"""
function interactive_workloads(record)
    host = Vellum.GLHost
    controls = [[(kind=:range,steps=4,rect=(0,0,12,14)),(kind=:segments,steps=4,rect=(12,0,12,14))] for _ in 1:8]
    record("Interactive control selection", host.control_action,controls,repeat([1,2],4),Float64[0,12,3,15,6,18,9,21])
    glfw = Base.get_extension(Vellum,:VellumGLFWExt)
    isnothing(glfw) && return
    frame = snapshot(Canvas(size=(16,8)))
    button = [(label="Start",kind=:button,rect=(0,0,16,8),steps=1)]
    tick = feedback_action(button,0,:tick)
    apps = map(2:9) do states
        transitions = repeat(collect(1:states),1,tick)
        transitions[:,tick] = [2:states;isodd(states) ? 1 : states]
        timers = fill((16,tick),states)
        iseven(states) && (timers[end] = (0,0))
        InteractiveDrawing("Feedback",fill(frame,states),button,transitions,ones(Int,states,1);timers,feedback=true)
    end
    record("GLFW reduced-motion settlement",glfw.settled_feedback_state,apps,fill(1,length(apps)))
    return nothing
end

"""
    cpu_method_timings(dir, inventory)

Resolve each workload to its concrete method and write timing, allocation
and source data to `dir`. The HTML also lists inventoried methods without a
direct workload. Callers create the output directory first.
"""
function cpu_method_timings(dir,inventory)
    rows = NamedTuple[]
    measured = Set{Method}()
    revision = profile_revision()
    record = function (name,f,inputs...)
        method = which(f,Tuple{eltype.(inputs)...})
        push!(rows,(;name,method=string(method.sig),source=relpath(string(method.file),pkgdir(Vellum)),
                    line=Int(method.line),cpu_batch_timing(f,inputs...)...,revision,julia=string(VERSION),cpu=Sys.CPU_NAME))
        push!(measured,method)
    end
    profile_workloads(record,4096)
    codec_workloads(record)
    raster_workloads(record)
    paragraph_geometry_workloads(record)
    image_storage_workloads(record)
    cpu_renderer_workloads(record)
    desktop_image_workloads(record)
    desktop_geometry_workloads(record)
    raster_archive_workloads(record)
    queue_kernel_workloads(record)
    scene_workloads(record)
    retained_scene_workloads(record)
    recording_workloads(record)
    stroke_workloads(record)
    interactive_workloads(record)
    open(joinpath(dir,"cpu-methods.tsv"),"w") do io
        columns = (:name,:method,:source,:line,:inputs,:samples,:median_ns,:p95_ns,:allocations,:bytes,
                   :revision,:julia,:cpu,:gc_collections,:gc_time_ns)
        println(io,join(columns,'\t'))
        foreach(row->println(io,join((row[key] for key in columns),'\t')),rows)
    end
    open(joinpath(dir,"cpu-methods.html"),"w") do io
        report_header(io,"Vellum CPU method timings")
        println(io,"<p>",html_escape(Sys.CPU_NAME)," · Julia ",VERSION," · ",html_escape(revision),
                "</p><p>One warm-up batch and 51 timed batches per workload. Times include traversal and the output store, ",
                "in nanoseconds per input. Allocations and bytes are medians per batch. GC counts and time are totals ",
                "across the timed batches. Every output was checked.</p>",
                "<p><a href='cpu-methods.tsv'>Download measurements</a> · <a href='cpu.html'>Sampled CPU stacks</a></p>",
                "<table><tr><th>Workload</th><th>Definition</th><th>Inputs per batch</th><th>Median ns</th>",
                "<th>p95 ns</th><th>Allocations</th><th>Bytes</th><th>GC collections</th><th>Total GC ms</th></tr>")
        for r in rows
            println(io,"<tr><td>",html_escape(r.name),"</td><td>",profile_source_link(dir,r.source,r.line),
                    "</td><td>",r.inputs,"</td><td>",round(r.median_ns;digits=2),"</td><td>",
                    round(r.p95_ns;digits=2),"</td><td>",r.allocations,"</td><td>",r.bytes,"</td><td>",
                    r.gc_collections,"</td><td>",round(r.gc_time_ns / 1e6;digits=3),"</td></tr>")
        end
        missing = filter(m->m ∉ measured,inventory)
        println(io,"</table><details><summary>",length(missing)," inventoried methods without a direct measurement</summary><ul>")
        for m in missing
            println(io,"<li><code>",html_escape(m.sig),"</code> ",profile_source_link(dir,relpath(string(m.file),pkgdir(Vellum)),m.line),"</li>")
        end
        println(io,"</ul></details>")
    end
end
