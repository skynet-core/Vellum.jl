(() => {
    const trace = window.batchProfile = {frames:[], phase:"startup", gl:null, current:null, errors:[]};
    // Logical regions are clipped by the scene before it emits each command.
    trace.operation = (primitive, owner, clip) => {
        const sample = trace.current;
        if (!sample) return;
        const region = `${owner || "desktop"}:${clip.x},${clip.y},${clip.w},${clip.h}`;
        const counts = sample.regions[region] ??= {rectangle:0, label:0};
        counts[primitive]++;
        sample[primitive]++;
    };
    const canvas = HTMLCanvasElement.prototype;
    const getContext = canvas.getContext;
    canvas.getContext = function (kind, ...args) {
        const result = getContext.call(this, kind, ...args);
        if (kind === "webgl2" && result && !trace.gl) {
            trace.gl = result;
            trace.ext = result.getExtension("EXT_disjoint_timer_query_webgl2");
            const info = result.getExtension("WEBGL_debug_renderer_info");
            trace.renderer = result.getParameter(info?.UNMASKED_RENDERER_WEBGL ?? result.RENDERER);
        }
        return result;
    };
    const prototype = WebGL2RenderingContext.prototype;
    for (const [name, vertex, perCall] of [["drawArraysInstanced", 2, 3], ["drawElementsInstanced", 1, 4], ["drawArrays", 2, -1], ["drawElements", 1, -1]]) {
        const method = prototype[name];
        prototype[name] = function (...args) {
            const sample = trace.current;
            if (sample && trace.gl === this) {
                sample.draws++;
                sample.call_types[name] = (sample.call_types[name] || 0) + 1;
                sample.instances += perCall < 0 ? 1 : args[perCall];
                sample.vertices += args[vertex] * (perCall < 0 ? 1 : args[perCall]);
            }
            return method.apply(this, args);
        };
    }
    const flush = prototype.flush;
    prototype.flush = function () {
        if (trace.current && trace.gl === this) trace.current.flushes++;
        return flush.call(this);
    };
    for (const [name, sourceIndex] of [["bufferData", 1], ["bufferSubData", 2]]) {
        const method = prototype[name];
        prototype[name] = function (...args) {
            const sample = trace.current;
            const source = args[sourceIndex];
            if (sample && trace.gl === this && args[0] === this.ARRAY_BUFFER && ArrayBuffer.isView(source)) {
                sample.buffer_uploads++;
                sample.buffer_bytes += source.byteLength;
            }
            return method.apply(this, args);
        };
    }
    function collect(sample, gl, ext, query, submitted) {
        const fence = gl.fenceSync(gl.SYNC_GPU_COMMANDS_COMPLETE, 0);
        gl.flush();
        const poll = () => {
            if (gl.isContextLost() || gl.getParameter(ext.GPU_DISJOINT_EXT)) {
                trace.errors.push("WebGL timer disjoint or context lost");
                if (sample.gpu_ns === undefined) gl.deleteQuery(query);
                if (sample.completion_ms === undefined) gl.deleteSync(fence);
                return;
            }
            if (sample.completion_ms === undefined) {
                const result = gl.clientWaitSync(fence, 0, 0);
                if (result === gl.ALREADY_SIGNALED || result === gl.CONDITION_SATISFIED) {
                    sample.completion_ms = performance.now() - submitted;
                    gl.deleteSync(fence);
                }
            }
            if (sample.gpu_ns === undefined && gl.getQueryParameter(query, gl.QUERY_RESULT_AVAILABLE)) {
                sample.gpu_ns = gl.getQueryParameter(query, gl.QUERY_RESULT);
                gl.deleteQuery(query);
            }
            if (sample.gpu_ns === undefined || sample.completion_ms === undefined) setTimeout(poll, 0);
        };
        poll();
    }
    // Keep scene time repeatable while measuring work with the browser clock.
    const request = window.requestAnimationFrame;
    window.requestAnimationFrame = function (callback) {
        return request.call(this, () => {
            const stage = document.querySelector("main");
            const before = Number(stage?.dataset.frames || 0);
            const gl = trace.gl;
            const ext = trace.ext;
            const sample = {phase:trace.phase, rectangle:0, label:0, draws:0, instances:0,
                            vertices:0, flushes:0, buffer_uploads:0, buffer_bytes:0,
                            call_types:{}, regions:{}};
            trace.current = sample;
            const query = gl && ext ? gl.createQuery() : null;
            if (query) gl.beginQuery(ext.TIME_ELAPSED_EXT, query);
            const start = performance.now();
            try {
                callback(before * (1000 / 60));
            } finally {
                const submitted = performance.now();
                trace.current = null;
                if (query) gl.endQuery(ext.TIME_ELAPSED_EXT);
                const after = Number(stage?.dataset.frames || 0);
                if (after > before) {
                    sample.callback_ms = submitted - start;
                    sample.frame = after;
                    trace.frames.push(sample);
                    if (query) collect(sample, gl, ext, query, submitted);
                } else if (query) {
                    gl.deleteQuery(query);
                }
            }
        });
    };
})();
