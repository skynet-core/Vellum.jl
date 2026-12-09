"""Licensed Noto Color Emoji strikes for the emoji used by the egui demo."""
const UI_COLOR_EMOJI = Dict(
    "📋"=>"clipboard", "💻"=>"computer", "🌙"=>"moon", "☀️"=>"sun", "🔧"=>"wrench", "🗄️"=>"cabinet",
    "⬇️"=>"down_arrow", "🦋"=>"butterfly", "✨"=>"sparkles", "🕑"=>"clock", "🔺"=>"triangle", "🎨"=>"palette", "⌨️"=>"keyboard", "😀"=>"grinning", "✋"=>"hand", "🔤"=>"letters", "💭"=>"thought", "👌"=>"ok_hand", "🖊️"=>"pen", "📰"=>"newspaper", "❕"=>"exclamation", "🔍"=>"search", "📷"=>"camera", "↕️"=>"vertical_arrows", "↔️"=>"horizontal_arrows", "✏️"=>"pencil", "📄"=>"page", "💬"=>"speech", "🔲"=>"square", "〰️"=>"wave", "⃣"=>"keycap")
const UI_COLOR_EMOJI_STARTS = Set(first(key) for key in keys(UI_COLOR_EMOJI))
const UI_COLOR_EMOJI_IMAGES = Dict{String,Vellum.ImageData}()
const UI_COLOR_EMOJI_LOCK = ReentrantLock()

"""Register one image per canvas, rechecking references after a failed transaction."""
function color_emoji_ref!(edit,owner::PanelFont,name::String)
    refs = get!(owner.emoji_references,edit.canvas,Dict{String,Vellum.ResourceRef}())
    ref = get(refs,name,nothing)
    data = lock(UI_COLOR_EMOJI_LOCK) do
        get!(UI_COLOR_EMOJI_IMAGES,name) do
            Vellum.ImageData(Vellum.decode_png(read(joinpath(@__DIR__,"..","assets","color-emoji",name*".png"))))
        end
    end
    if isnothing(ref) || !any(record -> record.reference == ref && record.payload === data,edit.resources)
        ref = Vellum.resource!(edit,:image,data)
        refs[name] = ref
    end
    return ref
end

"""Use the same em-width slots for color emoji during editing and painting."""
function emoji_layout_text(text,owner::PanelFont)
    (isascii(text) || !any(c -> c in UI_COLOR_EMOJI_STARTS,text) || owner.source.data.bytes != UI_FONT_DATA.data.bytes) && return text
    return join(haskey(UI_COLOR_EMOJI,String(c)) ? "\u2003" : String(c) for c in graphemes(text))
end

field_layout(text,owner::PanelFont) = field_layout(text,panel_font!(owner);shaped_text=emoji_layout_text(text,owner))

function FieldEditor(text::String,owner::PanelFont)
    layout = field_layout(text,owner)
    stop = length(layout.edges)
    return FieldEditor(FieldMark(text,stop,stop),layout,FieldMark[],FieldMark[])
end

"""Capture supported emoji as retained color images alongside shaped text."""
function capture_ui_text!(edit,text,position,owner::PanelFont; size)
    (isascii(text) || !any(c -> c in UI_COLOR_EMOJI_STARTS,text)) && return Vellum._capture_text!(edit,text,position,owner;fallback_fonts=panel_fallbacks(edit,owner))
    owner.source.data.bytes == UI_FONT_DATA.data.bytes || return Vellum._capture_text!(edit,text,position,owner;fallback_fonts=panel_fallbacks(edit,owner))
    clusters = String.(collect(graphemes(text)))
    any(c -> haskey(UI_COLOR_EMOJI,c),clusters) || return Vellum._capture_text!(edit,text,position,owner;fallback_fonts=panel_fallbacks(edit,owner))
    normalized = join(haskey(UI_COLOR_EMOJI,c) ? "\u2003" : c for c in clusters)
    layout = field_layout(normalized,panel_font!(owner))
    scale = size/16
    x,y = position
    i = 1
    while i <= length(clusters)
        c = clusters[i]
        if haskey(UI_COLOR_EMOJI,c)
            left,right = minmax(layout.edges[i]...)
            width = max(0,(right-left)*scale)
            Vellum.draw_image!(edit,color_emoji_ref!(edit,owner,UI_COLOR_EMOJI[c]),(x+left*scale,y-size,width,size*1.12))
            i += 1
        else
            start = i
            while i <= length(clusters) && !haskey(UI_COLOR_EMOJI,clusters[i])
                i += 1
            end
            left = minimum(min(layout.edges[j]...) for j in start:i-1)
            Vellum._capture_text!(edit,join(clusters[start:i-1]),(x+left*scale,y),owner;fallback_fonts=panel_fallbacks(edit,owner))
        end
    end
    return nothing
end
