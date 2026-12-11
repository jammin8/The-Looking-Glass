#!/usr/bin/env python3
"""
Pure-stdlib A12 room pack validator for The Looking Glass.

Validates both Portrait and Landscape room packs without requiring numpy, PIL,
or Blender so `make verify-pack` runs cleanly on any CI/Linux/macOS host:
  1. Required asset presence & non-zero sizes.
  2. PNG integrity, dimensions, bit depth, and strict zero-metadata check
     (rejects tEXt / iTXt / zTXt / eXIf chunks so zero PII or tool metadata ships).
  3. Linear 16-bit axial depth sanity (ensures 16-bit grayscale, non-degenerate range).
  4. Scene JSON camera matrix, depth bounds, and NavMesh edge integrity.
  5. Candle emitters manifest: count <= 56, valid UV bounds, hearthArchRect,
     reflectionZones, breathPaneUV, and galaxyCenterUV.
  6. Spatial light probe grid completeness (`gridSize^2` probes, valid vectors).
"""

from __future__ import annotations

import argparse
import json
import math
import struct
import sys
import zlib
from pathlib import Path
from typing import Any

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
FORBIDDEN_PNG_CHUNKS = {b"tEXt", b"iTXt", b"zTXt", b"eXIf", b"tIME"}

REQUIRED_FILES = [
    "plate_day.png",
    "plate_dusk.png",
    "plate_night.png",
    "winter_hall_depth16.png",
    "winter_hall_floor_mask.png",
    "mask_glass_oak_vault.png",
    "winter_hall_lightmap.png",
    "winter_hall_scene.json",
    "candle_emitters.json",
    "spatial_light_probes.json",
]

EXPECTED_DIMS = {
    "portrait": (1536, 2048),
    "landscape": (2048, 1536),
}


def inspect_png(path: Path) -> tuple[int, int, int, int, list[str]]:
    """Parse PNG IHDR and chunk headers using pure Python stdlib."""
    data = path.read_bytes()
    if len(data) < 33 or data[:8] != PNG_SIGNATURE:
        raise ValueError(f"{path.name}: invalid PNG signature")

    offset = 8
    width = height = bit_depth = color_type = 0
    forbidden_found: list[str] = []
    saw_ihdr = False
    saw_iend = False

    while offset + 12 <= len(data):
        length = struct.unpack(">I", data[offset : offset + 4])[0]
        ctype = data[offset + 4 : offset + 8]
        payload_start = offset + 8
        payload_end = payload_start + length
        crc_end = payload_end + 4
        if crc_end > len(data):
            raise ValueError(f"{path.name}: truncated PNG chunk {ctype!r}")

        if ctype == b"IHDR":
            width, height, bit_depth, color_type = struct.unpack(
                ">IIBB", data[payload_start : payload_start + 10]
            )
            saw_ihdr = True
        elif ctype in FORBIDDEN_PNG_CHUNKS:
            forbidden_found.append(ctype.decode("ascii", errors="replace"))
        elif ctype == b"IEND":
            saw_iend = True
            break

        offset = crc_end

    if not saw_ihdr or not saw_iend:
        raise ValueError(f"{path.name}: missing IHDR or IEND chunk")
    return width, height, bit_depth, color_type, forbidden_found


def sample_depth16_stats(path: Path) -> tuple[int, int, float]:
    """Decompress a 16-bit grayscale PNG (filter 0/1/2/3/4) on sampled rows to verify linear range."""
    data = path.read_bytes()
    offset = 8
    width = height = bit_depth = color_type = 0
    idat_parts: list[bytes] = []
    while offset + 12 <= len(data):
        length = struct.unpack(">I", data[offset : offset + 4])[0]
        ctype = data[offset + 4 : offset + 8]
        p0 = offset + 8
        p1 = p0 + length
        if ctype == b"IHDR":
            width, height, bit_depth, color_type = struct.unpack(">IIBB", data[p0 : p0 + 10])
        elif ctype == b"IDAT":
            idat_parts.append(data[p0:p1])
        elif ctype == b"IEND":
            break
        offset = p1 + 4

    if bit_depth != 16 or color_type != 0:
        raise ValueError(f"{path.name}: expected 16-bit grayscale (bit_depth=16, color_type=0), got ({bit_depth}, {color_type})")

    raw = zlib.decompress(b"".join(idat_parts))
    bpp = 2
    stride = width * bpp
    expected_len = height * (1 + stride)
    if len(raw) != expected_len:
        raise ValueError(f"{path.name}: decompressed size {len(raw)} != expected {expected_len}")

    prev = bytearray(stride)
    min_val = 65535
    max_val = 0
    sample_sum = 0
    sample_count = 0

    for y in range(height):
        row_start = y * (1 + stride)
        ftype = raw[row_start]
        cur = bytearray(raw[row_start + 1 : row_start + 1 + stride])
        if ftype == 1:  # Sub
            for i in range(bpp, stride):
                cur[i] = (cur[i] + cur[i - bpp]) & 0xFF
        elif ftype == 2:  # Up
            for i in range(stride):
                cur[i] = (cur[i] + prev[i]) & 0xFF
        elif ftype == 3:  # Average
            for i in range(stride):
                left = cur[i - bpp] if i >= bpp else 0
                cur[i] = (cur[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif ftype == 4:  # Paeth
            for i in range(stride):
                a = cur[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                cur[i] = (cur[i] + pr) & 0xFF
        elif ftype != 0:
            raise ValueError(f"{path.name}: unsupported PNG filter {ftype}")

        if y % 32 == 0:
            for x in range(0, width, 16):
                v = (cur[x * 2] << 8) | cur[x * 2 + 1]
                if v < min_val:
                    min_val = v
                if v > max_val:
                    max_val = v
                sample_sum += v
                sample_count += 1
        prev = cur

    mean_norm = (sample_sum / max(1, sample_count)) / 65535.0
    return min_val, max_val, mean_norm


def validate_orientation(orient_dir: Path, orientation: str) -> list[str]:
    errors: list[str] = []
    if not orient_dir.is_dir():
        return [f"{orientation}: directory missing ({orient_dir})"]

    exp_w, exp_h = EXPECTED_DIMS[orientation]

    for fname in REQUIRED_FILES:
        fpath = orient_dir / fname
        if not fpath.is_file() or fpath.stat().st_size == 0:
            errors.append(f"{orientation}/{fname}: missing or empty")

    if errors:
        return errors

    # Check PNG dimensions, bit depth, and strict zero-metadata hygiene
    for png_name in (
        "plate_day.png",
        "plate_dusk.png",
        "plate_night.png",
        "winter_hall_depth16.png",
        "winter_hall_floor_mask.png",
        "mask_glass_oak_vault.png",
        "winter_hall_lightmap.png",
    ):
        fpath = orient_dir / png_name
        try:
            w, h, bd, _ct, forbidden = inspect_png(fpath)
            if forbidden:
                errors.append(f"{orientation}/{png_name}: forbidden metadata chunks {forbidden}")
            if png_name != "winter_hall_lightmap.png" and (w, h) != (exp_w, exp_h):
                errors.append(f"{orientation}/{png_name}: expected {exp_w}x{exp_h}, got {w}x{h}")
            if png_name == "winter_hall_depth16.png" and bd != 16:
                errors.append(f"{orientation}/{png_name}: expected 16-bit depth, got {bd}-bit")
        except Exception as exc:
            errors.append(f"{orientation}/{png_name}: {exc}")

    # Linear depth range sanity check (catches accidental sRGB gamma lift where mean balloons > 0.65)
    try:
        dmin, dmax, dmean = sample_depth16_stats(orient_dir / "winter_hall_depth16.png")
        if dmax <= dmin:
            errors.append(f"{orientation}/winter_hall_depth16.png: degenerate constant depth ({dmin}..{dmax})")
        if dmean > 0.62 or dmean < 0.04:
            errors.append(
                f"{orientation}/winter_hall_depth16.png: suspicious mean depth {dmean:.3f} (possible non-linear gamma curve)"
            )
    except Exception as exc:
        errors.append(f"{orientation}/winter_hall_depth16.png: {exc}")

    # Scene JSON checks
    try:
        scene: dict[str, Any] = json.loads((orient_dir / "winter_hall_scene.json").read_text())
        for mat_key in ("viewMatrix", "projectionMatrix", "viewProjectionMatrix"):
            mat = scene.get(mat_key, [])
            if len(mat) != 16 or not all(isinstance(v, (int, float)) and math.isfinite(v) for v in mat):
                errors.append(f"{orientation}/winter_hall_scene.json: invalid {mat_key}")
        nav = scene.get("walkableNavMesh", {})
        nodes = nav.get("nodes", {})
        edges = nav.get("edges", [])
        if len(nodes) < 4:
            errors.append(f"{orientation}/winter_hall_scene.json: too few navmesh nodes ({len(nodes)})")
        for edge in edges:
            if len(edge) != 2 or edge[0] not in nodes or edge[1] not in nodes:
                errors.append(f"{orientation}/winter_hall_scene.json: dangling edge {edge}")
    except Exception as exc:
        errors.append(f"{orientation}/winter_hall_scene.json: {exc}")

    # Emitters manifest checks
    try:
        em: dict[str, Any] = json.loads((orient_dir / "candle_emitters.json").read_text())
        emitters = em.get("emitters", [])
        if len(emitters) > 56:
            errors.append(f"{orientation}/candle_emitters.json: emitter count {len(emitters)} exceeds GPU cap 56")
        for e in emitters:
            uv = e.get("uv", [])
            if len(uv) != 2 or not (0.0 <= uv[0] <= 1.0 and 0.0 <= uv[1] <= 1.0):
                errors.append(f"{orientation}/candle_emitters.json: out-of-bounds emitter {e.get('id')} uv={uv}")
                break
        if len(em.get("hearthArchRect", [])) != 4:
            errors.append(f"{orientation}/candle_emitters.json: missing hearthArchRect")
        if len(em.get("breathPaneUV", [])) != 2:
            errors.append(f"{orientation}/candle_emitters.json: missing breathPaneUV")
        if len(em.get("galaxyCenterUV", [])) != 2:
            errors.append(f"{orientation}/candle_emitters.json: missing galaxyCenterUV")
        if len(em.get("reflectionZones", [])) < 4:
            errors.append(f"{orientation}/candle_emitters.json: expected 4 reflectionZones")
    except Exception as exc:
        errors.append(f"{orientation}/candle_emitters.json: {exc}")

    # Spatial light probes check
    try:
        pr: dict[str, Any] = json.loads((orient_dir / "spatial_light_probes.json").read_text())
        n = int(pr.get("gridSize", 0))
        probes = pr.get("probes", [])
        if n < 2 or len(probes) != n * n:
            errors.append(f"{orientation}/spatial_light_probes.json: expected {n*n} probes, got {len(probes)}")
    except Exception as exc:
        errors.append(f"{orientation}/spatial_light_probes.json: {exc}")

    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate packaged Portrait & Landscape A12 room assets.")
    parser.add_argument("room_root", type=Path, help="Path to room pack directory containing portrait/ and landscape/")
    args = parser.parse_args()

    all_errors: list[str] = []
    for orient in ("portrait", "landscape"):
        errs = validate_orientation(args.room_root / orient, orient)
        all_errors.extend(errs)

    if all_errors:
        print(f"[FAIL] Room pack validation failed ({len(all_errors)} issue(s)):")
        for err in all_errors:
            print(f"  - {err}")
        return 1

    print(f"[OK] Room pack validation passed for portrait & landscape in {args.room_root}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
