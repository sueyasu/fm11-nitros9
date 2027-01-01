#!/usr/bin/env python3
"""Verify FM-11 D88 geometry, boot placement and RBF payload for both levels.

Without arguments, test both D88 builders with deterministic synthetic input.
With --built, also test all eight images produced by build-images.sh.
"""
import argparse
from pathlib import Path
import random
import shutil
import struct
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
HELPER = ROOT / "scripts/fm11/helper"
HEADER = 0x2B0


def run(script, *args):
    subprocess.run([sys.executable, str(HELPER / script), *map(str, args)],
                   check=True, stdout=subprocess.DEVNULL)


def check(image, media, rbf, ipl, boot, level):
    cylinders, spt, dtype = (77, 26, 0x20) if media == "2hd" else (40, 16, 0)
    data = image.read_bytes()
    assert len(data) == HEADER + cylinders * 2 * spt * 272
    assert struct.unpack_from("<I", data, 0x1C)[0] == len(data)
    assert data[0x1B] == dtype
    offsets = struct.unpack_from("<164I", data, 0x20)
    pos = HEADER
    payload = bytearray()
    for track in range(cylinders * 2):
        assert offsets[track] == pos, (image, track, "offset")
        c, h = divmod(track, 2)
        for r in range(1, spt + 1):
            assert struct.unpack_from("<BBBBHBBB5sH", data, pos) == (
                c, h, r, 1, spt, 0, 0, 0, bytes(5), 256
            ), (image, c, h, r)
            payload.extend(data[pos + 16:pos + 272])
            pos += 272
    assert not any(offsets[cylinders * 2:])
    assert pos == len(data)
    slots = spt * 256
    boot = boot.ljust((17 if level == 1 else 21) * 256, b"\0")
    if media == "2hd":
        expected = ipl.ljust(slots, b"\0") + boot.ljust(slots, b"\0")
    else:
        expected = (ipl.ljust(1024, b"\0") + boot).ljust(2 * slots, b"\0")
    assert payload[:2 * slots] == expected, (image, "IPL/boottrack")
    assert payload[2 * slots:] == rbf, (image, "RBF payload")
    print(f"PASS {image.name}: {cylinders*2*spt} MFM sectors, boot and RBF match")


def synthetic(tmp):
    rng = random.Random(11)
    for level in (1, 2):
        for media, cylinders, spt in (("2d", 40, 16), ("2hd", 77, 26)):
            rbf, ipl, boot = (tmp / x for x in ("rbf", "ipl", "boot"))
            rbf.write_bytes(rng.randbytes((cylinders - 1)*2*spt*256))
            ipl.write_bytes(rng.randbytes(512))
            boot.write_bytes(rng.randbytes((17 if level == 1 else 21)*256))
            image = tmp / f"synthetic-l{level}-{media}.d88"
            if level == 1:
                run("l1-make-d88.py", media, rbf, ipl, boot, image)
            else:
                run("l2-make-d88.py", rbf, ipl, boot, image, "--media", media)
            check(image, media, rbf.read_bytes(), ipl.read_bytes(), boot.read_bytes(), level)


def built(tmp):
    for level in (1, 2):
        for cpu in ("6809", "6309"):
            out = ROOT / f"level{level}/fm11" / (
                f"build-minimal-{cpu}" if level == 1 else f"build-core-{cpu}")
            for media in ("2d", "2hd"):
                name = f"fm11-l{level}-{cpu}-{media}"
                image = ROOT / (name + ".d88")
                rbf = tmp / "patched.rbf"
                shutil.copyfile(ROOT / (name + ".rbf"), rbf)
                run("patch-boot-descriptor.py", rbf)
                run("patch-rbf-floppy.py", rbf, media)
                ipl = (out / f"ipl-{media}.bin").read_bytes()
                boot = (out / (f"boottrack-{media}.bin" if level == 1 else
                               f"kerneltrack-{media}")).read_bytes()
                assert len(ipl) <= 512
                assert (out / f"IPL.{media.upper()}").read_bytes() == ipl.ljust(1024, b"\0")
                check(image, media, rbf.read_bytes(), ipl, boot, level)


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--built", action="store_true")
    args = ap.parse_args()
    with tempfile.TemporaryDirectory() as d:
        synthetic(Path(d))
        if args.built:
            built(Path(d))
