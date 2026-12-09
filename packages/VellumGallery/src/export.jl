"""
    _write_gallery_html(io, labels, sizes, targets, wasm; interaction=nothing)

Write the gallery's selector or control layout, then embed the renderer and
portable replay module.
"""
function _write_gallery_html(io,labels,sizes,targets,wasm;interaction=nothing)
    _write_browser_header(io)
    if isnothing(interaction)
        println(io,"<label>Scene <select></select></label>")
    else
        println(io,"<style>body{margin:0;padding:clamp(8px,3vw,24px);background:#edf2ee;font:1rem system-ui;color:#172d32}",
            "main{display:grid;gap:1rem;max-width:",first(sizes)[1]+2,"px;margin:auto}section{min-width:0;border:1px solid #d7dfd7;border-radius:16px;overflow:hidden}.drawing{position:relative;width:min(100%,",
            first(sizes)[1],"px)}.drawing canvas{width:100%!important;height:auto!important;display:block;touch-action:none}</style>")
    end
    print(io,"<script>const controls=",_browser_controls,";</script>")
    _write_browser_replay_html(io,labels,sizes,targets,wasm,_browser_gallery_host;
                               interaction,show_headings=isnothing(interaction) || length(targets)>1)
end

"""
    _gallery_scenes(source)

Check the consumer's scene list, then prepare each scene for portable replay.
"""
function _gallery_scenes(source::NamedTuple)
    1 <= length(source) <= 8 || throw(ArgumentError("a gallery must contain 1–8 scenes"))
    labels = collect(string.(keys(source)))
    all(l -> isvalid(l) && 0 < ncodeunits(l) <= 80 && all(!iscntrl,l),labels) ||
        throw(ArgumentError("invalid gallery label"))
    all(s -> s isa Union{Frame,Canvas}, source) || throw(ArgumentError("expected frames or canvases"))
    scenes = map(_browser_scene, values(source))
    return labels,scenes
end

"""
    _gallery_interaction(app)

Serialize browser control metadata. Convert one-based Julia action columns
to the replay module's zero-based indices.
"""
function _gallery_interaction(app::InteractiveDrawing)
    inputs = app.feedback ? [(hover=feedback_action(app.controls,i,:hover)-1,
        press=feedback_action(app.controls,i,:press)-1,focus=feedback_action(app.controls,i,:focus)-1) for i in eachindex(app.controls)] : []
    return (;title=app.title,controls=app.controls,values=[collect(row) for row in eachrow(app.values)],app.timers,
              feedback=inputs,idle=app.feedback ? feedback_action(app.controls,0,:idle)-1 : -1)
end
