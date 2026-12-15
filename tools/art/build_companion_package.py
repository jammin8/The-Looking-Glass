#!/usr/bin/env python3
import argparse
import json
import re
import struct
import tempfile
import zipfile
from pathlib import Path

POSES = ("rest_loaf", "rest_loaf_blink", "sit_window", "walk_right_01", "walk_right_02", "walk_right_03")


def sprite(path):
    data = path.read_bytes()
    if len(data) > 8 * 1024 * 1024 or data[:8] != b"\x89PNG\r\n\x1a\n" or data[16:29] != struct.pack(">IIBBBBB", 1024, 1024, 8, 6, 0, 0, 0):
        raise ValueError(f"Expected a 1024-square RGBA8 PNG for {path.name}")
    result = bytearray(data[:8])
    offset = 8
    while offset + 12 <= len(data):
        size, kind = struct.unpack_from(">I4s", data, offset)
        end = offset + size + 12
        if end > len(data):
            break
        if kind in (b"IHDR", b"IDAT", b"IEND", b"sRGB", b"gAMA", b"cHRM"):
            result.extend(data[offset:end])
        if kind == b"IEND":
            return bytes(result)
        offset = end
    raise ValueError("Incomplete PNG")


def build(output, folders):
    ids = [folder.name for folder in folders]
    if not 1 <= len(ids) <= 3 or len(set(i.lower() for i in ids)) != len(ids):
        raise ValueError("Choose one to three distinct companion directories")
    if any(not re.fullmatch("[A-Za-z0-9][A-Za-z0-9_-]{0,63}", i) for i in ids):
        raise ValueError("Use a simple companion ID as the directory name")
    manifest = dict(schemaVersion=1, packageID="winter-hall-companions", packageVersion="1",
                    minimumEngineVersion="0.1.0", canvas=dict(width=2048, height=1536, orientation="landscape"),
                    scenePath="scene.json", lightingPath="lighting.json", eventsPath="events.json",
                    characterManifestPaths=[f"Dogs/{i}.json" for i in ids])
    if output.suffix != ".lppkg" or output.exists():
        raise ValueError("Choose a new .lppkg file")
    with tempfile.TemporaryDirectory(dir=output.parent) as stage:
        temp = Path(stage) / "package"
        with zipfile.ZipFile(temp, "x", compression=zipfile.ZIP_STORED) as archive:
            archive.writestr("manifest.json", json.dumps(manifest))
            for item in ("scene", "lighting", "events"):
                archive.writestr(item + ".json", json.dumps({"source": "bundled"}))
            for folder, identifier in zip(folders, ids):
                archive.writestr(f"Dogs/{identifier}.json", json.dumps(dict(id=identifier, name=identifier.capitalize())))
                for pose in POSES:
                    file = folder / f"{identifier}_{pose}.png"
                    archive.writestr(f"Dogs/{identifier}/{file.name}", sprite(file))
        temp.chmod(0o600)
        output.hardlink_to(temp)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("folders", type=Path, nargs="+")
    args = parser.parse_args()
    build(args.output, args.folders)
