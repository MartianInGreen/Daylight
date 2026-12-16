#!/usr/bin/env python3
"""Fullscreen grid of isolated Umbriel toplevels. Never capture an output."""
import json
import math
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path


def capture(workspace, ids):
    windows = json.loads(subprocess.check_output(['umbriel', 'windows', '--json'], timeout=2))
    available = {w['id'] for w in windows if w.get('workspace') == workspace}
    frames = []
    for identifier in ids:
        frame = None
        if identifier in available:
            try:
                frame = subprocess.check_output(
                    ['grim', '-T', identifier, '-t', 'jpeg', '-q', '90', '-'],
                    stderr=subprocess.DEVNULL, timeout=1,
                )
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                pass  # A closed or unavailable toplevel leaves its tile black.
        frames.append(frame)
    if not any(frames):
        raise RuntimeError('No selected windows could be captured. Check the selection and grim -T support.')
    return frames


def main(data, target, workspace, encoded):
    import gi
    gi.require_version('Gtk', '4.0')
    from gi.repository import Gtk, Gdk, GLib

    ids = json.loads(encoded)
    if not isinstance(ids, list) or not ids or not all(isinstance(i, str) and i for i in ids):
        raise ValueError('Select at least one window.')
    monitors = Gdk.Display.get_default().get_monitors()
    monitor = next((m for m in monitors if m.get_connector() == target), None)
    if monitor is None:
        raise RuntimeError('Destination monitor unavailable.')

    loop = GLib.MainLoop()
    window = Gtk.Window(title='Noctalia Workspace Mirror')
    window.set_decorated(False)
    window.connect('close-request', lambda *_: loop.quit())
    css = Gtk.CssProvider()
    css.load_from_data(b'window { background: black; }')
    Gtk.StyleContext.add_provider_for_display(window.get_display(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
    grid = Gtk.Grid(column_homogeneous=True, row_homogeneous=True)
    window.set_child(grid)
    tiles = []
    columns = math.ceil(math.sqrt(len(ids)))
    for index in range(len(ids)):
        tile = Gtk.Picture(hexpand=True, vexpand=True, can_shrink=True)
        grid.attach(tile, index % columns, index // columns, 1, 1)
        tiles.append(tile)
    window.fullscreen_on_monitor(monitor)
    window.present()

    run = Path(data) / 'mirror.run'
    frozen = Path(data) / 'frozen'
    pending = None
    failed = False
    discard = False

    def tick():
        nonlocal pending, failed, discard
        if not run.exists():
            loop.quit()
            return False
        try:
            if frozen.read_text().strip() != '0':
                discard = True
                return True
            if pending is not None:
                if not pending.done():
                    return True
                if not discard:
                    for tile, frame in zip(tiles, pending.result()):
                        texture = Gdk.Texture.new_from_bytes(GLib.Bytes.new(frame)) if frame else None
                        tile.set_paintable(texture)
            discard = False
            pending = worker.submit(capture, workspace, ids)
            return True
        except Exception as error:
            print(error, file=sys.stderr)
            failed = True
            loop.quit()
            return False

    with ThreadPoolExecutor(max_workers=1) as worker:
        GLib.timeout_add(100, tick)
        print('started')
        loop.run()
        window.destroy()
    print('failed:capture' if failed else 'exited:0' if run.exists() else 'stopped')


if __name__ == '__main__':
    try:
        main(*sys.argv[1:])
    except Exception as error:
        print(error, file=sys.stderr)
        print('failed:windows')
