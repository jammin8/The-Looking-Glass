#!/usr/bin/env python3
"""
Phase 0C-1 Master Painted-Realism Room Generator (v2 — Fable Blueprint).

Models the sanctuary faithfully after the 7 cinematic aesthetic references:
  - Massive tapered carved stone fireplace hood on the left (Poly Haven CC0 sandstone blocks)
    with iron grate, glowing oak logs, and flickering mantel candles
  - Worn stone flagstone floor catching warm fire reflections (Poly Haven CC0 stone_pavers)
  - Pure-code 4-fold Persian medallion rug (numpy woven at 2048x1536)
  - Dark red velvet club armchair + ottoman in the foreground (Poly Haven CC0 models + velour_velvet)
  - Tall 3-light gothic leaded diamond-pane window (~28% width, ~62% height) with stone mullions,
    transoms, pointed arches, and real exterior sky/sun lighting casting diamond lattice shadows
  - Worn wooden bookshelf, encyclopedia set, brass candleholders, vintage oil lamp (Poly Haven CC0)
  - ZERO fake room fill lights; emissive meshes strictly isolated to their own light pass
  - Scene-linear EXR rendering -> shared-layout subtle painted-realism pass (no ink outlines)
    -> metadata-stripped PNG light passes + dusk/day review previews!

Usage:
  blender -b --python tools/art/generate_room_v2.py -- \
    --out App/Resources/Rooms/stone-hearth --samples 64
"""

from __future__ import annotations

import argparse
import json
import math
import os
import random
import struct
import sys
from pathlib import Path

import bpy
from bpy_extras.object_utils import world_to_camera_view
import numpy as np
from mathutils import Euler, Vector

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import polyhaven


def parse_args() -> argparse.Namespace:
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
    parser = argparse.ArgumentParser(description="Generate v2 painted-realism sanctuary room passes.")
    parser.add_argument("--style", choices=["stone-hearth", "sunlit-cottage"], default="stone-hearth")
    parser.add_argument("--orientation", choices=["landscape", "portrait"], default="landscape")
    parser.add_argument("--out", required=True)
    parser.add_argument("--width", type=int, default=0)
    parser.add_argument("--height", type=int, default=0)
    parser.add_argument("--samples", type=int, default=64)
    parser.add_argument("--preview-out", default="", help="Optional directory for dusk/day review PNGs")
    args = parser.parse_args(argv)
    if args.width <= 0 or args.height <= 0:
        if args.orientation == "portrait":
            args.width, args.height = 1536, 2048
        else:
            args.width, args.height = 2048, 1536
    return args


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


def reset_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)


def configure_cycles(width: int, height: int, samples: int) -> None:
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.render.resolution_x = width
    scene.render.resolution_y = height
    scene.render.resolution_percentage = 100
    scene.cycles.samples = samples
    scene.cycles.use_adaptive_sampling = True
    scene.cycles.adaptive_threshold = 0.02
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 8
    scene.cycles.diffuse_bounces = 4
    scene.cycles.glossy_bounces = 3
    scene.cycles.transparent_max_bounces = 6

    try:
        prefs = bpy.context.preferences.addons["cycles"].preferences
        prefs.compute_device_type = "METAL"
        prefs.get_devices()
        gpu_ok = False
        for d in prefs.devices:
            if d.type == "METAL":
                d.use = True
                gpu_ok = True
        scene.cycles.device = "GPU" if gpu_ok else "CPU"
    except Exception:
        scene.cycles.device = "CPU"

    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"
    scene.view_settings.exposure = 0.0


def setup_camera(orientation: str = "landscape") -> bpy.types.Object:
    cam_data = bpy.data.cameras.new("SanctuaryCamera")
    if orientation == "portrait":
        # Vertical 3:4 framing (1536x2048) capturing the tall gothic window & soaring stone hood
        cam_data.lens = 26.0
        cam_data.sensor_width = 27.0
        cam_data.sensor_height = 36.0
        cam_data.sensor_fit = "VERTICAL"
        cam_data.shift_x = 0.0
        cam_data.shift_y = -0.045
    else:
        cam_data.lens = 32.0
        cam_data.sensor_width = 36.0
        cam_data.sensor_fit = "HORIZONTAL"
        cam_data.shift_x = 0.0
        cam_data.shift_y = -0.09229
    cam_data.clip_start = 0.1
    cam_data.clip_end = 100.0

    cam = bpy.data.objects.new("SanctuaryCamera", cam_data)
    bpy.context.scene.collection.objects.link(cam)
    cam.location = Vector((0.0, 0.0, 0.95))
    cam.rotation_euler = Euler((math.radians(90.0), 0.0, 0.0), "XYZ")
    bpy.context.scene.camera = cam
    return cam


# MARK: - Pure-Code 4-Fold Woven Persian Medallion Rug Texture (numpy)

def generate_persian_rug_png(out_path: Path, style: str = "stone-hearth", w: int = 1024, h: int = 768) -> Path:
    """Generates a woven heirloom Persian (stone-hearth) or warm cottage woven rug in pure code."""
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    u = xx / float(w)
    v = yy / float(h)
    # Fourfold mirror symmetry around center
    au = np.abs(u - 0.5) * 2.0  # 0 center ... 1 edge
    av = np.abs(v - 0.5) * 2.0

    # Linear RGB dye palette
    if style == "sunlit-cottage":
        crimson = np.array([0.48, 0.24, 0.14], dtype=np.float32)
        madder = np.array([0.62, 0.42, 0.22], dtype=np.float32)
        indigo = np.array([0.14, 0.22, 0.18], dtype=np.float32)
        ivory = np.array([0.74, 0.68, 0.56], dtype=np.float32)
        ochre = np.array([0.66, 0.50, 0.24], dtype=np.float32)
    else:
        crimson = np.array([0.24, 0.025, 0.026], dtype=np.float32)
        madder = np.array([0.42, 0.085, 0.042], dtype=np.float32)
        indigo = np.array([0.022, 0.036, 0.085], dtype=np.float32)
        ivory = np.array([0.62, 0.54, 0.40], dtype=np.float32)
        ochre = np.array([0.48, 0.30, 0.10], dtype=np.float32)

    img = np.broadcast_to(crimson, (h, w, 3)).copy()

    # Outer dark indigo guard border + floral ochre/ivory inner border
    edge = np.maximum(au, av)
    img[edge > 0.88] = indigo
    img[(edge > 0.85) & (edge <= 0.88)] = ivory
    img[(edge > 0.74) & (edge <= 0.85)] = madder
    border_motif = (np.sin(au * 44.0) * np.sin(av * 34.0)) > 0.25
    img[(edge > 0.755) & (edge <= 0.835) & border_motif] = ochre
    img[(edge > 0.72) & (edge <= 0.74)] = indigo

    # Corner spandrels
    corner = (au > 0.50) & (av > 0.45) & ((au - 0.50) + (av - 0.45) > 0.32) & (edge <= 0.72)
    img[corner] = indigo
    spandrel_dot = ((np.sin(au * 70.0) * np.cos(av * 55.0)) > 0.45) & corner
    img[spandrel_dot] = ivory

    # Central lobed medallion
    r = np.sqrt((au * 1.15) ** 2 + (av * 1.55) ** 2)
    angle = np.arctan2(av, au)
    lobe = 0.46 + 0.06 * np.cos(8.0 * angle)
    medallion = r < lobe
    img[medallion] = indigo
    inner_lobe = r < (lobe * 0.76)
    img[inner_lobe] = madder
    core_star = r < (0.14 + 0.035 * np.cos(8.0 * angle))
    img[core_star] = ivory
    inner_dot = r < 0.065
    img[inner_dot] = ochre

    # Fine floral field scrollwork across crimson field
    field = (~medallion) & (~corner) & (edge <= 0.72)
    vine = (np.sin(au * 38.0 + np.sin(av * 19.0)) * np.cos(av * 30.0)) > 0.55
    img[field & vine] = ochre * 0.85
    blossom = (np.sin(au * 62.0) * np.sin(av * 52.0)) > 0.78
    img[field & blossom] = ivory * 0.88

    # Authentic hand-knotted abrash (horizontal dye-lot banding + 3mm knot texture)
    rng = np.random.default_rng(2026)
    abrash = 0.92 + 0.16 * np.sin(v * 23.0 + np.sin(v * 7.0) * 1.5)[:, :, None]
    knots = 0.88 + 0.24 * rng.random((h, w, 1), dtype=np.float32)
    weave = (0.94 + 0.06 * np.sin(xx * 2.1) * np.sin(yy * 2.1))[:, :, None]
    img = np.clip(img * abrash * knots * weave, 0.0, 1.0)

    # Encode sRGB PNG directly via Blender image API
    bpy_img = bpy.data.images.new("PersianRugImg", width=w, height=h, alpha=False)
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[:, :, :3] = np.power(img, 1.0 / 2.2)
    bpy_img.pixels.foreach_set(rgba.ravel())
    out_path.parent.mkdir(parents=True, exist_ok=True)
    bpy_img.filepath_raw = str(out_path)
    bpy_img.file_format = "PNG"
    bpy_img.save()
    bpy.data.images.remove(bpy_img)
    strip_png_metadata(out_path)
    return out_path


def generate_tapestry_png(out_path: Path, style: str = "stone-hearth", w: int = 512, h: int = 768) -> Path:
    """Generates a woven medieval damask or botanical linen wall tapestry in pure code."""
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    u = xx / float(w)
    v = yy / float(h)
    au = np.abs(u - 0.5) * 2.0
    av = np.abs(v - 0.5) * 2.0

    if style == "sunlit-cottage":
        bg = np.array([0.52, 0.48, 0.39], dtype=np.float32)
        motif = np.array([0.24, 0.34, 0.22], dtype=np.float32)
        gold = np.array([0.58, 0.44, 0.24], dtype=np.float32)
        border = np.array([0.36, 0.26, 0.18], dtype=np.float32)
    else:
        bg = np.array([0.22, 0.028, 0.028], dtype=np.float32)
        motif = np.array([0.36, 0.14, 0.05], dtype=np.float32)
        gold = np.array([0.48, 0.33, 0.12], dtype=np.float32)
        border = np.array([0.08, 0.025, 0.025], dtype=np.float32)

    img = np.broadcast_to(bg, (h, w, 3)).copy()
    edge = np.maximum(au, av)
    img[edge > 0.88] = border
    img[(edge > 0.84) & (edge <= 0.88)] = gold

    # Woven damask floral lattice across field
    damask = np.sin(u * 26.0 + np.sin(v * 18.0)) * np.cos(v * 34.0)
    img[(edge <= 0.84) & (damask > 0.25)] = motif
    medallion = ((au * 1.4) ** 2 + (av * 1.1) ** 2) < 0.28
    filigree = (np.sin(au * 42.0) * np.cos(av * 42.0)) > 0.35
    img[medallion & filigree] = gold

    # Vertical woven warp/weft thread sheen + age darkening near edges
    rng = np.random.default_rng(1482)
    threads = (0.90 + 0.18 * rng.random((h, w, 1), dtype=np.float32)) * (0.95 + 0.05 * np.sin(xx * 2.4))[:, :, None]
    shade = np.clip(1.0 - 0.35 * (edge ** 2), 0.55, 1.0)[:, :, None]
    img = np.clip(img * threads * shade, 0.0, 1.0)

    bpy_img = bpy.data.images.new("WallTapestryImg", width=w, height=h, alpha=False)
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[:, :, :3] = np.power(img, 1.0 / 2.2)
    bpy_img.pixels.foreach_set(rgba.ravel())
    bpy_img.filepath_raw = str(out_path)
    bpy_img.file_format = "PNG"
    bpy_img.save()
    bpy.data.images.remove(bpy_img)
    strip_png_metadata(out_path)
    return out_path


def generate_wood_planks_png(out_path: Path, w: int = 1024, h: int = 1024) -> Path:
    """Generates warm sunlit honey-oak cottage floorboards with plank seams & wood grain."""
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    u = xx / float(w)
    v = yy / float(h)

    plank_idx = np.floor(u * 10.0).astype(np.int32)
    plank_u = (u * 10.0) - plank_idx
    seam = (plank_u < 0.025) | (plank_u > 0.975)

    # Staggered butt joints per plank
    butt_v = (v * 3.0 + (plank_idx % 3) * 0.37) % 1.0
    butt_seam = butt_v < 0.012

    rng = np.random.default_rng(4207)
    plank_tone = 0.84 + 0.28 * rng.random(12, dtype=np.float32)[plank_idx % 12]
    grain = 0.88 + 0.14 * np.sin(v * 68.0 + np.sin(u * 90.0 + plank_idx * 1.7) * 2.4)
    grain += 0.06 * np.cos(u * 210.0 + np.sin(v * 25.0) * 3.0)

    base = np.array([0.46, 0.30, 0.16], dtype=np.float32)
    img = base[None, None, :] * (plank_tone * grain)[:, :, None]
    img[seam | butt_seam] = np.array([0.11, 0.07, 0.04], dtype=np.float32)
    img = np.clip(img, 0.0, 1.0)

    bpy_img = bpy.data.images.new("CottagePlanksImg", width=w, height=h, alpha=False)
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[:, :, :3] = np.power(img, 1.0 / 2.2)
    bpy_img.pixels.foreach_set(rgba.ravel())
    bpy_img.filepath_raw = str(out_path)
    bpy_img.file_format = "PNG"
    bpy_img.save()
    bpy.data.images.remove(bpy_img)
    strip_png_metadata(out_path)
    return out_path


def generate_hearth_painting_png(out_path: Path, w: int = 512, h: int = 384) -> Path:
    """Generates an original antique pastoral landscape oil painting for the overmantel frame."""
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    u = xx / float(w)
    v = yy / float(h)

    # Golden twilight sky over misty hills and dark highland pines (rich oil contrast!)
    sky = (
        np.array([0.04, 0.03, 0.02], dtype=np.float32) * (1.0 - v[:, :, None])
        + np.array([0.20, 0.12, 0.05], dtype=np.float32) * np.exp(-((v - 0.56) * 3.8) ** 2)[:, :, None]
        + np.array([0.025, 0.038, 0.068], dtype=np.float32) * v[:, :, None]
    )
    img = sky.copy()
    # Glowing moon / sunset sliver + distant mountain ridge + dark spruce treeline
    sun_disc = np.exp(-(((u - 0.62) * 8.0) ** 2 + ((v - 0.62) * 8.0) ** 2))[:, :, None]
    img += np.array([0.32, 0.22, 0.10], dtype=np.float32) * sun_disc
    hill1 = 0.44 + 0.09 * np.sin(u * 5.2 + 0.4) + 0.03 * np.cos(u * 13.0)
    hill2 = 0.28 + 0.07 * np.sin(u * 7.8 + 2.1) + 0.025 * np.sin(u * 23.0)
    lake = (v < 0.23) & (v > 0.12) & (u > 0.25) & (u < 0.82)
    img[v < hill1] = np.array([0.042, 0.034, 0.024], dtype=np.float32)
    img[v < hill2] = np.array([0.016, 0.018, 0.012], dtype=np.float32)
    img[lake] = np.array([0.11, 0.075, 0.040], dtype=np.float32)

    # Varnish craquelure & canvas weave
    rng = np.random.default_rng(1894)
    weave = (0.94 + 0.12 * rng.random((h, w, 1), dtype=np.float32))
    vig = np.clip(1.0 - 0.45 * ((u - 0.5) ** 2 + (v - 0.5) ** 2) * 2.2, 0.35, 1.0)[:, :, None]
    img = np.clip(img * weave * vig, 0.0, 1.0)

    bpy_img = bpy.data.images.new("OvermantelPainting", width=w, height=h, alpha=False)
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[:, :, :3] = np.power(img, 1.0 / 2.2)
    bpy_img.pixels.foreach_set(rgba.ravel())
    bpy_img.filepath_raw = str(out_path)
    bpy_img.file_format = "PNG"
    bpy_img.save()
    bpy.data.images.remove(bpy_img)
    strip_png_metadata(out_path)
    return out_path


def generate_tapestry_png(out_path: Path, style: str = "stone-hearth", w: int = 512, h: int = 768) -> Path:
    """Generates a woven medieval damask or botanical linen wall tapestry in pure code."""
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    u = xx / float(w)
    v = yy / float(h)
    au = np.abs(u - 0.5) * 2.0
    av = np.abs(v - 0.5) * 2.0

    if style == "sunlit-cottage":
        bg = np.array([0.52, 0.48, 0.39], dtype=np.float32)
        motif = np.array([0.24, 0.34, 0.22], dtype=np.float32)
        gold = np.array([0.58, 0.44, 0.24], dtype=np.float32)
        border = np.array([0.36, 0.26, 0.18], dtype=np.float32)
    else:
        bg = np.array([0.22, 0.028, 0.028], dtype=np.float32)
        motif = np.array([0.36, 0.14, 0.05], dtype=np.float32)
        gold = np.array([0.48, 0.33, 0.12], dtype=np.float32)
        border = np.array([0.08, 0.025, 0.025], dtype=np.float32)

    img = np.broadcast_to(bg, (h, w, 3)).copy()
    edge = np.maximum(au, av)
    img[edge > 0.88] = border
    img[(edge > 0.84) & (edge <= 0.88)] = gold

    # Woven damask floral lattice across field
    damask = np.sin(u * 26.0 + np.sin(v * 18.0)) * np.cos(v * 34.0)
    img[(edge <= 0.84) & (damask > 0.25)] = motif
    medallion = ((au * 1.4) ** 2 + (av * 1.1) ** 2) < 0.28
    filigree = (np.sin(au * 42.0) * np.cos(av * 42.0)) > 0.35
    img[medallion & filigree] = gold

    # Vertical woven warp/weft thread sheen + age darkening near edges
    rng = np.random.default_rng(1482)
    threads = (0.90 + 0.18 * rng.random((h, w, 1), dtype=np.float32)) * (0.95 + 0.05 * np.sin(xx * 2.4))[:, :, None]
    shade = np.clip(1.0 - 0.35 * (edge ** 2), 0.55, 1.0)[:, :, None]
    img = np.clip(img * threads * shade, 0.0, 1.0)

    bpy_img = bpy.data.images.new("WallTapestryImg", width=w, height=h, alpha=False)
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[:, :, :3] = np.power(img, 1.0 / 2.2)
    bpy_img.pixels.foreach_set(rgba.ravel())
    bpy_img.filepath_raw = str(out_path)
    bpy_img.file_format = "PNG"
    bpy_img.save()
    bpy.data.images.remove(bpy_img)
    strip_png_metadata(out_path)
    return out_path


def generate_wood_planks_png(out_path: Path, w: int = 1024, h: int = 1024) -> Path:
    """Generates warm sunlit honey-oak cottage floorboards with plank seams & wood grain."""
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    u = xx / float(w)
    v = yy / float(h)

    plank_idx = np.floor(u * 10.0).astype(np.int32)
    plank_u = (u * 10.0) - plank_idx
    seam = (plank_u < 0.025) | (plank_u > 0.975)

    # Staggered butt joints per plank
    butt_v = (v * 3.0 + (plank_idx % 3) * 0.37) % 1.0
    butt_seam = butt_v < 0.012

    rng = np.random.default_rng(4207)
    plank_tone = 0.84 + 0.28 * rng.random(12, dtype=np.float32)[plank_idx % 12]
    grain = 0.88 + 0.14 * np.sin(v * 68.0 + np.sin(u * 90.0 + plank_idx * 1.7) * 2.4)
    grain += 0.06 * np.cos(u * 210.0 + np.sin(v * 25.0) * 3.0)

    base = np.array([0.46, 0.30, 0.16], dtype=np.float32)
    img = base[None, None, :] * (plank_tone * grain)[:, :, None]
    img[seam | butt_seam] = np.array([0.11, 0.07, 0.04], dtype=np.float32)
    img = np.clip(img, 0.0, 1.0)

    bpy_img = bpy.data.images.new("CottagePlanksImg", width=w, height=h, alpha=False)
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[:, :, :3] = np.power(img, 1.0 / 2.2)
    bpy_img.pixels.foreach_set(rgba.ravel())
    bpy_img.filepath_raw = str(out_path)
    bpy_img.file_format = "PNG"
    bpy_img.save()
    bpy.data.images.remove(bpy_img)
    strip_png_metadata(out_path)
    return out_path


# MARK: - Poly Haven CC0 Material & Model Helpers

def make_pbr_material(
    name: str,
    polyhaven_id: str | None,
    fallback_rgb: tuple[float, float, float],
    uv_scale: float = 1.0,
    tint: tuple[float, float, float] = (1.0, 1.0, 1.0),
    roughness_override: float | None = None,
    sheen: float = 0.0,
    bump_strength: float = 0.35,
) -> bpy.types.Material:
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    if "Sheen Weight" in bsdf.inputs:
        bsdf.inputs["Sheen Weight"].default_value = sheen

    maps: dict[str, Path] = {}
    if polyhaven_id:
        try:
            maps = polyhaven.fetch_texture_maps(polyhaven_id, "2k")
        except Exception as exc:
            print(f"[warn] Poly Haven texture '{polyhaven_id}' unavailable, using procedural fallback: {exc}")

    texcoord = nt.nodes.new("ShaderNodeTexCoord")
    mapping = nt.nodes.new("ShaderNodeMapping")
    mapping.inputs["Scale"].default_value = (uv_scale, uv_scale, uv_scale)
    nt.links.new(texcoord.outputs["Object"], mapping.inputs["Vector"])

    if "diff" in maps:
        img_node = nt.nodes.new("ShaderNodeTexImage")
        img_node.projection = "BOX"
        img_node.projection_blend = 0.25
        img_node.image = bpy.data.images.load(str(maps["diff"]), check_existing=True)
        nt.links.new(mapping.outputs["Vector"], img_node.inputs["Vector"])

        if tint != (1.0, 1.0, 1.0):
            mix = nt.nodes.new("ShaderNodeMix")
            mix.data_type = "RGBA"
            mix.blend_type = "MULTIPLY"
            mix.inputs["Factor"].default_value = 1.0
            mix.inputs[7].default_value = (*tint, 1.0)
            nt.links.new(img_node.outputs["Color"], mix.inputs[6])
            nt.links.new(mix.outputs[2], bsdf.inputs["Base Color"])
        else:
            nt.links.new(img_node.outputs["Color"], bsdf.inputs["Base Color"])
    else:
        bsdf.inputs["Base Color"].default_value = (*fallback_rgb, 1.0)

    if roughness_override is not None:
        bsdf.inputs["Roughness"].default_value = roughness_override
    elif "rough" in maps:
        r_node = nt.nodes.new("ShaderNodeTexImage")
        r_node.projection = "BOX"
        r_node.projection_blend = 0.25
        r_node.image = bpy.data.images.load(str(maps["rough"]), check_existing=True)
        r_node.image.colorspace_settings.name = "Non-Color"
        nt.links.new(mapping.outputs["Vector"], r_node.inputs["Vector"])
        nt.links.new(r_node.outputs["Color"], bsdf.inputs["Roughness"])
    else:
        bsdf.inputs["Roughness"].default_value = 0.72

    if "nor_gl" in maps:
        n_node = nt.nodes.new("ShaderNodeTexImage")
        n_node.projection = "BOX"
        n_node.projection_blend = 0.25
        n_node.image = bpy.data.images.load(str(maps["nor_gl"]), check_existing=True)
        n_node.image.colorspace_settings.name = "Non-Color"
        nmap = nt.nodes.new("ShaderNodeNormalMap")
        nmap.inputs["Strength"].default_value = bump_strength
        nt.links.new(mapping.outputs["Vector"], n_node.inputs["Vector"])
        nt.links.new(n_node.outputs["Color"], nmap.inputs["Color"])
        nt.links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])

    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def make_emissive(name: str, rgb: tuple[float, float, float], strength: float) -> bpy.types.Material:
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*rgb, 1.0)
    em.inputs["Strength"].default_value = strength
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    return mat


def import_polyhaven_prop(
    asset_id: str,
    location: tuple[float, float, float],
    rotation_deg: tuple[float, float, float] = (0, 0, 0),
    scale: float = 1.0,
    override_material: bpy.types.Material | None = None,
) -> list[bpy.types.Object]:
    try:
        gltf_path = polyhaven.fetch_model_gltf(asset_id, "2k")
    except Exception as exc:
        print(f"[warn] Poly Haven model '{asset_id}' failed: {exc}")
        return []
    if not gltf_path:
        return []

    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=str(gltf_path))
    imported = [o for o in bpy.data.objects if o not in before]
    if not imported:
        return []

    parent = bpy.data.objects.new(f"Prop_{asset_id}", None)
    bpy.context.scene.collection.objects.link(parent)
    parent.location = Vector(location)
    parent.rotation_euler = Euler(tuple(math.radians(a) for a in rotation_deg), "XYZ")
    parent.scale = Vector((scale, scale, scale))

    for obj in imported:
        if obj.parent is None:
            obj.parent = parent
        if override_material and obj.type == "MESH":
            obj.data.materials.clear()
            obj.data.materials.append(override_material)
    return imported + [parent]


def add_box(
    name: str,
    loc: tuple[float, float, float],
    scale: tuple[float, float, float],
    mat: bpy.types.Material,
    rot_deg: tuple[float, float, float] = (0, 0, 0),
    bevel: float = 0.012,
    wonk_rng: random.Random | None = None,
) -> bpy.types.Object:
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=loc)
    obj = bpy.context.active_object
    obj.name = name
    sx, sy, sz = scale
    rx, ry, rz = rot_deg
    if wonk_rng is not None:
        sx *= wonk_rng.uniform(0.985, 1.015)
        sz *= wonk_rng.uniform(0.985, 1.015)
        rx += wonk_rng.uniform(-0.8, 0.8)
        rz += wonk_rng.uniform(-0.9, 0.9)
    obj.scale = (sx, sy, sz)
    obj.rotation_euler = Euler((math.radians(rx), math.radians(ry), math.radians(rz)), "XYZ")
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    if bevel > 0:
        b = obj.modifiers.new("Bevel", "BEVEL")
        b.width = bevel
        b.segments = 2
    obj.data.materials.append(mat)
    return obj


# MARK: - Reference-Faithful Sanctuary Builder

def build_sanctuary(
    style: str, rug_png: Path, painting_png: Path, tapestry_png: Path, planks_png: Path
) -> dict[str, list[bpy.types.Object]]:
    is_cottage = (style == "sunlit-cottage")
    rng = random.Random(20261209)

    if is_cottage:
        # Genuinely distinct Sunlit Storybook Cottage: warm limewash plaster walls, honey-oak planks, cream timber trim!
        stone_wall_mat = make_pbr_material(
            "WarmLimewashPlaster",
            None,
            fallback_rgb=(0.74, 0.68, 0.57),
            roughness_override=0.84,
            bump_strength=0.18,
        )
        hearth_stone_mat = make_pbr_material(
            "CottageCreamStone",
            "large_sandstone_blocks",
            fallback_rgb=(0.64, 0.57, 0.46),
            uv_scale=0.65,
            tint=(1.42, 1.32, 1.15),
            bump_strength=0.42,
        )
        flagstone_mat = bpy.data.materials.new("HoneyOakPlankFloor")
        fnt = flagstone_mat.node_tree
        fbsdf = fnt.nodes.get("Principled BSDF")
        fimg = fnt.nodes.new("ShaderNodeTexImage")
        fimg.image = bpy.data.images.load(str(planks_png), check_existing=True)
        fbsdf.inputs["Roughness"].default_value = 0.44
        fnt.links.new(fimg.outputs["Color"], fbsdf.inputs["Base Color"])

        window_frame_mat = make_pbr_material("CreamTimberCasement", None, (0.72, 0.67, 0.58), roughness_override=0.52)
    else:
        # Moody Gothic/Tudor Stone Hearth (faithful to the 7 cinematic aesthetic references!)
        stone_wall_mat = make_pbr_material(
            "AshlarStoneWall",
            "large_sandstone_blocks",
            fallback_rgb=(0.24, 0.20, 0.16),
            uv_scale=0.55,
            tint=(0.72, 0.65, 0.56),
            bump_strength=0.65,
        )
        hearth_stone_mat = make_pbr_material(
            "CarvedHearthStone",
            "medieval_blocks_02",
            fallback_rgb=(0.30, 0.25, 0.19),
            uv_scale=0.75,
            tint=(0.95, 0.86, 0.72),
            bump_strength=0.70,
        )
        flagstone_mat = make_pbr_material(
            "FlagstoneFloor",
            "stone_pavers",
            fallback_rgb=(0.16, 0.14, 0.12),
            uv_scale=0.65,
            tint=(0.78, 0.74, 0.68),
            roughness_override=0.34,
            bump_strength=0.45,
        )
        window_frame_mat = hearth_stone_mat

    red_velvet_mat = make_pbr_material(
        "DarkRedVelvet",
        "velour_velvet",
        fallback_rgb=(0.20, 0.34, 0.22) if is_cottage else (0.22, 0.02, 0.03),
        uv_scale=2.2,
        tint=(0.22, 0.40, 0.25) if is_cottage else (0.45, 0.04, 0.06),
        roughness_override=0.72,
        sheen=0.95,
        bump_strength=0.25,
    )
    iron_mat = make_pbr_material("WroughtIron", None, (0.025, 0.025, 0.028), roughness_override=0.40)
    soot_mat = make_pbr_material("FireboxSoot", None, (0.015, 0.013, 0.012), roughness_override=0.94)
    oak_mat = make_pbr_material(
        "DarkOak",
        None,
        (0.34, 0.22, 0.12) if is_cottage else (0.10, 0.055, 0.028),
        roughness_override=0.50,
    )
    log_mat = make_pbr_material(
        "HearthLogs",
        None,
        (0.68, 0.64, 0.56) if is_cottage else (0.07, 0.04, 0.022),
        roughness_override=0.86,
    )
    gilt_frame_mat = make_pbr_material("AntiqueGilt", None, (0.44, 0.30, 0.10), roughness_override=0.36)

    # Woven patterned damask/botanical wall tapestry (replaces flat solid red panel!)
    tapestry_mat = bpy.data.materials.new("WallTapestryDamask")
    tnt = tapestry_mat.node_tree
    tbsdf = tnt.nodes.get("Principled BSDF")
    timg = tnt.nodes.new("ShaderNodeTexImage")
    timg.image = bpy.data.images.load(str(tapestry_png), check_existing=True)
    tbsdf.inputs["Roughness"].default_value = 0.88
    if "Sheen Weight" in tbsdf.inputs:
        tbsdf.inputs["Sheen Weight"].default_value = 0.45
    tnt.links.new(timg.outputs["Color"], tbsdf.inputs["Base Color"])

    # Antique overmantel oil painting material
    painting_mat = bpy.data.materials.new("OvermantelCanvas")
    pnt = painting_mat.node_tree
    pbsdf = pnt.nodes.get("Principled BSDF")
    pimg = pnt.nodes.new("ShaderNodeTexImage")
    pimg.image = bpy.data.images.load(str(painting_png), check_existing=True)
    pbsdf.inputs["Roughness"].default_value = 0.48
    pnt.links.new(pimg.outputs["Color"], pbsdf.inputs["Base Color"])

    # Pure-code Persian medallion rug material
    rug_mat = bpy.data.materials.new("WovenPersianRug")
    rug_mat.use_nodes = True
    rnt = rug_mat.node_tree
    rbsdf = rnt.nodes.get("Principled BSDF")
    rimg = rnt.nodes.new("ShaderNodeTexImage")
    rimg.image = bpy.data.images.load(str(rug_png), check_existing=True)
    rbsdf.inputs["Roughness"].default_value = 0.90
    if "Sheen Weight" in rbsdf.inputs:
        rbsdf.inputs["Sheen Weight"].default_value = 0.35
    rnt.links.new(rimg.outputs["Color"], rbsdf.inputs["Base Color"])

    # Emissives strictly isolated to their own light groups (Fable §0 bug fix #3!)
    white_fire_em = make_emissive("WhiteFireEmissive", (1.0, 1.0, 1.0), 18.0)
    white_candle_em = make_emissive("WhiteCandleEmissive", (1.0, 1.0, 1.0), 16.0)
    emissive_groups: dict[str, list[bpy.types.Object]] = {"fire": [], "candle": [], "glass_mask": []}

    # 1. Worn Flagstone Floor + Vaulted Stone Ceiling & Oak Beams
    add_box("FlagstoneFloor", (0.0, 3.2, -0.05), (5.4, 5.2, 0.10), flagstone_mat, bevel=0.0)
    add_box("StoneCeiling", (0.0, 3.2, 2.95), (5.4, 5.2, 0.14), stone_wall_mat, bevel=0.0)
    for by in (2.2, 3.4, 4.4):
        add_box(f"OakBeam_{by}", (0.0, by, 2.82), (5.2, 0.20, 0.22), oak_mat, bevel=0.015, wonk_rng=rng)

    # 2. Back & Side Stone Walls with Opening for Tall 3-Light Gothic Window (X: 0.42...1.78, Z: 0.44...2.58)
    add_box("BackWall_Left", (-1.10, 4.55, 1.48), (3.04, 0.36, 3.0), stone_wall_mat, bevel=0.01)
    add_box("BackWall_Right", (2.15, 4.55, 1.48), (0.74, 0.36, 3.0), stone_wall_mat, bevel=0.01)
    add_box("BackWall_UnderWin", (1.10, 4.55, 0.22), (1.42, 0.36, 0.44), stone_wall_mat, bevel=0.01)
    add_box("BackWall_OverWin", (1.10, 4.55, 2.78), (1.42, 0.36, 0.44), stone_wall_mat, bevel=0.01)
    add_box("LeftWall", (-2.15, 2.8, 1.48), (0.28, 4.8, 3.0), stone_wall_mat, bevel=0.0)
    add_box("RightWall_Front", (1.98, 2.15, 1.48), (0.26, 2.2, 3.0), stone_wall_mat, bevel=0.01)
    add_box("RightWall_Back", (1.98, 4.45, 1.48), (0.26, 0.56, 3.0), stone_wall_mat, bevel=0.01)
    add_box("RightWall_OverDoor", (1.98, 3.70, 2.52), (0.26, 0.96, 0.92), stone_wall_mat, bevel=0.01)

    # 3. Massive Tapered Carved Stone Hearth & Hood (Ref 03 & 07!) on Left Diagonal
    hrot = (0.0, 0.0, -40.0)
    add_box("Hearth_JambL", (-1.78, 3.38, 0.62), (0.44, 0.62, 1.24), hearth_stone_mat, hrot, bevel=0.025, wonk_rng=rng)
    add_box("Hearth_JambR", (-0.82, 4.18, 0.62), (0.44, 0.62, 1.24), hearth_stone_mat, hrot, bevel=0.025, wonk_rng=rng)
    add_box("Hearth_Lintel", (-1.30, 3.78, 1.22), (1.82, 0.68, 0.34), hearth_stone_mat, hrot, bevel=0.022)
    add_box("Hearth_MantelLedge", (-1.24, 3.72, 1.42), (1.92, 0.36, 0.10), hearth_stone_mat, hrot, bevel=0.018)
    add_box("Hearth_Apron", (-1.14, 3.62, 0.04), (1.86, 0.56, 0.08), hearth_stone_mat, hrot, bevel=0.015)
    add_box("Hearth_BackFirebox", (-1.58, 4.08, 0.56), (1.16, 0.18, 1.12), soot_mat, hrot, bevel=0.01)

    # Carved stone mantel cornice + flush-mounted gilded overmantel painting (proud of hood face so NEVER occluded!)
    add_box("Hearth_CorniceLo", (-1.22, 3.70, 1.36), (1.88, 0.30, 0.06), hearth_stone_mat, hrot, bevel=0.012)
    # Recessed stone hood behind the painting so the gilded frame & oil painting stand cleanly proud
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(-1.56, 4.04, 2.24))
    hood = bpy.context.active_object
    hood.name = "Hearth_TaperedHood"
    hood.scale = (1.56, 0.46, 1.44)
    hood.rotation_euler = Euler((0, 0, math.radians(-40.0)), "XYZ")
    bpy.ops.object.transform_apply(scale=True)
    for v in hood.data.vertices:
        if v.co.z > 0.0:
            v.co.x *= 0.72
            v.co.y *= 0.56
            v.co.y += 0.10
    hb = hood.modifiers.new("Bevel", "BEVEL")
    hb.width = 0.025
    hb.segments = 2
    hood.data.materials.append(hearth_stone_mat)

    # Overmantel frame & painting mounted forward along hearth normal (+0.643, -0.766) at Z=1.96
    add_box("Hearth_PaintingFrame", (-1.22, 3.74, 1.96), (1.06, 0.06, 0.76), gilt_frame_mat, hrot, bevel=0.014)
    bpy.ops.mesh.primitive_plane_add(size=1.0, location=(-1.195, 3.71, 1.96))
    canvas = bpy.context.active_object
    canvas.name = "Hearth_PaintingCanvas"
    canvas.scale = (0.92, 0.62, 1.0)
    canvas.rotation_euler = Euler((math.radians(90.0), 0.0, math.radians(-40.0)), "XYZ")
    bpy.ops.object.transform_apply(scale=True)
    canvas.data.materials.append(painting_mat)

    # Woven damask/botanical tapestry banner mounted cleanly on back wall beside window
    add_box("WallTapestry_Rod", (-0.18, 4.35, 2.52), (0.86, 0.035, 0.035), iron_mat, bevel=0.005)
    bpy.ops.mesh.primitive_plane_add(size=1.0, location=(-0.18, 4.36, 1.92))
    tap = bpy.context.active_object
    tap.name = "WallTapestry_Cloth"
    tap.scale = (0.76, 1.18, 1.0)
    tap.rotation_euler = Euler((math.radians(90.0), 0.0, 0.0), "XYZ")
    bpy.ops.object.transform_apply(scale=True)
    tap.data.materials.append(tapestry_mat)

    # Cast-iron embossed fireback + wrought-iron grate + full stacked hearth log pile (no blank firebox!)
    add_box("Hearth_CastIronBack", (-1.46, 3.98, 0.48), (0.88, 0.04, 0.84), iron_mat, hrot, bevel=0.012)
    add_box("GrateRail", (-1.06, 3.58, 0.18), (0.96, 0.028, 0.028), iron_mat, hrot, bevel=0.004)
    for gi in range(-4, 5):
        off = gi * 0.105
        gx = -1.06 + off * math.cos(math.radians(-40.0))
        gy = 3.58 + off * math.sin(math.radians(-40.0))
        add_box(f"GrateBar_{gi}", (gx, gy, 0.11), (0.018, 0.018, 0.18), iron_mat, hrot, bevel=0.002)

    log_specs = [
        (-1.32, 3.84, 0.15, 86, 4, -36),
        (-1.26, 3.78, 0.16, 86, -6, -44),
        (-1.36, 3.88, 0.22, 84, 12, -26),
        (-1.28, 3.82, 0.26, 78, -14, -56),
        (-1.22, 3.75, 0.21, 82, 8, -22),
        (-1.34, 3.86, 0.30, 74, 16, -40),
    ]
    for li, (lx, ly, lz, rx, ry, rz) in enumerate(log_specs):
        bpy.ops.mesh.primitive_cylinder_add(vertices=18, radius=0.068, depth=0.62, location=(lx, ly, lz))
        log = bpy.context.active_object
        log.name = f"HearthLog_{li}"
        log.rotation_euler = Euler((math.radians(rx), math.radians(ry), math.radians(rz)), "XYZ")
        log.data.materials.append(log_mat)

    ember = add_box("EmberCore", (-1.28, 3.81, 0.11), (0.58, 0.32, 0.09), white_fire_em, hrot, bevel=0.03)
    emissive_groups["fire"].append(ember)

    # 4. Tall 3-Light Window: Gothic Leaded Diamond (stone-hearth) vs Cream Cottage Casement (sunlit-cottage)
    add_box("WinJamb_L", (0.42, 4.66, 1.50), (0.14, 0.46, 2.20), window_frame_mat, bevel=0.018)
    add_box("WinJamb_R", (1.78, 4.66, 1.50), (0.14, 0.46, 2.20), window_frame_mat, bevel=0.018)
    add_box("WinMullion_1", (0.87, 4.80, 1.50), (0.075, 0.24, 2.16), window_frame_mat, bevel=0.012)
    add_box("WinMullion_2", (1.33, 4.80, 1.50), (0.075, 0.24, 2.16), window_frame_mat, bevel=0.012)
    add_box("WinTransom_Lo", (1.10, 4.82, 1.18), (1.36, 0.14, 0.07), window_frame_mat, bevel=0.010)
    add_box("WinTransom_Hi", (1.10, 4.82, 1.92), (1.36, 0.14, 0.07), window_frame_mat, bevel=0.010)
    add_box("WinSill", (1.10, 4.62, 0.44), (1.46, 0.56, 0.09), window_frame_mat, bevel=0.015)

    if is_cottage:
        # Bright cream cottage casement muntin grid (clean rectangular panes, airy daylight!)
        for mx in (0.645, 1.10, 1.555):
            add_box(f"CottageMuntinV_{mx}", (mx, 4.84, 1.50), (0.022, 0.024, 2.12), window_frame_mat, bevel=0.003)
        for mz in (0.81, 1.55, 2.24):
            add_box(f"CottageMuntinH_{mz}", (1.10, 4.84, mz), (1.36, 0.024, 0.022), window_frame_mat, bevel=0.003)
    else:
        # Pointed stone arch hoods at the top of each of the 3 Gothic lancets
        for lx in (0.645, 1.10, 1.555):
            add_box(f"ArchCuspsL_{lx}", (lx - 0.10, 4.78, 2.48), (0.24, 0.22, 0.16), hearth_stone_mat, rot_deg=(0, 32, 0), bevel=0.01)
            add_box(f"ArchCuspsR_{lx}", (lx + 0.10, 4.78, 2.48), (0.24, 0.22, 0.16), hearth_stone_mat, rot_deg=(0, -32, 0), bevel=0.01)
        # Full diamond lead lattice extending past every corner/sill (zero missing crossings or bottom voids!)
        for di in range(-12, 16):
            cx = 0.42 + di * 0.13
            add_box(f"LeadA_{di}", (cx, 4.84, 1.50), (0.010, 0.010, 3.20), iron_mat, rot_deg=(0, 35, 0), bevel=0.0)
            add_box(f"LeadB_{di}", (cx, 4.84, 1.50), (0.010, 0.010, 3.20), iron_mat, rot_deg=(0, -35, 0), bevel=0.0)

    # 5. Pure-Code Woven Persian Medallion Rug on the Flagstones
    bpy.ops.mesh.primitive_plane_add(size=1.0, location=(-0.38, 2.72, 0.008))
    rug = bpy.context.active_object
    rug.name = "PersianMedallionRug"
    rug.scale = (1.68, 1.24, 1.0)
    bpy.ops.object.transform_apply(scale=True)
    rug.data.materials.append(rug_mat)

    # 6. Poly Haven CC0 Film-Quality Furniture & Props (fetched to ~/.cache, never committed!)
    # Hero Dark Red Velvet Club Armchair at (-0.18, 3.45) angled warmly toward hearth & viewer
    armchair = import_polyhaven_prop("ArmChair_01", location=(-0.18, 3.45, 0.0), rotation_deg=(0, 0, -28), scale=1.02, override_material=red_velvet_mat)
    if not armchair:
        # Procedural fallback only if offline
        add_box("FallbackChair", (-0.18, 3.45, 0.42), (0.76, 0.74, 0.84), red_velvet_mat, rot_deg=(0, 0, -28), bevel=0.08)

    # Scaled and pulled-back velvet ottoman (balanced foreground accent, not an oversized dark blob!)
    import_polyhaven_prop("Ottoman_01", location=(0.86, 2.86, 0.0), rotation_deg=(0, 0, 22), scale=0.66, override_material=red_velvet_mat)
    import_polyhaven_prop("wooden_bookshelf_worn", location=(-0.18, 4.22, 0.0), rotation_deg=(0, 0, 0), scale=0.95)
    import_polyhaven_prop("book_encyclopedia_set_01", location=(-0.22, 4.18, 1.12), rotation_deg=(0, 0, 0), scale=1.0)
    import_polyhaven_prop("brass_candleholders", location=(-1.42, 3.60, 1.47), rotation_deg=(0, 0, -35), scale=1.05)
    import_polyhaven_prop("brass_candleholders", location=(-0.98, 3.98, 1.47), rotation_deg=(0, 0, 18), scale=0.92)
    import_polyhaven_prop("vintage_oil_lamp", location=(-0.44, 4.12, 1.15), rotation_deg=(0, 0, 20), scale=1.05)

    # Isolated candle flame beads (candle pass ONLY!)
    for idx, (fx, fy, fz) in enumerate([(-1.42, 3.60, 1.72), (-0.98, 3.98, 1.69), (-0.44, 4.12, 1.32)]):
        bpy.ops.mesh.primitive_uv_sphere_add(segments=12, ring_count=8, radius=0.015, location=(fx, fy, fz))
        fl = bpy.context.active_object
        fl.name = f"CandleFlame_{idx}"
        fl.data.materials.append(white_candle_em)
        emissive_groups["candle"].append(fl)

    # Exterior binary window mask plane (strictly behind glass plane at Y = 5.08)
    bpy.ops.mesh.primitive_plane_add(size=1.0, location=(1.10, 5.08, 1.50))
    gmask = bpy.context.active_object
    gmask.name = "WindowMaskPlane"
    gmask.scale = (1.55, 2.30, 1.0)
    gmask.rotation_euler = Euler((math.radians(90.0), 0.0, 0.0), "XYZ")
    bpy.ops.object.transform_apply(scale=True)
    gmask.hide_render = True
    emissive_groups["glass_mask"].append(gmask)

    return emissive_groups


def build_honest_lights(style: str = "stone-hearth") -> dict[str, list[bpy.types.Object]]:
    """ZERO fake room fill lights! Every photon enters through the gothic window or comes from hearth/candles."""
    is_cottage = (style == "sunlit-cottage")
    def area(name: str, loc: tuple[float, float, float], rot: tuple[float, float, float], energy: float, sx: float, sy: float):
        ld = bpy.data.lights.new(name, type="AREA")
        ld.energy = energy
        ld.shape = "RECTANGLE"
        ld.size = sx
        ld.size_y = sy
        ld.color = (1.0, 1.0, 1.0)
        obj = bpy.data.objects.new(name, ld)
        bpy.context.scene.collection.objects.link(obj)
        obj.location = Vector(loc)
        obj.rotation_euler = Euler(tuple(math.radians(a) for a in rot), "XYZ")
        return obj

    def point(name: str, loc: tuple[float, float, float], energy: float, radius: float):
        ld = bpy.data.lights.new(name, type="POINT")
        ld.energy = energy
        ld.shadow_soft_size = radius
        ld.color = (1.0, 1.0, 1.0)
        obj = bpy.data.objects.new(name, ld)
        bpy.context.scene.collection.objects.link(obj)
        obj.location = Vector(loc)
        return obj

    def sun(name: str, rot: tuple[float, float, float], energy: float, angle_deg: float):
        ld = bpy.data.lights.new(name, type="SUN")
        ld.energy = energy
        ld.angle = math.radians(angle_deg)
        ld.color = (1.0, 1.0, 1.0)
        obj = bpy.data.objects.new(name, ld)
        bpy.context.scene.collection.objects.link(obj)
        obj.rotation_euler = Euler(tuple(math.radians(a) for a in rot), "XYZ")
        return obj

    return {
        # Sun shines from OUTSIDE the window at a generous golden diagonal sweeping across chair & rug!
        "sun": [sun("GothicSun", rot=(38.0 if is_cottage else 46.0, 0.0, 148.0), energy=18.0 if is_cottage else 12.0, angle_deg=2.8)],
        # Sky portal sits OUTSIDE the glass plane (Y = 5.20 > 4.84!) so window mullions cast real shadow!
        "sky": [area("ExteriorSkyPortal", loc=(1.10, 5.20, 1.50), rot=(-90.0, 0.0, 0.0), energy=640.0 if is_cottage else 280.0, sx=1.55, sy=2.20)],
        # Warm roaring hearth fire strictly inside firebox
        "fire": [
            point("HearthCore", loc=(-1.26, 3.76, 0.34), energy=260.0, radius=0.16),
            area("HearthMouth", loc=(-1.10, 3.62, 0.44), rot=(86.0, 0.0, -40.0), energy=95.0, sx=0.72, sy=0.56),
        ],
        # Mantel candlesticks (balanced so overmantel oil painting never blows out!) + reading lamp + passage sconce
        "candle": [
            point("CandleL", loc=(-1.46, 3.58, 1.74), energy=15.0, radius=0.04),
            point("CandleR", loc=(-0.94, 4.00, 1.71), energy=15.0, radius=0.04),
            point("OilLamp", loc=(-0.44, 4.12, 1.34), energy=48.0, radius=0.07),
            area("PassageSconce", loc=(2.18, 3.70, 1.48), rot=(84.0, 0.0, 90.0), energy=42.0, sx=0.55, sy=0.75),
        ],
    }


def load_exr_rgb(path: Path) -> np.ndarray:
    img = bpy.data.images.load(str(path), check_existing=False)
    w, h = img.size
    buf = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(buf)
    bpy.data.images.remove(img)
    return buf.reshape((h, w, 4))[:, :, :3]


def save_srgb_png(rgb_linear: np.ndarray, out_path: Path) -> None:
    h, w, _ = rgb_linear.shape
    clamped = np.clip(rgb_linear, 0.0, 1.0)
    # Exact sRGB encode
    srgb = np.where(clamped <= 0.0031308, clamped * 12.92, 1.055 * np.power(np.maximum(clamped, 1e-7), 1.0 / 2.4) - 0.055)
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[:, :, :3] = np.clip(srgb, 0.0, 1.0)
    bpy_img = bpy.data.images.new(out_path.stem, width=w, height=h, alpha=False)
    bpy_img.pixels.foreach_set(rgba.ravel())
    bpy_img.filepath_raw = str(out_path)
    bpy_img.file_format = "PNG"
    bpy_img.save()
    bpy.data.images.remove(bpy_img)
    strip_png_metadata(out_path)


def shared_region_painted_realism(passes_linear: dict[str, np.ndarray]) -> dict[str, np.ndarray]:
    """
    Shared-layout subtle painted-realism pass (Fable v2):
    Computes ONE jittered-grid brush-stroke cell map from the combined luminance guide,
    then averages every light pass inside the exact same cells with a gentle 55% painted blend
    so real scanned stone/velvet detail stays lush while reading unmistakably as painted realism!
    """
    any_arr = next(iter(passes_linear.values()))
    h, w, _ = any_arr.shape
    cell = 8  # Fine 8 px painterly brushwork at 2048x1536 (Fable 6-14 px target)
    gy = (h + cell - 1) // cell
    gx = (w + cell - 1) // cell

    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    # Subtle organic brush-stroke warp shared identically across all 4 passes
    wx = xx + 2.2 * np.sin(yy * 0.045) + 1.4 * np.cos(xx * 0.032 + yy * 0.02)
    wy = yy + 2.2 * np.cos(xx * 0.041) + 1.4 * np.sin(yy * 0.037 - xx * 0.015)
    cx = np.clip((wx / float(cell)).astype(np.int32), 0, gx - 1)
    cy = np.clip((wy / float(cell)).astype(np.int32), 0, gy - 1)
    labels = (cy * gx + cx).ravel()
    num_cells = gx * gy
    counts = np.maximum(1.0, np.bincount(labels, minlength=num_cells).astype(np.float32))

    # Fable lost-edges focus: keep crisp detail near focal center (armchair + hearth), soften outer corners!
    norm_x = (xx / float(w) - 0.44) * 1.4
    norm_y = (yy / float(h) - 0.46) * 1.4
    dist_focus = np.clip(np.sqrt(norm_x ** 2 + norm_y ** 2), 0.0, 1.0)
    paint_weight = 0.42 + 0.36 * (dist_focus ** 1.35)  # 42% brush in focal heart -> 78% soft lost edges in corners!

    painted: dict[str, np.ndarray] = {}
    for name, arr in passes_linear.items():
        out = np.empty_like(arr)
        for ch in range(3):
            sums = np.bincount(labels, weights=arr[:, :, ch].ravel(), minlength=num_cells).astype(np.float32)
            cell_mean = (sums / counts)[labels].reshape((h, w))
            out[:, :, ch] = arr[:, :, ch] * (1.0 - paint_weight) + cell_mean * paint_weight
        painted[name] = out
    return painted


def main() -> None:
    args = parse_args()
    out_dir = Path(args.out).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    tmp_dir = out_dir / "_exr_tmp"
    tmp_dir.mkdir(parents=True, exist_ok=True)

    reset_scene()
    configure_cycles(args.width, args.height, args.samples)
    cam = setup_camera(args.orientation)

    rug_png = tmp_dir / "persian_rug.png"
    painting_png = tmp_dir / "overmantel_painting.png"
    tapestry_png = tmp_dir / "wall_tapestry.png"
    planks_png = tmp_dir / "cottage_planks.png"
    generate_persian_rug_png(rug_png, style=args.style)
    generate_hearth_painting_png(painting_png)
    generate_tapestry_png(tapestry_png, style=args.style)
    generate_wood_planks_png(planks_png)
    emissive_groups = build_sanctuary(args.style, rug_png, painting_png, tapestry_png, planks_png)
    light_groups = build_honest_lights(args.style)

    # Project exact 3D room anchors into camera UV (0..1 bottom-left origin matching Metal uv!)
    scene = bpy.context.scene
    bpy.context.view_layer.update()
    anchor_world = {
        "fire_uv": (-1.26, 3.76, 0.36),
        "candle_l_uv": (-1.42, 3.60, 1.74),
        "candle_r_uv": (-0.98, 3.98, 1.71),
        "oil_lamp_uv": (-0.44, 4.12, 1.34),
        "owl_uv": (0.65, 4.72, 0.56),
        "chair_seat_uv": (-0.18, 3.40, 0.44),
        "hearth_rug_uv": (-0.42, 2.82, 0.04),
        "window_spot_uv": (1.05, 3.85, 0.04),
        "window_center_uv": (1.10, 4.84, 1.55),
    }
    anchors_uv: dict[str, list[float]] = {}
    for key, pos in anchor_world.items():
        co = world_to_camera_view(scene, cam, Vector(pos))
        anchors_uv[key] = [round(float(co.x), 5), round(float(co.y), 5)]

    world = bpy.data.worlds.new("DarkWorld")
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs[0].default_value = (0.0, 0.0, 0.0, 1.0)
        bg.inputs[1].default_value = 0.0
    bpy.context.scene.world = world

    # Render scene-linear 16-bit half-float EXR passes (Fable §0 bug fix #2 & #3!)
    scene = bpy.context.scene
    scene.render.image_settings.file_format = "OPEN_EXR"
    scene.render.image_settings.color_mode = "RGB"
    scene.render.image_settings.color_depth = "16"

    raw_passes: dict[str, np.ndarray] = {}
    for group_name in ["sun", "sky", "fire", "candle"]:
        for lname, lobjs in light_groups.items():
            for o in lobjs:
                o.hide_render = (lname != group_name)
        for ename, eobjs in emissive_groups.items():
            for o in eobjs:
                o.hide_render = (ename != group_name)

        exr_path = tmp_dir / f"room_{group_name}.exr"
        scene.render.filepath = str(exr_path)
        bpy.ops.render.render(write_still=True)
        raw_passes[group_name] = load_exr_rgb(exr_path)
        print(f"Rendered EXR pass: {group_name}")

    # Shared-layout painted realism + peak normalization for 8-bit sRGB transport (no clipping/banding!)
    painted = shared_region_painted_realism(raw_passes)
    peaks: dict[str, float] = {}
    for name, arr in painted.items():
        peak = float(max(0.25, np.percentile(arr, 99.6)))
        peaks[name] = peak
        norm = np.clip(arr / peak, 0.0, 1.0)
        save_srgb_png(norm, out_dir / f"room_{name}.png")

    manifest = {
        "style": args.style,
        "orientation": args.orientation,
        "width": args.width,
        "height": args.height,
        "peaks": peaks,
        "anchors": anchors_uv,
    }
    (out_dir / "pass_manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")

    # Binary window glass mask (strictly clean, unblurred)
    for lobjs in light_groups.values():
        for o in lobjs:
            o.hide_render = True
    for ename, eobjs in emissive_groups.items():
        for o in eobjs:
            o.hide_render = (ename != "glass_mask")
    mask_obj = emissive_groups["glass_mask"][0]
    mask_obj.data.materials.clear()
    mask_obj.data.materials.append(make_emissive("PureWhiteMask", (1.0, 1.0, 1.0), 1.0))
    scene.cycles.samples = 8
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_depth = "8"
    mask_path = out_dir / "mask_window.png"
    scene.render.filepath = str(mask_path)
    bpy.ops.render.render(write_still=True)
    strip_png_metadata(mask_path)

    # Render dusk & midday review previews if requested
    if args.preview_out:
        prev_dir = Path(args.preview_out).resolve()
        prev_dir.mkdir(parents=True, exist_ok=True)
        dusk = (
            painted["fire"] * np.array([2.24, 0.69, 0.09], dtype=np.float32) * 0.95
            + painted["candle"] * np.array([2.05, 0.74, 0.14], dtype=np.float32) * 0.85
            + painted["sky"] * np.array([0.75, 0.96, 2.05], dtype=np.float32) * 0.35
        )
        day = (
            painted["sun"] * np.array([1.22, 0.96, 0.76], dtype=np.float32) * 0.95
            + painted["sky"] * np.array([0.88, 0.99, 1.35], dtype=np.float32) * 1.05
            + painted["fire"] * np.array([2.24, 0.69, 0.09], dtype=np.float32) * (0.0 if args.style == "sunlit-cottage" else 0.25)
        )
        for label, img_lin in [("preview_dusk.png", dusk), ("preview_day.png", day)]:
            lum = 0.229 * img_lin[:, :, 0] + 0.6917 * img_lin[:, :, 1] + 0.0793 * img_lin[:, :, 2]
            lum_t = (lum * (1.0 + lum / 16.0)) / (1.0 + lum)
            mapped = img_lin * (lum_t / np.maximum(lum, 1e-5))[:, :, None]
            save_srgb_png(0.012 + 0.988 * np.clip(mapped, 0.0, 1.0), prev_dir / label)
            print(f"Saved review preview: {prev_dir / label}")

    # Clean up temporary EXRs
    for f in tmp_dir.glob("*"):
        f.unlink(missing_ok=True)
    tmp_dir.rmdir()


if __name__ == "__main__":
    main()
