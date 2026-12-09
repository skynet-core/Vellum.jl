// Capture public egui behavior through the browser's input and compositor.
import assert from 'node:assert/strict';
import {execFileSync, spawn} from 'node:child_process';
import {createHash} from 'node:crypto';
import {once} from 'node:events';
import {mkdir, mkdtemp, readFile, rm, writeFile} from 'node:fs/promises';
import {createServer} from 'node:http';
import os from 'node:os';
import path from 'node:path';
import {setTimeout as sleep} from 'node:timers/promises';

import {continuousArm} from './continuous.mjs';
import {clockArm} from './clock_comparison.mjs';

const source = 'd617d03e17911a5e54d48f0969ae40470bd10097';
const deployment = 'f70da447fcb6d09f8cc3df1457f51d963970d7c2';
const files = {
    'index.html': ['text/html', 'b6047549ea094eff83cd0380e5b9272f84cac0f7'],
    'egui_demo_app.js': ['text/javascript', 'c92265db26e3b9b8c195d217ddfd3eeb1c85ba42'],
    'egui_demo_app_bg.wasm': ['application/wasm', '4f9d73cb804cd2acb85f23c44be24d7c4b06bca4'],
};
const [assets, output = 'reports/egui-reference', appearanceDirectory, mode] = process.argv.slice(2);
const continuous = mode === '--continuous';
const clock = mode === '--clock';
assert(!mode || (appearanceDirectory && (continuous || clock)), 'Unknown comparison mode');
assert(assets, 'Usage: node tools/browser/egui_reference.mjs ASSET_DIR [OUTPUT_DIR [VELLUM_PREVIEW_DIR [--continuous|--clock]]]');
const sha256 = data => createHash('sha256').update(data).digest('hex');
const resources = new Map();
const inputs = {};
for (const [name, [mime, blob]] of Object.entries(files)) {
    const data = await readFile(path.join(assets, name));
    const gitBlob = createHash('sha1').update(`blob ${data.length}\0`).update(data).digest('hex');
    assert.equal(gitBlob, blob, `Wrong pinned deployment file: ${name}`);
    resources.set(`/${name}`, {mime, data});
    inputs[name] = {gitBlob, sha256: sha256(data)};
}
const renderers = ['canvas', 'webgl2', 'webgpu'];
if (appearanceDirectory) {
    for (const renderer of renderers) {
        const data = await readFile(path.join(appearanceDirectory, `ui_demo-${renderer}.html`));
        resources.set('/' + renderer, {mime: 'text/html', data});
        inputs[renderer] = {sha256: sha256(data)};
    }
}
await mkdir(output, {recursive: true});
const directory = await mkdtemp(path.join(output, 'capture-'));
console.log(`Captures: ${directory}`);
const server = createServer((req, res) => {
    const asset = resources.get(req.url === '/' ? '/index.html' : req.url);
    if (!asset) return res.writeHead(404).end();
    res.writeHead(200, {'Content-Type': asset.mime, 'Cache-Control': 'no-store'}).end(asset.data);
});
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const url = `http://127.0.0.1:${server.address().port}/#demo`;

async function until(probe, message) {
    const end = Date.now() + 30_000;
    do {
        const result = await probe();
        if (result) return result;
        await sleep(100);
    } while (Date.now() < end);
    throw Error(message);
}

async function debuggerConnection(child, profile) {
    const port = await until(async () => {
        assert(child.pid && child.exitCode === null && child.signalCode === null, 'Chromium exited at startup');
        try { return (await readFile(path.join(profile, 'DevToolsActivePort'), 'utf8')).split('\n')[0]; }
        catch (error) { if (error.code !== 'ENOENT') throw error; }
    }, 'Chromium did not open its debugger');
    const pages = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
    const ws = new WebSocket(pages.find(page => page.type === 'page').webSocketDebuggerUrl);
    await once(ws, 'open');
    let id = 0;
    // All commands are sequential. Ignore DevTools notifications between replies.
    async function send(method, params = {}) {
        const next = ++id;
        return new Promise((resolve, reject) => {
            const finish = () => { clearTimeout(timer); ws.removeEventListener('message', receive); };
            const timer = setTimeout(() => { finish(); reject(Error(`Timeout: ${method}`)); }, 30_000);
            function receive(event) {
                const message = JSON.parse(event.data);
                if (message.id !== next) return;
                finish();
                if (message.error) reject(Error(`${method}: ${message.error.message}`));
                else resolve(message.result);
            }
            ws.addEventListener('message', receive);
            ws.send(JSON.stringify({id: next, method, params}));
        });
    }
    return {ws, send};
}

// Read the rendered frame, including glyphs inside the Wasm canvas. Crop in CSS
// pixels (all captures use DPR 1), then enlarge for Tesseract's English model.
function readText(file, box, psm = 7, digits = false) {
    const image = execFileSync('magick', [path.join(directory, file), '-crop', box, '+repage',
        '-resize', '400%', '-colorspace', 'gray', '-auto-level', '-bordercolor', 'white', '-border', '16', 'png:-']);
    const options = ['stdin', 'stdout', '-l', 'eng', '--psm', String(psm)];
    if (digits) options.push('-c', 'tessedit_char_whitelist=0123456789');
    return execFileSync('tesseract', options, {input: image, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe']}).trim();
}

async function runCase(name, width, height, touch, dpr = 1, theme = 'light') {
    const profile = await mkdtemp(path.join(os.tmpdir(), 'vellum-egui-browser-'));
    const flags = ['--headless=new', '--disable-background-networking', '--disable-component-update', '--disable-extensions',
        '--no-first-run', '--no-default-browser-check', '--use-angle=swiftshader', '--enable-unsafe-swiftshader',
        '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1', '--remote-debugging-address=127.0.0.1',
        '--remote-debugging-port=0', `--user-data-dir=${profile}`];
    if (appearanceDirectory) flags.push('--force-color-profile=srgb', '--use-vulkan=swiftshader',
        '--enable-features=Vulkan', '--enable-unsafe-webgpu', `--force-device-scale-factor=${dpr}`);
    if (continuous || clock) {
        flags.push('--disable-dev-shm-usage', '--disable-blink-features=WebGPU');
        if (process.env.VELLUM_PROFILE_VULKAN === 'native') flags.push('--use-vulkan=native', '--use-angle=vulkan', '--ignore-gpu-blocklist');
    }
    if (process.env.VELLUM_CHROME_NO_SANDBOX === '1') flags.push('--no-sandbox');
    const child = spawn(process.env.VELLUM_BROWSER || 'google-chrome', [...flags, 'about:blank'], {stdio: ['ignore', 'ignore', 'pipe']});
    let stderr = '', socket;
    child.stderr.on('data', chunk => { stderr = (stderr + chunk).slice(-4000); });
    const exited = once(child, 'exit');
    // A missing executable reports 'error' instead of 'exit'.
    exited.catch(() => {});
    try {
        const {ws, send} = await Promise.race([debuggerConnection(child, profile), exited.then(() => { throw Error(stderr); })]);
        socket = ws;
        const evaluate = async expression => {
            const reply = await send('Runtime.evaluate', {expression, returnByValue: true, awaitPromise: true});
            assert(!reply.exceptionDetails, JSON.stringify(reply.exceptionDetails));
            return reply.result.value;
        };
        await send('Page.enable');
        await send('Network.enable');
        await send('Network.setBlockedURLs', {urls: ['https://*', 'ws://*', 'wss://*']});
        await send('Emulation.setDeviceMetricsOverride', {width, height, deviceScaleFactor: dpr, mobile: touch});
        await send('Emulation.setTouchEmulationEnabled', {enabled: touch, maxTouchPoints: touch ? 5 : 1});
        await send('Emulation.setEmulatedMedia', {features: [{name: 'prefers-color-scheme', value: theme}]});
        if (continuous) return await continuousArm({name, directory, url, send, evaluate, until});
        if (clock) return await clockArm({name, directory, url, send, evaluate, until});
        await send('Page.addScriptToEvaluateOnNewDocument', {source: `
            const original = HTMLCanvasElement.prototype.getContext;
            HTMLCanvasElement.prototype.getContext = function(type, ...args) {
                const context = original.call(this, type, ...args);
                if (context && this.id === 'the_canvas_id') {
                    window.eguiSurface = {type};
                    if (type.startsWith('webgl')) {
                        const info = context.getExtension('WEBGL_debug_renderer_info');
                        if (info) window.eguiSurface.device = context.getParameter(info.UNMASKED_RENDERER_WEBGL);
                    }
                }
                return context;
            };`});
        const navigation = await send('Page.navigate', {url});
        assert(!navigation.errorText, navigation.errorText);
        try {
            await until(() => evaluate(`document.querySelector('#center_text')?.innerHTML === '' && !!window.eguiSurface`), 'egui did not start');
        } catch (error) {
            console.error(await evaluate(`({message:document.body.innerText, canvas:document.querySelector('canvas')?.outerHTML, renderer: window.eguiSurface})`));
            throw error;
        }
        await until(() => evaluate(`the_canvas_id.width === ${width*dpr} && the_canvas_id.height === ${height*dpr}`), 'Canvas did not resize to the viewport');
        const metadata = await evaluate(`({viewport:[innerWidth,innerHeight], canvas:[the_canvas_id.width,the_canvas_id.height],
            devicePixelRatio, viewportScale:visualViewport.scale, touchPoints:navigator.maxTouchPoints,
            preferredTheme:matchMedia('(prefers-color-scheme: light)').matches?'light':'dark', renderer:window.eguiSurface,
            language:navigator.language, browser:navigator.userAgent})`);
        assert.deepEqual(metadata.viewport, [width,height]);
        assert.deepEqual(metadata.canvas, [width*dpr,height*dpr]);
        const browser = await send('Browser.getVersion');
        const frames = [], actions = [], checks = {};
        const start = performance.now();
        const elapsed = () => Math.round(performance.now() - start);
        const record = (action, details = {}) => actions.push({action, elapsedMs: elapsed(), ...details});
        const capture = async step => {
            await sleep(600); // Allow the demo's window opening/closing animations to finish.
            const file = `${name}-${step}.png`;
            const {data} = await send('Page.captureScreenshot', {format: 'png'});
            const bytes = Buffer.from(data, 'base64');
            await writeFile(path.join(directory, file), bytes);
            frames.push({file, elapsedMs: elapsed(), sha256: sha256(bytes)});
            console.log(file);
            return file;
        };
        if (appearanceDirectory) {
            assert.equal(metadata.devicePixelRatio, dpr);
            assert.equal(metadata.preferredTheme, theme);
            await capture('egui');
            for (const renderer of renderers) {
                const result = await send('Page.navigate', {url: new URL('/' + renderer, url).href});
                assert(!result.errorText, result.errorText);
                await until(() => evaluate('!!document.querySelector("main[data-state=ready][data-pending=\'0\']")'),
                    renderer + ' did not draw and settle');
                await evaluate('document.fonts.ready.then(() => true)');
                checks[renderer] = await evaluate('Array.from(document.querySelectorAll("main > canvas"), c => [c.width, c.height])');
                assert.equal(checks[renderer].length, 1);
                await capture(renderer);
            }
            return {name, metadata, browser: browser.product, frames, checks};
        }
        const mouse = (type, x, y, buttons = 0) => send('Input.dispatchMouseEvent', {type, x, y, buttons,
            button: type === 'mouseMoved' ? 'none' : 'left', clickCount: type === 'mouseMoved' ? 0 : 1});
        const tap = async (x, y) => {
            record('touch tap', {x, y});
            await send('Input.dispatchTouchEvent', {type: 'touchStart', touchPoints: [{x,y}]});
            await sleep(60);
            await send('Input.dispatchTouchEvent', {type: 'touchEnd', touchPoints: []});
        };
        const initial = await capture('initial');
        if (!touch) {
            const inputBox = '163x17+921+161', scalarBox = '34x16+919+378';
            checks.initialField = readText(initial, inputBox);
            checks.initialScalar = readText(initial, scalarBox, 7, true);
            assert.match(checks.initialField, /Write something here/i);
            assert.equal(checks.initialScalar, '42');
            const text = 'Vellum Orbit';
            record('click text field and type', {x: 978, y: 169, text});
            await mouse('mouseMoved', 978, 169);
            await mouse('mousePressed', 978, 169, 1);
            await mouse('mouseReleased', 978, 169);
            for (const letter of text) {
                await send('Input.dispatchKeyEvent', {type:'keyDown', key: letter, text: letter});
                await send('Input.dispatchKeyEvent', {type:'keyUp', key: letter});
            }
            record('Tab out of text field');
            for (const type of ['keyDown', 'keyUp']) {
                await send('Input.dispatchKeyEvent', {type, key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
            }
            const typed = await capture('typed');
            checks.typedField = readText(typed, inputBox);
            assert.equal(checks.typedField, text);
            assert.equal(readText(typed, scalarBox, 7, true), '42');
            record('drag slider', {from: [930,337], to: [1000,337]});
            await mouse('mouseMoved', 930, 337);
            await mouse('mousePressed', 930, 337, 1);
            for (const x of [940, 950, 960, 970, 980, 990, 1000]) {
                await mouse('mouseMoved', x, 337, 1);
                await sleep(35);
            }
            await mouse('mouseReleased', 1000, 337);
            await mouse('mouseMoved', 800, 550);
            const edited = await capture('edited');
            checks.editedField = readText(edited, inputBox);
            checks.editedScalar = readText(edited, scalarBox, 7, true);
            checks.editedSlider = readText(edited, '27x16+1026+329', 7, true);
            assert.equal(checks.editedSlider, checks.editedScalar);
            assert.equal(checks.editedField, text);
            assert(Number(checks.editedScalar) >= 200 && Number(checks.editedScalar) <= 360, `DragValue read ${checks.editedScalar}`);
        } else {
            checks.introduction = readText(initial, '380x32+5+515');
            assert.match(checks.introduction, /Continue to the demo/i);
            await tap(190,534);
            const continued = await capture('continued');
            await tap(35,64);
            const picker = await capture('picker');
            checks.menuButton = readText(continued, '60x18+26+55');
            assert.match(checks.menuButton, /demos/i);
            checks.menuEntry = readText(picker, '78x15+40+148');
            assert.match(checks.menuEntry, /Code Editor/i);
            await tap(84,156);
            const selected = await capture('selected');
            checks.selectedWindow = readText(selected, '112x22+137+350');
            checks.selectedContent = readText(selected, '277x17+5+394');
            assert.equal(checks.selectedWindow, 'Code Editor');
            assert.match(checks.selectedContent, /syntax highlighting in a TextEdit/i);
            await tap(332,362);
            const closed = await capture('closed');
            checks.revealedWidget = readText(closed, '66x16+21+386');
            assert.equal(checks.revealedWidget, 'Link');
        }
        return {metadata: {...metadata, browserVersion: browser.product}, actions, checks, frames};
    } catch (error) {
        console.error(stderr);
        throw error;
    } finally {
        socket?.close();
        if (child.pid && child.exitCode === null && child.signalCode === null) {
            child.kill();
            await exited;
        }
        await rm(profile, {recursive: true, force: true, maxRetries: 3});
    }
}

try {
    if (continuous || clock) {
        const results = [];
        for (const name of ['egui-1', 'vellum-1', 'vellum-2', 'egui-2']) {
            results.push(clock ? await runCase(name, 1280, 768, false, 1, 'dark') : await runCase(name, 1920, 936, false));
            await writeFile(path.join(directory, clock ? 'clock.json' : 'continuous.json'), JSON.stringify({source, deployment, inputs,
                columns: ['callback_start_ms','callback_elapsed_ms','webgl_draws'], results}, null, 2) + '\n');
        }
    } else if (appearanceDirectory) {
        const cases = [];
        for (const theme of ['light', 'dark']) {
            for (const dpr of [1, 2]) {
                cases.push(await runCase(`${theme}-${dpr}x`, 1920, 936, false, dpr, theme));
            }
        }
        await writeFile(path.join(directory, 'appearance.json'),
            JSON.stringify({source, deployment, inputs, cases}, null, 2) + '\n');
    } else {
        const desktop = await runCase('desktop', 1280, 900, false);
        const narrow = await runCase('narrow', 390, 844, true);
        const report = {date: new Date().toISOString(), source, deployment, eguiVersion: '0.37.0', inputs,
            fonts: 'Pinned epaint defaults: Ubuntu-Light proportional, Hack monospace, bundled egui-icons',
            platform: `${os.platform()} ${os.release()} ${os.arch()}`, desktop, narrow};
        const evidence = JSON.stringify(report, null, 2) + '\n';
        await writeFile(path.join(directory, 'report.json'), evidence);
        const hashes = [...desktop.frames, ...narrow.frames, {file: 'report.json', sha256: sha256(evidence)}];
        await writeFile(path.join(directory, 'SHA256SUMS'), hashes.map(frame => `${frame.sha256}  ${frame.file}\n`).join(''));
        console.log(`Passed. Evidence: ${path.join(directory, 'report.json')}`);
    }
} finally { server.close(); }
