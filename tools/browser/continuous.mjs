// Measure elapsed main-thread time only for animation callbacks submitting WebGL draws.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {writeFile} from 'node:fs/promises';
import path from 'node:path';
import {setTimeout as sleep} from 'node:timers/promises';

export function installCounter(clockTimeline = false) {
    const counter = window.frameBenchmark = {count: 0, recording: null, frame: null};
    if (clockTimeline) {
        // Every measured drawing callback sees the same sequence of local times
        // in both apps, even if one draws faster. Scheduling still uses real time.
        const RealDate = Date;
        const base = RealDate.UTC(2026, 10, 27, 20, 12, 49, 250);
        const clock = () => base + Math.round(1000 / 60 *
            (counter.recording?.samples.length ?? (counter.animateClock ? counter.count % 180 : 0)));
        window.Date = class extends RealDate {
            constructor(...args) { super(...(args.length ? args : [clock()])); }
            static now() { return clock(); }
        };
    }
    if ('gpu' in navigator) Object.defineProperty(navigator, 'gpu', {value: undefined, configurable: true});
    const getContext = HTMLCanvasElement.prototype.getContext;
    HTMLCanvasElement.prototype.getContext = function(kind, ...args) {
        const ctx = getContext.call(this, kind, ...args);
        if (ctx && kind === 'webgl2' && !counter.gl) {
            counter.gl = ctx;
            const extension = ctx.getExtension('WEBGL_debug_renderer_info');
            counter.device = ctx.getParameter(extension?.UNMASKED_RENDERER_WEBGL ?? ctx.RENDERER);
        }
        return ctx;
    };
    for (const name of ['drawArrays','drawElements','drawArraysInstanced','drawElementsInstanced','drawRangeElements']) {
        const original = WebGL2RenderingContext.prototype[name];
        WebGL2RenderingContext.prototype[name] = function(...args) {
            if (this === counter.gl && counter.frame) counter.frame.draws++;
            return original.apply(this, args);
        };
    }
    const raf = window.requestAnimationFrame.bind(window);
    window.requestAnimationFrame = callback => raf(timestamp => {
        const previous = counter.frame;
        const frame = counter.frame = {draws: 0};
        const start = performance.now();
        try { return callback(timestamp); }
        finally {
            const end = performance.now();
            counter.frame = previous;
            if (frame.draws) {
                counter.count++;
                const run = counter.recording;
                if (run) {
                    run.samples.push([start, end-start, frame.draws]);
                    if (run.samples.length === run.count) {
                        counter.recording = null;
                        run.resolve(run.samples);
                    }
                }
            }
        }
    });
    counter.measure = count => new Promise(resolve => {
        counter.recording = {count, samples: [], resolve};
    });
}

export async function continuousArm({name, directory, url, send, evaluate, until}) {
    await send('Page.addScriptToEvaluateOnNewDocument', {source: '(' + installCounter.toString() + ')()'});
    const upstream = name.startsWith('egui');
    await send('Page.navigate', {url: upstream ? url : new URL('/webgl2', url).href});
    await until(() => evaluate('window.frameBenchmark?.count > 0'), 'No WebGL2 draw in ' + name);
    await sleep(900);
    async function capture(step) {
        const {data} = await send('Page.captureScreenshot', {format: 'png', fromSurface: true});
        const filename = path.join(directory, name + '-' + step + '.png');
        await writeFile(filename, Buffer.from(data, 'base64'));
        return filename;
    }
    async function click(x, y) {
        for (const type of ['mouseMoved','mousePressed','mouseReleased']) {
            await send('Input.dispatchMouseEvent', {type, x, y, button: type === 'mouseMoved' ? 'none' : 'left',
                buttons: type === 'mousePressed' ? 1 : 0, clickCount: type === 'mouseMoved' ? 0 : 1});
        }
    }
    if (upstream) {
        await click(170, 14); // Backend button at the pinned 1920 × 936 viewport.
        await sleep(600);
        const file = await capture('backend');
        const tsv = execFileSync('tesseract', [file,'stdout','-l','eng','--psm','11','tsv'],
            {encoding: 'utf8', stdio: ['ignore','pipe','ignore']});
        const row = tsv.split('\n').map(line => line.split('\t')).find(cols => +cols[6] < 280 && /continuous/i.test(cols[11] || ''));
        assert(row, 'Continuous control was not visible in the pinned egui sidebar');
        await click(+row[6] + row[8]/2, +row[7] + row[9]/2);
    } else {
        const xy = await evaluate("(()=>{const r=document.querySelector('[data-key=continuous]').getBoundingClientRect();return [r.x+r.width/2,r.y+r.height/2]})()");
        await click(...xy);
    }
    await send('Input.dispatchMouseEvent', {type:'mouseMoved', x:1200, y:880});
    await sleep(1300);
    const count = await evaluate('frameBenchmark.count');
    await sleep(350);
    assert((await evaluate('frameBenchmark.count')) - count > 5, 'Continuous mode did not start');
    await capture('continuous');
    const samples = await evaluate('frameBenchmark.measure(180)');
    const surface = await evaluate('({device:frameBenchmark.device,width:frameBenchmark.gl.drawingBufferWidth,height:frameBenchmark.gl.drawingBufferHeight,dpr:devicePixelRatio})');
    const browser = (await send('Browser.getVersion')).product;
    const sorted = samples.map(row => row[1]).sort((a,b) => a-b);
    const mean = sorted.reduce((sum, x) => sum+x, 0) / sorted.length;
    console.log(name, surface.device, surface.width, surface.height, mean.toFixed(3) + ' ms per drawing callback');
    return {name, browser, surface, samples, meanMs: mean, p95Ms: sorted[Math.ceil(sorted.length*.95)-1]};
}
