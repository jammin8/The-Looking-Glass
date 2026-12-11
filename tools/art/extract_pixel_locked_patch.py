#!/usr/bin/env python3
"""Extract a pixel-locked RGBA overlay patch from an in-situ render and its empty plate.

The in-situ render (e.g. the dog resting on the chaise) must be rendered from the exact
locked camera of the empty plate, so the only differing pixels are the subject, its contact
shadow and its reflection. The patch is written full-frame (same size as the plate) because
the Metal compositor samples it with the plate's own texture UVs.

    python3 tools/art/extract_pixel_locked_patch.py \
        --plate plate_dusk.png --in-situ proof.png --out dog_chair_patch.png \
        [--bbox x0,y0,x1,y1] [--threshold 5] [--feather 3]

Requires numpy and Pillow. Never commit the input or output images to the public repo.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image


def box_blur(a: np.ndarray, radius: int) -> np.ndarray:
    if radius <= 0:
        return a
    k = 2 * radius + 1
    for axis in (0, 1):
        pad = [(0, 0), (0, 0)]
        pad[axis] = (radius + 1, radius)
        c = np.cumsum(np.pad(a, pad, mode="edge"), axis=axis, dtype=np.float64)
        if axis == 0:
            a = (c[k:, :] - c[:-k, :]) / k
        else:
            a = (c[:, k:] - c[:, :-k]) / k
    return a.astype(np.float32)


def dilate(mask: np.ndarray, radius: int) -> np.ndarray:
    return box_blur(mask.astype(np.float32), radius) > 1e-4


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--plate", type=Path, required=True)
    p.add_argument("--in-situ", type=Path, required=True)
    p.add_argument("--out", type=Path, required=True)
    p.add_argument("--bbox", type=str, default=None, help="x0,y0,x1,y1 limit in plate pixels")
    p.add_argument("--threshold", type=float, default=5.0, help="8-bit max-channel difference")
    p.add_argument("--feather", type=int, default=3)
    p.add_argument("--report", type=Path, default=None)
    args = p.parse_args()

    plate = np.asarray(Image.open(args.plate).convert("RGB"), dtype=np.float32)
    situ = np.asarray(Image.open(args.in_situ).convert("RGB"), dtype=np.float32)
    if plate.shape != situ.shape:
        raise SystemExit(f"size mismatch: plate {plate.shape} vs in-situ {situ.shape}")

    diff = np.abs(situ - plate).max(axis=2)
    h, w = diff.shape
    limit = np.zeros_like(diff, dtype=bool)
    if args.bbox:
        x0, y0, x1, y1 = (int(v) for v in args.bbox.split(","))
        limit[max(0, y0):min(h, y1), max(0, x0):min(w, x1)] = True
    else:
        limit[:] = True

    # Background agreement outside the subject proves the render is pixel-locked.
    outside = diff[~limit] if args.bbox else diff
    core = (diff > args.threshold) & limit
    # Grow into faint contact shadow / fur fringe, then feather for an invisible seam.
    grown = dilate(core, 2) & limit & (diff > args.threshold * 0.4)
    alpha = np.clip(box_blur(grown.astype(np.float32), args.feather), 0.0, 1.0)
    alpha = np.where(core, 1.0, alpha)

    rgba = np.dstack([situ, alpha * 255.0]).round().clip(0, 255).astype(np.uint8)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(rgba, "RGBA").save(args.out, optimize=True)

    ys, xs = np.nonzero(alpha > 0.004)
    report = {
        "size": [w, h],
        "patch_bbox": [int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1] if len(xs) else None,
        "opaque_pixels": int((alpha > 0.5).sum()),
        "outside_bbox_max_diff": float(outside.max()) if outside.size else 0.0,
        "outside_bbox_mean_diff": float(outside.mean()) if outside.size else 0.0,
    }
    print(json.dumps(report))
    if args.report:
        args.report.write_text(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
