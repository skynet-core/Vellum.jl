import Documenter
using Vellum
import VellumBrushes, VellumGallery, VellumScene3D, VellumUI
include("tutorials.jl")
generate_tutorial(dirname(@__DIR__))

"""Modules whose authored API is included in the generated reference."""
const reference_modules = Module[Vellum,VellumBrushes,VellumGallery,VellumScene3D,VellumUI]
if Sys.islinux() || Sys.isfreebsd()
    const VellumGLXExt = Vellum.OpenGLBackend.glx_extension()
    push!(reference_modules,VellumGLXExt)
    const VellumVulkanExt = Vellum.VulkanBackend.queue_extension()
    push!(reference_modules,VellumVulkanExt)
end

"""
    reference_pages(source)

Write one reference page per documented Julia source file. Return the page list
for the navigation sidebar, in repository path order.
"""
function reference_pages(source)
    package = pkgdir(Vellum)
    files = Dict{String,Set{Module}}()
    for mod in Base.Docs.modules
        any(root -> first(Base.fullname(mod)) === nameof(root),reference_modules) || continue
        for multidoc in values(Base.Docs.meta(mod)), doc in values(multidoc.docs)
            path = relpath(string(doc.data[:path]), package)
            first(splitpath(path)) in ("src","ext","packages") || continue
            push!(get!(Set{Module}, files, path), mod)
        end
    end
    pages = Pair{String,String}[]
    for path in sort!(collect(keys(files)))
        label = startswith(path,"src/") ? path[5:end] : path
        page = "reference/" * first(splitext(label)) * ".md"
        mkpath(dirname(joinpath(source, page)))
        modules = sort!(string.(collect(files[path])))
        open(joinpath(source, page), "w") do io
            println(io, "# `", label, "`\n\n```@autodocs")
            println(io, "Modules = [", join(modules, ", "), "]")
            println(io, "Pages = [", repr(path), "]\n```")
        end
        push!(pages, label => page)
    end
    return pages
end

mktempdir() do scratch
    source = joinpath(scratch, "src")
    cp(joinpath(@__DIR__, "src"), source)
    cp(joinpath(pkgdir(Vellum), "tutorials", "assets"), joinpath(source, "models"))
    for name in ("LICENSE","NOTICE")
        cp(joinpath(pkgdir(Vellum),name),joinpath(source,name))
    end
    pages = reference_pages(source)
    guide_pages = [
        "Start Here" => "guide_00_start_here.md",
        "01 · Pixels, Colors & Context" => "guide_01_pixels_and_context.md",
        "02 · Retained Canvas & Vectors" => "guide_02_retained_canvas_and_vectors.md",
        "03 · Typography & Paragraphs" => "guide_03_typography_and_paragraphs.md",
        "04 · Images, Storage & Codecs" => "guide_04_images_storage_and_codecs.md",
        "05 · Multi-Target & Windows" => "guide_05_targets_and_windows.md",
        "06 · Wasm Galleries, Views & Brushes" => "guide_06_wasm_views_and_brushes.md",
        "07 · VellumUI & Desktops" => "guide_07_retained_ui_and_desktops.md",
        "08 · 3D, @scene_effect & AssetSync" => "guide_08_3d_meshes_shaders_and_sync.md",
    ]
    starter_tutorials = ["route.md", "vellum_foundations.md"]
    withenv("VELLUM_TUTORIAL_OUTPUT"=>"apps","VELLUM_TUTORIAL_HOST"=>"browser") do
        Documenter.makedocs(
        root=@__DIR__, source=source, sitename="Vellum.jl", modules=reference_modules,
        remotes=nothing,
        format=Documenter.HTML(prettyurls=false, edit_link=nothing, repolink=nothing),
        pages=["Home" => "index.md",
               "Complete Curriculum" => guide_pages,
               "Tutorials" => [starter_tutorials; [s*".md" for s in tutorial_names(pkgdir(Vellum)) if !(s in ("route","vellum_foundations"))]],
               "API reference" => pages],
        )
    end
end
