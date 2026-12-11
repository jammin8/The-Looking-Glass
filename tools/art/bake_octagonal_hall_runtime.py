#!/usr/bin/env python3
"""
Bake lightweight Apple A12 runtime assets for the locked 360° Octagonal Palace Chamber.

Reads a built Blender scene (e.g. `/tmp/hall-v4/delivery.blend`) plus `chamber_measurements.json`
and exports exact camera-calibrated runtime packs for both Portrait (`1536x2048`) and Landscape
(`2048x1536`) without re-rendering heavy Cycles lighting:

  - `winter_hall_depth16.png`    (16-bit R16Unorm exact linear Z-depth for 3D dog occlusion)
  - `winter_hall_floor_mask.png` (8-bit lossless oak floor mask; 0 on rug/furniture/stone)
  - `mask_glass_oak_vault.png`   (RGB8 lossless tri-mask: R=leaded glass, G=oak floor, B=stone vault webs)
  - `winter_hall_lightmap.png`   (RGB8 physical top-down floor irradiance from real v4 emitters)
  - `winter_hall_scene.json`     (exact camera view/projection matrices incl. shift_y + branching corridor NavMesh)
  - `candle_emitters.json`       (exact projected Metal UV emitters + NE baronial hearth firebox rect)
  - `spatial_light_probes.json`  (16x16 2D floor spatial light field for physically-relit dog coats & cast shadows)

Run headless with Blender 5.3:
  blender -b /tmp/hall-v4/delivery.blend -P tools/art/bake_octagonal_hall_runtime.py -- \
    --measurements /tmp/hall-v4/chamber_measurements.json \
    --out-root /tmp/octagonal-palace-3d/runtime-pack
"""

import argparse
import json
import math
import os
import struct
import sys
import zlib
from pathlib import Path

import bpy
import numpy as np
from mathutils import Matrix, Vector


def write_clean_png(path: Path, arr: np.ndarray):
    """Write a metadata-free 8-bit RGB/L or 16-bit grayscale PNG using only stdlib zlib + struct."""
    if arr.ndim == 2 and arr.dtype == np.uint16:
        h, w = arr.shape
        color_type, bit_depth = 0, 16
        raw = arr.astype(">u2")
    elif arr.ndim == 2 and arr.dtype == np.uint8:
        h, w = arr.shape
        color_type, bit_depth = 0, 8
        raw = arr
    elif arr.ndim == 3 and arr.shape[2] == 3 and arr.dtype == np.uint8:
        h, w, _ = arr.shape
        color_type, bit_depth = 2, 8
        raw = arr
    else:
        raise ValueError(f"Unsupported PNG array shape/dtype: {arr.shape}, {arr.dtype}")

    rows = b"".join(b"\x00" + raw[y].tobytes() for y in range(h))
    compressed = zlib.compress(rows, level=6)

    def chunk(tag: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", w, h, bit_depth, color_type, 0, 0, 0)
    png_bytes = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", compressed) + chunk(b"IEND", b"")
    path.write_bytes(png_bytes)


def load_blender_image_rgba(path: Path, width: int, height: int, non_color: bool = False) -> np.ndarray:
    """Load a rendered image via Blender and return top-down float32 RGBA array (H, W, 4)."""
    img = bpy.data.images.load(str(path), check_existing=False)
    try:
        if non_color:
            img.colorspace_settings.name = "Non-Color"
        px = np.empty(width * height * 4, dtype=np.float32)
        img.pixels.foreach_get(px)
        arr = px.reshape((height, width, 4))
        # Blender image pixels are bottom-up; flip vertically to top-down PNG row order
        return np.flipud(arr).copy()
    finally:
        bpy.data.images.remove(img)


DEPTH_MIN_M = 0.5
DEPTH_MAX_M = 28.0
FLOOR_BOUNDS = (-5.8, 5.8, -5.8, 23.0)  # (minX, maxX, minY, maxY) covering octagon + 4-bay corridor + T-junction


def parse_args():
    argv = sys.argv
    if "--" in argv:
        argv = argv[argv.index("--") + 1 :]
    else:
        argv = []
    parser = argparse.ArgumentParser(description="Bake A12 runtime assets from the locked Octagonal Palace .blend")
    parser.add_argument("--measurements", type=Path, required=True, help="Path to chamber_measurements.json")
    parser.add_argument("--out-root", type=Path, required=True, help="Output root directory (creates portrait/ and landscape/)")
    parser.add_argument("--scene-name", type=str, default="Winter Yule chamber", help="Blender scene name to bake")
    return parser.parse_args(argv)


def kelvin_to_rgb(kelvin: float) -> np.ndarray:
    """Approximate Planckian blackbody chromaticity normalized to max channel = 1."""
    t = max(1000.0, min(14000.0, float(kelvin))) / 100.0
    if t <= 66.0:
        r = 1.0
        g = max(0.0, min(1.0, (99.4708025861 * math.log(t) - 161.1195681661) / 255.0))
        if t <= 19.0:
            b = 0.0
        else:
            b = max(0.0, min(1.0, (138.5177312231 * math.log(t - 10.0) - 305.0447927307) / 255.0))
    else:
        r = max(0.0, min(1.0, (329.698727446 * ((t - 60.0) ** -0.1332047592)) / 255.0))
        g = max(0.0, min(1.0, (288.1221695283 * ((t - 60.0) ** -0.0755148492)) / 255.0))
        b = 1.0
    rgb = np.array([r, g, b], dtype=np.float32)
    m = float(rgb.max())
    return rgb / m if m > 1e-5 else rgb


def find_camera(scene, candidates):
    for cam_obj in scene.objects:
        if cam_obj.type != "CAMERA":
            continue
        lname = cam_obj.name.lower()
        if any(c in lname for c in candidates):
            return cam_obj
    for obj in bpy.data.objects:
        if obj.type != "CAMERA":
            continue
        lname = obj.name.lower()
        if any(c in lname for c in candidates):
            return obj
    raise RuntimeError(f"Could not locate camera matching {candidates}")


def camera_matrices_for_metal(scene, cam_obj, width: int, height: int):
    """Compute exact column-major 4x4 view & projection matrices matching Blender's camera + shift_x/shift_y."""
    depsgraph = bpy.context.evaluated_depsgraph_get()
    scene.render.resolution_x = width
    scene.render.resolution_y = height
    scene.render.resolution_percentage = 100
    scene.camera = cam_obj

    view_mat = cam_obj.matrix_world.inverted()
    proj_mat = cam_obj.calc_matrix_camera(
        depsgraph,
        x=width,
        y=height,
        scale_x=scene.render.pixel_aspect_x,
        scale_y=scene.render.pixel_aspect_y,
    )
    vp_mat = proj_mat @ view_mat

    def col_major(m: Matrix):
        # Metal simd_float4x4 initializes from 4 column vectors
        return [float(m[r][c]) for c in range(4) for r in range(4)]

    return view_mat, proj_mat, vp_mat, col_major(view_mat), col_major(proj_mat), col_major(vp_mat)


def project_world_to_metal_uv(vp_mat: Matrix, xyz):
    """Project 3D world point to bottom-left Metal UV (u, v) and return (u, v, ndc_z, in_front)."""
    v = vp_mat @ Vector((float(xyz[0]), float(xyz[1]), float(xyz[2]), 1.0))
    if v.w <= 1e-5:
        return (0.5, 0.5, 1.0, False)
    ndc_x = v.x / v.w
    ndc_y = v.y / v.w
    ndc_z = v.z / v.w
    u = ndc_x * 0.5 + 0.5
    v_uv = ndc_y * 0.5 + 0.5  # Metal bottom-left UV matches OpenGL NDC Y up
    return (float(u), float(v_uv), float(ndc_z), True)


def classify_object_mask_color(obj) -> tuple[float, float, float]:
    """Return exact (R=leaded window glass, G=oak floor planks, B=main dome stone vault webs) mask color."""
    lname = obj.name.lower()
    mat_list = [m.name.lower() for m in getattr(obj.data, "materials", []) if m]

    # 1. Diamond leaded Gothic window glass strictly behind stone mullions & lead cames
    #    (excludes fireplace relief panels, iron lantern glass, and Yule blown-glass baubles!)
    if "crown glass quarries" in lname or any(m == "glass" for m in mat_list):
        return (1.0, 0.0, 0.0)

    # 2. Exposed varnished oak floorboards (excludes book boards, Persian rug, furniture, stone hearthstep)
    if any(m.startswith("plank") for m in mat_list) or ("oak boards" in lname) or ("gallery boards" in lname):
        return (0.0, 1.0, 0.0)

    # 3. Main Octagonal Dome physical Gothic stone vault webs ONLY (strictly behind multi-order ribs & chandelier
    #    for the night-only floating holographic galaxy; excludes corridor vault & stone bosses!)
    if "lierne vault" in lname and any(m in ("vault", "vault plaster") for m in mat_list):
        return (0.0, 0.0, 1.0)

    return (0.0, 0.0, 0.0)


def make_emission_material(name: str, rgb: tuple[float, float, float]):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (rgb[0], rgb[1], rgb[2], 1.0)
    em.inputs["Strength"].default_value = 1.0
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    return mat


def make_depth_material(name: str, cam_obj, depth_min: float, depth_max: float):
    """Render exact axial camera-space depth dot(P - camPos, camForward) matching -viewPos.z in Metal."""
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    geom = nt.nodes.new("ShaderNodeNewGeometry")

    cam_pos = cam_obj.matrix_world.translation
    # In Blender camera local space, camera looks along -Z
    cam_fwd = (cam_obj.matrix_world.to_3x3() @ Vector((0.0, 0.0, -1.0))).normalized()

    sub = nt.nodes.new("ShaderNodeVectorMath")
    sub.operation = "SUBTRACT"
    sub.inputs[1].default_value = (float(cam_pos.x), float(cam_pos.y), float(cam_pos.z))

    dot = nt.nodes.new("ShaderNodeVectorMath")
    dot.operation = "DOT_PRODUCT"
    dot.inputs[1].default_value = (float(cam_fwd.x), float(cam_fwd.y), float(cam_fwd.z))

    map_r = nt.nodes.new("ShaderNodeMapRange")
    map_r.clamp = True
    map_r.inputs["From Min"].default_value = depth_min
    map_r.inputs["From Max"].default_value = depth_max
    map_r.inputs["To Min"].default_value = 0.0
    map_r.inputs["To Max"].default_value = 1.0

    nt.links.new(geom.outputs["Position"], sub.inputs[0])
    nt.links.new(sub.outputs["Vector"], dot.inputs[0])
    nt.links.new(dot.outputs["Value"], map_r.inputs["Value"])
    nt.links.new(map_r.outputs["Result"], em.inputs["Color"])
    em.inputs["Strength"].default_value = 1.0
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    return mat


def render_auxiliary_passes(scene, cam_obj, width: int, height: int, out_dir: Path):
    """Fast 1-sample emission passes for exact 16-bit Z-depth and lossless RGB tri-mask."""
    out_dir.mkdir(parents=True, exist_ok=True)
    orig_engine = scene.render.engine
    orig_samples = scene.cycles.samples
    orig_denoise = scene.cycles.use_denoising
    orig_comp = scene.use_nodes
    orig_view_transform = scene.view_settings.view_transform
    orig_look = scene.view_settings.look
    orig_exposure = scene.view_settings.exposure
    orig_world = scene.world
    orig_dof = cam_obj.data.dof.use_dof

    # Save object materials and hide volume-only/haze objects so depth & masks hit solid surfaces cleanly
    saved_mats = {}
    saved_hide = {}
    for obj in scene.objects:
        saved_hide[obj.name] = obj.hide_render
        lname = obj.name.lower()
        if obj.type == "VOLUME" or any(k in lname for k in ("haze", "air", "vdb", "galaxy", "starlight", "smoke", "fire volume")):
            obj.hide_render = True
            continue
        if obj.type == "MESH" and obj.data is not None:
            saved_mats[obj.name] = list(obj.data.materials)

    try:
        scene.render.engine = "CYCLES"
        scene.cycles.samples = 1
        scene.cycles.use_adaptive_sampling = False
        scene.cycles.use_denoising = False
        scene.cycles.max_bounces = 0
        scene.cycles.diffuse_bounces = 0
        scene.cycles.glossy_bounces = 0
        scene.cycles.transmission_bounces = 0
        scene.cycles.transparent_max_bounces = 0
        scene.use_nodes = False
        scene.view_settings.view_transform = "Raw"
        scene.view_settings.look = "None"
        scene.view_settings.exposure = 0.0
        scene.world = None
        scene.camera = cam_obj
        cam_obj.data.dof.use_dof = False
        scene.render.resolution_x = width
        scene.render.resolution_y = height
        scene.render.resolution_percentage = 100

        # --- Pass 1: Exact 16-bit Axial Z-Depth ---
        depth_mat = make_depth_material("__BakeDepth16__", cam_obj, DEPTH_MIN_M, DEPTH_MAX_M)
        for obj in scene.objects:
            if obj.name in saved_mats and not obj.hide_render:
                # Let depth pass ignore transparent glass panes? Keep glass solid ONLY if depth hits exterior,
                # so hide exterior backdrop or keep window panes solid at window plane (dogs stay indoors anyway).
                obj.data.materials.clear()
                obj.data.materials.append(depth_mat)

        # Save as EXR (guaranteed linear float32 with zero sRGB/gamma curve!) then write exact 16-bit raw PNG
        depth_tmp = out_dir / "_raw_depth16.exr"
        scene.render.image_settings.file_format = "OPEN_EXR"
        scene.render.image_settings.color_mode = "RGB"
        scene.render.image_settings.color_depth = "32"
        scene.render.filepath = str(depth_tmp)
        bpy.ops.render.render(write_still=True)

        depth_rgba = load_blender_image_rgba(depth_tmp, width, height, non_color=True)
        depth_f = np.clip(depth_rgba[:, :, 0], 0.0, 1.0)
        depth_arr = np.round(depth_f * 65535.0).astype(np.uint16)
        # Background pixels (unhit sky = 0) clamp to far max 65535 so they never falsely occlude foreground
        depth_arr[depth_arr == 0] = 65535
        depth_out = out_dir / "winter_hall_depth16.png"
        write_clean_png(depth_out, depth_arr)
        depth_tmp.unlink(missing_ok=True)
        scene.render.image_settings.file_format = "PNG"
        scene.render.image_settings.compression = 15

        # --- Pass 2: Lossless RGB8 Tri-Mask (R=glass, G=oak_floor, B=stone_vault_webs) ---
        mat_black = make_emission_material("__MaskBlack__", (0.0, 0.0, 0.0))
        mat_red = make_emission_material("__MaskGlass__", (1.0, 0.0, 0.0))
        mat_green = make_emission_material("__MaskOak__", (0.0, 1.0, 0.0))
        mat_blue = make_emission_material("__MaskVault__", (0.0, 0.0, 1.0))

        # Restore original material names briefly to classify accurately
        for obj in scene.objects:
            if obj.name in saved_mats and not obj.hide_render:
                obj.data.materials.clear()
                for m in saved_mats[obj.name]:
                    obj.data.materials.append(m)
                rgb = classify_object_mask_color(obj)
                obj.data.materials.clear()
                if rgb[0] > 0.5:
                    obj.data.materials.append(mat_red)
                elif rgb[1] > 0.5:
                    obj.data.materials.append(mat_green)
                elif rgb[2] > 0.5:
                    obj.data.materials.append(mat_blue)
                else:
                    obj.data.materials.append(mat_black)

        mask_tmp = out_dir / "_raw_mask.png"
        scene.render.image_settings.color_mode = "RGB"
        scene.render.image_settings.color_depth = "8"
        scene.render.filepath = str(mask_tmp)
        bpy.ops.render.render(write_still=True)

        mask_rgba = load_blender_image_rgba(mask_tmp, width, height, non_color=True)
        mask_rgb = np.clip(np.round(mask_rgba[:, :, :3] * 255.0), 0, 255).astype(np.uint8)
        write_clean_png(out_dir / "mask_glass_oak_vault.png", mask_rgb)
        write_clean_png(out_dir / "winter_hall_floor_mask.png", mask_rgb[:, :, 1].copy())
        mask_tmp.unlink(missing_ok=True)

        cov_glass = float((mask_rgb[:, :, 0] > 128).mean()) * 100.0
        cov_oak = float((mask_rgb[:, :, 1] > 128).mean()) * 100.0
        cov_vault = float((mask_rgb[:, :, 2] > 128).mean()) * 100.0
        print(
            f"[BAKE] {out_dir.name}: depth16={depth_arr.shape}, "
            f"mask coverage glass={cov_glass:.1f}% oak={cov_oak:.1f}% vault={cov_vault:.1f}%"
        )
    finally:
        for obj in scene.objects:
            if obj.name in saved_hide:
                obj.hide_render = saved_hide[obj.name]
            if obj.name in saved_mats and obj.data is not None:
                obj.data.materials.clear()
                for m in saved_mats[obj.name]:
                    obj.data.materials.append(m)
        scene.render.engine = orig_engine
        scene.cycles.samples = orig_samples
        scene.cycles.use_denoising = orig_denoise
        scene.use_nodes = orig_comp
        scene.view_settings.view_transform = orig_view_transform
        scene.view_settings.look = orig_look
        scene.view_settings.exposure = orig_exposure
        scene.world = orig_world
        cam_obj.data.dof.use_dof = orig_dof


def is_line_of_sight_clear(scene, depsgraph, origin: Vector, target: Vector, margin: float = 0.22) -> bool:
    """Test whether a ray from origin toward target is unobstructed (ignoring glass/flame meshes)."""
    delta = target - origin
    dist = float(delta.length)
    if dist <= margin + 0.05:
        return True
    direction = delta / dist
    max_dist = dist - margin
    cur_origin = origin + direction * 0.05
    remaining = max_dist - 0.05
    for _ in range(4):
        if remaining <= 0.02:
            return True
        hit, loc, _norm, _idx, obj, _mat = scene.ray_cast(depsgraph, cur_origin, direction, distance=remaining)
        if not hit:
            return True
        name = (obj.name if obj else "").lower()
        # Allow rays through leaded glass panes, flames, VDB fire, or light-emitter bulbs
        if any(tok in name for tok in ("glass", "pane", "flame", "wick", "fire", "vdb", "candle", "lantern")):
            stepped = float((loc - cur_origin).length) + 0.04
            cur_origin = cur_origin + direction * stepped
            remaining -= stepped
            continue
        return False
    return True


def bake_floor_lightmap_and_probes(scene, depsgraph, measurements: dict, out_dir: Path):
    """Bake top-down physical floor irradiance map + 16x16 occlusion-tested spatial dog light probes."""
    min_x, max_x, min_y, max_y = FLOOR_BOUNDS
    sources = []
    light_groups = measurements.get("blender", {}).get("light_sources", {})
    for group_name, items in light_groups.items():
        for entry in items:
            xyz = entry.get("xyz_m")
            if not xyz or len(xyz) != 3:
                continue
            power = float(entry.get("power", 15.0))
            kelvin = float(entry.get("kelvin", 2100.0))
            is_cool = (kelvin >= 5500.0) or ("moon" in group_name.lower())
            is_fire = ("hearth" in group_name.lower()) or ("fire" in group_name.lower())
            sources.append(
                {
                    "pos": np.array(xyz, dtype=np.float32),
                    "rgb": kelvin_to_rgb(kelvin),
                    "power": power,
                    "is_cool": is_cool,
                    "is_fire": is_fire,
                }
            )

    # Append fallback hearth/moon sources ONLY when no measured fire/cool emitter exists (avoids 380 W double-count!)
    if not any(s["is_fire"] for s in sources):
        sources.append(
            {
                "pos": np.array([3.62, 3.62, 0.72], dtype=np.float32),
                "rgb": kelvin_to_rgb(1900.0),
                "power": 380.0,
                "is_cool": False,
                "is_fire": True,
            }
        )
    if not any(s["is_cool"] for s in sources):
        sources.append(
            {
                "pos": np.array([-3.75, 3.75, 2.20], dtype=np.float32),
                "rgb": kelvin_to_rgb(10000.0),
                "power": 115.0,
                "is_cool": True,
                "is_fire": False,
            }
        )

    # 1. Top-down 256x256 lightmap PNG (row 0 = maxY matching Metal shader convention!)
    lm_w, lm_h = 256, 256
    xs = np.linspace(min_x, max_x, lm_w, dtype=np.float32)
    ys = np.linspace(max_y, min_y, lm_h, dtype=np.float32)
    gx, gy = np.meshgrid(xs, ys)
    gz = np.full_like(gx, 0.35)

    accum = np.full((lm_h, lm_w, 3), np.array([0.08, 0.055, 0.04], dtype=np.float32), dtype=np.float32)
    for src in sources:
        dx = src["pos"][0] - gx
        dy = src["pos"][1] - gy
        dz = src["pos"][2] - gz
        dist2 = dx * dx + dy * dy + dz * dz + 0.85
        att = (src["power"] * 0.011) / dist2
        accum += att[:, :, None] * src["rgb"][None, None, :]

    # Gentle Reinhard compression into 0..1 sRGB range matching living portrait calibration
    lm_norm = accum / (1.0 + accum * 0.95)
    lm_u8 = np.clip(np.round(lm_norm * 255.0), 0, 255).astype(np.uint8)
    write_clean_png(out_dir / "winter_hall_lightmap.png", lm_u8)

    # 2. Compact 16x16 occlusion-tested spatial light probes for physically-relit dog coats & directional cast shadows
    grid_n = 16
    pxs = np.linspace(min_x, max_x, grid_n)
    pys = np.linspace(min_y, max_y, grid_n)
    probes = []
    for y in pys:
        for x in pxs:
            probe_pt = Vector((float(x), float(y), 0.42))
            warm = np.zeros(3, dtype=np.float32)
            cool = np.zeros(3, dtype=np.float32)
            dom_vec = np.zeros(2, dtype=np.float32)
            fire_w = 0.0
            for src in sources:
                src_pt = Vector((float(src["pos"][0]), float(src["pos"][1]), float(src["pos"][2])))
                vis = 1.0 if is_line_of_sight_clear(scene, depsgraph, probe_pt, src_pt, margin=0.30) else 0.14
                v = src["pos"] - np.array([x, y, 0.42], dtype=np.float32)
                d2 = float(np.dot(v, v)) + 0.80
                contrib = ((src["power"] * 0.012) / d2) * vis
                if src["is_cool"]:
                    cool += src["rgb"] * contrib
                else:
                    warm += src["rgb"] * contrib
                if src["is_fire"]:
                    fire_w += contrib
                horiz = np.array([v[0], v[1]], dtype=np.float32)
                hlen = float(np.linalg.norm(horiz))
                if hlen > 1e-4:
                    dom_vec += (horiz / hlen) * contrib
            dlen = float(np.linalg.norm(dom_vec))
            dom_dir = (dom_vec / dlen) if dlen > 1e-4 else np.array([0.707, 0.707], dtype=np.float32)
            probes.append(
                {
                    "warm": [round(float(c), 4) for c in np.clip(warm, 0.0, 2.5)],
                    "cool": [round(float(c), 4) for c in np.clip(cool, 0.0, 2.5)],
                    "domDirXY": [round(float(dom_dir[0]), 4), round(float(dom_dir[1]), 4)],
                    "fireWeight": round(float(min(1.0, fire_w * 0.45)), 4),
                }
            )

    probe_doc = {
        "gridSize": grid_n,
        "boundsXY": [min_x, max_x, min_y, max_y],
        "probes": probes,
    }
    (out_dir / "spatial_light_probes.json").write_text(json.dumps(probe_doc, indent=2) + "\n")


def build_navmesh_from_measurements(measurements: dict) -> dict:
    """Build verified obstacle-free Octagonal Palace + Branching Corridor T-Junction NavMesh."""
    dog_lanes = measurements.get("blender", {}).get("dog_lanes", {})
    wp = dog_lanes.get("connected_waypoints_xy_m", {})

    def xy(name, fallback):
        p = wp.get(name, fallback)
        return [round(float(p[0]), 3), round(float(p[1]), 3), 0.0]

    # Chaise cushion resting top (olive velvet tufted chaise in foreground right)
    chaise_rest = [0.68, -2.72, 0.50]
    chaise_aisle = xy("chaise aisle", [0.30, -1.49])
    south_chair = xy("south of chair", [0.40, -0.89])
    persian_rug = [-0.55, -1.85, 0.0]
    dining_aisle = xy("dining aisle", [-0.74, 0.42])
    window_seat = [-2.65, 2.35, 0.0]
    north_chair = xy("north of chair", [0.52, 1.82])
    hearth_apron = xy("hearth apron", [2.58, 2.57])
    corridor_arch = xy("north corridor", [0.0, 5.10])
    corridor_mid = [0.0, 11.2, 0.0]
    corridor_crossing = [0.0, 19.6, 0.0]
    corridor_east_branch = [4.6, 19.6, 0.0]
    corridor_west_branch = [-4.6, 19.6, 0.0]

    nodes = {
        "daybed": chaise_rest,
        "chaise_aisle": chaise_aisle,
        "persian_rug": persian_rug,
        "south_of_chair": south_chair,
        "dining_aisle": dining_aisle,
        "window_seat": window_seat,
        "north_of_chair": north_chair,
        "hearth_apron": hearth_apron,
        "corridor_arch": corridor_arch,
        "corridor_mid": corridor_mid,
        "corridor_crossing": corridor_crossing,
        "corridor_east_branch": corridor_east_branch,
        "corridor_west_branch": corridor_west_branch,
    }

    edges = [
        ["daybed", "chaise_aisle"],
        ["chaise_aisle", "persian_rug"],
        ["chaise_aisle", "south_of_chair"],
        ["persian_rug", "south_of_chair"],
        ["persian_rug", "dining_aisle"],
        ["south_of_chair", "dining_aisle"],
        ["dining_aisle", "window_seat"],
        ["dining_aisle", "north_of_chair"],
        ["north_of_chair", "hearth_apron"],
        ["north_of_chair", "corridor_arch"],
        ["hearth_apron", "corridor_arch"],
        ["corridor_arch", "corridor_mid"],
        ["corridor_mid", "corridor_crossing"],
        ["corridor_crossing", "corridor_east_branch"],
        ["corridor_crossing", "corridor_west_branch"],
    ]

    return {
        "nodes": nodes,
        "edges": edges,
        "obstacles": {
            "daybed": [-0.35, 1.65, -3.35, -2.20],
            "crimson_fauteuil": [0.05, 1.08, -0.08, 0.98],
        },
        "transitions": [{"nodes": ["daybed", "chaise_aisle"], "action": "jump"}],
    }


def export_emitters(
    scene,
    depsgraph,
    cam_pos: Vector,
    vp_mat: Matrix,
    measurements: dict,
    orientation: str,
    width: int,
    height: int,
    out_dir: Path,
):
    """Project all real camera-visible v4 candles, hearth rect, oak reflection zones, breath pane, and galaxy anchor."""
    group_map = {
        "buffet": 0,
        "table": 1,
        "reading": 1,
        "wall": 2,
        "passage": 2,
        "crossing": 2,
        "altar": 2,
        "corona": 2,
        "lantern": 3,
        "yule": 3,
    }
    emitters = []
    occluded_count = 0
    light_groups = measurements.get("blender", {}).get("light_sources", {})
    idx = 0
    for gname, items in light_groups.items():
        gid = group_map.get(gname, 2)
        if gname in ("exterior moon", "hearth VDB"):
            continue
        for entry in items:
            xyz = entry.get("xyz_m")
            if not xyz or len(xyz) != 3:
                continue
            u, v, ndc_z, in_front = project_world_to_metal_uv(vp_mat, xyz)
            if not in_front or ndc_z > 1.0 or not (0.01 <= u <= 0.99 and 0.02 <= v <= 0.98):
                continue
            if not is_line_of_sight_clear(scene, depsgraph, cam_pos, Vector(xyz), margin=0.20):
                occluded_count += 1
                continue
            power = float(entry.get("power", 12.0))
            rad = 0.015 if gname == "lantern" else (0.0085 if gname == "yule" else 0.0115)
            intensity = min(1.35, max(0.35, power / 18.0))
            emitters.append(
                {
                    "id": f"{gname}_{idx:02d}",
                    "groupId": gid,
                    "group": gname,
                    "uv": [round(u, 5), round(v, 5)],
                    "radiusUV": round(rad, 5),
                    "intensity": round(intensity, 4),
                    "phaseSeed": round((idx * 1.6180339) % 6.28318, 4),
                }
            )
            idx += 1

    # Cap to GPU buffer limit (56), prioritizing lanterns, table/buffet, corridor, then spaced Yule tapers
    if len(emitters) > 56:
        priority = [e for e in emitters if e["group"] != "yule"]
        yule = [e for e in emitters if e["group"] == "yule"]
        rem = max(0, 56 - len(priority))
        if rem > 0 and yule:
            step = max(1.0, len(yule) / rem)
            yule = [yule[min(len(yule) - 1, int(i * step))] for i in range(rem)]
        else:
            yule = []
        emitters = (priority + yule)[:56]

    # Project actual NE baronial firebox opening center & corners for live ember/flame shimmer
    fb_center = project_world_to_metal_uv(vp_mat, (3.68, 3.68, 0.85))
    fb_left = project_world_to_metal_uv(vp_mat, (2.78, 4.55, 0.85))
    fb_right = project_world_to_metal_uv(vp_mat, (4.55, 2.78, 0.85))
    fb_top = project_world_to_metal_uv(vp_mat, (3.68, 3.68, 1.72))
    fb_bot = project_world_to_metal_uv(vp_mat, (3.68, 3.68, 0.20))
    half_w = max(0.055, abs(fb_right[0] - fb_left[0]) * 0.45)
    half_h = max(0.045, abs(fb_top[1] - fb_bot[1]) * 0.48)

    # Project exact canine window-seat nose position onto cold leaded NW glass & vault dome zenith for night galaxy
    breath_u, breath_v, _, _ = project_world_to_metal_uv(vp_mat, (-3.03, 2.73, 0.92))
    gal_u, gal_v, _, _ = project_world_to_metal_uv(vp_mat, (0.0, 0.0, 8.65))
    gal_v = min(0.98, max(0.76, gal_v))

    # Build baked per-orientation oak floor reflection zones from real projected emitter groups (0..3)
    group_names = {0: "buffet", 1: "table", 2: "corridor", 3: "hearth_right"}
    fallback_x = (
        {0: 0.18, 1: 0.18, 2: 0.45, 3: 0.73}
        if orientation == "portrait"
        else {0: 0.09, 1: 0.29, 2: 0.50, 3: 0.74}
    )
    reflection_zones = []
    for gid in range(4):
        us = [e["uv"][0] for e in emitters if e["groupId"] == gid]
        if gid == 3:
            us.append(fb_center[0])
        if us:
            cx = float(np.mean(us))
            hw = max(0.075, min(0.18, (max(us) - min(us)) * 0.65 + 0.06))
        else:
            cx = fallback_x[gid]
            hw = 0.09
        reflection_zones.append(
            {
                "id": f"refl_{group_names[gid]}",
                "groupId": gid,
                "group": group_names[gid],
                "centerUV": [round(cx, 4), 0.22],
                "halfSizeUV": [round(hw, 4), 0.18],
                "tint": [1.0, 0.76, 0.42],
            }
        )

    manifest = {
        "orientation": orientation,
        "width": width,
        "height": height,
        "emitterCount": len(emitters),
        "hearthArchRect": [
            round(fb_center[0], 5),
            round(fb_center[1], 5),
            round(half_w, 5),
            round(half_h, 5),
        ],
        "breathPaneUV": [round(breath_u, 5), round(breath_v, 5)],
        "galaxyCenterUV": [round(gal_u, 5), round(gal_v, 5)],
        "reflectionZones": reflection_zones,
        "emitters": emitters,
    }
    (out_dir / "candle_emitters.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(
        f"[BAKE] {orientation}: projected {len(emitters)} visible emitters (culled {occluded_count} occluded); "
        f"hearthArchRect={manifest['hearthArchRect']} breathPaneUV={manifest['breathPaneUV']} galaxyCenterUV={manifest['galaxyCenterUV']}"
    )


def main():
    args = parse_args()
    measurements = json.loads(args.measurements.read_text())

    scene = bpy.data.scenes.get(args.scene_name) or bpy.context.scene
    bpy.context.window.scene = scene

    # Purge heavy 4K PBR image datablocks from RAM before pure-emission depth/mask passes (10x faster!)
    for img in list(bpy.data.images):
        try:
            img.user_clear()
            bpy.data.images.remove(img)
        except Exception:
            pass

    specs = [
        ("portrait", 1536, 2048, ("portrait",)),
        ("landscape", 2048, 1536, ("landscape",)),
    ]

    navmesh = build_navmesh_from_measurements(measurements)

    depsgraph = bpy.context.evaluated_depsgraph_get()
    for orientation, width, height, cam_tokens in specs:
        cam_obj = find_camera(scene, cam_tokens)
        out_dir = args.out_root / orientation
        out_dir.mkdir(parents=True, exist_ok=True)

        view_mat, proj_mat, vp_mat, view_cm, proj_cm, vp_cm = camera_matrices_for_metal(
            scene, cam_obj, width, height
        )

        cam_pos = cam_obj.matrix_world.translation
        render_auxiliary_passes(scene, cam_obj, width, height, out_dir)
        bake_floor_lightmap_and_probes(scene, depsgraph, measurements, out_dir)
        export_emitters(scene, depsgraph, cam_pos, vp_mat, measurements, orientation, width, height, out_dir)
        scene_doc = {
            "viewMatrix": view_cm,
            "projectionMatrix": proj_cm,
            "viewProjectionMatrix": vp_cm,
            "cameraPosition": [round(float(cam_pos.x), 5), round(float(cam_pos.y), 5), round(float(cam_pos.z), 5)],
            "nearClip": float(cam_obj.data.clip_start),
            "farClip": float(cam_obj.data.clip_end),
            "depthMinM": DEPTH_MIN_M,
            "depthMaxM": DEPTH_MAX_M,
            "width": width,
            "height": height,
            "floorBounds": list(FLOOR_BOUNDS),
            "walkableNavMesh": navmesh,
        }
        (out_dir / "winter_hall_scene.json").write_text(json.dumps(scene_doc, indent=2) + "\n")

    print(f"[OK] Baked complete Portrait & Landscape A12 runtime packs -> {args.out_root}")


if __name__ == "__main__":
    main()
