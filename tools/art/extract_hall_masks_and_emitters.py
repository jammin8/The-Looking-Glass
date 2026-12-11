#!/usr/bin/env python3
"""
Extracts pixel-accurate runtime masks & calibrated candle emitter registries for the
Living Gothic Hall (Portrait 1536x2048 & Landscape 2048x1536):

  1. mask_glass_oak.png (lossless RGB/RG8 at native resolution):
       - R: Open diamond-pane Gothic window glass (0 on stone tracery, leaded cames, mullions, furniture)
       - G: Visible varnished oak floorboards (from 1:1 3D winter_hall_floor_mask.png; 0 on Persian rug & furniture)
       - B: Starry vaulted ceiling & celestial Sun/Moon fresco mask (for subtle midnight gold glint & golden-hour lift)
  2. candle_emitters.json:
       - Up to 48 pixel-calibrated flame cores (buffet, dining table, corridor sconces, tree/hearth)
         verified against actual painted luminance peaks (excluding gold ornaments/stars), with
         Metal UV coordinates (bottom-left 0..1), radius, group ID, and deterministic flicker phase.
  3. Optional visual QA overlay (--qa-out) showing detected glass panes (cyan) & flame cores (magenta).

All output PNGs are metadata-stripped (zero EXIF/tEXt/iTXt/zTXt chunks).
"""

from __future__ import annotations

import argparse
import json
import math
import struct
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter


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


def extract_glass_mask(rgb: np.ndarray, orientation: str) -> np.ndarray:
    """
    Separates open blue-twilight leaded glass panes from dark diamond lead cames,
    stone mullions, carved tracery cusps, and foreground furniture.
    """
    h, w, _ = rgb.shape
    r, g, b = rgb[:, :, 0], rgb[:, :, 1], rgb[:, :, 2]

    # Cool blue-twilight predominance cleanly separates exterior window glass from warm candlelit stone!
    blue_excess = b - np.maximum(r * 0.92, g * 0.86)
    luma = 0.2126 * r + 0.7152 * g + 0.0722 * b

    # Local high-pass catches thin dark diamond lead lines (~2-5 px wide) inside the glass panes
    blur_luma = np.asarray(
        Image.fromarray((np.clip(luma, 0, 1) * 255).astype(np.uint8), mode="L").filter(ImageFilter.GaussianBlur(4.0)),
        dtype=np.float32,
    ) / 255.0
    local_ratio = luma / np.maximum(blur_luma, 0.04)

    # Open glass panes are noticeably cool-shifted AND brighter than adjacent dark lead cames
    is_cool_glass = np.clip((blue_excess + 0.005) / 0.075, 0.0, 1.0)
    not_lead_bar = np.clip((local_ratio - 0.78) / 0.18, 0.0, 1.0)
    not_black_stone = np.clip((luma - 0.06) / 0.10, 0.0, 1.0)
    raw_glass = is_cool_glass * not_lead_bar * not_black_stone

    # Restrict strictly to the two real window apertures (left Gothic lancet + far corridor lancet)
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    nx = xx / float(w)
    ny = yy / float(h)  # top-down 0..1

    if orientation == "portrait":
        # Left tall two-light Gothic lancet + far corridor arch window
        in_main = (nx >= 0.125) & (nx <= 0.320) & (ny >= 0.040) & (ny <= 0.652)
        in_far = (nx >= 0.530) & (nx <= 0.585) & (ny >= 0.575) & (ny <= 0.642)
    else:
        in_main = (nx >= 0.205) & (nx <= 0.355) & (ny >= 0.005) & (ny <= 0.508)
        in_far = (nx >= 0.562) & (nx <= 0.608) & (ny >= 0.420) & (ny <= 0.495)

    aperture = (in_main | in_far).astype(np.float32)
    glass = raw_glass * aperture

    # Clean tiny isolated noise speckles while preserving crisp diamond lead bars
    g_img = Image.fromarray((np.clip(glass, 0, 1) * 255).astype(np.uint8), mode="L")
    g_clean = g_img.filter(ImageFilter.GaussianBlur(0.6))
    return np.asarray(g_clean, dtype=np.float32) / 255.0


def extract_vault_and_fresco_mask(rgb: np.ndarray, glass_mask: np.ndarray, orientation: str) -> np.ndarray:
    """
    Soft mask covering the starry ribbed Gothic ceiling vault & painted Sun/Moon tympanum fresco
    (for whisper-subtle midnight gold star glints and golden-hour sun-meets-Sun warmth).
    """
    h, w, _ = rgb.shape
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    nx = xx / float(w)
    ny = yy / float(h)

    if orientation == "portrait":
        vault = np.clip((0.36 - ny) / 0.14, 0.0, 1.0) * np.clip((0.86 - nx) / 0.18, 0.0, 1.0)
        fresco = np.exp(-(((nx - 0.59) / 0.16) ** 2 + ((ny - 0.28) / 0.13) ** 2))
    else:
        vault = np.clip((0.18 - ny) / 0.10, 0.0, 1.0) * np.clip((0.76 - nx) / 0.16, 0.0, 1.0)
        fresco = np.exp(-(((nx - 0.60) / 0.13) ** 2 + ((ny - 0.17) / 0.14) ** 2))

    combined = np.clip(np.maximum(vault * 0.85, fresco), 0.0, 1.0) * (1.0 - np.clip(glass_mask * 2.0, 0.0, 1.0))
    return combined


def detect_candle_emitters(rgb: np.ndarray, orientation: str, max_emitters: int = 56) -> list[dict]:
    """
    Finds pixel-accurate glowing beeswax candle flame cores via true optical signature:
      - Hot white-cream flame core (R > 0.88, G > 0.74)
      - Warm golden-amber halo in the surrounding neighborhood (mean R-B > 0.16)
      - Rejects metallic brass drip-pans & candlestick stem glints directly underneath a flame!
    """
    h, w, _ = rgb.shape
    r, g, b = rgb[:, :, 0], rgb[:, :, 1], rgb[:, :, 2]

    # Hot flame core (allows pure white-hot 1.0/1.0/1.0 flame centers!)
    core_score = np.clip((r - 0.82) / 0.18, 0.0, 1.0) * np.clip((g - 0.68) / 0.30, 0.0, 1.0)
    # Warm golden halo around the core (distinguishes warm flames from cool window specular glints)
    warmth = np.clip(r - b, 0.0, 1.0)
    halo_warmth = np.asarray(
        Image.fromarray((warmth * 255).astype(np.uint8), mode="L").filter(ImageFilter.GaussianBlur(6.0)),
        dtype=np.float32,
    ) / 255.0
    flame_score = core_score * np.clip((halo_warmth - 0.12) / 0.22, 0.0, 1.0)

    # Suppress floor reflections & daybed highlights (flames sit strictly above the floor plane!)
    floor_cut_y = int(h * (0.665 if orientation == "portrait" else 0.565))
    flame_score[floor_cut_y:, :] = 0.0

    # Non-maximum suppression in an 11x11 window so closely-spaced candelabra & corridor sconces resolve individually
    score_u8 = (np.clip(flame_score, 0, 1) * 255).astype(np.uint8)
    dilated = np.asarray(Image.fromarray(score_u8, mode="L").filter(ImageFilter.MaxFilter(11)))
    peaks_y, peaks_x = np.where((score_u8 == dilated) & (score_u8 >= 115))

    candidates = []
    for py, px in zip(peaks_y.tolist(), peaks_x.tolist()):
        nx = px / float(w)
        ny = py / float(h)
        # Exclude exterior window glass & top pine gold star ornament
        if orientation == "portrait":
            if nx < 0.31 and ny < 0.56 and nx > 0.125:
                continue
            if nx > 0.84 and ny < 0.085:
                continue
            # Exclude buffet brass vase/apples below the two tall candlesticks
            if nx < 0.21 and ny > 0.605:
                continue
        else:
            if nx < 0.35 and ny < 0.48 and nx > 0.20:
                continue
            if nx < 0.21 and ny > 0.455:
                continue

        y0, y1 = max(0, py - 3), min(h, py + 4)
        x0, x1 = max(0, px - 3), min(w, px + 4)
        patch = flame_score[y0:y1, x0:x1]
        psum = float(patch.sum())
        if psum < 0.5:
            continue
        yy, xx = np.mgrid[y0:y1, x0:x1]
        cx = float((xx * patch).sum() / psum)
        cy = float((yy * patch).sum() / psum)
        strength = float(flame_score[py, px])

        # Classify into canonical physical light groups (0=buffet, 1=table, 2=corridor, 3=tree_or_hearth)
        if cx / w < 0.22:
            group_id, group_name = 0, "buffet"
        elif cx / w < 0.46:
            group_id, group_name = 1, "table"
        elif cx / w < 0.63:
            group_id, group_name = 2, "corridor"
        else:
            group_id, group_name = 3, "tree"

        candidates.append((strength, cx, cy, group_id, group_name))

    # Process top-to-bottom within strength priority so brass drip-pans directly below a flame are rejected cleanly!
    candidates.sort(key=lambda item: (-round(item[0], 2), item[2]))
    kept = []
    for strength, cx, cy, gid, gname in candidates:
        min_sep = 11.0 if gid in (1, 2) else 22.0
        if any(math.hypot(cx - k["px"], cy - k["py"]) < min_sep for k in kept):
            continue
        # Reject metallic brass drip-saucer / stem reflection directly beneath an already-accepted flame!
        if any(abs(cx - k["px"]) < 14.0 and 12.0 < (cy - k["py"]) < 68.0 for k in kept):
            continue
        idx = len(kept)
        base_rad = {0: 0.022, 1: 0.015, 2: 0.009, 3: 0.018}[gid]
        kept.append(
            {
                "id": f"{gname}_{idx:02d}",
                "groupId": gid,
                "group": gname,
                "px": round(cx, 2),
                "py": round(cy, 2),
                "uv": [round(cx / w, 5), round(1.0 - cy / h, 5)],  # Metal bottom-left 0..1 UV!
                "radiusUV": round(base_rad * (0.85 + 0.30 * strength), 5),
                "intensity": round(strength, 3),
                "phaseSeed": round((idx * 1.6180339887) % 6.283185, 4),
            }
        )
        if len(kept) >= max_emitters:
            break

    return kept


def build_reflection_zones(orientation: str) -> list[dict]:
    """
    Maps each varnished oak-floor reflection streak directly to its parent light group
    so floor reflections pulse strictly in physical phase with their emitting source.
    Coordinates are Metal bottom-left 0..1 UV.
    """
    if orientation == "portrait":
        return [
            {"id": "oak_refl_buffet", "groupId": 0, "group": "buffet", "centerUV": [0.16, 0.16], "halfSizeUV": [0.09, 0.06], "tint": [1.0, 0.72, 0.34]},
            {"id": "oak_refl_window", "groupId": 4, "group": "window", "centerUV": [0.27, 0.20], "halfSizeUV": [0.09, 0.08], "tint": [0.46, 0.64, 1.0]},
            {"id": "oak_refl_table", "groupId": 1, "group": "table", "centerUV": [0.38, 0.21], "halfSizeUV": [0.08, 0.09], "tint": [1.0, 0.74, 0.36]},
            {"id": "oak_refl_corridor", "groupId": 2, "group": "corridor", "centerUV": [0.55, 0.27], "halfSizeUV": [0.06, 0.07], "tint": [1.0, 0.68, 0.32]},
            {"id": "oak_refl_right", "groupId": 3, "group": "tree_or_hearth", "centerUV": [0.64, 0.25], "halfSizeUV": [0.10, 0.07], "tint": [1.0, 0.66, 0.28]},
        ]
    return [
        {"id": "oak_refl_buffet", "groupId": 0, "group": "buffet", "centerUV": [0.19, 0.22], "halfSizeUV": [0.10, 0.08], "tint": [1.0, 0.72, 0.34]},
        {"id": "oak_refl_window", "groupId": 4, "group": "window", "centerUV": [0.33, 0.25], "halfSizeUV": [0.09, 0.10], "tint": [0.46, 0.64, 1.0]},
        {"id": "oak_refl_table", "groupId": 1, "group": "table", "centerUV": [0.43, 0.27], "halfSizeUV": [0.08, 0.11], "tint": [1.0, 0.74, 0.36]},
        {"id": "oak_refl_corridor", "groupId": 2, "group": "corridor", "centerUV": [0.59, 0.36], "halfSizeUV": [0.06, 0.08], "tint": [1.0, 0.68, 0.32]},
        {"id": "oak_refl_right", "groupId": 3, "group": "tree_or_hearth", "centerUV": [0.68, 0.35], "halfSizeUV": [0.10, 0.08], "tint": [1.0, 0.66, 0.28]},
    ]


def main() -> None:
    p = argparse.ArgumentParser(description="Extract lossless RG8 glass/oak/vault mask and calibrated candle emitters.")
    p.add_argument("--clean-plate", type=Path, required=True)
    p.add_argument("--floor-mask", type=Path, required=True)
    p.add_argument("--orientation", choices=["portrait", "landscape"], required=True)
    p.add_argument("--out", type=Path, required=True)
    p.add_argument("--qa-out", type=Path, default=None, help="Optional QA overlay PNG path")
    args = p.parse_args()

    out_dir = args.out.resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    rgb = np.asarray(Image.open(args.clean_plate).convert("RGB"), dtype=np.float32) / 255.0
    h, w, _ = rgb.shape
    oak = np.asarray(Image.open(args.floor_mask).convert("L").resize((w, h), Image.Resampling.BILINEAR), dtype=np.float32) / 255.0

    glass = extract_glass_mask(rgb, args.orientation)
    vault = extract_vault_and_fresco_mask(rgb, glass, args.orientation)

    # Pack lossless RGB8: R=open diamond glass, G=visible oak floor sheen, B=starry vault & Sun/Moon fresco
    packed = np.stack([glass, oak, vault], axis=-1)
    mask_path = out_dir / "mask_glass_oak_vault.png"
    Image.fromarray((np.clip(packed, 0, 1) * 255 + 0.5).astype(np.uint8), mode="RGB").save(mask_path, format="PNG")
    strip_png_metadata(mask_path)

    emitters = detect_candle_emitters(rgb, args.orientation)
    reflections = build_reflection_zones(args.orientation)
    emitters_path = out_dir / "candle_emitters.json"
    emitters_path.write_text(
        json.dumps(
            {
                "orientation": args.orientation,
                "width": w,
                "height": h,
                "emitterCount": len(emitters),
                "emitters": emitters,
                "reflectionZones": reflections,
            },
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )

    counts = {}
    for e in emitters:
        counts[e["group"]] = counts.get(e["group"], 0) + 1
    print(
        f"Extracted {args.orientation} masks ({w}x{h}): glass_pct={glass.mean()*100:.2f}%, "
        f"oak_pct={oak.mean()*100:.2f}%, emitters={len(emitters)} {counts}"
    )

    if args.qa_out is not None:
        qa = (rgb * 255).astype(np.float32)
        qa[:, :, 1] = np.clip(qa[:, :, 1] + glass * 150.0, 0, 255)
        qa[:, :, 2] = np.clip(qa[:, :, 2] + glass * 180.0, 0, 255)
        qa_img = Image.fromarray(qa.astype(np.uint8), mode="RGB")
        draw = ImageDraw.Draw(qa_img)
        for e in emitters:
            cx, cy = e["px"], e["py"]
            draw.ellipse((cx - 10, cy - 10, cx + 10, cy + 10), outline=(255, 0, 220), width=2)
        args.qa_out.parent.mkdir(parents=True, exist_ok=True)
        qa_img.save(args.qa_out, format="PNG")
        strip_png_metadata(args.qa_out)


if __name__ == "__main__":
    main()
