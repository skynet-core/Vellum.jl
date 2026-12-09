"""Captured glyph geometry remains visible after a clipped drawing."""
function check_sequential_clips(ws,dir)
    set_replay_viewport(ws,1;width=1024,height=700)
    font = FontData("Liberation Sans",read(joinpath(pkgdir(Vellum),"test","fixtures","LiberationSans-Regular.ttf")))
    frame = drawing(size=(112,88)) do edit
        rectangle!(edit,0,0,112,88;fill=Solid(1,1,1))
        with_state(edit) do clipped
            clip(clipped,rectangle_path(70,39,40,21))
            rectangle!(clipped,65,40,50,20;fill=Solid(0,0,0))
        end
        face = resource!(edit,:font,font)
        with_state(edit;font=face,font_size=18,fill=Solid(0,0,0)) do body
            Vellum.capture_text!(body,"Portable AV",(12,77))
        end
    end
    path = savehtml(joinpath(dir,"sequential-clips.html"),frame;target=:compare)
    navigate(ws,"file://"*path)
    @test timedwait(()->begin
        rows = evaluate(ws,gallery_state)
        length(rows)==3 && all(row->row[2]=="ready",rows)
    end,20)===:ok
    wait_replay_frame(ws)
    boxes = evaluate(ws,"Array.from(document.querySelectorAll('canvas'),c=>{const r=c.getBoundingClientRect();return {x:r.x,y:r.y,width:r.width,height:r.height}})")
    for box in boxes
        pixels = capture_replay_pixels(ws,(;x=box["x"],y=box["y"],width=box["width"],height=box["height"]))
        @test count(pixels[y,x].r<100 for y in 61:78, x in 12:105) > 90
    end
    set_replay_viewport(ws,1)
end
