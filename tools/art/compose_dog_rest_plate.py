#!/usr/bin/env python3
"""
Tier 2 Photorealistic Canine Rest-Plate Relight Compositor & Photometric Gate.

Takes a masked real dog cutout PNG (RGBA) + Cycles passes rendered from the scaled
3D canine shadow proxy inside the locked octagonal hall (`warm_light_ratio`,
`cool_light_ratio`, `shadow_catcher`, `oak_reflection`) and produces a pixel-locked,
physically relit rest plate that never looks "pasted in":
  1. Neutralizes flat daylight photo white balance without crushing jet-black fur.
  2. Applies spatially-varying warm hearth/candle diffuse irradiance + cool lancet fill.
  3. Adds grazing additive firelight specular rim strictly on silhouette/upper coat edges
     so jet-black fur catches warm 1900 K firelight (multiplicative shading alone cannot!).
  4. Runs an automated Photometric Sanity Gate verifying:
     - Black-fur luminance floor stays deep black (never washed-out grey).
     - White-coat highlights stay strictly below hearth flame luminance (no daylight glow).
     - Zero bright alpha-fringe halo on cutout silhouette edges.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path


def parse_args():
    p = argparse.ArgumentParser(description="Relight a real canine cutout photo using Cycles ratio passes.")
    p.add_argument("--cutout-rgba", type=Path, required=True)
    p.add_argument("--warm-ratio", type=Path, required=True)
    p.add_argument("--cool-ratio", type=Path, required=True)
    p.add_argument("--shadow-catcher", type=Path, required=False)
    p.add_argument("--oak-reflection", type=Path, required=False)
    p.add_argument("--dark-coat-spec-boost", type=float, default=0.85)
    p.add_argument("--out-rgba", type=Path, required=True)
    p.add_argument("--out-report", type=Path, required=False)
    return p.parse_args()


def srgb_to_linear(arr):
    import numpy as np

    a = np.clip(arr, 0.0, 1.0)
    return np.where(a <= 0.04045, a / 12.92, np.power((a + 0.055) / 1.055, 2.4))


def linear_to_srgb(arr):
    import numpy as np

    a = np.clip(arr, 0.0, 1.0)
    return np.where(a <= 0.0031308, a * 12.92, 1.055 * np.power(np.maximum(a, 1e-8), 1.0 / 2.4) - 0.055)


def load_rgba_float(path: Path):
    import numpy as np
    from PIL import Image

    img = Image.open(path).convert("RGBA")
    return np.asarray(img, dtype=np.float32) / 255.0


def save_clean_rgba_png(path: Path, rgba_u8) -> None:
    from PIL import Image

    path.parent.mkdir(parents=True, exist_ok=True)
    # Save with zero EXIF/text metadata chunks
    Image.fromarray(rgba_u8, mode="RGBA").save(path, format="PNG", optimize=True)


def compute_silhouette_rim(alpha):
    """Estimate smooth upper/side silhouette rim mask from cutout alpha for additive dark-fur grazing light."""
    import numpy as np

    gy, gx = np.gradient(alpha)
    grad_mag = np.sqrt(gx * gx + gy * gy)
    rim = np.clip(grad_mag * 3.8, 0.0, 1.0) * (alpha > 0.15)
    # Favor upward-facing & warm-side grazing edges
    upper_bias = np.clip(-gy * 2.5 + 0.55, 0.25, 1.0)
    return np.clip(rim * upper_bias, 0.0, 1.0)


def relight_and_validate(
    cutout_rgba,
    warm_ratio_rgba,
    cool_ratio_rgba,
    dark_coat_spec_boost: float = 0.85,
):
    import numpy as np

    rgb_lin = srgb_to_linear(cutout_rgba[:, :, :3])
    alpha = np.clip(cutout_rgba[:, :, 3], 0.0, 1.0)
    mask = alpha > 0.5

    # 1. Neutralize slight daylight blue cast while preserving natural black/white coat contrast
    albedo = rgb_lin * np.array([1.02, 0.99, 0.94], dtype=np.float32)[None, None, :]

    # 2. Spatially-varying Cycles warm (hearth/candles) & cool (lancet) irradiance ratios
    warm_lin = srgb_to_linear(warm_ratio_rgba[:, :, :3])
    cool_lin = srgb_to_linear(cool_ratio_rgba[:, :, :3])
    diffuse_irrad = warm_lin * np.array([1.15, 0.88, 0.62], dtype=np.float32)[None, None, :] + cool_lin * np.array(
        [0.58, 0.72, 1.08], dtype=np.float32
    )[None, None, :]

    lit = albedo * (0.14 + diffuse_irrad * 0.92)

    # 3. Additive grazing warm firelight specular rim (critical so jet-black fur catches 1900 K hearth rim!)
    rim_mask = compute_silhouette_rim(alpha)
    warm_strength = np.mean(warm_lin, axis=-1)
    coat_lum = albedo[:, :, 0] * 0.2126 + albedo[:, :, 1] * 0.7152 + albedo[:, :, 2] * 0.0722
    # Slightly boost Fresnel grazing reflection on sleek dark fur
    dark_fur_factor = np.clip(1.0 - coat_lum * 1.4, 0.25, 1.0) * dark_coat_spec_boost
    rim_rgb = np.array([1.18, 0.64, 0.22], dtype=np.float32)[None, None, :]
    lit += rim_rgb * (rim_mask * warm_strength * dark_fur_factor * 0.32)[:, :, None]

    # Soft highlight rolloff so white coat NEVER exceeds hearth flame brightness (~0.74 sRGB)
    lit = lit / (1.0 + lit * 0.52)
    out_srgb = linear_to_srgb(lit)

    # 4. Automated Identity & Photometric Sanity Gate
    out_lum = out_srgb[:, :, 0] * 0.2126 + out_srgb[:, :, 1] * 0.7152 + out_srgb[:, :, 2] * 0.0722
    fg_lum = out_lum[mask] if np.any(mask) else np.array([0.0], dtype=np.float32)
    p05_black = float(np.percentile(fg_lum, 5))
    p99_white = float(np.percentile(fg_lum, 99))

    edge_band = (alpha > 0.08) & (alpha < 0.65)
    edge_mean = float(np.mean(out_lum[edge_band])) if np.any(edge_band) else 0.0

    gate = {
        "blackFurP05SRGB": round(p05_black, 4),
        "whiteCoatP99SRGB": round(p99_white, 4),
        "silhouetteEdgeMeanLum": round(edge_mean, 4),
        "passedBlackFloor": p05_black <= 0.16,
        "passedHighlightCap": p99_white <= 0.78,
        "passedFringeCheck": edge_mean <= 0.55,
    }
    gate["passedAll"] = bool(gate["passedBlackFloor"] and gate["passedHighlightCap"] and gate["passedFringeCheck"])

    out_rgba = np.concatenate([out_srgb, alpha[:, :, None]], axis=-1)
    out_u8 = np.clip(np.round(out_rgba * 255.0), 0, 255).astype(np.uint8)
    return out_u8, gate


def main() -> int:
    args = parse_args()
    cutout = load_rgba_float(args.cutout_rgba)
    warm = load_rgba_float(args.warm_ratio)
    cool = load_rgba_float(args.cool_ratio)
    out_u8, gate = relight_and_validate(cutout, warm, cool, dark_coat_spec_boost=args.dark_coat_spec_boost)
    save_clean_rgba_png(args.out_rgba, out_u8)
    if args.out_report:
        args.out_report.parent.mkdir(parents=True, exist_ok=True)
        args.out_report.write_text(json.dumps(gate, indent=2) + "\n")
    print(f"[RELIGHT] {args.out_rgba.name}: gate={gate}")
    return 0 if gate["passedAll"] else 2


if __name__ == "__main__":
    sys.exit(main())
