"""Exercise egui's native Extra Viewport on an authenticated, private X server."""
import argparse
from contextlib import contextmanager
import csv
from datetime import datetime, timezone
import hashlib
import io
import json
import os
from pathlib import Path
import platform
import secrets
import select
import socket
import struct
import subprocess
import tempfile
import time

from Xlib import X, display, error, protocol
from Xlib.ext import xtest

SOURCE = 'd617d03e17911a5e54d48f0969ae40470bd10097'


def wait_for(probe, description, timeout=15):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        value = probe()
        if value:
            return value
        time.sleep(0.05)
    raise RuntimeError(f'Timed out waiting for {description}')


@contextmanager
def running(args, **options):
    process = subprocess.Popen(args, **options)
    try:
        yield process
    finally:
        process.terminate()
        try:
            process.wait(timeout=4)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()


def geometry(window):
    area = window.get_geometry()
    return [area.x, area.y, area.width, area.height]


def title(window):
    prop = window.get_full_property(window.display.get_atom('_NET_WM_NAME'), X.AnyPropertyType)
    return prop.value.decode('utf-8') if prop else ''


def capture(root, name, env):
    file = root / f'{name}.png'
    subprocess.run(['magick', 'import', '-silent', '-window', 'root', str(file)], check=True, env=env)
    return file


def registry_row(image, rect):
    # Locate the visible row in the right-hand picker. Its position varies between
    # native feature combinations and the published browser build.
    x, y, width, height = rect
    left, top = x + width - 160, y + 35
    png = subprocess.check_output(['magick', str(image), '-crop', f'160x{height-35}+{left}+{top}',
                                   '+repage', '-resize', '300%', '-colorspace', 'gray', 'png:-'])
    text = subprocess.check_output(['tesseract', 'stdin', 'stdout', '-l', 'eng', '--psm', '6', 'tsv'], input=png)
    words = list(csv.DictReader(io.StringIO(text.decode()), delimiter='\t'))
    word = next((w for w in words if 'viewport' in w['text'].lower()), None)
    if not word:
        raise RuntimeError(f'Extra Viewport missing from registry OCR: {[w["text"] for w in words if w["text"]]}')
    return [left + (int(word['left']) + int(word['width']) // 2) // 3,
            top + (int(word['top']) + int(word['height']) // 2) // 3]


def sample(image, x, y):
    return subprocess.check_output(['magick', str(image), '-format', f'%[pixel:p{{{x},{y}}}]', 'info:'], text=True)


def check(binary, output, scratch):
    # FamilyLocal with an empty number matches the private Xvfb -displayfd display.
    auth = scratch / 'authority'
    cookie = [socket.gethostname().encode(), b'', b'MIT-MAGIC-COOKIE-1', secrets.token_bytes(16)]
    auth.write_bytes(struct.pack('!H', 256) + b''.join(struct.pack('!H', len(f)) + f for f in cookie))
    auth.chmod(0o600)
    env = {**os.environ, 'XAUTHORITY': str(auth), 'XDG_RUNTIME_DIR': str(scratch),
           'XDG_CONFIG_HOME': str(scratch), 'XDG_DATA_HOME': str(scratch), 'XDG_CACHE_HOME': str(scratch),
           'LIBGL_ALWAYS_SOFTWARE': 'true', 'RUST_LOG': 'info,egui_glow=debug'}
    for var in ('WAYLAND_DISPLAY', 'WAYLAND_SOCKET'):
        env.pop(var, None)
    with (output / 'xvfb.log').open('w') as log, running(
            ['Xvfb', '-displayfd', '1', '-auth', str(auth), '-noreset', '-nolisten', 'tcp',
             '-screen', '0', '1560x1200x24'], stdout=subprocess.PIPE, stderr=log, env=env) as server:
        if not select.select([server.stdout], [], [], 10)[0]:
            raise RuntimeError('Xvfb failed to publish a display number')
        number = server.stdout.readline().strip()
        if not number.isdigit():
            raise RuntimeError(f'Xvfb did not start, see {output / "xvfb.log"}')
        env['DISPLAY'] = ':' + number.decode()
        # python-xlib reads XAUTHORITY from the process environment on connection.
        os.environ['XAUTHORITY'] = str(auth)
        connection = display.Display(env['DISPLAY'])
        try:
            with (output / 'app.log').open('w') as log, running([binary], env=env, stdout=log, stderr=log) as app:
                return interact(connection, app, env, output)
        finally:
            connection.close()


def interact(connection, app, env, output):
    root = connection.screen().root
    def find(fragment):
        if app.poll() is not None:
            raise RuntimeError(f'egui exited with {app.returncode}, see app.log')
        for window in root.query_tree().children:
            try:
                if fragment in title(window) and window.get_attributes().map_state == X.IsViewable:
                    return window
            except error.BadWindow:
                pass  # The app can destroy a child between listing it and reading its title.
        return None

    primary = wait_for(lambda: find('egui demo app'), 'main X11 toplevel')
    primary.set_input_focus(X.RevertToParent, X.CurrentTime)
    connection.sync()
    time.sleep(1)
    initial = capture(output, 'initial', env)
    rect = geometry(primary)
    spot = registry_row(initial, rect)
    sample_at = [rect[0] + rect[2] - 20, spot[1]]
    previous = sample(initial, *sample_at)
    def click():
        xtest.fake_input(connection, X.MotionNotify, x=spot[0], y=spot[1])
        connection.sync()
        xtest.fake_input(connection, X.ButtonPress, 1)
        connection.sync()
        time.sleep(0.08)
        xtest.fake_input(connection, X.ButtonRelease, 1)
        connection.sync()
        xtest.fake_input(connection, X.MotionNotify, x=1450, y=1100)
        connection.sync()

    click()
    child = wait_for(lambda: find('Extra Viewport'), 'separate Extra Viewport X11 toplevel')
    assert child.id != primary.id and child.query_tree().parent.id == root.id
    wm_class = primary.get_wm_class()
    assert wm_class and child.get_wm_class() == wm_class
    initial_child = geometry(child)
    time.sleep(0.4)
    opened = capture(output, 'opened', env)
    selected = sample(opened, *sample_at)
    assert selected != previous, f'Registry did not show the selected row: {selected}'
    moved = [520, 360, 560, 440]
    child.configure(x=moved[0], y=moved[1], width=moved[2], height=moved[3])
    connection.sync()
    wait_for(lambda: geometry(child) == moved, 'independent child move and resize')
    assert initial_child[:2] != moved[:2] and initial_child[2:] != moved[2:]
    assert geometry(primary) == rect
    time.sleep(0.3)
    capture(output, 'moved', env)
    protocols = connection.intern_atom('WM_PROTOCOLS')
    close = connection.intern_atom('WM_DELETE_WINDOW')
    assert close in child.get_wm_protocols()
    child.send_event(protocol.event.ClientMessage(window=child, client_type=protocols,
                                                  data=(32, [close, X.CurrentTime, 0, 0, 0])))
    connection.sync()
    wait_for(lambda: not find('Extra Viewport'), 'native window close')
    time.sleep(0.4)
    closed = capture(output, 'closed', env)
    cleared = sample(closed, *sample_at)
    assert cleared == previous, f'Registry did not return to its original state: {cleared}, {previous}'
    assert find('egui demo app').id == primary.id and geometry(primary) == rect
    click()
    reopened = wait_for(lambda: find('Extra Viewport'), 'reopen from cleared registry')
    assert reopened.id != child.id
    return {'wmClass': wm_class, 'rootWindow': hex(primary.id), 'rootGeometry': rect, 'childWindow': hex(child.id),
            'childTitle': title(reopened), 'childInitialGeometry': initial_child, 'childFinalGeometry': moved,
            'reopenedChildWindow': hex(reopened.id), 'registryClick': spot, 'registrySampleAt': sample_at,
            'registryPixels': {'cleared': previous, 'selected': selected, 'afterClose': cleared}}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('binary', type=Path)
    parser.add_argument('output', type=Path, default=Path('reports/egui-reference'), nargs='?')
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    dest = Path(tempfile.mkdtemp(dir=args.output, prefix='x11-'))
    print(f'Captures: {dest}', flush=True)
    with tempfile.TemporaryDirectory(prefix='egui-reference-display-') as directory:
        result = check(str(args.binary.resolve()), dest, Path(directory))
    with args.binary.open('rb') as binary:
        result.update(referenceSource=SOURCE, date=datetime.now(timezone.utc).isoformat(), os=platform.platform(),
                      binarySha256=hashlib.file_digest(binary, 'sha256').hexdigest())
    result['renderer'] = [line.strip() for line in (dest / 'app.log').read_text().splitlines()
                          if line.strip().startswith(('opengl version:', 'opengl renderer:', 'opengl vendor:'))]
    (dest / 'report.json').write_text(json.dumps(result, indent=2) + '\n')
    files = [*sorted(dest.glob('*.png')), dest / 'report.json', dest / 'app.log', dest / 'xvfb.log']
    with (dest / 'SHA256SUMS').open('w') as manifest:
        for file in files:
            with file.open('rb') as stream:
                manifest.write(f'{hashlib.file_digest(stream, "sha256").hexdigest()}  {file.name}\n')
    print(json.dumps(result, indent=2))
