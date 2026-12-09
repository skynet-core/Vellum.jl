"""
    paragraph_workshop(api, font_path, out)

Draw a wrapped, aligned mixed-direction paragraph and an ellipsized caption
through `api`. Save the PNG and return the layouts and rendered pixels.
"""
function paragraph_workshop(api,font_path,out)
    font = read_font(font_path)
    font.size = 16
    font.paints[1] = Paint(rgba(35,78,125,255))
    accent = copy(font)
    accent.paints[1] = Paint(rgba(179,53,63,255))
    accent.underline = true
    wrapped = api.layout_paragraph(api.new_paragraph(
        [new_span("Office אבג with ",font),new_span("style\nSecond line",accent)];
        width=106,height=89,lineHeight=20,hAlign=CenterAlign,vAlign=MiddleAlign))
    caption = api.layout_paragraph(api.new_paragraph("Office caption with more words",font;
        width=96,height=20,lineHeight=20,hAlign=RightAlign,overflow=EllipsisOverflow))

    image = new_image(144,136)
    fill!(image,rgba(245,246,251,255))
    context = Context(image)
    api.fill_paragraph!(context,wrapped,12,4)
    api.stroke_paragraph!(context,caption,12,102;strokeWidth=0.8)
    savepng(out,image)
    return (;wrapped,caption,image)
end

"""
    portable_text_workshop(font_path, out)

Render an ordinary portable text drawing with bidirectional text and an
explicit line break. Save the CPU raster as a PNG.
"""
function portable_text_workshop(font_path,out)
    frame = drawing(size=(144,64)) do edit
        face = resource!(edit,:font,FontData("Liberation Sans",read(font_path)))
        configure!(edit;font=face,font_size=16)
        draw_text!(edit,"Office אבג\nSecond line",(8,22))
    end
    savepng(out,frame)
    return frame
end

"""
    unshaped_text_workshop(api, font_path, out)

Draw the legacy unshaped arrangement with box wrapping and bottom-right
alignment. Return the arrangement for a geometry comparison.
"""
function unshaped_text_workshop(api,font_path,out)
    font = read_font(font_path)
    font.size = 16
    layout = api.typeset(font,"Office caption with more words";bounds=Vec2(106,90),
        hAlign=RightAlign,vAlign=BottomAlign)
    image = new_image(144,112)
    fill!(image,rgba(245,246,251,255))
    fillText(image,layout)
    savepng(out,image)
    return layout
end
