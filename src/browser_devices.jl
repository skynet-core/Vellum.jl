"""Direct WebGL2 device. Instance attributes contain Vellum trapezoids in Wasm vertex order."""
const _browser_gl_device = @browser (canvas,batching) -> begin
    @var gl = canvas.getContext("webgl2",d(antialias=true,alpha=true,premultipliedAlpha=true))
    if !gl
        throw(@new Error("WebGL2 is unavailable"))
    end
    @var program = gl.createProgram()
    @var shader = (kind,source) -> begin
        @var handle = gl.createShader(kind)
        gl.shaderSource(handle,source)
        gl.compileShader(handle)
        if !gl.getShaderParameter(handle,gl.COMPILE_STATUS)
            throw(@new Error(gl.getShaderInfoLog(handle)))
        end
        gl.attachShader(program,handle)
        gl.deleteShader(handle)
    end
    shader(gl.VERTEX_SHADER,batching ? """#version 300 es
        layout(location=0) in vec4 edges;
        layout(location=1) in vec2 ys;
        layout(location=2) in vec4 a;
        layout(location=3) in vec4 b;
        layout(location=4) in vec4 c;
        layout(location=5) in vec4 d;
        layout(location=6) in vec4 tint;
        out vec2 uv;
        flat out vec4 color;
        void main() {
            int i=gl_VertexID;
            bool right=i==1 || i==4 || i==5, bottom=i==2 || i==3 || i==5;
            vec2 p=vec2(bottom ? (right?edges.w:edges.z) : (right?edges.y:edges.x),bottom?ys.y:ys.x);
            vec2 xy=mat2(a.xy,a.zw)*p+b.xy;
            gl_Position=vec4(xy/b.zw*vec2(2.,-2.)+vec2(-1.,1.),0.,1.);
            uv=mat2(c.xy,c.zw)*p+d.xy;
            if (d.z>0.5) uv.y=1.-uv.y;
            color=tint;
        }""" : """#version 300 es
        layout(location=0) in vec4 edges;
        layout(location=1) in vec2 ys;
        uniform vec4 u[5];
        out vec2 uv;
        void main() {
            int i=gl_VertexID;
            bool right=i==1 || i==4 || i==5, bottom=i==2 || i==3 || i==5;
            vec2 p=vec2(bottom ? (right?edges.w:edges.z) : (right?edges.y:edges.x),bottom?ys.y:ys.x);
            vec2 xy=mat2(u[0].xy,u[0].zw)*p+u[1].xy;
            gl_Position=vec4(xy/u[1].zw*vec2(2.,-2.)+vec2(-1.,1.),0.,1.);
            uv=mat2(u[2].xy,u[2].zw)*p+u[3].xy;
            if (u[3].z>0.5) uv.y=1.-uv.y;
        }""")
    shader(gl.FRAGMENT_SHADER,batching ? """#version 300 es
        precision highp float;
        uniform sampler2D paint;
        in vec2 uv;
        flat in vec4 color;
        out vec4 fragment;
        void main() { fragment=texture(paint,uv)*color; }""" : """#version 300 es
        precision highp float;
        uniform sampler2D paint;
        uniform vec4 u[5];
        in vec2 uv;
        out vec4 fragment;
        void main() { fragment=texture(paint,uv)*u[4]; }""")
    gl.linkProgram(program)
    if !gl.getProgramParameter(program,gl.LINK_STATUS)
        throw(@new Error(gl.getProgramInfoLog(program)))
    end
    gl.useProgram(program)
    @var uniform = batching ? nothing : gl.getUniformLocation(program,"u[0]")
    @var meshes = @new WeakMap()
    @var textures = @new WeakMap()
    @var buffer = gl.createBuffer()
    @var dynamicBuffer = gl.createBuffer()
    @var dynamicCapacity = 0
    # Bound transient storage even for a single unusually large mesh.
    @var instances = @new Float32Array(26*4096)
    @var count = 0
    @var pending = nothing
    gl.bindBuffer(gl.ARRAY_BUFFER,buffer)
    gl.enableVertexAttribArray(0)
    gl.enableVertexAttribArray(1)
    gl.vertexAttribPointer(0,4,gl.FLOAT,false,104,0)
    gl.vertexAttribPointer(1,2,gl.FLOAT,false,104,16)
    gl.vertexAttribDivisor(0,1)
    gl.vertexAttribDivisor(1,1)
    @var attribute = 0
    while attribute<5
        gl.enableVertexAttribArray(attribute+2)
        gl.vertexAttribPointer(attribute+2,4,gl.FLOAT,false,104,24+attribute*16)
        gl.vertexAttribDivisor(attribute+2,1)
        attribute = attribute+1
    end
    gl.enable(gl.BLEND)
    gl.blendFunc(gl.ONE,gl.ONE_MINUS_SRC_ALPHA)
    @var texture = (w,h,bytes,smooth) -> begin
        @var tex = gl.createTexture()
        gl.bindTexture(gl.TEXTURE_2D,tex)
        gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA8,w,h,0,gl.RGBA,gl.UNSIGNED_BYTE,bytes)
        @var filter = smooth ? gl.LINEAR : gl.NEAREST
        gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MIN_FILTER,filter)
        gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MAG_FILTER,filter)
        gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_WRAP_S,gl.CLAMP_TO_EDGE)
        gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_WRAP_T,gl.CLAMP_TO_EDGE)
        return tex
    end
    @var layer = () -> begin
        @var w = canvas.width
        @var h = canvas.height
        @var tex = texture(w,h,nothing,true)
        @var resolve = gl.createFramebuffer()
        gl.bindFramebuffer(gl.FRAMEBUFFER,resolve)
        gl.framebufferTexture2D(gl.FRAMEBUFFER,gl.COLOR_ATTACHMENT0,gl.TEXTURE_2D,tex,0)
        @var samples = Math.min(4,gl.getParameter(gl.MAX_SAMPLES))
        @var ms = gl.createRenderbuffer()
        gl.bindRenderbuffer(gl.RENDERBUFFER,ms)
        gl.renderbufferStorageMultisample(gl.RENDERBUFFER,samples,gl.RGBA8,w,h)
        @var fb = gl.createFramebuffer()
        gl.bindFramebuffer(gl.FRAMEBUFFER,fb)
        gl.framebufferRenderbuffer(gl.FRAMEBUFFER,gl.COLOR_ATTACHMENT0,gl.RENDERBUFFER,ms)
        if gl.checkFramebufferStatus(gl.FRAMEBUFFER)!==gl.FRAMEBUFFER_COMPLETE
            throw(@new Error("WebGL2 could not allocate a compositing layer"))
        end
        return d(tex=tex,fb=fb,resolve=resolve,ms=ms)
    end
    @var flush = () -> begin
        if !count
            return
        end
        gl.bindBuffer(gl.ARRAY_BUFFER,buffer)
        gl.bufferData(gl.ARRAY_BUFFER,instances.subarray(0,count*26),gl.DYNAMIC_DRAW)
        gl.bindTexture(gl.TEXTURE_2D,pending)
        gl.drawArraysInstanced(gl.TRIANGLES,0,6,count)
        count = 0
        pending = nothing
    end
    @var beginPass = (target,clear) -> begin
        flush()
        gl.bindFramebuffer(gl.FRAMEBUFFER,target ? target.fb : nothing)
        gl.viewport(0,0,canvas.width,canvas.height)
        if clear
            gl.clearColor(0,0,0,0)
            gl.clear(gl.COLOR_BUFFER_BIT)
        end
    end
    @var endPass = target -> begin
        flush()
        if target
            gl.bindFramebuffer(gl.READ_FRAMEBUFFER,target.fb)
            gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER,target.resolve)
            gl.blitFramebuffer(0,0,canvas.width,canvas.height,0,0,canvas.width,canvas.height,gl.COLOR_BUFFER_BIT,gl.NEAREST)
        end
    end
    @var draw = (node,source,params) -> begin
        @var mesh = node.mesh
        @var tex = source.tex || textures.get(source)
        if !tex
            flush()
            tex = texture(source.w,source.h,source.pixels,source.smooth)
            textures.set(source,tex)
        end
        if batching && node.dynamicMesh
            flush()
            gl.bindBuffer(gl.ARRAY_BUFFER,dynamicBuffer)
            if mesh.byteLength>dynamicCapacity
                dynamicCapacity = Math.max(256,Math.pow(2,Math.ceil(Math.log2(mesh.byteLength))))
                gl.bufferData(gl.ARRAY_BUFFER,dynamicCapacity,gl.DYNAMIC_DRAW)
            end
            gl.bufferSubData(gl.ARRAY_BUFFER,0,mesh)
            gl.vertexAttribPointer(0,4,gl.FLOAT,false,24,0)
            gl.vertexAttribPointer(1,2,gl.FLOAT,false,24,16)
            params[14] = source.fb ? 1 : 0
            @var a = 0
            while a<5
                gl.disableVertexAttribArray(a+2)
                gl.vertexAttrib4f(a+2,params[a*4],params[a*4+1],params[a*4+2],params[a*4+3])
                a = a+1
            end
            gl.bindTexture(gl.TEXTURE_2D,tex)
            gl.drawArraysInstanced(gl.TRIANGLES,0,6,mesh.length/6)
            gl.bindBuffer(gl.ARRAY_BUFFER,buffer)
            gl.vertexAttribPointer(0,4,gl.FLOAT,false,104,0)
            gl.vertexAttribPointer(1,2,gl.FLOAT,false,104,16)
            a = 0
            while a<5
                gl.enableVertexAttribArray(a+2)
                gl.vertexAttribPointer(a+2,4,gl.FLOAT,false,104,24+a*16)
                a = a+1
            end
            return
        end
        if !batching
            @var cached = meshes.get(mesh)
            if !cached
                cached = gl.createBuffer()
                gl.bindBuffer(gl.ARRAY_BUFFER,cached)
                gl.bufferData(gl.ARRAY_BUFFER,mesh,gl.STATIC_DRAW)
                meshes.set(mesh,cached)
            else
                gl.bindBuffer(gl.ARRAY_BUFFER,cached)
            end
            gl.vertexAttribPointer(0,4,gl.FLOAT,false,24,0)
            gl.vertexAttribPointer(1,2,gl.FLOAT,false,24,16)
            params[14] = source.fb ? 1 : 0
            gl.bindTexture(gl.TEXTURE_2D,tex)
            gl.uniform4fv(uniform,params)
            gl.drawArraysInstanced(gl.TRIANGLES,0,6,mesh.length/6)
            return
        end
        if pending && pending!==tex
            flush()
        end
        pending = tex
        params[14] = source.fb ? 1 : 0
        @var i = 0
        while i<mesh.length
            if count===4096
                flush()
                pending = tex
            end
            @var offset = count*26
            instances[offset] = mesh[i]
            instances[offset+1] = mesh[i+1]
            instances[offset+2] = mesh[i+2]
            instances[offset+3] = mesh[i+3]
            instances[offset+4] = mesh[i+4]
            instances[offset+5] = mesh[i+5]
            instances.set(params,offset+6)
            count = count+1
            i = i+6
        end
    end
    @var freeLayer = item -> begin
        gl.deleteTexture(item.tex)
        gl.deleteFramebuffer(item.fb)
        gl.deleteFramebuffer(item.resolve)
        gl.deleteRenderbuffer(item.ms)
    end
    @var drop = src -> begin
        if pending && pending===(textures.get(src) || nothing)
            flush()
        end
        gl.deleteTexture(textures.get(src) || nothing)
        textures.delete(src)
    end
    @var dropMesh = mesh->begin
        @var buffer = meshes.get(mesh)
        if buffer
            gl.deleteBuffer(buffer)
            meshes.delete(mesh)
        end
    end
    return d(layer=layer,beginPass=beginPass,endPass=endPass,draw=draw,freeLayer=freeLayer,drop=drop,dropMesh=dropMesh,finish=()->begin flush(); gl.flush() end,dispose=()->begin
        gl.deleteBuffer(buffer)
        gl.deleteBuffer(dynamicBuffer)
        gl.deleteProgram(program)
        @var extension = gl.getExtension("WEBGL_lose_context")
        if extension
            extension.loseContext()
        end
    end)
end

"""Bind Vellum's Wasm meshes directly to WebGPU render passes and a premultiplied texture pipeline."""
const _browser_gpu_device = @browser (canvas,device) -> begin
    @var ctx = canvas.getContext("webgpu")
    @var format = navigator.gpu.getPreferredCanvasFormat()
    ctx.configure(d(device=device,format=format,alphaMode="premultiplied"))
    @var shader = device.createShaderModule(d(code="""
        struct Params { a:vec4f, b:vec4f, c:vec4f, d:vec4f, tint:vec4f }
        @group(0) @binding(0) var<uniform> u:Params;
        @group(0) @binding(1) var tex:texture_2d<f32>;
        @group(0) @binding(2) var smp:sampler;
        struct Vertex { @builtin(position) position:vec4f, @location(0) uv:vec2f }
        @vertex fn vertex(@builtin(vertex_index) i:u32,@location(0) e:vec4f,@location(1) ys:vec2f)->Vertex {
            let right=i==1u || i==4u || i==5u;
            let bottom=i==2u || i==3u || i==5u;
            let p=vec2f(select(select(e.x,e.y,right),select(e.z,e.w,right),bottom),select(ys.x,ys.y,bottom));
            let xy=mat2x2f(u.a.xy,u.a.zw)*p+u.b.xy;
            let uv=mat2x2f(u.c.xy,u.c.zw)*p+u.d.xy;
            return Vertex(vec4f(xy/u.b.zw*vec2f(2,-2)+vec2f(-1,1),0,1),uv);
        }
        @fragment fn fragment(in:Vertex)->@location(0) vec4f {return textureSample(tex,smp,in.uv)*u.tint;}
        """))
    @var blend = d(srcFactor="one",dstFactor="one-minus-src-alpha",operation="add")
    @var pipeline = device.createRenderPipeline(d(layout="auto",
        vertex=d(var"module"=shader,entryPoint="vertex",buffers=[d(arrayStride=24,stepMode="instance",
            attributes=[d(shaderLocation=0,offset=0,format="float32x4"),d(shaderLocation=1,offset=16,format="float32x2")])]),
        fragment=d(var"module"=shader,entryPoint="fragment",targets=[d(format=format,blend=d(color=blend,alpha=blend))]),
        primitive=d(topology="triangle-list"),multisample=d(count=4)))
    @var layout = pipeline.getBindGroupLayout(0)
    @var linear = device.createSampler(d(magFilter="linear",minFilter="linear"))
    @var nearest = device.createSampler(d())
    @var meshes = @new WeakMap()
    @var textures = @new WeakMap()
    @var slots = []
    @var dynamicMeshes = []
    @var dynamicIndex = 0
    @var index = 0
    @var encoder = nothing
    @var pass = nothing
    @var main = nothing
    @var makeMS = () -> device.createTexture(d(size=[canvas.width,canvas.height],format=format,sampleCount=4,usage=GPUTextureUsage.RENDER_ATTACHMENT))
    @var layer = () -> begin
        @var tex = device.createTexture(d(size=[canvas.width,canvas.height],format=format,usage=GPUTextureUsage.RENDER_ATTACHMENT+GPUTextureUsage.TEXTURE_BINDING))
        return d(tex=tex,view=tex.createView(),ms=makeMS(),smooth=true)
    end
    @var beginPass = (target,clear) -> begin
        if !encoder
            encoder = device.createCommandEncoder()
            index = 0
            dynamicIndex = 0
            if !main || main.width !== canvas.width || main.height !== canvas.height
                if main
                    main.destroy()
                end
                main = makeMS()
            end
        end
        @var attachment = d(view=(target ? target.ms : main).createView(),resolveTarget=target ? target.view : ctx.getCurrentTexture().createView(),
            loadOp=clear ? "clear" : "load",storeOp="store",clearValue=d(r=0,g=0,b=0,a=0))
        pass = encoder.beginRenderPass(d(colorAttachments=[attachment]))
        pass.setPipeline(pipeline)
    end
    @var draw = (node,source,params) -> begin
        @var mesh = node.mesh
        @var buffer = nothing
        if node.dynamicMesh
            @var slot = dynamicMeshes[dynamicIndex]
            if !slot || slot.capacity<mesh.byteLength
                if slot
                    slot.buffer.destroy()
                end
                @var capacity = Math.max(256,Math.pow(2,Math.ceil(Math.log2(mesh.byteLength))))
                slot = d(buffer=device.createBuffer(d(size=capacity,usage=GPUBufferUsage.VERTEX+GPUBufferUsage.COPY_DST)),capacity=capacity)
                dynamicMeshes[dynamicIndex] = slot
            end
            dynamicIndex = dynamicIndex+1
            buffer = slot.buffer
            device.queue.writeBuffer(buffer,0,mesh)
        else
            buffer = meshes.get(mesh)
            if !buffer
                buffer = device.createBuffer(d(size=mesh.byteLength,usage=GPUBufferUsage.VERTEX+GPUBufferUsage.COPY_DST))
                device.queue.writeBuffer(buffer,0,mesh)
                meshes.set(mesh,buffer)
            end
        end
        @var tex = source.tex || textures.get(source)
        if !tex
            tex = device.createTexture(d(size=[source.w,source.h],format="rgba8unorm",usage=GPUTextureUsage.TEXTURE_BINDING+GPUTextureUsage.COPY_DST))
            device.queue.writeTexture(d(texture=tex),source.pixels,d(bytesPerRow=4*source.w),[source.w,source.h])
            textures.set(source,tex)
        end
        @var slot = slots[index]
        if !slot
            slot = d(buffer=device.createBuffer(d(size=80,usage=GPUBufferUsage.UNIFORM+GPUBufferUsage.COPY_DST)))
            slots.push(slot)
        end
        index = index+1
        if slot.tex !== tex
            slot.group = device.createBindGroup(d(layout=layout,entries=[d(binding=0,resource=d(buffer=slot.buffer)),
                d(binding=1,resource=tex.createView()),d(binding=2,resource=source.smooth ? linear : nearest)]))
            slot.tex = tex
        end
        device.queue.writeBuffer(slot.buffer,0,params)
        pass.setBindGroup(0,slot.group)
        pass.setVertexBuffer(0,buffer)
        pass.draw(6,mesh.length/6)
    end
    @var finish = () -> begin
        device.queue.submit([encoder.finish()])
        encoder = nothing
    end
    @var drop = src -> begin
        @var tex = textures.get(src)
        if tex
            tex.destroy()
            textures.delete(src)
        end
    end
    @var dropMesh = mesh->begin
        @var buffer = meshes.get(mesh)
        if buffer
            buffer.destroy()
            meshes.delete(mesh)
        end
    end
    return d(layer=layer,beginPass=beginPass,endPass=()->pass.end(),draw=draw,finish=finish,drop=drop,dropMesh=dropMesh,
             freeLayer=t->begin
                 t.tex.destroy()
                 t.ms.destroy()
             end,dispose=()->begin
                 if main
                     main.destroy()
                 end
                 dynamicMeshes.forEach(slot->slot.buffer.destroy())
                 ctx.unconfigure()
                 device.destroy()
             end)
end

"""Paint the same Wasm trapezoids through the browser's built-in Canvas 2D context."""
const _browser_canvas_device = @browser canvas -> begin
    @var ctx = nothing
    @var paths = @new WeakMap()
    @var layer = () -> begin
        @var image = document.createElement("canvas")
        image.width = canvas.width
        image.height = canvas.height
        return d(image=image)
    end
    @var beginPass = (target,clear) -> begin
        ctx = (target ? target.image : canvas).getContext("2d")
        if clear
            ctx.resetTransform()
            ctx.clearRect(0,0,canvas.width,canvas.height)
        end
    end
    @var draw = (node,source,u) -> begin
        @var sx = canvas.width/u[6]
        @var sy = canvas.height/u[7]
        ctx.save()
        ctx.setTransform(sx*u[0],sy*u[1],sx*u[2],sy*u[3],sx*u[4],sy*u[5])
        ctx.globalAlpha = node.additive ? 1 : u[19]
        if node.additive
            ctx.globalCompositeOperation = "lighter"
        end
        @var path = paths.get(node.mesh)
        if !path
            path = @new Path2D()
            @var j = 0
            while j<node.mesh.length
                @var v = node.mesh
                path.moveTo(v[j],v[j+4])
                path.lineTo(v[j+1],v[j+4])
                path.lineTo(v[j+3],v[j+5])
                path.lineTo(v[j+2],v[j+5])
                path.closePath()
                j = j+6
            end
            paths.set(node.mesh,path)
        end
        if node.solid
            ctx.fillStyle = node.solid
            ctx.fill(path)
        elseif node.gradient
            @var g = node.gradient
            @var paint = ctx.createLinearGradient(g.start.x,g.start.y,g.end.x,g.end.y)
            g.colorStops.forEach(s->paint.addColorStop(s.offset,s.color))
            ctx.fillStyle = paint
            ctx.fill(path)
        else
            if !source.image
                source.image = document.createElement("canvas")
                source.image.width = source.w
                source.image.height = source.h
                source.image.getContext("2d").putImageData(@new(ImageData(@new(Uint8ClampedArray(source.straight)),source.w,source.h)),0,0)
            end
            ctx.clip(path)
            ctx.imageSmoothingEnabled = source.smooth !== false
            ctx.drawImage(source.image,-u[12]/u[8],-u[13]/u[11],1/u[8],1/u[11])
        end
        ctx.restore()
    end
    return d(layer=layer,beginPass=beginPass,endPass=()->nothing,draw=draw,finish=()->nothing,drop=()->nothing,dropMesh=()->nothing,freeLayer=()->nothing,dispose=()->nothing)
end

"""Prepare retained geometry and textures, isolate nested groups, and submit draws to the selected device."""
const _browser_surface = @browser (target,canvas,device) -> begin
    @var unit = @new Float32Array([0,1,0,1,0,1])
    @var ident = [1,0,0,1,0,0]
    @var white = d(w=1,h=1,pixels=@new(Uint8Array([255,255,255,255])),smooth=false)
    @var cached = @new WeakMap()
    @var ramps = @new Map()
    @var layers = []
    @var width = 0
    @var height = 0
    @var rgba = css -> begin
        @var color = css.slice(1)
        return [parseInt(color.slice(0,2),16),parseInt(color.slice(2,4),16),parseInt(color.slice(4,6),16),color.length===8 ? parseInt(color.slice(6),16) : 255]
    end
    @var image = (w,h,bytes,smooth) -> begin
        @var pixels = @new Uint8Array(bytes.length)
        @var i = 0
        while i<bytes.length
            @var a = bytes[i+3]/255
            pixels[i] = Math.round(bytes[i]*a)
            pixels[i+1] = Math.round(bytes[i+1]*a)
            pixels[i+2] = Math.round(bytes[i+2]*a)
            pixels[i+3] = bytes[i+3]
            i = i+4
        end
        return d(w=w,h=h,pixels=pixels,straight=bytes,smooth=smooth)
    end
    @var ramp = stops -> begin
        @var key = JSON.stringify(stops)
        if !ramps.has(key)
            @var bytes = @new Uint8Array(4096)
            @var colors = stops.map(s->rgba(s.color))
            @var j = 0
            @var i = 0
            while i<1024
                @var t = i/1023
                while j+1<stops.length && t>=stops[j+1].offset
                    j = j+1
                end
                @var k = Math.min(j+1,stops.length-1)
                @var mix = k===j ? 0 : Math.max(0,(t-stops[j].offset)/(stops[k].offset-stops[j].offset))
                colors[j].forEach((c,n)->begin
                    bytes[4*i+n] = Math.round(c+(colors[k][n]-c)*mix)
                end)
                i = i+1
            end
            ramps.set(key,image(1024,1,bytes,true))
        end
        return ramps.get(key)
    end
    @var prepare = op -> begin
        if cached.has(op)
            return cached.get(op)
        end
        @var n = d(kind=op.kind,mesh=op.mesh || unit,m=op.matrix || ident,uv=ident,source=white,tint=[1,1,1,1])
        if op.kind==="image"
            n.source = image(op.width,op.height,op.data,op.sampling!=="nearest")
            @var m = op.matrix
            n.m = [m[0]*op.width,m[1]*op.width,m[2]*op.height,m[3]*op.height,m[4],m[5]]
        elseif op.kind==="fill" || op.kind==="stroke"
            n.solid = op.style.color
            @var c = rgba(n.solid)
            @var a = op.style.alpha
            n.tint = [c[0]/255*a,c[1]/255*a,c[2]/255*a,a]
        elseif op.kind==="gradient"
            n.gradient = op.options
            @var a = op.options.start
            @var b = op.options.end
            @var dx = b.x-a.x
            @var dy = b.y-a.y
            @var t = dx*dx+dy*dy
            n.uv = [dx/t,0,dy/t,0,(0-a.x*dx-a.y*dy)/t,0.5]
            n.tint = [op.alpha,op.alpha,op.alpha,op.alpha]
            n.source = ramp(op.options.colorStops)
        elseif op.kind==="push"
            n.alpha = op.alpha
        elseif op.kind==="pop"
            n.clipped = Boolean(op.mesh)
        end
        cached.set(op,n)
        return n
    end
    @var resize = (w,h,density) -> begin
        @var pw = Math.max(1,Math.round(w*density))
        @var ph = Math.max(1,Math.round(h*density))
        if canvas.width!==pw || canvas.height!==ph
            layers.forEach(device.freeLayer)
            layers = []
            canvas.width = pw
            canvas.height = ph
        end
        canvas.style.width = String(w)+"px"
        canvas.style.height = String(h)+"px"
        width = w
        height = h
    end
    @var params = @new Float32Array(20)
    @var issue = (node,source,m,uv,tint) -> begin
        if node.mesh.length>0
            params.set(m,0)
            params[6] = width
            params[7] = height
            params.set(uv,8)
            params[14] = 0
            params.set(tint,16)
            device.draw(node,source,params)
        end
    end
    @var render = replay -> begin
        @var depth = 0
        @var alpha = []
        @var dest = nothing
        device.beginPass(dest,true)
        replay(n->begin
            if n.kind==="push"
                device.endPass(dest)
                if !layers[depth]
                    layers[depth] = device.layer()
                end
                dest = layers[depth]
                alpha.push(n.alpha)
                depth = depth+1
                device.beginPass(dest,true)
            elseif n.kind==="pop"
                device.endPass(dest)
                @var child = dest
                depth = depth-1
                dest = depth>0 ? layers[depth-1] : nothing
                device.beginPass(dest,false)
                @var a = alpha.pop()
                @var m = n.clipped ? ident : [width,0,0,height,0,0]
                @var uv = n.clipped ? [1/width,0,0,1/height,0,0] : ident
                issue(n,child,m,uv,[a,a,a,a])
            else
                issue(n,n.source,n.m,n.uv,n.tint)
            end
        end)
        device.endPass(dest)
        device.finish()
    end
    # Browser shaping rasterizes live strings into small glyph-run textures only.
    # Captured Vellum text is already vector geometry in the Wasm stream.
    @var roundMesh = (w,h,radius,left,top,right,bottom,density,mode)->begin
        @var values = []
        @var r = Math.max(0,Math.min(radius,w/2,h/2))
        @var lineHalfWidth = radius*Math.hypot(w,h)/(2*h)
        @var inset = yy->begin
            @var d = yy<r ? r-yy : yy>h-r ? yy-(h-r) : 0
            return d>0 ? r-Math.sqrt(Math.max(0,r*r-d*d)) : 0
        end
        @var band = (a,b)->begin
            @var y0=Math.max(a,top)
            @var y1=Math.min(b,bottom)
            if y1>y0
                @var rawL0=mode===2 ? 0 : mode===3 ? w*y0/(2*h) : mode===4 ? w*(1-y0/h)-lineHalfWidth : mode===5 ? w*y0/h-lineHalfWidth : inset(y0)
                @var rawL1=mode===2 ? 0 : mode===3 ? w*y1/(2*h) : mode===4 ? w*(1-y1/h)-lineHalfWidth : mode===5 ? w*y1/h-lineHalfWidth : inset(y1)
                @var rawR0=mode===2 ? w*(1-Math.abs(2*y0/h-1)) : mode===3 ? w-w*y0/(2*h) : mode===4 ? w*(1-y0/h)+lineHalfWidth : mode===5 ? w*y0/h+lineHalfWidth : w-inset(y0)
                @var rawR1=mode===2 ? w*(1-Math.abs(2*y1/h-1)) : mode===3 ? w-w*y1/(2*h) : mode===4 ? w*(1-y1/h)+lineHalfWidth : mode===5 ? w*y1/h+lineHalfWidth : w-inset(y1)
                @var cuts=[0,1]
                @var split = (a0,a1,bound)->begin
                    if (a0<bound && a1>bound) || (a0>bound && a1<bound)
                        cuts.push((bound-a0)/(a1-a0))
                    end
                end
                split(rawL0,rawL1,left)
                split(rawL0,rawL1,right)
                split(rawR0,rawR1,left)
                split(rawR0,rawR1,right)
                cuts.sort((a,b)->a-b)
                @var i=0
                while i<cuts.length-1
                    @var t0=cuts[i]
                    @var t1=cuts[i+1]
                    @var l0=Math.min(right,Math.max(left,rawL0+(rawL1-rawL0)*t0))
                    @var l1=Math.min(right,Math.max(left,rawL0+(rawL1-rawL0)*t1))
                    @var r0=Math.max(left,Math.min(right,rawR0+(rawR1-rawR0)*t0))
                    @var r1=Math.max(left,Math.min(right,rawR0+(rawR1-rawR0)*t1))
                    if t1>t0 && (r0>l0 || r1>l1)
                        values.push(l0,Math.max(l0,r0),l1,Math.max(l1,r1),y0+(y1-y0)*t0,y0+(y1-y0)*t1)
                    end
                    i=i+1
                end
            end
        end
        if mode===2
            band(0,h/2)
            band(h/2,h)
        elseif mode===3 || mode===4 || mode===5 || r===0
            band(0,h)
        else
            @var steps=Math.max(1,Math.min(64,Math.ceil(r*density)))
            @var i=0
            while i<steps
                band(i*r/steps,(i+1)*r/steps)
                i=i+1
            end
            band(r,h-r)
            i=0
            while i<steps
                band(h-r+i*r/steps,h-r+(i+1)*r/steps)
                i=i+1
            end
        end
        return @new Float32Array(values)
    end
    @var shadow = (w,h,radius,blur,alpha,density)->begin
        @var sw = Math.max(1,Math.ceil((w+blur)*density))
        @var sh = Math.max(1,Math.ceil((h+blur)*density))
        @var bytes = @new Uint8Array(sw*sh*4)
        @var r = Math.max(0,Math.min(radius,w/2,h/2))
        @var yy = 0
        while yy<sh
            @var xx = 0
            while xx<sw
                @var dx = Math.abs((xx+0.5)/density-blur/2-w/2)-(w/2-r)
                @var dy = Math.abs((yy+0.5)/density-blur/2-h/2)-(h/2-r)
                @var distance = Math.hypot(Math.max(dx,0),Math.max(dy,0))+Math.min(Math.max(dx,dy),0)-r
                @var coverage = blur>0 ? Math.max(0,Math.min(1,0.5-distance/blur)) : (distance<=0 ? 1 : 0)
                bytes[(yy*sw+xx)*4+3] = Math.round(alpha*coverage)
                xx=xx+1
            end
            yy=yy+1
        end
        return d(source=image(sw,sh,bytes,true))
    end
    @var bitmap = source->begin
        @var surface = document.createElement("canvas")
        surface.width = source.width
        surface.height = source.height
        @var context = surface.getContext("2d")
        context.drawImage(source,0,0)
        @var pixels = context.getImageData(0,0,source.width,source.height).data
        return image(source.width,source.height,pixels,true)
    end
    @var label = (text,size,color,density,width,nearest,variant) -> begin
        @var glyphs = document.createElement("canvas")
        @var ctx = glyphs.getContext("2d",d(willReadFrequently=Boolean(nearest)))
        @var font = String(size*density)+"px "+(variant ? "VellumMono, " : "")+"VellumView, VellumIcons, system-ui, sans-serif, \"Apple Color Emoji\", \"Segoe UI Emoji\", \"Noto Color Emoji\""
        ctx.font = font
        @var metrics = ctx.measureText(text)
        @var clipped = Number.isFinite(width)
        @var left = clipped ? 0 : Math.ceil(metrics.actualBoundingBoxLeft)+1
        @var top = Math.ceil(metrics.actualBoundingBoxAscent)+1
        @var natural = left+Math.ceil(metrics.actualBoundingBoxRight)+1
        glyphs.width = Math.max(1,clipped ? Math.min(natural,Math.ceil(width*density)) : natural)
        glyphs.height = Math.max(1,top+Math.ceil(metrics.actualBoundingBoxDescent)+1)
        ctx.font = font
        ctx.fillStyle = color
        ctx.fillText(text,left,top)
        @var src = image(glyphs.width,glyphs.height,ctx.getImageData(0,0,glyphs.width,glyphs.height).data,!nearest)
        src.image = glyphs
        return d(source=src,left=left/density,top=top/density)
    end
    @var dispose = ()->begin
        layers.forEach(device.freeLayer)
        layers = []
        device.dispose()
    end
    return d(canvas=canvas,prepare=prepare,render=render,resize=resize,unit=unit,white=white,identity=ident,label=label,bitmap=bitmap,shadow=shadow,roundMesh=roundMesh,drop=device.drop,dropMesh=device.dropMesh,dispose=dispose)
end

"""Request exactly the chosen browser API and propagate context creation failures to the viewer."""
const _browser_open_device = @browser (target,batching) -> begin
    @var canvas = document.createElement("canvas")
    if target==="webgpu"
        if !navigator.gpu
            return Promise.reject("WebGPU is unavailable")
        end
        return navigator.gpu.requestAdapter().then(adapter->begin
            if !adapter
                throw(@new Error("WebGPU adapter unavailable"))
            end
            return adapter.requestDevice()
        end).then(device->surface(target,canvas,gpuDevice(canvas,device)))
    end
    return Promise.resolve().then(()->surface(target,canvas,target==="webgl2" ? glDevice(canvas,batching) : canvasDevice(canvas)))
end
