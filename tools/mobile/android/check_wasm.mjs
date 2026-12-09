// Compare the public Vellum scene against the same Julia outputs checked on ARM64.
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';

const [wasm, oracle] = await Promise.all(process.argv.slice(2).map(path => readFile(path)));
const program = await WebAssembly.compile(wasm);
for (let level = 0; level <= 100; level += 10) {
    for (const direction of [-1, 1]) {
        const commands = [];
        const draw = (offset, length) => {
            const bytes = new Uint8Array(scene.memory.buffer, offset, length);
            commands.push(JSON.parse(new TextDecoder().decode(bytes)));
        };
        const {exports: scene} = await WebAssembly.instantiate(program, {vellum: {draw}});
        for (let i = 0; i < level / 10; i++) scene.dispatch(1);
        assert.equal(scene.current() * 10, level);
        const next = scene.dispatch(direction > 0 ? 1 : 0);
        const offset = ((level + 5) * 5 + direction + 2) * 8;
        assert.equal(next * 10, oracle.readInt32LE(offset));
        scene['scene' + (next + 1)]();
        const rgb = (oracle.readUInt32LE(offset + 4) & 0xffffff).toString(16).padStart(6, '0');
        assert.equal(commands.length, 1);
        assert.equal(commands[0].style.color, '#' + rgb);
    }
}
console.log('22 Vellum Wasm transitions and their rendered fill colors matched the Julia oracle');
