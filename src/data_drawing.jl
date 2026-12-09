"""A scalar field or arithmetic expression evaluated for each row of a data-bound drawing layer."""
struct DrawingValue
    op::Symbol
    args::Tuple
end

"""A recording-time reference to the current data row or its enclosing model."""
struct DrawingFields
    scope::Symbol
end

Base.getproperty(row::DrawingFields,name::Symbol) = DrawingValue(getfield(row,:scope),(name,))
for op in (:+,:-,:*,:/,:min,:max)
    @eval begin
        Base.$op(a::DrawingValue,b::Real) = DrawingValue($(QuoteNode(op)),(a,b))
        Base.$op(a::Real,b::DrawingValue) = DrawingValue($(QuoteNode(op)),(a,b))
        Base.$op(a::DrawingValue,b::DrawingValue) = DrawingValue($(QuoteNode(op)),(a,b))
    end
end

"""A collection of ordered drawing commands repeated for each row in a named input collection."""
struct DrawingLayer
    source::Symbol
    commands::Vector{NamedTuple}
end

"""
    drawing_layer(callback, collection)

Record a component once. The callback receives a drawing target, a row and the whole model.
Use row or model fields, numeric constants, arithmetic, min and max for geometry.
The same commands run on each native target and compile into the browser's Wasm module.
"""
function drawing_layer(callback,source::Symbol)
    layer = DrawingLayer(source,NamedTuple[])
    callback(layer,DrawingFields(:row),DrawingFields(:model))
    return layer
end

"""Record a filled rectangle in a data layer. Use a packed sRGB color or a data field for its fill."""
function rectangle!(layer::DrawingLayer,x,y,width,height;fill)
    push!(layer.commands,(kind=:rect,args=(x,y,width,height,fill)))
    return nothing
end

"""Record a clipped rounded rectangle; `enabled` may be a data field."""
function draw_round!(layer::DrawingLayer,x,y,width,height,radius,color,cx,cy,cw,ch,enabled)
    push!(layer.commands,(kind=:roundrect,args=(x,y,width,height,radius,color,cx,cy,cw,ch,enabled)))
    return nothing
end

"""Record an optional runtime trapezoid batch attached to each live data row."""
function draw_runtime_mesh!(layer::DrawingLayer)
    push!(layer.commands,(kind=:runtime_mesh,args=()))
    return nothing
end

"""Record a runtime image reference, resolved by the live browser host."""
function draw_dynamic_image!(layer::DrawingLayer,id,x,y,width,height)
    push!(layer.commands,(kind=:dynamic_image,args=(id,x,y,width,height)))
    return nothing
end

"""Record a feathered rounded-rectangle shadow with an 8-bit black opacity."""
function draw_shadow!(layer::DrawingLayer,x,y,width,height,radius,blur,alpha)
    push!(layer.commands,(kind=:shadow,args=(x,y,width,height,radius,blur,alpha)))
    return nothing
end

"""Rasterize a linearly feathered rounded rectangle for the native data drawing path."""
function data_shadow(width,height,radius,blur,alpha)
    all(isfinite,(width,height,radius,blur,alpha)) && width > 0 && height > 0 && blur >= 0 &&
        radius >= 0 && 0 <= alpha <= 255 && width+blur <= 8192 && height+blur <= 8192 ||
        throw(ArgumentError("invalid shadow extent"))
    w,h = ceil(Int,width+blur),ceil(Int,height+blur)
    w*h <= 16_777_216 || throw(ArgumentError("invalid shadow extent"))
    data = zeros(UInt8,4*w*h)
    r = clamp(radius,0,min(width,height)/2)
    for y in 0:h-1, x in 0:w-1
        dx = abs(x+0.5-blur/2-width/2)-(width/2-r)
        dy = abs(y+0.5-blur/2-height/2)-(height/2-r)
        dist = hypot(max(dx,0),max(dy,0))+min(max(dx,dy),0)-r
        coverage = blur > 0 ? clamp(0.5-dist/blur,0,1) : (dist <= 0 ? 1.0 : 0.0)
        data[4*(y*w+x)+4] = round(UInt8,clamp(alpha,0,255)*coverage,RoundFromZero)
    end
    return Image(w,h,data)
end

"""
    draw_label!(layer, text, x, y; size=14, fill=0xffffff, max_width=nothing)

Draw baseline-aligned text using the view's font. A nonnegative `max_width` in
logical units clips the run between `x` and `x + max_width`. It may be a row
or model expression. A zero width hides the label.
"""
function draw_label!(layer::DrawingLayer,text,x,y;size=14,fill=0xffffff,max_width=nothing,font_variant=nothing)
    text isa AbstractString || (text isa DrawingValue && text.op in (:row,:model)) ||
        throw(ArgumentError("a label requires a string or text field"))
    if isnothing(font_variant)
        if max_width === nothing
            push!(layer.commands,(kind=:label,args=(text,x,y,size,fill)))
        else
            max_width isa DrawingValue || nonnegative(max_width)
            push!(layer.commands,(kind=:clipped_label,args=(text,x,y,size,fill,max_width)))
        end
    else
        isnothing(max_width) && throw(ArgumentError("font variants require a clipped label"))
        max_width isa DrawingValue || nonnegative(max_width)
        push!(layer.commands,(kind=:clipped_variant_label,args=(text,x,y,size,fill,max_width,font_variant)))
    end
    return nothing
end

"""
    DataDrawing(title, size, font, layers)

A reusable drawing of live tabular data. Each named collection supplies an ordered sequence
of rows. Numeric geometry and colors can also refer to scalar fields on the enclosing model.
Labels use the supplied font in each host. Pass a model to `drawing(view, model)` or export
the view with `savehtml` and send models to the browser host's `update` method.
"""
struct DataDrawing
    title::String
    size::NTuple{2,Int}
    font::FontData
    layers::Vector{DrawingLayer}
    alternate_font::Union{Nothing,FontData}
    function DataDrawing(title,size,font,layers;alternate_font=nothing)
        new(title,checked_dimensions(size...),font,collect(DrawingLayer,layers),alternate_font)
    end
end

"""Resolve a recorded coordinate against one data row and its model."""
function drawing_value(v,row,model)
    v isa DrawingValue || return v
    v.op === :row && return getproperty(row,only(v.args))
    v.op === :model && return getproperty(model,only(v.args))
    a,b = v.args
    return getfield(Base,v.op)(drawing_value(a,row,model),drawing_value(b,row,model))
end

"""Convert the drawing's packed 24-bit sRGB color to a native paint."""
function data_paint(value)
    n = UInt32(value)
    return Solid(((n>>16)&255)/255,((n>>8)&255)/255,(n&255)/255)
end

"""Materialize a live model as a normal immutable Vellum frame suitable for any supporting backend."""
function drawing(view::DataDrawing,model)
    drawing(;size=view.size) do edit
        font = resource!(edit,:font,view.font)
        alternate = isnothing(view.alternate_font) ? nothing : resource!(edit,:font,view.alternate_font)
        for layer in view.layers, row in getproperty(model,layer.source), cmd in layer.commands
            args = map(v -> drawing_value(v,row,model),cmd.args)
            if cmd.kind === :runtime_mesh
                hasproperty(row,:mesh) && !isnothing(row.mesh) && throw(ArgumentError("runtime mesh requires the live browser host"))
            elseif cmd.kind === :dynamic_image
                first(args) > 0 && throw(ArgumentError("runtime image references require the live browser host"))
            elseif cmd.kind === :roundrect
                x,y,w,h,radius,color,cx,cy,cw,ch,enabled = args
                if enabled != 0 && w > 0 && h > 0 && cw > 0 && ch > 0
                    with_state(edit;fill=data_paint(color)) do clipped
                        clip(clipped,rectangle_path(cx,cy,cw,ch))
                        if enabled == 1
                            rounded_rect!(clipped,x,y,w,h,radius;fill=data_paint(color))
                        elseif enabled == 4 || enabled == 5
                            if enabled == 4
                                line!(clipped,x+w,y,x,y+h;stroke=data_paint(color),width=radius)
                            else
                                line!(clipped,x,y,x+w,y+h;stroke=data_paint(color),width=radius)
                            end
                        else
                            points = enabled == 2 ? ((x,y),(x+w,y+h/2),(x,y+h)) : ((x,y),(x+w,y),(x+w/2,y+h))
                            path = PathData(((:move,points[1]...),(:line,points[2]...),(:line,points[3]...),(:close,)))
                            lower!(clipped,path)
                        end
                    end
                end
            elseif cmd.kind === :shadow
                x,y,w,h,radius,blur,alpha = args
                if w > 0 && h > 0 && alpha > 0
                    image = data_shadow(w,h,radius,blur,alpha)
                    ref = resource!(edit,image)
                    draw_image!(edit,ref,(x-blur/2,y-blur/2,Float64(image.width),Float64(image.height)))
                end
            elseif cmd.kind === :rect
                x,y,w,h,color = args
                w>0 && h>0 && rectangle!(edit,x,y,w,h;fill=data_paint(color))
            else
                text,x,y,px,color = args[1:5]
                selected = cmd.kind === :clipped_variant_label && last(args) != 0 && !isnothing(alternate) ? alternate : font
                isempty(text) && continue
                if cmd.kind in (:clipped_label,:clipped_variant_label)
                    width = nonnegative(args[6])
                    iszero(width) && continue
                    with_state(edit;font=selected,font_size=px,fill=data_paint(color)) do clipped
                        clip(clipped,rectangle_path(x,0,width,view.size[2]))
                        capture_text!(clipped,text,(x,y))
                    end
                else
                    configure!(edit;font=selected,font_size=px,fill=data_paint(color))
                    capture_text!(edit,text,(x,y))
                end
            end
        end
    end
end

"""Return a stable zero-based index in a module-local field or string table."""
function table_index!(table,value)
    index = findfirst(==(value),table)
    isnothing(index) || return index-1
    push!(table,value)
    return length(table)-1
end

"""Compile a geometry or paint operand to a Wasm numeric expression using a row or model field import."""
function data_expression(v,fields)
    v isa Real && isfinite(v) && return "(f64.const $(Float64(v)))"
    v isa DrawingValue || throw(ArgumentError("invalid drawing coordinate or color"))
    if v.op in (:row,:model)
        field = table_index!(fields,string(only(v.args)))
        scope = v.op===:row ? 0 : 1
        return "(call \$value (local.get \$layer) (local.get \$row) (i32.const $scope) (i32.const $field))"
    end
    names = (:+ => "add",:- => "sub",:* => "mul",:/ => "div",:min => "min",:max => "max")
    op = last(only(p for p in names if first(p)===v.op))
    return "(f64.$op $(data_expression(v.args[1],fields)) $(data_expression(v.args[2],fields)))"
end

"""Compile the complete data-driven draw loop with named imports for inputs, filled rectangles and labels."""
function data_program(view::DataDrawing)
    fields,strings = String[],String[]
    io = IOBuffer()
    print(io,raw"""(module
      (import "vellum" "count" (func $count (param i32) (result i32)))
      (import "vellum" "value" (func $value (param i32 i32 i32 i32) (result f64)))
      (import "vellum" "rect" (func $rect (param f64 f64 f64 f64 f64)))
      (import "vellum" "label" (func $label (param i32 i32 i32 i32 f64 f64 f64 f64)))
    """)
    if any(cmd.kind === :runtime_mesh for layer in view.layers for cmd in layer.commands)
        println(io,raw"""(import "vellum" "runtime_mesh" (func $runtime_mesh (param i32 i32)))""")
    end
    if any(cmd.kind === :roundrect for layer in view.layers for cmd in layer.commands)
        println(io,raw"""(import "vellum" "roundrect" (func $roundrect (param f64 f64 f64 f64 f64 f64 f64 f64 f64 f64 f64)))""")
    end
    if any(cmd.kind === :dynamic_image for layer in view.layers for cmd in layer.commands)
        println(io,raw"""(import "vellum" "dynamic_image" (func $dynamic_image (param f64 f64 f64 f64 f64)))""")
    end
    if any(cmd.kind === :shadow for layer in view.layers for cmd in layer.commands)
        println(io,raw"""(import "vellum" "shadow" (func $shadow (param f64 f64 f64 f64 f64 f64 f64)))""")
    end
    if any(cmd.kind === :clipped_variant_label for layer in view.layers for cmd in layer.commands)
        println(io,raw"""(import "vellum" "clipped_variant_label" (func $clipped_variant_label (param i32 i32 i32 i32 f64 f64 f64 f64 f64 f64)))""")
    end
    if any(cmd.kind === :clipped_label for layer in view.layers for cmd in layer.commands)
        println(io,raw"""(import "vellum" "clipped_label" (func $clipped_label (param i32 i32 i32 i32 f64 f64 f64 f64 f64)))""")
    end
    print(io,raw"""
      (func (export "render") (local $layer i32) (local $row i32) (local $n i32)
    """)
    for (i,layer) in pairs(view.layers)
        print(io,"(local.set \$layer (i32.const ",i-1,"))",raw"""
            (local.set $row (i32.const 0)) (local.set $n (call $count (local.get $layer)))
            (block $done (loop $next (br_if $done (i32.ge_u (local.get $row) (local.get $n)))
        """)
        for cmd in layer.commands
            args = cmd.args
            if cmd.kind === :runtime_mesh
                print(io,"(call \$runtime_mesh (local.get \$layer) (local.get \$row) ")
            elseif cmd.kind in (:rect,:shadow,:roundrect,:dynamic_image)
                print(io,"(call \$",cmd.kind," ")
            else
                t = first(args)
                scope = t isa AbstractString ? 2 : t.op===:row ? 0 : 1
                field = t isa AbstractString ? table_index!(strings,String(t)) : table_index!(fields,string(only(t.args)))
                print(io,"(call \$",cmd.kind," (local.get \$layer) (local.get \$row) (i32.const $scope) (i32.const $field) ")
                args = Base.tail(args)
            end
            println(io,join((data_expression(v,fields) for v in args)," "),")")
        end
        println(io,raw"(local.set $row (i32.add (local.get $row) (i32.const 1))) (br $next)))")
    end
    print(io,"))")
    bytes = _wat2wasm(String(take!(io)))
    return (;bytes,fields,strings,layers=string.([layer.source for layer in view.layers]))
end

const default_text_density = @browser ()->window.devicePixelRatio>0 ? window.devicePixelRatio : 1
const default_ui_sampling = @browser size->begin
        @var native = physicalDensity()
        @var twice = native*2
        return twice*Math.max(size[0],size[1])<=8192 && twice*twice*size[0]*size[1]<=8388608 ? twice : native
    end

"""Build the browser view from the same geometry program as the native drawing and retain display objects across updates."""
const data_viewer = @browser () -> begin
    @var cfg = JSON.parse(document.getElementById("view").textContent)
    @var status = document.querySelector("output")
    @var stage = document.querySelector("main")
    @var model = nothing
    @var pos = 0
    @var cache = []
    @var images = @new Map()
    @var nextImageId = 0
    @var shadowAtlas = @new Map()
    @var shadowUsed = @new Set()
    @var renderer = nothing
    @var wasm = nothing
    @var emit = nothing
    @var uiText = Boolean(cfg.config.uiText)
    @var physicalDensity = VELLUM_TEXT_DENSITY
    @var uiSampling = VELLUM_UI_SAMPLING
    @var chooseDensity = size->uiText ? uiSampling(size) : sampling(size)
    @var ratio = chooseDensity(cfg.size)
    @var textDensity = uiText ? physicalDensity() : ratio
    @var hex = color->"#"+Number(color).toString(16).padStart(6,"0")
    @var node = kind->begin
        @var entry = cache[pos]
        if !entry || entry.kind !== kind
            if entry && entry.run
                renderer.drop(entry.run.source)
            end
            if entry && (entry.kind==="roundrect" || entry.kind==="runtime-mesh") && entry.meshKey
                renderer.dropMesh(entry.mesh)
            end
            entry = d(kind=kind,mesh=renderer.unit,source=renderer.white,uv=renderer.identity,tint=[1,1,1,1])
            cache[pos] = entry
        end
        pos = pos+1
        return entry
    end
    @var value = (l,r,scope,f)->(scope===0 ? model[cfg.layers[l]][r] : model)[cfg.fields[f]]
    @var rect = (x,y,w,h,color)->begin
            if w>0 && h>0
                @var item = node("rect")
                item.m = [w,0,0,h,x,y]
                if item.color !== color
                    item.color = color
                    item.solid = hex(color)
                    item.tint = [Math.floor(color/65536)%256/255,Math.floor(color/256)%256/255,color%256/255,1]
                end
                emit(item)
            end
        end
    @var runtime_mesh = (l,r)->begin
        @var row = model[cfg.layers[l]][r]
        if row.mesh && row.mesh.length
            @var item = node("runtime-mesh")
            item.mesh=row.mesh
            item.dynamicMesh=true
            @var v = row.meshColor/255
            item.solid = hex(row.meshColor*65793)
            item.tint = [v,v,v,0]
            item.additive = true
            item.m = renderer.identity
            VELLUM_MESH_SUBMISSION(emit,item,renderer.unit)
        end
    end
    @var roundrect = (x,y,w,h,radius,color,cx,cy,cw,ch,enabled)->begin
        if enabled && w>0 && h>0 && cw>0 && ch>0
            @var item = node("roundrect")
            @var l = Math.max(0,cx-x)
            @var t = Math.max(0,cy-y)
            @var r = Math.min(w,cx+cw-x)
            @var b = Math.min(h,cy+ch-y)
            if !item.meshKey || item.w!==w || item.h!==h || item.radius!==radius || item.mode!==enabled || item.l!==l || item.t!==t || item.r!==r || item.b!==b || item.density!==ratio
                if item.meshKey
                    renderer.dropMesh(item.mesh)
                end
                item.w=w
                item.h=h
                item.radius=radius
                item.mode=enabled
                item.l=l
                item.t=t
                item.r=r
                item.b=b
                item.density=ratio
                item.mesh=renderer.roundMesh(w,h,radius,l,t,r,b,ratio,enabled)
                item.meshKey=true
            end
            if item.color!==color
                item.color=color
                item.solid=hex(color)
                item.tint=[Math.floor(color/65536)%256/255,Math.floor(color/256)%256/255,color%256/255,1]
            end
            item.m=[1,0,0,1,x,y]
            emit(item)
        end
    end
    @var shadow = (x,y,w,h,radius,blur,alpha)->begin
        if w>0 && h>0 && alpha>0
            @var radius0 = Math.max(0,Math.min(radius,w/2,h/2))
            @var key = JSON.stringify([radius0,blur,alpha,ratio])
            @var run = shadowAtlas.get(key)
            if !run
                @var small = 2*radius0+1/ratio
                run = renderer.shadow(small,small,radius0,blur,alpha,ratio)
                shadowAtlas.set(key,run)
            end
            shadowUsed.add(key)
            @var source=run.source
            @var edgeX=Math.floor((source.w-1)/2)
            @var edgeY=Math.floor((source.h-1)/2)
            @var outerW=w+blur
            @var outerH=h+blur
            @var dx=Math.min(edgeX/ratio,outerW/2)
            @var dy=Math.min(edgeY/ratio,outerH/2)
            @var xs=[x-blur/2,x-blur/2+dx,x-blur/2+outerW-dx]
            @var ys=[y-blur/2,y-blur/2+dy,y-blur/2+outerH-dy]
            @var widths=[dx,outerW-2*dx,dx]
            @var heights=[dy,outerH-2*dy,dy]
            @var ux=[0,edgeX/source.w,(source.w-edgeX)/source.w]
            @var uy=[0,edgeY/source.h,(source.h-edgeY)/source.h]
            @var uw=[edgeX/source.w,(source.w-2*edgeX)/source.w,edgeX/source.w]
            @var uh=[edgeY/source.h,(source.h-2*edgeY)/source.h,edgeY/source.h]
            @var j=0
            while j<3
                @var i=0
                while i<3
                    @var item=node("shadow-slice")
                    item.source=source
                    item.m=[widths[i],0,0,heights[j],xs[i],ys[j]]
                    item.uv=[uw[i],0,0,uh[j],ux[i],uy[j]]
                    emit(item)
                    i=i+1
                end
                j=j+1
            end
        end
    end
    @var label = (l,r,scope,f,x,y,size,color,width,variant)->begin
            @var text = scope===2 ? cfg.strings[f] : value(l,r,scope,f)
            if text.length && width!==0
                @var item = node("label")
                if item.text!==text || item.size!==size || item.color!==color || item.density!==textDensity || item.width!==width || item.variant!==variant
                    if item.run
                        renderer.drop(item.run.source)
                    end
                    item.text = text
                    item.size = size
                    item.color = color
                    item.density = textDensity
                    item.width = width
                    item.variant = variant
                    item.run = renderer.label(text,size,hex(color),textDensity,width,uiText,variant)
                    item.source = item.run.source
                end
                @var xx = x-item.run.left
                @var yy = y-item.run.top
                if uiText
                    xx = Math.round(xx*textDensity)/textDensity
                    yy = Math.round(yy*textDensity)/textDensity
                end
                item.m = [item.source.w/textDensity,0,0,item.source.h/textDensity,xx,yy]
                emit(item)
            end
        end
    @var dynamic_image = (id,x,y,w,h)->begin
        @var asset = images.get(id)
        if asset && w>0 && h>0
            @var item = node("image")
            @var source = asset.sources.get(renderer)
            if !source
                source = renderer.bitmap(asset.bitmap)
                asset.sources.set(renderer,source)
            end
            item.source = source
            item.m = [w,0,0,h,x,y]
            emit(item)
        end
    end
    @var imports = d(count=l->model[cfg.layers[l]].length,value=value,rect=rect,shadow=shadow,roundrect=roundrect,dynamic_image=dynamic_image,runtime_mesh=runtime_mesh,label=label,
        clipped_variant_label=(l,r,scope,f,x,y,size,color,width,variant)->begin
            if !Number.isFinite(width) || width<0
                throw(@new RangeError("label width must be nonnegative and finite"))
            end
            label(l,r,scope,f,x,y,size,color,width,variant)
        end,
        clipped_label=(l,r,scope,f,x,y,size,color,width)->begin
            if !Number.isFinite(width) || width<0
                throw(@new RangeError("label width must be nonnegative and finite"))
            end
            label(l,r,scope,f,x,y,size,color,width,0)
        end)
    @var update = next->begin
        model = next
        pos = 0
        shadowUsed = @new Set()
        renderer.render(visit->begin
            emit = visit
            wasm.render()
        end)
        if shadowAtlas.size>16
            shadowAtlas.forEach((run,key)->begin
                if shadowAtlas.size>16 && !shadowUsed.has(key)
                    shadowAtlas.delete(key)
                    renderer.drop(run.source)
                end
            end)
            shadowAtlas.forEach((run,key)->begin
                if shadowAtlas.size>16
                    shadowAtlas.delete(key)
                    renderer.drop(run.source)
                end
            end)
        end
        while cache.length>pos
            @var removed = cache.pop()
            if removed.run
                renderer.drop(removed.run.source)
            end
            if (removed.kind==="roundrect" || removed.kind==="runtime-mesh") && removed.meshKey
                renderer.dropMesh(removed.mesh)
            end
        end
        stage.dataset.state = "ready"
    end
    @var font = @new FontFace("VellumView","url(data:font/ttf;base64,"+cfg.font+")")
    @var iconFont = nothing
    if cfg.config.iconFont
        iconFont = @new FontFace("VellumIcons","url(data:font/ttf;base64,"+cfg.config.iconFont+")")
    end
    @var altFont = nothing
    if cfg.altFont
        altFont = @new FontFace("VellumMono","url(data:font/ttf;base64,"+cfg.altFont+")")
    end
    @var bytes = Uint8Array.from(atob(document.getElementById("module").textContent),c->c.charCodeAt(0))
    Promise.all([font.load(),openDevice(cfg.target,true).then(device->d(device=device)).catch(error->d(error=String(error))),WebAssembly.instantiate(bytes,d(vellum=imports)),iconFont ? iconFont.load() : Promise.resolve(nothing),altFont ? altFont.load() : Promise.resolve(nothing)]).then(results->begin
        document.fonts.add(results[0])
        if results[3]
            document.fonts.add(results[3])
        end
        if results[4]
            document.fonts.add(results[4])
        end
        wasm = results[2].instance.exports
        @var launch = initialRenderer->begin
        renderer = initialRenderer
        renderer.resize(cfg.size[0],cfg.size[1],ratio)
        stage.prepend(renderer.canvas)
        renderer.canvas.tabIndex = 0
        renderer.canvas.setAttribute("aria-label",cfg.title)
        status.textContent = ""
        @var resize = (w,h)->begin
            if !Number.isSafeInteger(w) || !Number.isSafeInteger(h) || w<=0 || h<=0
                throw(@new RangeError("logical canvas dimensions must be positive integers"))
            end
            @var density = chooseDensity([w,h])
            @var nextTextDensity = uiText ? physicalDensity() : density
            if cfg.size[0]===w && cfg.size[1]===h && ratio===density && textDensity===nextTextDensity
                return false
            end
            renderer.resize(w,h,density)
            cfg.size[0] = w
            cfg.size[1] = h
            ratio = density
            textDensity = nextTextDensity
            return true
        end
        @var densityChanged = nothing
        watchDensity(()->begin
            if densityChanged
                densityChanged()
            else
                resize(cfg.size[0],cfg.size[1])
                if model
                    update(model)
                end
            end
        end)
        @var host = d(canvas=renderer.canvas,stage=stage,update=update,resize=resize,config=cfg.config,size=cfg.size,
                 onDensityChange=callback->(densityChanged=callback))
        @var textObservers = []
        @var textProbe = document.createElement("div")
        textProbe.setAttribute("aria-hidden","true")
        textProbe.style.cssText = "position:fixed;visibility:hidden;pointer-events:none;width:1rem;height:1rem;left:0;top:0"
        document.body.append(textProbe)
        host.defaultTextSize = parseFloat(getComputedStyle(document.documentElement).fontSize) || 16
        host.onTextSizeChange = callback->textObservers.push(callback)
        @var textObserver = @new ResizeObserver(()->begin
            @var size = parseFloat(getComputedStyle(document.documentElement).fontSize) || 16
            if size!==host.defaultTextSize
                host.defaultTextSize = size
                textObservers.forEach(callback->callback(size))
            end
        end)
        textObserver.observe(textProbe)
        @var switchSequence = 0
        @var observers = []
        host.onRendererChange = callback->observers.push(callback)
        host.clearImages = ()->begin
            images.forEach(asset->begin
                asset.sources.forEach((source,owner)->owner.drop(source))
                asset.bitmap.close()
            end)
            images.clear()
        end
        host.registerImage = bitmap->begin
            host.clearImages()
            nextImageId = nextImageId+1
            images.set(nextImageId,d(bitmap=bitmap,sources=@new Map()))
            return nextImageId
        end
        host.captureScreenshot = done->begin
            if !model || !renderer.canvas.toBlob
                done(false)
                return
            end
            Promise.resolve().then(()->begin
                update(model)
                renderer.canvas.toBlob(blob->begin
                    if !blob
                        done(false)
                        return
                    end
                    @var url = URL.createObjectURL(blob)
                    @var link = document.createElement("a")
                    link.href = url
                    link.download = "vellum-desktop.png"
                    link.click()
                    setTimeout(()->URL.revokeObjectURL(url),1000)
                    done(true)
                end,"image/png")
            end).catch(error->done(false))
        end
        host.switchRenderer = target->begin
            switchSequence = switchSequence+1
            @var sequence = switchSequence
            if !["canvas","webgl2","webgpu"].includes(target)
                return Promise.resolve(d(ok=false,error="Unknown renderer"))
            end
            if target===cfg.target
                return Promise.resolve(d(ok=true,target=target))
            end
            return openDevice(target,true).then(candidate->begin
                if sequence!==switchSequence
                    candidate.dispose()
                    return d(ok=false,superseded=true)
                end
                @var previous = renderer
                @var priorCache = cache
                @var priorShadowAtlas = shadowAtlas
                switchGuard(()->begin
                    renderer = candidate
                    cache = []
                    shadowAtlas = @new Map()
                    candidate.resize(cfg.size[0],cfg.size[1],ratio)
                    if model
                        update(model)
                    end
                end,()->begin
                    renderer = previous
                    cache = priorCache
                    shadowAtlas = priorShadowAtlas
                    images.forEach(asset->asset.sources.delete(candidate))
                    candidate.dispose()
                end)
                @var oldCanvas = previous.canvas
                @var newCanvas = candidate.canvas
                newCanvas.style.cssText = oldCanvas.style.cssText
                newCanvas.className = oldCanvas.className
                newCanvas.tabIndex = oldCanvas.tabIndex
                if oldCanvas.hasAttribute("aria-label")
                    newCanvas.setAttribute("aria-label",oldCanvas.getAttribute("aria-label"))
                end
                if oldCanvas.hasAttribute("aria-hidden")
                    newCanvas.setAttribute("aria-hidden",oldCanvas.getAttribute("aria-hidden"))
                end
                @var hadFocus = document.activeElement===oldCanvas
                oldCanvas.replaceWith(newCanvas)
                host.canvas = newCanvas
                cfg.target = target
                cfg.config.renderer = target
                images.forEach(asset->asset.sources.delete(previous))
                previous.dispose()
                if hadFocus
                    newCanvas.focus(d(preventScroll=true))
                end
                observers.forEach(callback->callback(target))
                return d(ok=true,target=target)
            end).catch(err->d(ok=false,error=String(err)))
        end
        if cfg.rendererToolbar
            @var toolbar = document.createElement("div")
            toolbar.className = cfg.config.demoDesktop ? "vellum-renderer-toolbar vellum-demo" : "vellum-renderer-toolbar"
            @var label = document.createElement("label")
            label.textContent = "Renderer "
            @var select = document.createElement("select")
            select.setAttribute("aria-label","Renderer")
            ;["canvas","webgl2","webgpu"].forEach(target->begin
                @var option = document.createElement("option")
                option.value = target
                option.textContent = target==="canvas" ? "Canvas 2D" : target==="webgl2" ? "WebGL2" : "WebGPU"
                select.append(option)
            end)
            select.value = cfg.target
            @var message = document.createElement("span")
            message.setAttribute("role","status")
            label.append(select)
            toolbar.append(label,message)
            stage.before(toolbar)
            @var style = document.createElement("style")
            style.textContent = ".vellum-renderer-toolbar{height:34px;box-sizing:border-box;padding:5px 8px;background:#e6e6e6;color:#222;font:14px system-ui}.vellum-renderer-toolbar+main{height:calc(100dvh - 34px)!important}@media(min-width:840px){.vellum-renderer-toolbar.vellum-demo{display:none}.vellum-renderer-toolbar.vellum-demo+main{height:100dvh!important}}"
            document.head.append(style)
            host.onRendererChange(target->begin
                select.value = target
                message.textContent = ""
            end)
            select.addEventListener("change",()->begin
                @var requested = select.value
                message.textContent = "Switching renderer…"
                host.switchRenderer(requested).then(result->begin
                    if !result.superseded
                        select.value = cfg.target
                        message.textContent = result.ok ? "" : result.error
                    end
                end)
            end)
        end
        driver(host)
        end
        if results[1].device
            launch(results[1].device)
        elseif cfg.config.rendererSwitch
            stage.dataset.state = "error"
            status.textContent = "Renderer unavailable: "+results[1].error
            @var recovery = document.createElement("div")
            recovery.className = "vellum-renderer-recovery"
            @var label = document.createElement("label")
            label.textContent = "Choose a renderer to retry: "
            @var select = document.createElement("select")
            select.setAttribute("aria-label","Renderer retry")
            ;["canvas","webgl2","webgpu"].forEach(target->begin
                @var option = document.createElement("option")
                option.value = target
                option.textContent = target==="canvas" ? "Canvas 2D" : target==="webgl2" ? "WebGL2" : "WebGPU"
                select.append(option)
            end)
            @var button = document.createElement("button")
            button.type = "button"
            button.textContent = "Start renderer"
            @var message = document.createElement("span")
            message.setAttribute("role","status")
            message.textContent = status.textContent
            label.append(select)
            recovery.append(label,button,message)
            stage.before(recovery)
            @var sequence = 0
            button.addEventListener("click",()->begin
                sequence = sequence+1
                @var request = sequence
                @var target = select.value
                message.textContent = "Starting renderer…"
                openDevice(target,true).then(candidate->begin
                    if request!==sequence
                        candidate.dispose()
                        return
                    end
                    @var priorTarget = cfg.target
                    @var priorConfigRenderer = cfg.config.renderer
                    switchGuard(()->begin
                        cfg.target = target
                        cfg.config.renderer = target
                        launch(candidate)
                    end,()->begin
                        cfg.target = priorTarget
                        cfg.config.renderer = priorConfigRenderer
                        candidate.canvas.remove()
                        candidate.dispose()
                        stage.dataset.state = "error"
                    end)
                    recovery.remove()
                end).catch(error->begin
                    if request===sequence
                        message.textContent = "Renderer unavailable: "+String(error)
                    end
                end)
            end)
        else
            throw(@new Error(results[1].error))
        end
    end).catch(err->begin
        stage.dataset.state = "error"
        status.textContent = String(err)
    end)
end

"""
    savehtml(path, view::DataDrawing; driver, config=(;), target=:webgl2, module_path=nothing)

Export a standalone live view. Supply a trusted Julia-authored browser binding as the driver.
Its host has `canvas`, `stage`, `size`, `config`, `resize(width,height)` and `update(model)`.
Resizing updates logical and backing dimensions. Call update once with fresh data after
resizing and applying pending inputs. A host that schedules its own presentations can
register `onDensityChange(callback)` and call `resize` at its next visible frame.
Other hosts redraw automatically when display density changes. Network access is chosen by the driver.
"""
function savehtml(path::AbstractString,view::DataDrawing;driver,config=(;),target=:webgl2,module_path=nothing,program_bindings=nothing)
    target in (:webgl2,:webgpu,:canvas) || throw(ArgumentError("unsupported live browser target"))
    module_path!==nothing && abspath(path)==abspath(module_path) && throw(ArgumentError("expected distinct HTML and Wasm paths"))
    program = data_program(view)
    # The demo includes its renderer switcher in the painted UI. Preserve the
    # device capability flag for fallback if the initial device cannot start.
    rendererToolbar = hasproperty(config,:rendererSwitch) && config.rendererSwitch &&
                      !(hasproperty(config,:demoDesktop) && config.demoDesktop)
    payload = (;view.size,view.title,target,program.fields,program.strings,program.layers,config,rendererToolbar,
               font=base64encode(codeunits(view.font.data.bytes)),
               altFont=isnothing(view.alternate_font) ? nothing : base64encode(codeunits(view.alternate_font.data.bytes)))
    mktemp(dirname(abspath(path))) do temp,io
        print(io,"<!doctype html><html lang=en><meta charset=utf-8><meta name=viewport content='width=device-width,initial-scale=1'><style>",
              "body{margin:0;padding:clamp(4px,2vw,20px);background:#10141d;color:#dae4ef;font:14px system-ui}main{position:relative;max-width:",
              view.size[1],"px;margin:auto}canvas{display:block;width:100%!important;height:auto!important;touch-action:none;cursor:crosshair}</style><main><output aria-live=polite>Loading…</output></main>",
              "<script type=application/json id=view>",replace(JSON.json(payload),"<"=>"\\u003c"),"</script><script type=application/wasm id=module>",
              base64encode(program.bytes),"</script>")
        mesh_submission = "emit(item)"
        if !isnothing(program_bindings)
            # The linker supplies the complete Embind runtime and its Julia Wasm payload.
            print(io,"<script>",read(program_bindings.script,String),"</script>")
            if !isnothing(program_bindings.mesh)
                mesh_submission = program_bindings.mesh * "(emit,item,renderer.unit)"
            end
        end
        has_sampling = !isnothing(program_bindings) && hasproperty(program_bindings,:sampling)
        viewer = replace(data_viewer,"VELLUM_MESH_SUBMISSION(emit,item,renderer.unit)"=>mesh_submission,
                         "VELLUM_TEXT_DENSITY"=>(has_sampling ? program_bindings.text_density : default_text_density),
                         "VELLUM_UI_SAMPLING"=>(has_sampling ? program_bindings.sampling : default_ui_sampling))
        _write_browser_devices(io,hasproperty(config,:rendererSwitch) && config.rendererSwitch ? (:canvas,:webgl2,:webgpu) : (target,))
        print(io,"<script>document.title=JSON.parse(document.getElementById('view').textContent).title;const switchGuard=(run,rollback)=>{try{run()}catch(error){rollback();throw error}};const sampling=",_browser_sampling,
              ",watchDensity=",_browser_watch_density,",driver=",driver,";",viewer,"();</script></html>")
        close(io)
        Base.Filesystem.rename(temp,abspath(path))
    end
    isnothing(module_path) || write(module_path,program.bytes)
    return String(path)
end
