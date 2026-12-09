using VellumUI, JSON

# The native function, browser manager and standalone Wasm are all lowered
# from RESIZE_AXIS_EXPRESSIONS. Compare their results and full pointer traces.
cases = [(lo,hi,delta,minimum,lower,upper,leading,trailing) for lo in (20.0,100.0),
         hi in (220.0,300.0), delta in (-500.0,-17.0,0.0,23.0,500.0),
         minimum in (40.0,96.0), lower in (0.0,), upper in (500.0,),
         (leading,trailing) in ((1.0,0.0),(0.0,1.0),(0.0,0.0)) if hi-lo >= minimum]
traces = [("nw",101,101,(120,115,180,105)),("n",200,101,(100,115,200,105)),
          ("ne",299,101,(100,115,220,105)),("w",101,150,(120,100,180,120)),
          ("e",299,150,(100,100,220,120)),("sw",101,219,(120,100,180,135)),
          ("s",200,219,(100,100,200,135)),("se",299,219,(100,100,220,135))]
mktempdir() do dir
    wasm = joinpath(dir,"resize.wasm")
    script = joinpath(dir,"resize.js")
    write(wasm,VellumUI.resize_axis_wasm())
    expected = [VellumUI.resize_axis(c...) for c in cases]
    write(script,"""
        const fs=require('fs');
        const make=$(VellumUI.window_desktop);
        const axis=$(VellumUI.RESIZE_AXIS_JS);
        const cases=$(JSON.json(cases));
        const expected=$(JSON.json(expected));
        const traces=$(JSON.json(traces));
        WebAssembly.instantiate(fs.readFileSync(process.argv[2])).then(({instance})=>{
            cases.forEach((args,i)=>{
                const js=axis(...args), wasm=instance.exports.resize_axis(...args);
                if (String(js)!==String(expected[i]) || String(wasm)!==String(expected[i]))
                    throw Error('axis mismatch '+JSON.stringify(args));
            });
            traces.forEach(([name,x,y,want])=>{
                const m=make([{key:'p',x:100,y:100,w:200,h:120,titleHeight:28,minWidth:96,minHeight:48}],()=>{});
                m.resize(500,400,28);
                if (!m.pointer('down',x,y,1)) throw Error(name+' was not captured');
                m.pointer('move',x+20,y+15,1); m.pointer('up',x+20,y+15,1);
                const w=m.get('p'), got=[w.x,w.y,w.w,w.h];
                if (String(got)!==String(want)) throw Error(name+' geometry '+got);
            });
            console.log(String(cases.length)+" Julia/JS/Wasm axis cases and eight browser traces passed");
        }).catch(error=>{console.error(error); process.exitCode=1});
        """)
    run(`node $script $wasm`)
end
