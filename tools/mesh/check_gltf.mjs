// Compare a self-contained, textured source fixture with its Vellum JSON and GLB exports.
// Usage and pinned dependencies are in docs/wiki/Testing.md.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { readFile, mkdtemp, rm } from "node:fs/promises";
import { createServer } from "node:http";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import path from "node:path";

const [prefix, ...files] = process.argv.slice(2);
assert(prefix && files.length === 3, "expected npm prefix, original GLB, exported glTF, exported GLB");
const require = createRequire(path.resolve(prefix, "package.json"));
const validator = require("gltf-validator");
const threeRoot = path.resolve(path.dirname(require.resolve("three")), "..");
const models = await Promise.all(files.map(file => readFile(file)));
for (const [i, model] of models.entries()) {
    const result = await validator.validateBytes(model, { uri: path.basename(files[i]) });
    console.log(files[i], "Khronos errors", result.issues.numErrors, "warnings", result.issues.numWarnings);
    assert.equal(result.issues.numErrors, 0, JSON.stringify(result.issues.messages));
}

const page = `<!doctype html><meta charset="utf-8">
<script type="importmap">{"imports":{"three":"/vendor/build/three.module.js"}}</script>
<script type="module">
async function inspect() {
    const T = await import("three");
    const {GLTFLoader} = await import("/vendor/examples/jsm/loaders/GLTFLoader.js");
    const renderer = new T.WebGLRenderer({alpha:true, antialias:false});
    renderer.setSize(128,128);
    const gl = renderer.getContext();
    const reports = [];
    for (let i = 0; i < 3; ++i) {
        const {scene} = await new GLTFLoader().loadAsync("/model/" + i);
        let triangles = 0, textured = 0;
        scene.traverse(node => {
            if (!node.isMesh) return;
            triangles += (node.geometry.index || node.geometry.attributes.position).count / 3;
            if (node.material.map) textured++;
        });
        const sphere = new T.Box3().setFromObject(scene).getBoundingSphere(new T.Sphere());
        const camera = new T.PerspectiveCamera(40,1,0.01*sphere.radius,10*sphere.radius);
        camera.position.copy(sphere.center).addScaledVector(new T.Vector3(1,0.7,1).normalize(),3*sphere.radius);
        camera.lookAt(sphere.center);
        scene.add(new T.HemisphereLight(0xffffff,0xffffff,2));
        renderer.render(scene,camera);
        const pixels = new Uint8Array(128*128*4);
        gl.readPixels(0,0,128,128,gl.RGBA,gl.UNSIGNED_BYTE,pixels);
        let filled = 0;
        const colors = new Set();
        for(let n=0; n<pixels.length; n+=4) {
            if (pixels[n+3] === 0) continue;
            filled++;
            colors.add(pixels[n]*65536 + pixels[n+1]*256 + pixels[n+2]);
        }
        const hash = new Uint8Array(await crypto.subtle.digest("SHA-256",pixels));
        reports.push({triangles,textured,filled,colors:colors.size,
                      sha256:Array.from(hash,n=>n.toString(16).padStart(2,"0")).join("")});
    }
    renderer.dispose();
    return reports;
}
try {
    const reports = await inspect();
    await fetch("/result",{method:"POST",body:JSON.stringify({reports})});
} catch(error) {
    await fetch("/result",{method:"POST",body:JSON.stringify({error:String(error.stack || error)})});
}
</script>`;

let finish;
const rendered = new Promise((resolve, reject) => { finish = {resolve, reject}; });
const server = createServer(async (req, res) => {
    try {
        const pathname = new URL(req.url, "http://localhost").pathname;
        if (req.method === "POST" && pathname === "/result") {
            const chunks = [];
            for await (const chunk of req) chunks.push(chunk);
            const result = JSON.parse(Buffer.concat(chunks));
            res.end();
            if (result.error) finish.reject(new Error(result.error));
            else finish.resolve(result.reports);
        } else if (pathname === "/") {
            res.writeHead(200, {"Content-Type":"text/html"}).end(page);
        } else if (/^\/model\/[0-2]$/.test(pathname)) {
            res.end(models[Number(pathname.at(-1))]);
        } else if (pathname.startsWith("/vendor/") && pathname.endsWith(".js")) {
            const file = path.resolve(threeRoot, "." + pathname.slice("/vendor".length));
            assert(file.startsWith(threeRoot + path.sep));
            res.writeHead(200, {"Content-Type":"text/javascript"}).end(await readFile(file));
        } else {
            res.writeHead(404).end();
        }
    } catch (err) {
        res.destroy();
        finish.reject(err);
    }
});
await new Promise((resolve, reject) => server.once("error",reject).listen(0,"127.0.0.1",resolve));
const profile = await mkdtemp(path.join(tmpdir(),"vellum-gltf-browser-"));
const browser = spawn(process.env.VELLUM_BROWSER || "google-chrome",
    ["--headless","--disable-background-networking","--no-first-run","--no-default-browser-check",
     "--enable-unsafe-swiftshader","--use-angle=swiftshader","--user-data-dir="+profile,
     "http://127.0.0.1:"+server.address().port], {stdio:"ignore"});
const closed = new Promise(resolve => browser.once("close",resolve));
browser.once("error",finish.reject);
browser.once("exit",(code,signal) => finish.reject(new Error("browser exited: "+(signal || code))));
const timer = setTimeout(() => finish.reject(new Error("timed out loading the independent viewer")),60000);
try {
    const reports = await rendered;
    const [original,json,binary] = reports;
    assert(original.triangles > 0 && original.textured > 0 && original.filled > 0 && original.colors > 2,
           "expected visible textured geometry");
    assert.deepEqual(json,original);
    assert.deepEqual(binary,original);
    console.log("Three.js reference and both exports",original);
} finally {
    clearTimeout(timer);
    browser.kill();
    await closed;
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
    await rm(profile,{recursive:true,force:true});
}
