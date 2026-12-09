// Exercise and time the same animated clock, including the user's high-depth scene.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {writeFile} from 'node:fs/promises';
import path from 'node:path';
import {setTimeout as sleep} from 'node:timers/promises';
import {installCounter} from './continuous.mjs';

const highDepthSettings = [
    ['zoom', '0.73'], ['width', '5.00'], ['depth', '13'],
    ['length', '0.80'], ['luminance', '0.93'], ['width-factor', '0.86'],
];

export async function clockArm({name, directory, url, send, evaluate, until}) {
    const upstream = name.startsWith('egui');
    await send('Emulation.setTimezoneOverride', {timezoneId: 'UTC'});
    await send('Page.addScriptToEvaluateOnNewDocument', {source: '(' + installCounter.toString() + ')(true)'});
    await send('Page.navigate', {url: new URL(upstream ? '/#clock' : '/webgl2', url).href});
    await until(() => evaluate('window.frameBenchmark?.count > 0'), 'No WebGL2 drawing callback from ' + name);
    async function click(x, y) {
        for (const type of ['mouseMoved', 'mousePressed', 'mouseReleased']) {
            await send('Input.dispatchMouseEvent', {type, x, y, button: type === 'mouseMoved' ? 'none' : 'left',
                buttons: type === 'mousePressed' ? 1 : 0, clickCount: type === 'mouseMoved' ? 0 : 1});
        }
        await sleep(150);
    }
    async function control(key) {
        const selector = '[data-key="' + key + '"]:not([hidden])';
        const position = await evaluate('(()=>{const r=document.querySelector(' + JSON.stringify(selector) +
            ')?.getBoundingClientRect(); return r?.width && [r.x+r.width/2,r.y+r.height/2]})()');
        assert(position, key);
        await click(...position);
    }
    async function key(key, code, windowsVirtualKeyCode, modifiers = 0) {
        for (const type of ['keyDown', 'keyUp']) {
            await send('Input.dispatchKeyEvent', {type, key, code, windowsVirtualKeyCode, modifiers});
        }
    }
    async function capture(label) {
        await sleep(400);
        const {data} = await send('Page.captureScreenshot', {format: 'png', fromSurface: true});
        const file = path.join(directory, name + '-' + label + '.png');
        await writeFile(file, Buffer.from(data, 'base64'));
        return file;
    }
    if (!upstream) {
        await until(() => evaluate('!!document.querySelector("main[data-state=ready]")'), 'Vellum desktop failed to mount');
        if (await evaluate('!!document.querySelector("[data-key=cpu-mean]:not([hidden])")')) await control('backend');
        await control('app-clock');
    }
    const settings = () => upstream ? click(42, 46) : control('app-clock-settings');
    const results = [];
    for (const [scene, expectedLines] of [['default', 2023], ['depth13', 13266]]) {
        await evaluate('frameBenchmark.animateClock = false');
        await settings();
        if (scene === 'depth13') {
            for (const [i, [field, value]] of highDepthSettings.entries()) {
                if (upstream) await click(154, 129 + i * 23);
                else await control('app-clock-' + field + '-value');
                await key('a', 'KeyA', 65, 2);
                await send('Input.insertText', {text: value});
                await key('Enter', 'Enter', 13);
            }
        }
        const options = await capture(scene + '-settings');
        // The open Settings panel has a fixed position at this pinned viewport.
        // Isolate its readouts so the dense branches cannot interfere with OCR.
        const painted = upstream ? execFileSync('tesseract', ['stdin', 'stdout', '--psm', '6'],
            {input: execFileSync('magick', [options, '-crop', '282x58+4+48', '+repage', '-resize', '300%', 'png:-']),
             encoding: 'utf8', stdio: ['pipe', 'pipe', 'ignore']}) :
            await evaluate('document.querySelector("[data-key=app-clock-count]:not([hidden])")?.textContent');
        assert(new RegExp('\\b' + expectedLines + '\\b').test(painted),
            name + ' ' + scene + ' at 20:12:49.250 should draw ' + expectedLines + ' lines. Read ' + painted);
        await settings();
        await capture(scene);
        await evaluate('frameBenchmark.animateClock = true');
        await sleep(1200);
        const samples = await evaluate('frameBenchmark.measure(120)');
        const times = samples.map(row => row[1]).sort((a, b) => a - b);
        const meanMs = times.reduce((sum, ms) => sum + ms, 0) / times.length;
        const p95Ms = times[Math.ceil(times.length * 0.95) - 1];
        const intervalMs = (samples.at(-1)[0] - samples[0][0]) / (samples.length - 1);
        results.push({scene, expectedLines, meanMs, p95Ms, intervalMs, samples});
        console.log(name, scene, 'mean', meanMs.toFixed(2), 'p95', p95Ms.toFixed(2),
            'frame interval', intervalMs.toFixed(2), 'ms');
    }
    const surface = await evaluate('({device:frameBenchmark.device,width:frameBenchmark.gl.drawingBufferWidth,' +
        'height:frameBenchmark.gl.drawingBufferHeight,dpr:devicePixelRatio})');
    return {name, browser: (await send('Browser.getVersion')).product, surface, results};
}
