include("compare.jl")

"""Visit each line and isolated glyph using the reference runner's exact drawing inputs."""
function visit_rasters(callback)
    fonts = comparison_fonts()
    cpu = CPUBackend.Renderer()
    with_reference_faces(fonts) do faces
        for case in TEXT_CASES
            frame,glyphs = comparison_frame(case,fonts)
            callback(case,0,comparison_images(frame,case,glyphs,faces,cpu))
            for (i,(glyph,isolated)) in enumerate(zip(glyphs,isolated_frames(frame)))
                callback(case,i,comparison_images(isolated,case,[glyph],faces,cpu))
            end
        end
    end
end

"""Save the reference engines' tight glyph and line patches."""
function record_rasters(directory)
    samples = NamedTuple[]
    visit_rasters() do case,glyph,images
        for (engine,image) in pairs(images)
            push!(samples,raster_sample(case,glyph,engine,image))
        end
    end
    write_raster_baselines(directory,samples)
end

"""Check the pinned modes and prove that each reference gate rejects targeted defects."""
function check_rasters(output;fixtures=RASTER_FIXTURES)
    visitor = function (emit)
        visit_rasters() do case,glyph,images
            for (engine,image) in pairs(images)
                emit(case,glyph,engine,image)
            end
        end
    end
    check_raster_atlas(visitor,output;fixtures,configuration="unhinted raster regression")
end

if abspath(PROGRAM_FILE) == @__FILE__
    if !isempty(ARGS) && first(ARGS) == "--record"
        length(ARGS) == 2 || throw(ArgumentError("pass a destination directory to --record"))
        record_rasters(abspath(last(ARGS)))
    else
        output = isempty(ARGS) ? joinpath(pkgdir(Vellum),"reports","text-qualification","raster-gate.tsv") : abspath(only(ARGS))
        check_rasters(output)
    end
end
