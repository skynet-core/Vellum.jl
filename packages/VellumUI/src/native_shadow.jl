"""A reusable 2× rounded shadow atlas, matching egui's light window shadow."""
function native_shadow_atlas()
    # 64 logical pixels, including a 15-pixel feather around a 34-pixel
    # rounded rectangle. Nine-slice rendering stretches only its flat center.
    image = Vellum.Image(128,128)
    for y in 0:127, x in 0:127
        px,py = (x+0.5)/2,(y+0.5)/2
        dx,dy = abs(px-32)-11,abs(py-32)-11
        distance = hypot(max(dx,0),max(dy,0))+min(max(dx,dy),0)-6
        t = clamp(0.5-distance/15,0,1)
        coverage = t
        alpha = round(UInt8,25*coverage)
        image[x+1,y+1] = Vellum.rgbx(0,0,0,alpha)
    end
    return Vellum.ImageData(image)
end
const NATIVE_SHADOW_ATLAS = native_shadow_atlas()

"""Draw a cached nine-slice shadow; geometry is in logical window pixels."""
function native_window_shadow!(edit,ref,x,y,w,h,scale)
    radius = min(21*scale,(w+30*scale)/2,(h+30*scale)/2)
    left,top = x-5*scale,y+5*scale # offset (10,20) less the 15-pixel feather
    width,height = w+30*scale,h+30*scale
    xs = (left,left+radius,left+width-radius,left+width)
    ys = (top,top+radius,top+height-radius,top+height)
    source = (0.0,42.0,86.0,128.0)
    Vellum.with_state(edit;sampling=:linear) do shadow
        for j in 1:3, i in 1:3
            dw,dh = xs[i+1]-xs[i],ys[j+1]-ys[j]
            dw > 0 && dh > 0 || continue
            Vellum.draw_image!(shadow,ref,(xs[i],ys[j],dw,dh);
                source=(source[i],source[j],source[i+1]-source[i],source[j+1]-source[j]))
        end
    end
end
