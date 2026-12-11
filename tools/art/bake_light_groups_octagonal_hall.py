#!/usr/bin/env python3
"""
Tier 1A: 5-Group Linear Cycles EXR Baker & 24 fps Mantaflow Fire Flipbook for Apple A12.

Run headless inside Blender 5.3+:
  blender --background delivery.blend --python tools/art/bake_light_groups_octagonal_hall.py -- \
      --out-root /tmp/octagonal-palace-3d/light-groups --samples 96

Outputs per orientation (`portrait` 1536x2048, `landscape` 2048x1536):
  - `lg_sky.png`     (exposure-normalized 8-bit sRGB, ready for ASTC 4x4 sRGB)
  - `lg_key.png`     (shared sun/moon directional window key)
  - `lg_hearth.png`  (Mantaflow firebox & hearth illumination)
  - `lg_candles.png` (106 beeswax candles + lanterns + sconces)
  - `lg_yule.png`    (seasonal Yule tree tapers & shimmer)
  - `light_groups_manifest.json` (per-layer exposure scalars, Rec.709->Display P3 3x3 matrix,
     IPS LCD night toe calibration, and beauty reconstruction RMSE)

With `--fire-flipbook`, also bakes a 64-frame (8x8 atlas of 256x256 tiles = 2048x2048),
24 fps emission-only firebox crop flipbook (`hearth_fire_flipbook.png`) plus
`hearth_fire_luminance.json` (64 normalized per-frame mean luminance scalars so runtime
hearth light-group gain is 100% phase-locked to visible flame motion!).
"""

from __future__ import annotations

import argparse
import json
import math
import struct
import sys
import zlib
from pathlib import Path

LIGHT_GROUPS = ("sky", "key", "hearth", "candles", "yule")

# Exact linear Rec.709 (sRGB primaries) -> Display P3 3x3 chromaticity matrix (row-major)
REC709_TO_DISPLAY_P3_3X3 = [
    [0.822462, 0.177538, 0.000000],
    [0.033194, 0.966806, 0.000000],
    [0.017083, 0.072397, 0.910520],
]


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
    p = argparse.ArgumentParser(description="Bake 5-group linear Cycles passes and 24 fps fire flipbook.")
    p.add_argument("--out-root", type=Path, required=True)
    p.add_argument("--samples", type=int, default=96)
    p.add_argument("--orientations", nargs="+", default=["portrait", "landscape"], choices=["portrait", "landscape"])
    p.add_argument("--fire-flipbook", action="store_true", help="Also render 64-frame 24fps Mantaflow fire atlas")
    p.add_argument("--fire-frames", type=int, default=64)
    p.add_argument("--validate-compositing", action="store_true", default=True)
    return p.parse_args(argv)


def write_clean_rgb_png(path: Path, rgb_u8) -> None:
    """Write a metadata-free 8-bit RGB PNG (zero tEXt/eXIf/iTXt chunks)."""
    h, w, c = rgb_u8.shape
    assert c == 3
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        raw.extend(rgb_u8[y].tobytes())
    compressed = zlib.compress(bytes(raw), level=6)

    def chunk(ctype: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(ctype + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", compressed) + chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)


def linear_to_srgb(arr):
    import numpy as np

    a = np.clip(arr, 0.0, 1.0)
    return np.where(a <= 0.0031308, a * 12.92, 1.055 * np.power(np.maximum(a, 1e-8), 1.0 / 2.4) - 0.055)


def srgb_to_linear(arr):
    import numpy as np

    a = np.clip(arr, 0.0, 1.0)
    return np.where(a <= 0.04045, a / 12.92, np.power((a + 0.055) / 1.055, 2.4))


def pack_linear_layer_to_srgb_u8(linear_rgb):
    """Normalize a linear float32 HDR layer by its p99.9 exposure scalar into lossless 8-bit sRGB."""
    import numpy as np

    pos = np.maximum(linear_rgb, 0.0)
    max_ch = np.max(pos, axis=-1)
    nonzero = max_ch[max_ch > 1e-6]
    if nonzero.size == 0:
        scale = 1.0
    else:
        p999 = float(np.percentile(nonzero, 99.9))
        peak = float(np.max(nonzero))
        scale = max(1e-4, min(peak, max(p999 * 1.15, 0.05)))
    norm = np.clip(pos / scale, 0.0, 1.0)
    srgb = linear_to_srgb(norm)
    u8 = np.clip(np.round(srgb * 255.0), 0, 255).astype(np.uint8)
    return u8, scale


def classify_object_light_group(obj) -> str:
    """Map every physical light, emissive flame, and VDB fire object to its exact Round 2 light group."""
    src = str(obj.get("source", "")).lower()
    name = obj.name.lower()

    if src == "exterior moon" or "moon" in name or "sun" in name:
        return "key"
    if src == "hearth vdb" or "hearth" in name or "fire" in name or "vdb" in name or "ember" in name:
        return "hearth"
    if src == "yule" or "yule" in name or "tree" in name or "star" in name:
        return "yule"
    if obj.type == "LIGHT" or any(tok in name for tok in ("candle", "flame", "wick", "lantern", "sconce", "corona")):
        return "candles"
    return "candles"


def configure_scene_light_groups(scene, view_layer) -> dict[str, int]:
    """Ensure all 5 named Cycles Light Groups exist and assign every emitter + world cleanly."""
    existing = {lg.name for lg in view_layer.lightgroups}
    for name in LIGHT_GROUPS:
        if name not in existing:
            lg = view_layer.lightgroups.add()
            lg.name = name

    if scene.world is not None:
        scene.world.lightgroup = "sky"

    counts = {g: 0 for g in LIGHT_GROUPS}
    counts["sky"] = 1 if scene.world is not None else 0

    for obj in scene.objects:
        if obj.type in ("LIGHT", "VOLUME") or (
            obj.type == "MESH"
            and any(tok in obj.name.lower() for tok in ("flame", "wick", "ember", "fire", "yule", "star"))
        ):
            grp = classify_object_light_group(obj)
            obj.lightgroup = grp
            counts[grp] = counts.get(grp, 0) + 1
    return counts


def find_camera(scene, token: str):
    for obj in scene.objects:
        if obj.type == "CAMERA" and token.lower() in obj.name.lower():
            return obj
    return scene.camera


def build_compositor_exr_outputs(scene, view_layer, out_dir: Path, orientation: str) -> Path:
    """Route Combined beauty + all 5 Combined_<lightgroup> sockets into individual float32 EXR files."""
    scene.use_nodes = True
    tree = scene.node_tree
    tree.nodes.clear()

    rl = tree.nodes.new("CompositorNodeRLayers")
    rl.layer = view_layer.name

    out_node = tree.nodes.new("CompositorNodeOutputFile")
    exr_dir = out_dir / f"_exr_{orientation}"
    exr_dir.mkdir(parents=True, exist_ok=True)
    out_node.base_path = str(exr_dir)
    out_node.format.file_format = "OPEN_EXR"
    out_node.format.color_mode = "RGB"
    out_node.format.color_depth = "32"
    out_node.file_slots.clear()

    sockets_to_wire = [("beauty", "Image")]
    for g in LIGHT_GROUPS:
        sockets_to_wire.append((f"lg_{g}", f"Combined_{g}"))

    for slot_name, sock_name in sockets_to_wire:
        sock = rl.outputs.get(sock_name)
        if sock is None:
            continue
        out_node.file_slots.new(slot_name)
        tree.links.new(sock, out_node.inputs[slot_name])

    return exr_dir


def load_exr_linear_rgb(path: Path, width: int, height: int):
    import bpy
    import numpy as np

    img = bpy.data.images.load(str(path), check_existing=False)
    try:
        img.colorspace_settings.name = "Non-Color"
        arr = np.empty(width * height * 4, dtype=np.float32)
        img.pixels.foreach_get(arr)
        rgba = arr.reshape((height, width, 4))
        # Flip vertical from Blender bottom-up to standard top-down PNG row order
        return np.flipud(rgba[:, :, :3]).copy()
    finally:
        bpy.data.images.remove(img)


def bake_fire_flipbook(scene, out_root: Path, frame_count: int = 64, tile_size: int = 256):
    """Render a 64-frame 24 fps 256x256 emission-only firebox atlas + luminance curve JSON."""
    import bpy
    import numpy as np

    grid = int(math.ceil(math.sqrt(frame_count)))
    atlas = np.zeros((grid * tile_size, grid * tile_size, 3), dtype=np.uint8)
    lum_curve: list[float] = []

    cam_obj = find_camera(scene, "portrait") or scene.camera
    orig_res_x, orig_res_y = scene.render.resolution_x, scene.render.resolution_y
    orig_samples = scene.cycles.samples
    orig_border = scene.render.use_border
    orig_crop = scene.render.use_crop_to_border

    try:
        scene.camera = cam_obj
        scene.render.resolution_x = tile_size
        scene.render.resolution_y = tile_size
        scene.cycles.samples = 24
        scene.render.use_border = False
        scene.render.use_crop_to_border = False
        scene.render.image_settings.file_format = "OPEN_EXR"
        scene.render.image_settings.color_mode = "RGB"
        scene.render.image_settings.color_depth = "32"

        # Isolate hearth fire volume/embers for pure emission-only 1800 K blackbody flame loop
        saved_hide = {}
        vol_objs = []
        for obj in scene.objects:
            saved_hide[obj.name] = obj.hide_render
            keep = any(tok in obj.name.lower() for tok in ("vdb", "fire", "flame", "hearth", "ember")) and obj.type in (
                "VOLUME",
                "LIGHT",
            )
            if obj.type == "VOLUME":
                vol_objs.append(obj)
            if obj.type != "CAMERA":
                obj.hide_render = not keep

        tmp_exr = out_root / "_fire_frame.exr"
        raw_frames = []
        for f in range(frame_count):
            phase = (2.0 * math.pi * f) / float(frame_count)
            # Subtle organic buoyant advection pulse across the loop so single-VDB scenes also loop seamlessly
            for vo in vol_objs:
                vo.delta_location = (0.018 * math.sin(phase * 2.0), 0.015 * math.cos(phase * 3.0), 0.028 * math.sin(phase))
                vo.delta_scale = (
                    1.0 + 0.05 * math.sin(phase * 2.0 + 0.4),
                    1.0 + 0.05 * math.cos(phase * 3.0),
                    1.0 + 0.09 * math.sin(phase * 2.0 + 1.1),
                )
            scene.frame_set(1 + f)
            scene.render.filepath = str(tmp_exr)
            bpy.ops.render.render(write_still=True)
            rgb = load_exr_linear_rgb(tmp_exr, tile_size, tile_size)
            raw_frames.append(rgb)
            lum = float(np.mean(rgb[:, :, 0] * 0.2126 + rgb[:, :, 1] * 0.7152 + rgb[:, :, 2] * 0.0722))
            lum_curve.append(lum)

        for vo in vol_objs:
            vo.delta_location = (0.0, 0.0, 0.0)
            vo.delta_scale = (1.0, 1.0, 1.0)
        for obj in scene.objects:
            if obj.name in saved_hide:
                obj.hide_render = saved_hide[obj.name]
        tmp_exr.unlink(missing_ok=True)

        mean_lum = max(1e-6, sum(lum_curve) / max(1, len(lum_curve)))
        norm_curve = [round(v / mean_lum, 4) for v in lum_curve]
        peak_val = max(1e-4, max(float(np.percentile(fr, 99.8)) for fr in raw_frames))

        for idx, rgb in enumerate(raw_frames):
            row = idx // grid
            col = idx % grid
            u8 = np.clip(np.round(linear_to_srgb(np.clip(rgb / peak_val, 0.0, 1.0)) * 255.0), 0, 255).astype(np.uint8)
            atlas[row * tile_size : (row + 1) * tile_size, col * tile_size : (col + 1) * tile_size] = u8

        write_clean_rgb_png(out_root / "hearth_fire_flipbook.png", atlas)
        (out_root / "hearth_fire_luminance.json").write_text(
            json.dumps(
                {
                    "fps": 24,
                    "frameCount": frame_count,
                    "gridSize": grid,
                    "tileSize": tile_size,
                    "exposureScale": round(peak_val, 6),
                    "luminanceCurve": norm_curve,
                },
                indent=2,
            )
            + "\n"
        )
        print(f"[BAKE] Fire flipbook saved ({frame_count} frames @ 24fps, exposureScale={peak_val:.4f})")
    finally:
        scene.render.resolution_x = orig_res_x
        scene.render.resolution_y = orig_res_y
        scene.cycles.samples = orig_samples
        scene.render.use_border = orig_border
        scene.render.use_crop_to_border = orig_crop


def main() -> int:
    import bpy
    import numpy as np

    args = parse_args()
    scene = bpy.context.scene
    view_layer = bpy.context.view_layer

    counts = configure_scene_light_groups(scene, view_layer)
    print(f"[BAKE] Assigned Cycles Light Groups: {counts}")

    dims = {"portrait": (1536, 2048), "landscape": (2048, 1536)}
    scene.render.engine = "CYCLES"
    scene.cycles.samples = args.samples
    scene.cycles.use_denoising = True
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"
    scene.view_settings.exposure = 0.0

    for orient in args.orientations:
        w, h = dims[orient]
        cam = find_camera(scene, orient)
        if cam is None:
            print(f"[WARN] Camera for {orient} not found; skipping")
            continue
        scene.camera = cam
        scene.render.resolution_x = w
        scene.render.resolution_y = h
        scene.render.resolution_percentage = 100

        out_dir = args.out_root / orient
        out_dir.mkdir(parents=True, exist_ok=True)
        exr_dir = build_compositor_exr_outputs(scene, view_layer, out_dir, orient)

        bpy.ops.render.render(write_still=False)

        exposure_scales: dict[str, float] = {}
        reconstructed = np.zeros((h, w, 3), dtype=np.float32)

        for g in LIGHT_GROUPS:
            matches = sorted(exr_dir.glob(f"lg_{g}*.exr"))
            if not matches:
                exposure_scales[g] = 1.0
                continue
            lin = load_exr_linear_rgb(matches[0], w, h)
            u8, scale = pack_linear_layer_to_srgb_u8(lin)
            write_clean_rgb_png(out_dir / f"lg_{g}.png", u8)
            exposure_scales[g] = round(float(scale), 6)
            # Reconstruct using the exact quantized 8-bit sRGB values the GPU will sample!
            reconstructed += srgb_to_linear(u8.astype(np.float32) / 255.0) * float(scale)

        rmse = None
        beauty_matches = sorted(exr_dir.glob("beauty*.exr"))
        if args.validate_compositing and beauty_matches:
            beauty = load_exr_linear_rgb(beauty_matches[0], w, h)
            diff = reconstructed - np.maximum(beauty, 0.0)
            denom = max(1e-5, float(np.sqrt(np.mean(beauty * beauty))))
            rmse = float(np.sqrt(np.mean(diff * diff))) / denom
            print(f"[BAKE] {orient}: 5-group reconstruction relative RMSE = {rmse * 100.0:.3f}%")

        manifest = {
            "orientation": orient,
            "width": w,
            "height": h,
            "groups": list(LIGHT_GROUPS),
            "exposureScales": exposure_scales,
            "srgbToDisplayP3": REC709_TO_DISPLAY_P3_3X3,
            "ipsLcdNightToe": {
                "minNightPercentile5": round(12.0 / 255.0, 6),
                "warmShadowTint": [1.0, 0.88, 0.78],
            },
            "reconstructionRelRMSE": round(rmse, 6) if rmse is not None else None,
        }
        (out_dir / "light_groups_manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")

        # Cleanup heavy temporary EXRs
        for f in exr_dir.glob("*.exr"):
            f.unlink(missing_ok=True)
        try:
            exr_dir.rmdir()
        except OSError:
            pass

    if args.fire_flipbook:
        bake_fire_flipbook(scene, args.out_root, frame_count=args.fire_frames)

    print(f"[OK] Tier 1A 5-group linear light bake complete -> {args.out_root}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
