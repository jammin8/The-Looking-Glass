#!/usr/bin/env python3
"""
Extracts a clean, fur-feathered, zero-spill RGBA portrait sprite from a chroma-keyed
painted-realism dog plate (e.g. solid #00FF00 background), erodes 1 px per Fable's
anti-sticker specification, centers with balanced margins into a 1024x1024 RGBA PNG,
and strips all PNG metadata chunks.

Usage:
  python3 tools/art/extract_dog_sprite.py --in raw.png --out sprite.png --size 1024
"""

from __future__ import annotations

import argparse
import struct
from pathlib import Path

import numpy as np
from PIL import Image


def strip_png_metadata(path: Path) -> None:
    data = path.read_bytes()
    if not data.startswith(b"\x89PNG\r\n\x1a\n"):
        return
    out = bytearray(data[:8])
    offset = 8
    forbidden = {b"tEXt", b"zTXt", b"iTXt", b"eXIf"}
    while offset + 8 <= len(data):
        length = struct.unpack(">I", data[offset : offset + 4])[0]
        ctype = data[offset + 4 : offset + 8]
        end = offset + 12 + length
        if ctype not in forbidden:
            out.extend(data[offset:end])
        offset = end
        if ctype == b"IEND":
            break
    path.write_bytes(bytes(out))


def erode_1px(alpha: np.ndarray) -> np.ndarray:
    """Soft 1-pixel morphological minimum filter to remove any residual matte halo."""
    padded = np.pad(alpha, 1, mode="edge")
    return np.minimum.reduce(
        [
            padded[1:-1, 1:-1],
            padded[:-2, 1:-1],
            padded[2:, 1:-1],
            padded[1:-1, :-2],
            padded[1:-1, 2:],
        ]
    )


def compute_foreground_alpha(arr: np.ndarray) -> tuple[np.ndarray, np.ndarray, bool]:
    r, g, b = arr[:, :, 0], arr[:, :, 1], arr[:, :, 2]
    border = np.concatenate(
        [
            arr[:8, :8].reshape(-1, 3),
            arr[:8, -8:].reshape(-1, 3),
            arr[-8:, :8].reshape(-1, 3),
            arr[-8:, -8:].reshape(-1, 3),
        ],
        axis=0,
    )
    bg_rgb = np.median(border, axis=0)
    is_green_key = (bg_rgb[1] - max(bg_rgb[0], bg_rgb[2])) > 0.25

    if is_green_key:
        max_rb = np.maximum(r, b)
        green_excess = g - max_rb
        alpha = 1.0 - np.clip((green_excess - 0.08) / 0.22, 0.0, 1.0)
        g_despill = np.minimum(g, max_rb + 0.015)
        spill_blend = np.clip((green_excess - 0.02) / 0.14, 0.0, 1.0)
        g_clean = g * (1.0 - spill_blend) + g_despill * spill_blend
        rgb = np.stack([r, g_clean, b], axis=-1)
    else:
        dist = np.linalg.norm(arr - bg_rgb[None, None, :], axis=-1)
        alpha = np.clip((dist - 0.07) / 0.14, 0.0, 1.0)
        rgb = arr

    alpha = np.where(alpha < 0.06, 0.0, alpha)
    alpha = erode_1px(alpha)
    return rgb, alpha, is_green_key


def extract_sprite(src_path: Path, dst_path: Path, size: int = 1024, match_crop_from: Path | None = None) -> dict:
    img = Image.open(src_path).convert("RGB")
    arr = np.asarray(img, dtype=np.float32) / 255.0
    rgb, alpha, is_green_key = compute_foreground_alpha(arr)

    if match_crop_from is not None:
        ref_arr = np.asarray(Image.open(match_crop_from).convert("RGB"), dtype=np.float32) / 255.0
        _, ref_alpha, _ = compute_foreground_alpha(ref_arr)
        ys, xs = np.where(ref_alpha > 0.12)
    else:
        ys, xs = np.where(alpha > 0.12)

    if len(xs) == 0 or len(ys) == 0:
        raise RuntimeError(f"Foreground mask empty for {src_path}")

    x0, x1 = int(xs.min()), int(xs.max()) + 1
    y0, y1 = int(ys.min()), int(ys.max()) + 1
    crop_rgb = rgb[y0:y1, x0:x1]
    crop_a = alpha[y0:y1, x0:x1]

    ch, cw = crop_a.shape
    side = int(max(cw, ch) * 1.14)
    canvas = np.zeros((side, side, 4), dtype=np.float32)
    ox = (side - cw) // 2
    oy = (side - ch) // 2
    canvas[oy : oy + ch, ox : ox + cw, :3] = np.clip(crop_rgb, 0.0, 1.0)
    canvas[oy : oy + ch, ox : ox + cw, 3] = np.clip(crop_a, 0.0, 1.0)

    rgba_u8 = (np.clip(canvas, 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8)
    out_img = Image.fromarray(rgba_u8, mode="RGBA").resize((size, size), Image.Resampling.LANCZOS)
    dst_path.parent.mkdir(parents=True, exist_ok=True)
    out_img.save(dst_path, format="PNG")
    strip_png_metadata(dst_path)

    final_a = np.asarray(out_img)[:, :, 3]
    return {
        "width": size,
        "height": size,
        "green_key_used": bool(is_green_key),
        "opaque_pct": round(float((final_a > 240).mean() * 100.0), 1),
        "transparent_pct": round(float((final_a < 10).mean() * 100.0), 1),
        "edge_pct": round(float(((final_a >= 10) & (final_a <= 240)).mean() * 100.0), 1),
    }


def main() -> None:
    p = argparse.ArgumentParser(description="Extract clean fur-feathered RGBA dog sprite.")
    p.add_argument("--in", dest="src", required=True)
    p.add_argument("--out", dest="dst", required=True)
    p.add_argument("--size", type=int, default=1024)
    p.add_argument("--match-crop-from", default="", help="Reference raw image for pixel-locked crop alignment (e.g. blink pair)")
    args = p.parse_args()
    ref = Path(args.match_crop_from) if args.match_crop_from else None
    stats = extract_sprite(Path(args.src), Path(args.dst), size=args.size, match_crop_from=ref)
    print(f"Extracted {args.dst}: {stats}")


if __name__ == "__main__":
    main()
