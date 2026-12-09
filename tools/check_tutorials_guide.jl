using Test

"""Run the flagship Foundations tutorial and all 8 progressive curriculum scripts into isolated scratch directories."""
function check_tutorials_guide()
    root = dirname(@__DIR__)
    guide_dir = joinpath(root, "tutorials", "guide")
    scripts = sort(filter(p -> endswith(p, ".jl"), readdir(guide_dir; join=true)))
    @test length(scripts) == 8

    mktempdir() do scratch
        @testset "Vellum Foundations lesson + edit delta" begin
            orig_dir = mkpath(joinpath(scratch, "foundations_orig"))
            edit_dir = mkpath(joinpath(scratch, "foundations_edit"))
            src = read(joinpath(root, "tutorials", "vellum_foundations.jl"), String)
            runner = """
                app = include(ARGS[1])
                @assert length(app.frames) == 2
                """
            run(addenv(`$(Base.julia_cmd()) --startup-file=no --project=@vellum-examples -e $runner $(joinpath(root, "tutorials", "vellum_foundations.jl"))`,
                       "VELLUM_TUTORIAL_OUTPUT" => orig_dir, "VELLUM_TUTORIAL_RENDERER" => "compare"))
            edited_path = joinpath(scratch, "vellum_foundations_edited.jl")
            write(edited_path, replace(src, "beacon_height = 56" => "beacon_height = 104"))
            run(addenv(`$(Base.julia_cmd()) --startup-file=no --project=@vellum-examples -e $runner $edited_path`,
                       "VELLUM_TUTORIAL_OUTPUT" => edit_dir, "VELLUM_TUTORIAL_RENDERER" => "compare"))
            for ext in ("png", "svg", "pdf", "html", "wasm")
                p1 = joinpath(orig_dir, "vellum-foundations.$ext")
                p2 = joinpath(edit_dir, "vellum-foundations.$ext")
                @test isfile(p1) && filesize(p1) > 0
                @test isfile(p2) && filesize(p2) > 0
                @test read(p1) != read(p2)
            end
        end

        @testset "Curriculum scripts 01..08" begin
            out_dir = mkpath(joinpath(scratch, "guide_out"))
            expected = Dict(
                "01_pixels_colors_and_context.jl" => ("01_context.png", "01_context.qoi"),
                "02_retained_canvas_and_vectors.jl" => ("02_strict.svg", "02_strict.pdf", "02_blur_fallback.svg"),
                "03_typography_and_paragraphs.jl" => ("03_captured_text.png", "03_paragraph.png", "03_lcd_text.png"),
                "04_images_storage_tiles_and_codecs.jl" => ("04_sampling.png", "04_pyramid_zoom.png"),
                "05_multi_target_rendering_and_windows.jl" => ("05_cpu.png", "05_compare.html", "05_frame.vtrw"),
                "06_interactive_wasm_views_and_brushes.jl" => ("06_gallery_app.html", "06_gallery_app.wasm", "06_data_layer.png", "06_canvas_view.png", "06_brush.png"),
                "07_retained_ui_and_desktops.jl" => ("07_desktop.png", "07_desktop.html", "07_desktop.wasm", "07_studio.html", "07_table.html"),
                "08_3d_meshes_shaders_and_sync.jl" => ("08_crystal.glb", "08_crystal.stl", "08_scene3d_cpu.png"),
            )
            for script in scripts
                name = basename(script)
                @testset "$name" begin
                    run(`$(Base.julia_cmd()) --startup-file=no --project=@vellum-examples $script $out_dir`)
                    for file in expected[name]
                        p = joinpath(out_dir, file)
                        @test isfile(p) && filesize(p) > 0
                    end
                end
            end
        end

        @testset "Default ./tutorials/output routing" begin
            repo_out = joinpath(root, "tutorials", "output")
            empty_cwd = mkpath(joinpath(scratch, "isolated_cwd"))
            clean_env = copy(ENV)
            delete!(clean_env, "VELLUM_TUTORIAL_OUTPUT")
            run(Cmd(`$(Base.julia_cmd()) --startup-file=no --project=$root $(joinpath(root, "tutorials", "route.jl"))`;
                    dir=empty_cwd, env=clean_env))
            @test !isfile(joinpath(empty_cwd, "route.png"))
            @test isfile(joinpath(repo_out, "route.png")) && filesize(joinpath(repo_out, "route.png")) > 0
        end
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    @testset "Vellum.jl Tutorials & Curriculum" check_tutorials_guide()
end
