"""Compare batched and retained WebGL submissions on the same compositing trace."""
function check_webgl_batch(ws,dir)
    navigate(ws,"file://"*joinpath(dir,"live-webgl2.html"))
    timedwait(()->evaluate(ws,"document.querySelector('main')?.dataset.state==='ready'"),15)===:ok ||
        error("WebGL batch fixture did not load")
    result = evaluate(ws,raw"""(() => {
        function run(batch) {
            const canvas = document.createElement('canvas');
            const device = glDevice(canvas,batch), gl = canvas.getContext('webgl2');
            let calls = 0;
            const draw = gl.drawArraysInstanced.bind(gl);
            gl.drawArraysInstanced = (...args) => { calls++; return draw(...args); };
            const renderer = surface('webgl2',canvas,device);
            renderer.resize(32,32,1);
            const unit = renderer.unit, identity = renderer.identity;
            const red = {w:1,h:1,pixels:new Uint8Array([128,0,0,128]),smooth:false};
            const blue = {w:1,h:1,pixels:new Uint8Array([0,0,255,255]),smooth:false};
            const shape = (source,m,tint=[1,1,1,1]) => ({kind:'fill',mesh:unit,source,m,uv:identity,tint});
            const background = shape(renderer.white,[32,0,0,32,0,0],[1,1,1,1]);
            const first = shape(red,[14,0,0,14,2,2]);
            const second = shape(red,[14,0,0,14,8,2],[0.5,1,1,1]);
            const third = shape(blue,[8,0,0,8,18,18]);
            const push = {kind:'push',alpha:0.5};
            const pop = {kind:'pop',clipped:true,mesh:new Float32Array([0,16,0,16,0,16])};
            renderer.render(visit => {
                visit(background); visit(first); visit(second);
                renderer.drop(red); // Evict a texture while its draws may still be pending.
                visit(first); visit(push); visit(third); visit(pop);
                visit(third); visit(third);
            });
            const pixels = new Uint8Array(32*32*4);
            gl.readPixels(0,0,32,32,gl.RGBA,gl.UNSIGNED_BYTE,pixels);
            return {calls,pixels:Array.from(pixels)};
        }
        const reference=run(false), batched=run(true);
        return {reference:reference.calls, batched:batched.calls,
                equal:reference.pixels.every((v,i)=>v===batched.pixels[i]),
                distinct:new Set(batched.pixels).size};
    })()""")
    @test result["equal"]
    @test result["batched"] < result["reference"]
    @test result["distinct"] > 2
end
