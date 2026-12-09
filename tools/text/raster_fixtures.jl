include("metadata.jl")

"""Measure per-channel errors over the union of ink in two premultiplied images."""
function raster_error(image,reference)
    ink = alpha = color = peak_alpha = peak_rgb = 0
    for i in 1:4:length(image.data)
        a,b = Int(image.data[i+3]),Int(reference.data[i+3])
        a == 0 && b == 0 && continue
        ink += 1
        delta = abs(a-b)
        alpha += delta
        peak_alpha = max(peak_alpha,delta)
        for channel in i:i+2
            delta = abs(Int(image.data[channel])-Int(reference.data[channel]))
            color += delta
            peak_rgb = max(peak_rgb,delta)
        end
    end
    return (;ink,mean_alpha=round(alpha/max(1,ink);digits=4),peak_alpha,
        mean_rgb=round(color/max(1,3ink);digits=4),peak_rgb)
end

const RASTER_FIXTURES = joinpath(pkgdir(Vellum),"test","fixtures","text")

"""Absolute RGBA8 tolerances in physical pixels for the pinned unhinted grayscale cases."""
const RASTER_LIMITS = (
    horizontal_1x=(peak_alpha=16,cell_alpha=32,peak_rgb=14),
    horizontal_2x=(peak_alpha=16,cell_alpha=48,peak_rgb=14),
    rotated_2x=(peak_alpha=32,cell_alpha=64,peak_rgb=26))

"""The exact corpus modes admitted by the gate."""
function raster_mode(case)
    iszero(case.angle) && case.density == 1 && return :horizontal_1x
    iszero(case.angle) && case.density == 2 && return :horizontal_2x
    case.density == 2 && return :rotated_2x
    error("unqualified raster mode for $(case.id)")
end

"""
    text_raster_frames()

Return each pinned text line and its isolated glyph frames in corpus order.
Glyph zero identifies the intact line.
"""
function text_raster_frames()
    fonts = comparison_fonts()
    samples = NamedTuple[]
    for case in TEXT_CASES
        frame,_ = comparison_frame(case,fonts)
        push!(samples,(;case,glyph=0,frame))
        for (glyph,frame) in enumerate(isolated_frames(frame))
            push!(samples,(;case,glyph,frame))
        end
    end
    return samples
end

"""Fit each axis-aligned corpus line for both physical densities and all hinting modes."""
function hinted_raster_frames()
    fonts = comparison_fonts()
    sessions = [(mode,TextHinting(;mode)) for mode in (:normal,:light,:unhinted)]
    samples = NamedTuple[]
    for case in TEXT_CASES
        iszero(case.angle) || continue
        frame,_ = comparison_frame(case,fonts)
        for density in (1,2), (hint,hinting) in sessions
            fitted = hinted_frame(frame;size=TEXT_EXTENT .* density,hinting)
            push!(samples,(case=merge(case,(;density,hint)),glyph=0,frame=fitted))
        end
    end
    return samples
end

"""Measure shared ink, fractional coverage and agreement between alpha and the fixture tint."""
function grayscale_measures(actual,expected)
    size(actual) == size(expected) || error("unexpected fitted raster extent")
    intersection = union = peak_tint_error = fractional = 0
    for i in 1:4:length(actual.data)
        a,b = actual.data[i+3],expected.data[i+3]
        intersection += min(a,b)
        union += max(a,b)
        fractional += 0 < a < 255
        for c in 1:3
            tint = round(Int,a*TEXT_INK[c]/255)
            peak_tint_error = max(peak_tint_error,abs(actual.data[i+c-1]-tint))
        end
    end
    return (;overlap=intersection/max(1,union),fractional,peak_tint_error)
end

"""Verify fitted outlines preserve grayscale ink when replayed on each tested target."""
function check_hinted_rasters(visit,output,samples,engines;device=Dict{String,String}())
    expected = Dict((case.id,case.density,case.hint) => rasterize(frame;size=TEXT_EXTENT .* case.density)
        for (;case,frame) in samples)
    report = IOBuffer()
    println(report,"case\tdensity\thinting\tengine\tink_overlap\tfractional_pixels\tpeak_tint_error\tpassed")
    seen = Set{Tuple{String,Int,Symbol,Symbol}}()
    failures = 0
    function check(case,glyph,engine,image)
        key = (case.id,case.density,case.hint)
        row = (key...,engine)
        glyph == 0 && row ∉ seen || error("unexpected fitted raster $(row)")
        push!(seen,row)
        stats = grayscale_measures(image,expected[key])
        pass = stats.overlap >= 0.75 && stats.fractional > 0 && stats.peak_tint_error <= 3
        failures += !pass
        println(report,join((row...,round(stats.overlap;digits=6),stats.fractional,stats.peak_tint_error,pass),'\t'))
    end
    for (;case,glyph) in samples
        check(case,glyph,:Vellum,expected[(case.id,case.density,case.hint)])
    end
    visit(check)
    all((case.id,case.density,case.hint,engine) in seen for (;case) in samples for engine in engines) &&
        length(seen) == length(samples)*(1+length(engines)) || error("incomplete fitted raster coverage")
    publish_report(report,output)
    text_evidence(splitext(output)[1]*".metadata.toml",(output,);configuration="fitted grayscale text at 1x and 2x",
        details=Dict("samples"=>length(seen),"engines"=>collect(string.((:Vellum,engines...))),"device"=>device))
    println("Measured ",length(seen)," fitted grayscale text samples")
    println("Wrote ",output)
    iszero(failures) || error("$failures fitted grayscale comparisons failed")
end

"""Copy a zero-based rectangular patch of premultiplied pixels between equally formatted images."""
function copy_raster_patch!(destination,dx,dy,source,sx,sy,w,h)
    for row in 0:h-1
        from = 4*((sy+row)*source.width+sx)+1
        to = 4*((dy+row)*destination.width+dx)+1
        copyto!(destination.data,to,source.data,from,4w)
    end
end

"""Read the pinned patch index and reject an atlas that does not match it."""
function read_raster_baselines(directory;stem="raster-baseline")
    bytes = read(joinpath(directory,stem*".png"))
    lines = readlines(joinpath(directory,stem*".tsv"))
    first(lines) == "# PNG SHA-256 "*bytes2hex(sha256(bytes)) || error("raster baseline atlas hash differs")
    entries = Dict{Tuple{String,Int,Symbol},Tuple{Symbol,NTuple{7,Int}}}()
    for line in lines[3:end]
        case,glyph,engine,mode,numbers... = split(line,'\t')
        key = (String(case),parse(Int,glyph),Symbol(engine))
        haskey(entries,key) && error("duplicate raster baseline for $key")
        entries[key] = (Symbol(mode),Tuple(parse.(Int,numbers)))
    end
    return decode_png(bytes),entries
end

"""Restore a sample at its original physical coordinates."""
function extract_raster(atlas,dimensions)
    width,height,x,y,w,h,start = dimensions
    0 <= x <= width && 0 <= y <= height && 0 <= w <= width-x && 0 <= h <= height-y &&
        0 <= start <= atlas.height && h <= atlas.height-start && w <= atlas.width ||
        error("raster baseline patch is outside its image")
    result = Image(width,height)
    w == 0 || copy_raster_patch!(result,x,y,atlas,0,start,w,h)
    return result
end

"""Measure peak color and alpha error and the largest alpha error across a 2×2 pixel cell."""
function raster_delta(actual,baseline)
    size(actual) == size(baseline) || error("unexpected raster extent")
    error_stats = raster_error(actual,baseline)
    alpha = reshape(abs.(Int16.(actual.data[4:4:end]) .- Int16.(baseline.data[4:4:end])),
        actual.width,actual.height)
    cell_alpha = error_stats.peak_alpha
    for y in 1:actual.height-1, x in 1:actual.width-1
        cell_alpha = max(cell_alpha,alpha[x,y]+alpha[x+1,y]+alpha[x,y+1]+alpha[x+1,y+1])
    end
    return (;error_stats.peak_alpha,cell_alpha,error_stats.peak_rgb)
end

raster_pass(delta,limits) = all(map(<=,values(delta),values(limits)))

"""Erase a half-open rectangle in physical coordinates."""
function erase_pixels!(image,x0,y0,x1,y1)
    for y in y0:y1-1, x in x0:x1-1
        image[y+1,x+1] = rgbx(0,0,0,0)
    end
    return image
end

"""Move an isolated accent one physical pixel to the right."""
function move_accent(image)
    all(row -> iszero(image[row,image.width].a),1:image.height) ||
        error("accent fixture touches the right edge")
    moved = Image(image.width,image.height)
    copy_raster_patch!(moved,1,0,image,0,0,image.width-1,image.height)
    return moved
end

"""Check four-connected ink between two sample points at half coverage."""
function connected_ink(image,start,stop)
    seen = falses(image.width,image.height)
    image[start[2]+1,start[1]+1].a >= 128 || return false
    queue = [start]
    seen[(start .+ 1)...] = true
    for (x,y) in queue
        (x,y) == stop && return true
        for (nx,ny) in ((x-1,y),(x+1,y),(x,y-1),(x,y+1))
            inside = 0 <= nx < image.width && 0 <= ny < image.height
            inside && !seen[nx+1,ny+1] && image[ny+1,nx+1].a >= 128 || continue
            seen[nx+1,ny+1] = true
            push!(queue,(nx,ny))
        end
    end
    return false
end

"""Apply the four targeted defects to actual rendered glyphs and their joins."""
function raster_fault(case,glyph,image)
    if case.id == "kerning" && glyph == 1
        # Remove the lower left limb of A.
        bounds = opaque_bounds(image)
        x,y,w,h = Int.((bounds.x,bounds.y,bounds.w,bounds.h))
        return "lost stroke" => erase_pixels!(copy(image),x,y+h÷2,x+w÷2,y+h)
    elseif case.id == "combining-marks" && glyph == 4
        # Clip the descender of q at the unrotated baseline.
        bounds = opaque_bounds(image)
        x,y,w,h = Int.((bounds.x,bounds.y,bounds.w,bounds.h))
        baseline_y = ceil(Int,case.origin[2])
        return "clipped descender" => erase_pixels!(copy(image),x,baseline_y,x+w,y+h)
    elseif case.id == "rotated-marks" && glyph == 2
        return "displaced accent" => move_accent(image)
    elseif case.id == "devanagari" && glyph == 0
        # Verify that the erased column cuts a continuous headline.
        start,stop = (49,53),(57,53)
        changed = erase_pixels!(copy(image),54,52,55,56)
        connected_ink(image,start,stop) && !connected_ink(changed,start,stop) ||
            error("the Devanagari fixture no longer exercises a broken join")
        return "broken join" => changed
    end
    return nothing
end


"""Keep the original extent and retain only the tight premultiplied ink patch."""
function raster_sample(case,glyph,engine,image)
    bounds = opaque_bounds(image)
    x,y,w,h = Int.((bounds.x,bounds.y,bounds.w,bounds.h))
    patch = iszero(w) ? nothing : Image(w,h)
    patch === nothing || copy_raster_patch!(patch,0,0,image,x,y,w,h)
    return (;id=case.id,glyph,engine,mode=raster_mode(case),
        extent=(image.width,image.height),bounds=(x,y,w,h),patch)
end

"""Write tight ink patches and a SHA-256-checked index to the chosen directory."""
function write_raster_baselines(directory,samples;stem="raster-baseline")
    atlas = Image(maximum(s.bounds[3] for s in samples),sum(s.bounds[4] for s in samples))
    rows = IOBuffer()
    println(rows,"case\tglyph\tengine\tmode\twidth\theight\tx\ty\tink_width\tink_height\tatlas_y")
    next_y = 0
    for sample in samples
        x,y,w,h = sample.bounds
        sample.patch === nothing || copy_raster_patch!(atlas,0,next_y,sample.patch,0,0,w,h)
        println(rows,join((sample.id,sample.glyph,sample.engine,sample.mode,sample.extent...,sample.bounds...,next_y),'\t'))
        next_y += h
    end
    bytes = encode_png(atlas)
    mkpath(directory)
    write(joinpath(directory,stem*".png"),bytes)
    open(joinpath(directory,stem*".tsv"),"w") do io
        println(io,"# PNG SHA-256 ",bytes2hex(sha256(bytes)))
        write(io,take!(rows))
    end
    println("Recorded ",length(samples)," raster baselines in ",directory)
end

"""
    record_device_rasters(visit, directory, stem)

Capture a device fixture atlas in the named output directory. `visit` receives
a callback for the case, glyph, engine and premultiplied image.
"""
function record_device_rasters(visit,directory,stem)
    samples = NamedTuple[]
    visit() do case,glyph,engine,image
        push!(samples,raster_sample(case,glyph,engine,image))
    end
    write_raster_baselines(directory,samples;stem)
end

"""Replace a completed report in one rename."""
function publish_report(buffer,file)
    mkpath(dirname(file))
    mktemp(dirname(file)) do temporary,io
        write(io,take!(buffer))
        close(io)
        Base.Filesystem.rename(temporary,file)
    end
end

"""
    check_raster_atlas(visit, output; fixtures, stem, configuration, device, renderer_limits)

Check each line and glyph against the corresponding renderer's frozen pixels.
Record the peak and local errors, and verify all four defect controls and the
one-level alpha control for every engine in the atlas.
"""
function check_raster_atlas(visit,output;fixtures=RASTER_FIXTURES,stem="raster-baseline",configuration,
                            device=Dict{String,String}(),renderer_limits=(;))
    atlas,entries = read_raster_baselines(fixtures;stem)
    engines = sort!(unique([key[3] for key in keys(entries)]))
    report = IOBuffer()
    println(report,"case\tglyph\tengine\tmode\tprobe\tpeak_alpha\tcell_alpha\tpeak_rgb",
        "\tmax_peak_alpha\tmax_cell_alpha\tmax_peak_rgb\tpassed")
    count = 0
    failures = 0
    defects = Set{Tuple{Symbol,String}}()
    visit() do case,glyph,engine,actual
        mode = raster_mode(case)
        budget = get(renderer_limits,engine,RASTER_LIMITS)[mode]
        key = (case.id,glyph,engine)
        haskey(entries,key) || error("missing raster baseline for $key")
        expected_mode,dimensions = pop!(entries,key)
        mode === expected_mode || error("raster mode changed for $key")
        baseline = extract_raster(atlas,dimensions)
        delta = raster_delta(actual,baseline)
        pass = raster_pass(delta,budget)
        println(report,join((key...,mode,"baseline",values(delta)...,values(budget)...,pass),'\t'))
        count += 1
        failures += !pass
        fault = raster_fault(case,glyph,actual)
        fault === nothing && return
        label,changed = fault
        push!(defects,(engine,label))
        delta = raster_delta(changed,baseline)
        rejected = !raster_pass(delta,budget)
        println(report,join((key...,mode,label,values(delta)...,values(budget)...,rejected),'\t'))
        failures += !rejected

        rounded = copy(actual)
        edge = findfirst(i -> 1 <= rounded.data[i] < 255,4:4:length(rounded.data))
        edge === nothing && error("missing fractional coverage in $key")
        rounded.data[4edge] += 0x01
        delta = raster_delta(rounded,baseline)
        accepted = raster_pass(delta,budget)
        println(report,join((key...,mode,"one alpha level",values(delta)...,values(budget)...,accepted),'\t'))
        failures += !accepted
    end
    isempty(entries) || error("stale raster baselines remain")
    length(defects) == 4length(engines) || error("raster fault case was skipped")
    publish_report(report,output)
    text_evidence(splitext(output)[1]*".metadata.toml",(output,);configuration,
        details=Dict("samples"=>count,"defect_probes"=>length(defects),"error_units"=>"RGBA8 levels","device"=>device,
            "engines"=>string.(engines),"baseline_sha256"=>bytes2hex(sha256(read(joinpath(fixtures,stem*".png")))),
            "baseline_index_sha256"=>bytes2hex(sha256(read(joinpath(fixtures,stem*".tsv"))))))
    println("Measured ",count," raster baselines and ",length(defects)," defect probes")
    println("Wrote ",output)
    iszero(failures) || error("$failures raster checks failed")
end

