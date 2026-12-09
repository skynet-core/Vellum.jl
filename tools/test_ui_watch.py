#!/usr/bin/env python3
"""End-to-end watch test in a disposable checkout; no project files are edited."""
import os
import re
import shutil
import signal
import subprocess
import tempfile
import threading
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def wait_for(predicate, seconds=120):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        result = predicate()
        if result:
            return result
        time.sleep(0.1)
    raise AssertionError("timed out waiting for watch server")


def main():
    with tempfile.TemporaryDirectory(prefix="vellum-watch-test-") as temp:
        root = Path(temp)
        for directory in ("src", "ext", "packages/VellumUI", "packages/VellumCanvasViews", "test/fixtures"):
            shutil.copytree(ROOT / directory, root / directory)
        for name in ("Project.toml", "Manifest.toml", "Manifest-v1.13.toml", "NOTICE", "LICENSE", "tutorials/ui_demo.jl", "public/playground/Project.toml", "public/playground/Manifest.toml", "public/playground/Manifest-v1.13.toml", "public/playground/render.jl", "public/playground/catalog.jl", "docs/lessons.jl", "tools/cli.jl", "tools/ui_watch.jl", "tools/ui_watch_worker.jl"):
            target = root / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / name, target)
        proc = subprocess.Popen(["julia", "tools/cli.jl", "serve", "ui", "--watch", "--port", "0"], cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1, start_new_session=True)
        lines = []
        def collect():
            for line in proc.stdout:
                lines.append(line)
                if os.environ.get("VELLUM_WATCH_TEST_VERBOSE"):
                    print(line, end="", flush=True)
        reader = threading.Thread(target=collect, daemon=True)
        reader.start()
        try:
            url = wait_for(lambda: next((m.group(0) for line in lines if (m := re.search(r"http://127\.0\.0\.1:\d+/", line))), None))
            def get():
                try:
                    return urllib.request.urlopen(url, timeout=3).read().decode()
                except OSError:
                    return ""
            wait_for(lambda: "version=1" in get())
            pids = lambda: [int(m.group(1)) for line in lines if (m := re.search(r"Watch worker PID (\d+)",line))]
            pid = pids()[-1]
            events = []
            def subscribe():
                with urllib.request.urlopen(url + "__vellum_events?version=1", timeout=120) as response:
                    for line in response:
                        if line.startswith(b"data:"):
                            events.append(line.decode().strip())
                            return
            listeners = [threading.Thread(target=subscribe) for _ in range(2)]
            for listener in listeners:
                listener.start()
            lesson = root / "tutorials/ui_demo.jl"
            original = lesson.read_text()
            changed = original.replace('entered_name = "Mira"', 'entered_name = "Watch Proof"')
            assert changed != original
            time.sleep(0.3)  # Allow both browser streams to subscribe.
            replacement = lesson.with_suffix(".jl.tmp")
            replacement.write_text(changed)
            start = time.monotonic()
            os.replace(replacement, lesson)
            wait_for(lambda: "Watch Proof" in get())
            print("Warm lesson save to render:", round(time.monotonic()-start, 2), "seconds")
            for listener in listeners:
                listener.join(10)
            assert events == ["data: 2", "data: 2"]
            assert pids() == [pid], "lesson edit restarted the worker"
            before = get()
            lesson.write_text(changed + "\nfunction (\n")
            wait_for(lambda: any("UI rebuild failed" in line for line in lines))
            assert get() == before, "failed export replaced the last good page"
            lesson.write_text(changed.replace("Watch Proof", "Watch Recovery"))
            wait_for(lambda: "Watch Recovery" in get())
            assert pids() == [pid], "lesson recovery restarted the worker"
            method = root / "packages/VellumUI/src/code_example.jl"
            source = method.read_text()
            updated = source.replace('add(Label(:heading,"Example")', 'add(Label(:heading,"Revise Proof")')
            assert updated != source
            method.write_text(updated)
            wait_for(lambda: "Revise Proof" in get())
            assert pids() == [pid], "ordinary method edit restarted the worker"
            constant = root / "packages/VellumUI/src/desktop_content.jl"
            source = constant.read_text()
            updated = source.replace("Welcome to Vellum", "Welcome to Watch Proof")
            assert updated != source
            constant.write_text(updated)
            wait_for(lambda: "Welcome to Watch Proof" in get(), 180)
            assert len(pids()) > 1 and pids()[-1] != pid, "browser constant did not restart the worker"
            print("SSE, last-good recovery, Revise method update, and constant restart passed")
        finally:
            os.killpg(proc.pid, signal.SIGINT)
            try:
                proc.wait(timeout=20)
            except subprocess.TimeoutExpired:
                os.killpg(proc.pid, signal.SIGKILL)
                proc.wait()
                raise AssertionError("watch server did not stop on Ctrl-C")
            reader.join(5)
            if proc.returncode not in (0, -signal.SIGINT):
                print("".join(lines[-40:]))
                raise AssertionError(f"watch server exited with {proc.returncode}")


if __name__ == "__main__":
    main()
