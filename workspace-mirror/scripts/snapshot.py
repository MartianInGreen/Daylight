#!/usr/bin/env python3
"""Keep one recent frame of the mirrored source output in RAM/disk for freeze overlays."""
import os
import subprocess
import sys
import time

from PIL import Image

source = sys.argv[1]
data = sys.argv[2]
run_file = os.path.join(data, "mirror.run")
capture_flag = os.path.join(data, "capture.enabled")
path_file = os.path.join(data, "snapshot.path")
ppm_file = os.path.join(data, "snapshot.ppm")
tmp_image = os.path.join(data, "snapshot.tmp.jpg")
counter = 0
last_path = ""


def cleanup_old(keep):
    try:
        files = []
        for name in os.listdir(data):
            if name.startswith("snapshot-") and (name.endswith(".jpg") or name.endswith(".bmp")):
                full = os.path.join(data, name)
                try:
                    files.append((os.path.getmtime(full), full))
                except OSError:
                    pass
        files.sort(reverse=True)
        keep_set = {keep}
        for _, full in files[:2]:
            keep_set.add(full)
        for _, full in files:
            if full not in keep_set:
                try:
                    os.remove(full)
                except OSError:
                    pass
    except OSError:
        pass


while os.path.exists(run_file):
    if not os.path.exists(capture_flag):
        time.sleep(0.08)
        continue

    try:
        result = subprocess.run(
            ["grim", "-o", source, "-t", "ppm", ppm_file],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=2,
        )
        if result.returncode == 0 and os.path.exists(capture_flag) and os.path.exists(run_file):
            counter += 1
            image = Image.open(ppm_file).convert("RGB")
            image.save(tmp_image, "JPEG", quality=85)
            if os.path.exists(capture_flag) and os.path.exists(run_file):
                final = os.path.join(data, f"snapshot-{int(time.time() * 1000)}-{counter}.jpg")
                os.replace(tmp_image, final)
                tmp_path = path_file + ".tmp"
                with open(tmp_path, "w", encoding="utf-8") as handle:
                    handle.write(final)
                os.replace(tmp_path, path_file)
                last_path = final
                cleanup_old(final)
    except Exception:
        pass

    time.sleep(1.0)

for name in os.listdir(data) if os.path.isdir(data) else []:
    if name.startswith("snapshot-") and (name.endswith(".jpg") or name.endswith(".bmp")):
        try:
            os.remove(os.path.join(data, name))
        except OSError:
            pass
for name in (path_file, path_file + ".tmp", ppm_file, tmp_bmp):
    try:
        os.remove(name)
    except OSError:
        pass
