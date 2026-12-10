#!/usr/bin/env python3
"""
Fable 5.2 Cohesive Oil-Painting Room Packager.

Builds pixel-locked Retina (2048x1536 landscape or 1536x2048 portrait) living oil-painting
plates from a single cohesive master oil painting + optional in-situ painted dog edits:
  - plate_day.png / plate_dusk.png / plate_night.png  (0.00-pixel brushwork drift!)
  - dog_chair_patch.png / dog_chair_blink_patch.png / dog_asleep_patch.png / dog_rug_patch.png
    (feathered RGBA diff-patches preserving exact cushion dent, armrest overlap & brushwork)
  - painted_manifest.json (normalized firebox, fire-glow, and window anchors for live Metal FX)

All output PNGs are metadata-stripped (zero EXIF/tEXt/iTXt/zTXt chunks).

Usage:
  uv run --with numpy --with pillow python3 tools/art/build_painted_room.py \
    --master master.jpg --out App/Resources/Rooms/botanical-conservatory/landscape \
    --orientation landscape --style botanical-conservatory \
    --dog-chair in_situ_dog.jpg --dog-chair-blink in_situ_blink.jpg
"""

from __future__ import annotations

import argparse
import json
import struct
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter


ROOM_PRESETS: dict[str, dict[str, dict]] = {
    "stone-hearth": {
        "landscape": {
            "hasFire": True,
            "fireboxCenter": [0.165, 0.355],
            "fireboxHalfSize": [0.080, 0.125],
            "fireGlowCenter": [0.22, 0.42],
            "fireGlowRadius": 0.52,
            "windowCenter": [0.88, 0.68],
            "windowHalfSize": [0.11, 0.28],
            "sunbeamDir": [-0.72, -0.68],
            "masterMood": "dusk",
        },
        "portrait": {
            "hasFire": True,
            "fireboxCenter": [0.115, 0.355],
            "fireboxHalfSize": [0.095, 0.105],
            "fireGlowCenter": [0.18, 0.40],
            "fireGlowRadius": 0.52,
            "windowCenter": [0.83, 0.66],
            "windowHalfSize": [0.14, 0.24],
            "sunbeamDir": [-0.72, -0.68],
            "masterMood": "dusk",
        },
    },
    "botanical-conservatory": {
        "landscape": {
            "hasFire": False,
            "fireboxCenter": [0.895, 0.775],
            "fireboxHalfSize": [0.028, 0.038],
            "fireGlowCenter": [0.895, 0.775],
            "fireGlowRadius": 0.28,
            "windowCenter": [0.56, 0.66],
            "windowHalfSize": [0.11, 0.23],
            "sunbeamDir": [-0.48, -0.86],
            "masterMood": "day",
        },
        "portrait": {
            "hasFire": False,
            "fireboxCenter": [0.84, 0.74],
            "fireboxHalfSize": [0.032, 0.035],
            "fireGlowCenter": [0.84, 0.74],
            "fireGlowRadius": 0.28,
            "windowCenter": [0.58, 0.66],
            "windowHalfSize": [0.16, 0.24],
            "sunbeamDir": [-0.45, -0.88],
            "masterMood": "day",
        },
    },
    "sunlit-cottage": {
        "landscape": {
            "hasFire": False,
            "fireboxCenter": [0.13, 0.31],
            "fireboxHalfSize": [0.07, 0.09],
            "fireGlowCenter": [0.22, 0.58],
            "fireGlowRadius": 0.45,
            "windowCenter": [0.18, 0.68],
            "windowHalfSize": [0.16, 0.26],
            "sunbeamDir": [0.68, -0.72],
            "masterMood": "day",
        },
        "portrait": {
            "hasFire": False,
            "fireboxCenter": [0.11, 0.30],
            "fireboxHalfSize": [0.08, 0.08],
            "fireGlowCenter": [0.22, 0.58],
            "fireGlowRadius": 0.44,
            "windowCenter": [0.22, 0.66],
            "windowHalfSize": [0.20, 0.22],
            "sunbeamDir": [0.64, -0.76],
            "masterMood": "day",
        },
    },
    "winter-hall": {
        "landscape": {
            "hasFire": False,
            "fireboxCenter": [0.78, 0.58],
            "fireboxHalfSize": [0.08, 0.14],
            "fireGlowCenter": [0.72, 0.54],
            "fireGlowRadius": 0.58,
            "windowCenter": [0.28, 0.68],
            "windowHalfSize": [0.10, 0.26],
            "sunbeamDir": [0.55, -0.82],
            "masterMood": "dusk",
        },
        "portrait": {
            "hasFire": False,
            "fireboxCenter": [0.78, 0.58],
            "fireboxHalfSize": [0.09, 0.13],
            "fireGlowCenter": [0.72, 0.54],
            "fireGlowRadius": 0.58,
            "windowCenter": [0.28, 0.68],
            "windowHalfSize": [0.13, 0.24],
            "sunbeamDir": [0.50, -0.85],
            "masterMood": "dusk",
        },
    },
}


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


def load_cover_rgb(path: Path, target_w: int, target_h: int) -> np.ndarray:
    """Aspect-preserving center-cover resize to exact target Retina resolution (float32 0..1 sRGB)."""
    im = Image.open(path).convert("RGB")
    sw, sh = im.size
    target_aspect = target_w / float(target_h)
    src_aspect = sw / float(sh)
    if abs(src_aspect - target_aspect) > 0.005:
        if src_aspect > target_aspect:
            new_w = int(round(sh * target_aspect))
            left = (sw - new_w) // 2
            im = im.crop((left, 0, left + new_w, sh))
        else:
            new_h = int(round(sw / target_aspect))
            top = (sh - new_h) // 2
            im = im.crop((0, top, sw, top + new_h))
    im = im.resize((target_w, target_h), Image.Resampling.LANCZOS)
    return np.asarray(im, dtype=np.float32) / 255.0


def srgb_to_linear(c: np.ndarray) -> np.ndarray:
    return np.where(c <= 0.04045, c / 12.92, np.power(np.maximum((c + 0.055) / 1.055, 1e-7), 2.4))


def linear_to_srgb(c: np.ndarray) -> np.ndarray:
    c = np.clip(c, 0.0, 1.0)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(np.maximum(c, 1e-7), 1.0 / 2.4) - 0.055)


def save_rgb_png(arr_srgb: np.ndarray, path: Path) -> None:
    u8 = (np.clip(arr_srgb, 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8)
    path.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(u8, mode="RGB").save(path, format="PNG")
    strip_png_metadata(path)


def save_rgba_png(arr_srgb_rgba: np.ndarray, path: Path) -> None:
    u8 = (np.clip(arr_srgb_rgba, 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8)
    path.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(u8, mode="RGBA").save(path, format="PNG")
    strip_png_metadata(path)


def transfer_low_freq_illumination(master_srgb: np.ndarray, target_srgb: np.ndarray) -> np.ndarray:
    """Fable's 0.00-pixel-drift relight transfer: keep Master's brushwork, take Target's low-frequency light."""
    h, w, _ = master_srgb.shape
    blur_r = max(12, min(w, h) // 48)
    m_low = np.asarray(
        Image.fromarray((np.clip(master_srgb, 0, 1) * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(blur_r)),
        dtype=np.float32,
    ) / 255.0
    t_low = np.asarray(
        Image.fromarray((np.clip(target_srgb, 0, 1) * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(blur_r)),
        dtype=np.float32,
    ) / 255.0
    m_lin = srgb_to_linear(master_srgb)
    ratio = (srgb_to_linear(t_low) + 0.015) / (srgb_to_linear(m_low) + 0.015)
    ratio = np.clip(ratio, 0.15, 3.2)
    return linear_to_srgb(np.clip(m_lin * ratio, 0.0, 1.0))


def synthesize_glaze_plate(master_srgb: np.ndarray, mood: str, preset: dict) -> np.ndarray:
    """Classical painterly glaze synthesis (0.00 px drift) when only one master oil painting is supplied."""
    h, w, _ = master_srgb.shape
    lin = srgb_to_linear(master_srgb)
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    u = xx / float(w)
    v = 1.0 - (yy / float(h))  # bottom-left 0..1 matching Metal uv

    fx, fy = preset["fireGlowCenter"]
    fr = max(0.15, float(preset["fireGlowRadius"]))
    fire_dist = np.sqrt(((u - fx) / fr) ** 2 + ((v - fy) / fr) ** 2)
    fire_mask = np.exp(-fire_dist * fire_dist * 1.4)[:, :, None]

    wx, wy = preset["windowCenter"]
    ww, wh = preset["windowHalfSize"]
    win_dist = np.sqrt(((u - wx) / max(0.1, ww * 1.8)) ** 2 + ((v - wy) / max(0.1, wh * 1.8)) ** 2)
    win_mask = np.exp(-win_dist * win_dist * 1.2)[:, :, None]

    master_mood = preset.get("masterMood", "dusk")
    if mood == master_mood:
        return master_srgb.copy()

    if mood == "day":
        # Airy sunlit daylight glaze: lift cool skylight & warm sunlit midtones, calm hearth contrast
        grade = np.array([1.10, 1.12, 1.18], dtype=np.float32)[None, None, :]
        win_boost = np.array([1.22, 1.24, 1.28], dtype=np.float32)[None, None, :]
        out = lin * (grade * (1.0 - 0.35 * win_mask) + win_boost * (0.35 * win_mask))
        return linear_to_srgb(np.clip(out, 0.0, 1.0))

    if mood == "dusk":
        # Rich amber fireside / lantern warmth against velvety cobalt-indigo window twilight
        base_dusk = np.array([0.74, 0.68, 0.72], dtype=np.float32)[None, None, :]
        warm_pool = np.array([1.42, 0.96, 0.56], dtype=np.float32)[None, None, :]
        cool_win = np.array([0.52, 0.64, 1.05], dtype=np.float32)[None, None, :]
        mult = base_dusk * (1.0 - 0.55 * fire_mask - 0.35 * win_mask) + warm_pool * (0.55 * fire_mask) + cool_win * (0.35 * win_mask)
        return linear_to_srgb(np.clip(lin * mult, 0.0, 1.0))

    # mood == "night": quiet moonlit umber sanctuary with soft glowing embers/lantern pool
    base_night = np.array([0.24, 0.26, 0.38], dtype=np.float32)[None, None, :]
    ember_pool = np.array([0.92, 0.52, 0.22], dtype=np.float32)[None, None, :]
    moon_win = np.array([0.34, 0.44, 0.76], dtype=np.float32)[None, None, :]
    mult = base_night * (1.0 - 0.50 * fire_mask - 0.35 * win_mask) + ember_pool * (0.50 * fire_mask) + moon_win * (0.35 * win_mask)
    return linear_to_srgb(np.clip(lin * mult, 0.0, 1.0))


def _fill_binary_holes(binary: np.ndarray) -> np.ndarray:
    """Flood-fill background from image borders so dark interior patches (e.g. black fur over dark velvet) stay 100% solid."""
    from collections import deque

    h, w = binary.shape
    visited = np.zeros((h, w), dtype=bool)
    q: deque[tuple[int, int]] = deque()
    for x in range(w):
        if not binary[0, x]:
            visited[0, x] = True
            q.append((0, x))
        if not binary[h - 1, x]:
            visited[h - 1, x] = True
            q.append((h - 1, x))
    for y in range(1, h - 1):
        if not binary[y, 0]:
            visited[y, 0] = True
            q.append((y, 0))
        if not binary[y, w - 1]:
            visited[y, w - 1] = True
            q.append((y, w - 1))
    while q:
        cy, cx = q.popleft()
        for ny, nx in ((cy - 1, cx), (cy + 1, cx), (cy, cx - 1), (cy, cx + 1)):
            if 0 <= ny < h and 0 <= nx < w and not visited[ny, nx] and not binary[ny, nx]:
                visited[ny, nx] = True
                q.append((ny, nx))
    return ~visited


def extract_in_situ_diff_patch(master_srgb: np.ndarray, dog_scene_srgb: np.ndarray, roi_hint: tuple[float, float, float, float] | None = None) -> np.ndarray:
    """
    Extracts a cleanly feathered full-canvas RGBA patch containing ONLY the painted dog
    + cushion indentation + contact shadow from an in-situ room edit, keeping 100% of the
    surrounding master painting completely untouched.
    """
    diff = np.linalg.norm(dog_scene_srgb - master_srgb, axis=-1)
    h, w = diff.shape

    # Suppress subtle whole-frame JPEG/diffusion shimmer outside the dog's neighborhood
    mask = np.clip((diff - 0.045) / 0.09, 0.0, 1.0)
    if roi_hint is not None:
        x0, y0, x1, y1 = roi_hint
        yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
        u = xx / float(w)
        v = 1.0 - (yy / float(h))
        in_roi = (u >= x0) & (u <= x1) & (v >= y0) & (v <= y1)
        mask = np.where(in_roi, mask, 0.0)

    # Close tiny dark-on-dark gaps & flood-fill interior holes at 1/2 res for instant speed
    m_img = Image.fromarray((mask * 255.0).astype(np.uint8), mode="L")
    m_closed = m_img.filter(ImageFilter.MaxFilter(11)).filter(ImageFilter.MinFilter(5))
    small = m_closed.resize((w // 2, h // 2), Image.Resampling.BILINEAR)
    filled_small = _fill_binary_holes(np.asarray(small) > 32)
    filled_img = Image.fromarray((filled_small.astype(np.uint8) * 255), mode="L").resize((w, h), Image.Resampling.BILINEAR)
    m_union = Image.fromarray(np.maximum(np.asarray(m_closed), np.asarray(filled_img)), mode="L")

    # Dilate slightly so contact shadows & fur wisps stay intact, then apply smooth Gaussian feather
    m_img = m_union.filter(ImageFilter.MaxFilter(7))
    m_img = m_img.filter(ImageFilter.GaussianBlur(7.0))
    alpha = np.asarray(m_img, dtype=np.float32) / 255.0
    alpha = np.where(alpha < 0.02, 0.0, np.clip(alpha * 1.15, 0.0, 1.0))

    rgba = np.zeros((h, w, 4), dtype=np.float32)
    rgba[:, :, :3] = dog_scene_srgb
    rgba[:, :, 3] = alpha
    return rgba


def main() -> None:
    p = argparse.ArgumentParser(description="Package cohesive oil-painting room plates + in-situ dog patches.")
    p.add_argument("--style", choices=list(ROOM_PRESETS.keys()), required=True)
    p.add_argument("--orientation", choices=["landscape", "portrait"], default="landscape")
    p.add_argument("--master", required=True, help="Master empty-room oil painting path")
    p.add_argument("--day", default="", help="Optional relit day painting for low-freq transfer")
    p.add_argument("--dusk", default="", help="Optional relit dusk painting for low-freq transfer")
    p.add_argument("--night", default="", help="Optional relit night painting for low-freq transfer")
    p.add_argument("--dog-chair", default="", help="Optional in-situ awake dog-in-chair painting")
    p.add_argument("--dog-chair-blink", default="", help="Optional pixel-locked eyes-closed blink painting")
    p.add_argument("--dog-asleep", default="", help="Optional in-situ curled-asleep painting")
    p.add_argument("--dog-rug", default="", help="Optional in-situ dog-on-rug painting")
    p.add_argument("--out", required=True, help="Output directory")
    args = p.parse_args()

    tw, th = (1536, 2048) if args.orientation == "portrait" else (2048, 1536)
    out_dir = Path(args.out).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    preset = ROOM_PRESETS[args.style][args.orientation]

    master = load_cover_rgb(Path(args.master), tw, th)

    day_plate = transfer_low_freq_illumination(master, load_cover_rgb(Path(args.day), tw, th)) if args.day else synthesize_glaze_plate(master, "day", preset)
    dusk_plate = transfer_low_freq_illumination(master, load_cover_rgb(Path(args.dusk), tw, th)) if args.dusk else synthesize_glaze_plate(master, "dusk", preset)
    night_plate = transfer_low_freq_illumination(master, load_cover_rgb(Path(args.night), tw, th)) if args.night else synthesize_glaze_plate(master, "night", preset)

    save_rgb_png(day_plate, out_dir / "plate_day.png")
    save_rgb_png(dusk_plate, out_dir / "plate_dusk.png")
    save_rgb_png(night_plate, out_dir / "plate_night.png")

    has_dog_chair = False
    has_dog_blink = False
    has_dog_asleep = False
    has_dog_rug = False

    if args.dog_chair:
        dog_rgb = load_cover_rgb(Path(args.dog_chair), tw, th)
        patch = extract_in_situ_diff_patch(master, dog_rgb)
        save_rgba_png(patch, out_dir / "dog_chair_patch.png")
        has_dog_chair = True
        if args.dog_chair_blink:
            blink_rgb = load_cover_rgb(Path(args.dog_chair_blink), tw, th)
            # Reuse exact same chair alpha mask so blink crossfade never shifts a single edge pixel
            blink_rgba = np.zeros_like(patch)
            blink_rgba[:, :, :3] = blink_rgb
            blink_rgba[:, :, 3] = patch[:, :, 3]
            save_rgba_png(blink_rgba, out_dir / "dog_chair_blink_patch.png")
            has_dog_blink = True
    elif args.dog_chair_blink:
        # Master plate already includes the awake in-situ dog: extract ONLY the feathered eyelid blink diff!
        blink_rgb = load_cover_rgb(Path(args.dog_chair_blink), tw, th)
        blink_patch = extract_in_situ_diff_patch(master, blink_rgb)
        save_rgba_png(blink_patch, out_dir / "dog_blink_patch.png")
        has_dog_blink = True

    if args.dog_asleep:
        asleep_rgb = load_cover_rgb(Path(args.dog_asleep), tw, th)
        save_rgba_png(extract_in_situ_diff_patch(master, asleep_rgb), out_dir / "dog_asleep_patch.png")
        has_dog_asleep = True

    if args.dog_rug:
        rug_rgb = load_cover_rgb(Path(args.dog_rug), tw, th)
        save_rgba_png(extract_in_situ_diff_patch(master, rug_rgb), out_dir / "dog_rug_patch.png")
        has_dog_rug = True

    manifest = {
        "mode": "oil-painting-v1",
        "style": args.style,
        "orientation": args.orientation,
        "width": tw,
        "height": th,
        "hasFire": preset["hasFire"],
        "fireboxCenter": preset["fireboxCenter"],
        "fireboxHalfSize": preset["fireboxHalfSize"],
        "fireGlowCenter": preset["fireGlowCenter"],
        "fireGlowRadius": preset["fireGlowRadius"],
        "windowCenter": preset["windowCenter"],
        "windowHalfSize": preset["windowHalfSize"],
        "sunbeamDir": preset["sunbeamDir"],
        "hasInSituDogChair": has_dog_chair,
        "hasInSituDogBlink": has_dog_blink,
        "hasInSituDogAsleep": has_dog_asleep,
        "hasInSituDogRug": has_dog_rug,
    }
    (out_dir / "painted_manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    print(f"Packaged oil-painting room '{args.style}/{args.orientation}' ({tw}x{th}) -> {out_dir}")


if __name__ == "__main__":
    main()
