"""
    Vellum.capture_text!(edit, text, (x,y); language="", script=:auto, features=(), fallback_fonts=())

Shape text during the transaction and capture glyph positions in an isolated
retained group. Register a `FontData` resource, then set the edit's `font`,
`font_size` and `fill` before calling. Captured glyphs can be exported to
standalone HTML as well as rendered on the CPU. Font bytes must cover the text;
text shaping requires the HarfBuzz provider in the application environment.
For an empty string the node contains no glyphs and can be deferred.

By contrast `draw_text!` without glyphs defers shaping until rendering and is
useful when the destination has a shaping provider; standalone document export
requires captured glyphs. Origins are relative to the supplied position and
the source text and exact font revisions are retained.
"""
function capture_text!(edit::CanvasEdit,text::AbstractString,position::Tuple{Real,Real};
                       language::AbstractString="",script::Symbol=:auto,features=(),
                       fallback_fonts=())
    return _capture_text!(edit,text,position,nothing;language,script,features,fallback_fonts)
end

"""Capture glyphs using an optional owner-managed face cache. Runs remain local to each capture."""
function _capture_text!(edit::CanvasEdit,text::AbstractString,position::Tuple{Real,Real},face_cache;
                        language::AbstractString="",script::Symbol=:auto,features=(),
                        fallback_fonts=())
    active_edit(edit)
    content = String(text)
    isvalid(content) && ncodeunits(content) <= 1_000_000 ||
        throw(ArgumentError("Invalid/oversized captured source text"))
    state = edit.state
    isfinite(state.font_size) && 0 < state.font_size <= floatmax(Float32) ||
        throw(ArgumentError("Invalid captured font size"))
    refs = Tuple(fallback_fonts)
    validate_text_fonts(state.font,refs,edit.resources,edit.canvas)
    tags = text_features(Tuple(features))
    run = TextRun(content,map(logical,position),state,(),String(language),script,tags,refs)
    work = _TextPreparation(128*1024*1024)
    _withTextPreparation(work) do
        faces,keys,allrefs = _textFaces(run,edit.resources,edit.canvas,UInt64(0),face_cache)
        try
            layout,faces = _textLayout(run,faces,keys,UInt64(0),face_cache)
            segments = Tuple{ResourceRef,Vector{Tuple{UInt32,Float64,Float64,UInt32}}}[]
            count = 0
            _foreachTextGlyph(run,layout,faces,keys) do index,gid,x,y,byte
                count += 1
                count <= 1_000_000 || throw(ArgumentError("Captured glyph budget exceeded"))
                reference = allrefs[index]
                if isempty(segments) || last(segments)[1] != reference
                    _fontWork!(2048)
                    push!(segments,(reference,Tuple{UInt32,Float64,Float64,UInt32}[]))
                end
                push!(last(segments)[2],(UInt32(gid),x,y,byte))
            end
            if isempty(segments) # Empty tuples have deferred semantics in schema 1.
                return draw_text!(edit,content,run.position;language,script,features=tags,
                    fallback_fonts=refs)
            end
            # The model stages this child edit and publishes only after all children succeed.
            return with_group(edit;opacity=state.opacity,blend=state.blend) do child
                for (reference,glyphs) in segments
                    configure!(child;font=reference,opacity=1,blend=:source_over)
                    provenance = Tuple(r for r in allrefs if r != reference)
                    draw_text!(child,content,run.position;glyphs=Tuple(glyphs),language,
                        script,features=tags,fallback_fonts=provenance)
                end
            end
        finally
            isnothing(face_cache) && foreach(face -> _hbRetireFont!(face.opentype),faces)
        end
    end
end
