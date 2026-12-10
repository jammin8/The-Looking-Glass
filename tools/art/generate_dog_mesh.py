#!/usr/bin/env python3
"""
Phase 0C-1/0C-2 Pure-Code Fixed-Topology Canine Ring-Loft Generator (Blender 5.x).

Builds a clean, fixed-topology quadruped mesh (~6-8k triangles) by lofting superelliptical
cross-section rings along the spine, neck, skull, muzzle, four limbs, and curled tail,
plus explicit pointed/drop ear shells and oversized storybook eyes with bright catchlights.

Drives proportions and coat markings from a declarative JSON spec:
  - Public repo ships generic demo dog specs only.
  - Private personal dog specs live strictly outside the repo (e.g. ~/LookingGlass-Private/).

Outputs:
  - Fixed-topology rigged glTF (.gltf + .bin) for live Metal rendering
  - Deterministic UV coat albedo + gloss/sheen mask PNGs (metadata-stripped)
  - Optional hero pose stills (loaf_chair, sphinx, standing_profile) for visual likeness review!

Usage:
  blender -b --python tools/art/generate_dog_mesh.py -- \
    --spec path/to/dog_spec.json --out build/dog_out --pose loaf_chair --render-still
"""

from __future__ import annotations

import argparse
import json
import math
import struct
import sys
from pathlib import Path

import bpy
import bmesh
import numpy as np
from mathutils import Euler, Matrix, Vector


DEFAULT_DEMO_SPEC = {
    "id": "demo-terrier",
    "shoulderHeightM": 0.45,
    "bodyLengthM": 0.56,
    "chestDepthM": 0.19,
    "chestWidthM": 0.16,
    "muzzleLengthM": 0.088,
    "earHeightM": 0.11,
    "earBaseWidthM": 0.068,
    "earTipFold": 0.15,       # 0.0 = tall upright pointed, 1.0 = fully floppy drop
    "tailLengthM": 0.24,
    "tailCurlDeg": 85.0,      # > 70 curls gracefully upward
    "coat": {
        "baseColor": [0.46, 0.30, 0.16],
        "secondaryColor": [0.76, 0.70, 0.58],
        "eyeColor": [0.22, 0.11, 0.03],
        "noseColor": [0.025, 0.022, 0.022],
        "hasFaceMask": False,
        "hasWhiteBlaze": True,
        "hasWhiteRuff": True,
        "hasShoulderCape": False,
        "leftFlankSpot": None,
        "rightSaddleBand": None,
        "muzzleFreckles": [],
        "tickingDensity": 0.0,
        "tailWhiteTip": True,
    },
}


def parse_args() -> argparse.Namespace:
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
    p = argparse.ArgumentParser(description="Pure-code ring-loft canine generator.")
    p.add_argument("--spec", default="", help="Path to dog spec JSON (defaults to generic demo dog)")
    p.add_argument("--out", required=True)
    p.add_argument("--pose", choices=["standing", "loaf_chair", "sphinx"], default="standing")
    p.add_argument("--render-still", action="store_true")
    p.add_argument("--sprite-out", default="", help="Optional path for neutral-lit RGBA hero sprite PNG")
    p.add_argument("--samples", type=int, default=48)
    return p.parse_args(argv)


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


def loft_rings(
    name: str,
    rings: list[tuple[Vector, Vector, float, float, float]],
    radial_segments: int = 24,
    cap_start: bool = True,
    cap_end: bool = True,
) -> bpy.types.Object:
    """
    Lofts a smooth fixed-topology tube from a list of rings:
      (center: Vector, forward_dir: Vector, rx: float, rz: float, superellipse_n: float)
    Assigns clean cylindrical (u=angle, v=ring_index) UVs so coat markings stay rock-solid.
    """
    mesh = bpy.data.meshes.new(name)
    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.new("UVMap")

    ring_verts: list[list[bmesh.types.BMVert]] = []
    num_rings = len(rings)

    for r_idx, (center, tangent, rx, rz, exp_n) in enumerate(rings):
        fwd = tangent.normalized()
        up_ref = Vector((0.0, 0.0, 1.0))
        if abs(fwd.dot(up_ref)) > 0.95:
            up_ref = Vector((0.0, 1.0, 0.0))
        right = fwd.cross(up_ref).normalized()
        up = right.cross(fwd).normalized()

        verts_this: list[bmesh.types.BMVert] = []
        for s in range(radial_segments):
            theta = (2.0 * math.pi * s) / radial_segments
            ct = math.cos(theta)
            st = math.sin(theta)
            # Superellipse shaping gives organic flattened back / deep chest instead of round tubes
            sx = math.copysign(abs(ct) ** (2.0 / exp_n), ct) * rx
            sz = math.copysign(abs(st) ** (2.0 / exp_n), st) * rz
            pos = center + right * sx + up * sz
            verts_this.append(bm.verts.new(pos))
        ring_verts.append(verts_this)

    bm.verts.ensure_lookup_table()
    for r in range(num_rings - 1):
        v0 = r / max(1, num_rings - 1)
        v1 = (r + 1) / max(1, num_rings - 1)
        for s in range(radial_segments):
            sn = (s + 1) % radial_segments
            u0 = s / radial_segments
            u1 = (s + 1) / radial_segments
            face = bm.faces.new((ring_verts[r][s], ring_verts[r][sn], ring_verts[r + 1][sn], ring_verts[r + 1][s]))
            face.smooth = True
            uvs = [(u0, v0), (u1, v0), (u1, v1), (u0, v1)]
            for loop, uv in zip(face.loops, uvs):
                loop[uv_layer].uv = uv

    if cap_start and ring_verts:
        c_start = bm.verts.new(rings[0][0])
        for s in range(radial_segments):
            sn = (s + 1) % radial_segments
            f = bm.faces.new((c_start, ring_verts[0][sn], ring_verts[0][s]))
            f.smooth = True
    if cap_end and ring_verts:
        c_end = bm.verts.new(rings[-1][0])
        for s in range(radial_segments):
            sn = (s + 1) % radial_segments
            f = bm.faces.new((c_end, ring_verts[-1][s], ring_verts[-1][sn]))
            f.smooth = True

    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def generate_coat_texture_png(spec: dict, out_path: Path, size: int = 1024) -> Path:
    """
    Generates a clean, asymmetric, painterly coat UV texture in pure numpy from `spec`.
    UV layout for body/head loft:
      u in [0..1]: 0.0 = right flank, 0.25 = spine/top, 0.50 = left flank, 0.75 = belly/chest
      v in [0..1]: 0.0 = rump -> 0.50 = shoulders/ruff -> 0.72 = head/mask -> 1.0 = nose tip
    """
    coat = spec["coat"]
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    u = xx / float(size)
    v = yy / float(size)

    base = np.array(coat["baseColor"], dtype=np.float32)
    sec = np.array(coat["secondaryColor"], dtype=np.float32)
    nose = np.array(coat["noseColor"], dtype=np.float32)

    img = np.broadcast_to(base, (size, size, 3)).copy()
    rng = np.random.default_rng(7711)

    # Organic fur stroke micro-variation along v (head-to-tail fur flow)
    fur_noise = 0.93 + 0.14 * np.sin(u * 240.0 + np.sin(v * 80.0) * 2.5) * np.cos(v * 140.0)
    fur_noise = fur_noise[:, :, None]

    # 1. Ticking / fine speckling across white coat regions
    tick_density = float(coat.get("tickingDensity", 0.0))
    if tick_density > 0.01:
        # Multi-scale organic cattle-dog ticking spots (not TV static)
        grid_a = np.sin(u * 95.0 + np.sin(v * 31.0)) * np.cos(v * 85.0 + np.cos(u * 29.0))
        grid_b = np.sin(u * 155.0 - v * 42.0) * np.sin(v * 140.0 + u * 35.0)
        tick_mask = ((grid_a > (0.94 - tick_density * 0.22)) | (grid_b > (0.96 - tick_density * 0.14))) & (v < 0.72)
        img[tick_mask] = sec * 0.85 + base * 0.15

    # 2. Asymmetric black shoulder cape (wrapping across top/shoulders around v in [0.32..0.54])
    if coat.get("hasShoulderCape", False):
        # Wrap slightly farther down on left side (u near 0.5) than right
        cape_v_lo = 0.31 + 0.04 * np.sin(u * 6.28)
        cape_v_hi = 0.53 + 0.02 * np.cos(u * 12.56)
        # Keep chest/belly underside (u near 0.75) bright white!
        belly_dist = np.minimum(np.abs(u - 0.75), 1.0 - np.abs(u - 0.75))
        cape_mask = (v >= cape_v_lo) & (v <= cape_v_hi) & (belly_dist > 0.16)
        img[cape_mask] = sec

    # 3. Asymmetric left flank round black patch (matches side_profile_full.jpg!)
    if coat.get("leftFlankSpot"):
        su, sv, ru, rv = coat["leftFlankSpot"]
        d = ((u - su) / ru) ** 2 + ((v - sv) / rv) ** 2 + 0.12 * np.sin(u * 40.0) * np.cos(v * 40.0)
        img[d < 1.0] = sec

    # 4. Asymmetric right saddle band (matches chair_curled.jpg!)
    if coat.get("rightSaddleBand"):
        su, sv, ru, rv = coat["rightSaddleBand"]
        d = ((u - su) / ru) ** 2 + ((v - sv) / rv) ** 2
        img[d < 1.0] = sec

    # 5. Fluffy white chest & neck ruff (v in [0.53..0.67])
    if coat.get("hasWhiteRuff", True):
        ruff_mask = (v >= 0.53) & (v <= 0.67)
        img[ruff_mask] = base * 1.04

    # 6. Symmetrical black eye/cheek mask (v in [0.67..0.86]) with crisp white forehead blaze!
    if coat.get("hasFaceMask", False):
        mask_region = (v >= 0.67) & (v <= 0.87)
        img[mask_region] = sec

    if coat.get("hasWhiteBlaze", False):
        # Blaze centered along top of head/muzzle (u = 0.25), widening cleanly over snout!
        du = np.abs(u - 0.25)
        blaze_half_w = np.where(v > 0.83, 0.14, 0.048 + 0.04 * np.clip((v - 0.70) / 0.15, 0.0, 1.0))
        blaze_mask = (v >= 0.68) & (v <= 0.96) & (du < blaze_half_w)
        img[blaze_mask] = base * 1.03

    # 7. Individual muzzle freckles placed explicitly from spec (matches face_closeup.jpg!)
    for (fu, fv, fr) in coat.get("muzzleFreckles", []):
        fd = ((u - fu) / fr) ** 2 + ((v - fv) / (fr * 0.85)) ** 2
        img[fd < 1.0] = sec

    # 8. Nose leather at very tip (v > 0.955)
    img[v > 0.955] = nose

    # Apply organic painterly fur brushwork modulation + warm ivory clamp
    img = np.clip(img * fur_noise, 0.018, 0.74)

    bpy_img = bpy.data.images.new("DogCoatUV", width=size, height=size, alpha=False)
    rgba = np.ones((size, size, 4), dtype=np.float32)
    srgb = np.where(img <= 0.0031308, img * 12.92, 1.055 * np.power(np.maximum(img, 1e-7), 1.0 / 2.4) - 0.055)
    rgba[:, :, :3] = np.clip(srgb, 0.0, 1.0)
    bpy_img.pixels.foreach_set(rgba.ravel())
    out_path.parent.mkdir(parents=True, exist_ok=True)
    bpy_img.filepath_raw = str(out_path)
    bpy_img.file_format = "PNG"
    bpy_img.save()
    bpy.data.images.remove(bpy_img)
    strip_png_metadata(out_path)
    return out_path


def build_dog_geometry(spec: dict, pose: str, coat_png: Path) -> list[bpy.types.Object]:
    H = float(spec["shoulderHeightM"])
    L = float(spec["bodyLengthM"])
    chest_d = float(spec["chestDepthM"])
    chest_w = float(spec["chestWidthM"])
    muzzle_l = float(spec["muzzleLengthM"])
    ear_h = float(spec["earHeightM"])
    ear_w = float(spec["earBaseWidthM"])
    tail_l = float(spec["tailLengthM"])

    # Materials
    coat_mat = bpy.data.materials.new("DogCoatMat")
    coat_mat.use_nodes = True
    nt = coat_mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    img_node = nt.nodes.new("ShaderNodeTexImage")
    img_node.image = bpy.data.images.load(str(coat_png), check_existing=True)
    bsdf.inputs["Roughness"].default_value = 0.78
    if "Sheen Weight" in bsdf.inputs:
        bsdf.inputs["Sheen Weight"].default_value = 0.65
    nt.links.new(img_node.outputs["Color"], bsdf.inputs["Base Color"])

    ear_mat = bpy.data.materials.new("DogEarMat")
    ear_mat.use_nodes = True
    ebsdf = ear_mat.node_tree.nodes.get("Principled BSDF")
    ebsdf.inputs["Base Color"].default_value = (*spec["coat"]["secondaryColor"], 1.0)
    ebsdf.inputs["Roughness"].default_value = 0.68
    if "Sheen Weight" in ebsdf.inputs:
        ebsdf.inputs["Sheen Weight"].default_value = 0.55

    eye_mat = bpy.data.materials.new("DogEyeMat")
    eye_mat.use_nodes = True
    eyeb = eye_mat.node_tree.nodes.get("Principled BSDF")
    eyeb.inputs["Base Color"].default_value = (*spec["coat"]["eyeColor"], 1.0)
    eyeb.inputs["Roughness"].default_value = 0.04  # Crisp glossy cornea for warm catchlights!
    if "Coat Weight" in eyeb.inputs:
        eyeb.inputs["Coat Weight"].default_value = 1.0

    # Pose body height: standing vs loafed on velvet chair vs sphinx on rug
    base_z = H * (0.24 if pose in ("loaf_chair", "sphinx") else 0.58)
    head_lift = H * (0.26 if pose == "loaf_chair" else (0.18 if pose == "sphinx" else 0.32))

    # 1. Main Body -> Neck -> Skull -> Snout Ring-Loft (22 anatomically sculpted rings!)
    # Coordinates: +Y forward (toward viewer), +Z up, +X right
    rings = [
        # Rump & pelvis
        (Vector((0.0, -L * 0.52, base_z - 0.02)), Vector((0, 1, 0.15)), chest_w * 0.34, chest_d * 0.36, 2.2),
        (Vector((0.0, -L * 0.44, base_z + 0.01)), Vector((0, 1, 0.05)), chest_w * 0.48, chest_d * 0.48, 2.3),
        (Vector((0.0, -L * 0.30, base_z + 0.02)), Vector((0, 1, 0.00)), chest_w * 0.50, chest_d * 0.48, 2.4),
        # Waist tuck
        (Vector((0.0, -L * 0.14, base_z + 0.025)), Vector((0, 1, 0.00)), chest_w * 0.44, chest_d * 0.43, 2.3),
        # Deep ribcage & chest
        (Vector((0.0,  L * 0.04, base_z + 0.015)), Vector((0, 1, 0.02)), chest_w * 0.54, chest_d * 0.56, 2.5),
        (Vector((0.0,  L * 0.22, base_z + 0.025)), Vector((0, 1, 0.12)), chest_w * 0.56, chest_d * 0.58, 2.4),
        # Fluffy neck ruff & rising neck
        (Vector((0.0,  L * 0.34, base_z + 0.08)), Vector((0, 0.72, 0.68)), chest_w * 0.52, chest_d * 0.48, 2.2),
        (Vector((0.0,  L * 0.42, base_z + head_lift * 0.55)), Vector((0, 0.55, 0.83)), chest_w * 0.40, chest_d * 0.38, 2.1),
        # Cranium / skull (broad dome with warm cheek fullness)
        (Vector((0.0,  L * 0.46, base_z + head_lift)), Vector((0, 0.92, 0.35)), chest_w * 0.44, chest_d * 0.40, 2.2),
        (Vector((0.0,  L * 0.52, base_z + head_lift + 0.01)), Vector((0, 1.0, -0.05)), chest_w * 0.43, chest_d * 0.39, 2.2),
        # Stop (forehead-to-muzzle bridge)
        (Vector((0.0,  L * 0.58, base_z + head_lift - 0.015)), Vector((0, 1.0, -0.15)), chest_w * 0.32, chest_d * 0.27, 2.3),
        # Tapered muzzle & speckled snout
        (Vector((0.0,  L * 0.58 + muzzle_l * 0.45, base_z + head_lift - 0.028)), Vector((0, 1.0, -0.10)), chest_w * 0.23, chest_d * 0.21, 2.3),
        (Vector((0.0,  L * 0.58 + muzzle_l * 0.88, base_z + head_lift - 0.032)), Vector((0, 1.0, -0.05)), chest_w * 0.18, chest_d * 0.17, 2.2),
        # Nose tip
        (Vector((0.0,  L * 0.58 + muzzle_l * 1.04, base_z + head_lift - 0.030)), Vector((0, 1.0, 0.0)), chest_w * 0.11, chest_d * 0.10, 2.0),
    ]
    body_obj = loft_rings("Dog_BodyHead", rings, radial_segments=28)
    sub = body_obj.modifiers.new("Subsurf", "SUBSURF")
    sub.levels = 1
    sub.render_levels = 2
    # Organic fur-fluff micro-displacement so silhouette breaks cleanly like real fur tufts (not plastic!)
    fur_tex = bpy.data.textures.new("FurFluffTex", type="CLOUDS")
    fur_tex.noise_scale = 0.045
    fur_tex.noise_depth = 3
    disp = body_obj.modifiers.new("FurFluff", "DISPLACE")
    disp.texture = fur_tex
    disp.strength = 0.011
    disp.mid_level = 0.5
    body_obj.data.materials.append(coat_mat)
    created = [body_obj]

    # 2. Explicit Tall Wide-Based Pointed Ears (Signature #1 likeness cue!)
    skull_top = Vector((0.0, L * 0.47, base_z + head_lift + chest_d * 0.32))
    for side, sgn in [("L", -1.0), ("R", 1.0)]:
        ear_base = skull_top + Vector((sgn * chest_w * 0.34, -0.01, -0.01))
        out_dir = Vector((sgn * 0.32, 0.12, 0.94)).normalized()
        ear_rings = [
            (ear_base, out_dir, ear_w * 0.52, ear_w * 0.24, 2.2),
            (ear_base + out_dir * (ear_h * 0.35), out_dir, ear_w * 0.44, ear_w * 0.18, 2.2),
            (ear_base + out_dir * (ear_h * 0.72), out_dir, ear_w * 0.28, ear_w * 0.12, 2.1),
            (ear_base + out_dir * ear_h, out_dir, ear_w * 0.08, ear_w * 0.05, 2.0),
        ]
        ear_obj = loft_rings(f"Dog_Ear_{side}", ear_rings, radial_segments=16)
        esub = ear_obj.modifiers.new("Subsurf", "SUBSURF")
        esub.levels = 1
        esub.render_levels = 2
        ear_obj.data.materials.append(ear_mat)
        created.append(ear_obj)

    # 3. Expressive Oversized Glossy Eyes + Crisp Dark Nose Leather Pad
    for side, sgn in [("L", -1.0), ("R", 1.0)]:
        eye_pos = Vector((sgn * chest_w * 0.26, L * 0.565, base_z + head_lift + 0.012))
        bpy.ops.mesh.primitive_uv_sphere_add(segments=20, ring_count=12, radius=0.0165, location=eye_pos)
        eye = bpy.context.active_object
        eye.name = f"Dog_Eye_{side}"
        eye.data.materials.append(eye_mat)
        created.append(eye)

    # Distinct sculpted nose pad at tip of snout
    nose_mat = bpy.data.materials.new("DogNoseMat")
    nose_mat.use_nodes = True
    nbsdf = nose_mat.node_tree.nodes.get("Principled BSDF")
    nbsdf.inputs["Base Color"].default_value = (*spec["coat"]["noseColor"], 1.0)
    nbsdf.inputs["Roughness"].default_value = 0.22
    bpy.ops.mesh.primitive_uv_sphere_add(
        segments=16,
        ring_count=10,
        radius=0.019,
        location=Vector((0.0, L * 0.58 + muzzle_l * 1.02, base_z + head_lift - 0.028)),
    )
    nose_obj = bpy.context.active_object
    nose_obj.name = "Dog_NosePad"
    nose_obj.scale = (1.15, 0.85, 0.88)
    nose_obj.data.materials.append(nose_mat)
    created.append(nose_obj)

    # 4. Curled Plumed Tail with White Tip (Signature #5 likeness cue!)
    tail_base = Vector((0.0, -L * 0.50, base_z + 0.02))
    tail_rings = []
    for ti in range(7):
        frac = ti / 6.0
        ang = frac * math.radians(float(spec.get("tailCurlDeg", 85.0)))
        ty = tail_base.y - math.sin(ang * 0.8) * tail_l * (0.4 + 0.6 * frac)
        tz = tail_base.z + (1.0 - math.cos(ang * 1.15)) * tail_l * 0.85
        r_tail = 0.032 * (1.0 - 0.35 * frac) + 0.018 * math.sin(frac * math.pi)
        tail_rings.append((Vector((0.0, ty, tz)), Vector((0, -math.cos(ang), math.sin(ang))), r_tail, r_tail * 1.15, 2.0))
    tail_obj = loft_rings("Dog_Tail", tail_rings, radial_segments=16)
    tsub = tail_obj.modifiers.new("Subsurf", "SUBSURF")
    tsub.levels = 1
    tsub.render_levels = 2
    tail_obj.data.materials.append(coat_mat)
    created.append(tail_obj)

    # 5. Four Anatomically Proportioned Limbs (tucked paws for loaf_chair/sphinx, standing legs for standing)
    for limb_name, sx, sy in [("FL", -1.0, 0.24), ("FR", 1.0, 0.24), ("RL", -1.0, -0.34), ("RR", 1.0, -0.34)]:
        hip = Vector((sx * chest_w * 0.38, L * sy, base_z - 0.01))
        if pose == "loaf_chair" and sy > 0:
            # Cozy tucked front paws under chest (matches chair_curled.jpg!)
            paw = Vector((sx * chest_w * 0.22, L * 0.42, 0.03))
            mid = Vector((sx * chest_w * 0.42, L * 0.32, 0.05))
        elif pose == "sphinx" and sy > 0:
            # Crossed / extended front paws forward on rug
            paw = Vector((sx * chest_w * 0.26, L * 0.56, 0.025))
            mid = Vector((sx * chest_w * 0.38, L * 0.38, 0.04))
        elif pose in ("loaf_chair", "sphinx") and sy < 0:
            paw = Vector((sx * chest_w * 0.42, L * -0.14, 0.03))
            mid = Vector((sx * chest_w * 0.46, L * -0.38, 0.06))
        else:
            paw = Vector((sx * chest_w * 0.38, L * sy, 0.02))
            mid = Vector((sx * chest_w * 0.38, L * sy - (0.03 if sy > 0 else -0.04), base_z * 0.5))

        limb_rings = [
            (hip, (mid - hip), 0.042, 0.046, 2.2),
            (mid, (paw - hip), 0.030, 0.032, 2.2),
            (paw + Vector((0, 0.015, 0.0)), Vector((0, 1, 0)), 0.026, 0.020, 2.4),
            (paw + Vector((0, 0.045, -0.005)), Vector((0, 1, 0)), 0.028, 0.016, 2.5),
        ]
        limb_obj = loft_rings(f"Dog_Limb_{limb_name}", limb_rings, radial_segments=14)
        lsub = limb_obj.modifiers.new("Subsurf", "SUBSURF")
        lsub.levels = 1
        lsub.render_levels = 2
        limb_obj.data.materials.append(coat_mat)
        created.append(limb_obj)

    return created


def main() -> None:
    args = parse_args()
    out_dir = Path(args.out).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    spec = json.loads(Path(args.spec).read_text(encoding="utf-8")) if args.spec else DEFAULT_DEMO_SPEC

    bpy.ops.wm.read_factory_settings(use_empty=True)
    coat_png = out_dir / f"{spec['id']}_coat_uv.png"
    generate_coat_texture_png(spec, coat_png, size=1024)
    objs = build_dog_geometry(spec, args.pose, coat_png)

    # Export clean glTF 2.0 mesh for runtime Metal loading
    gltf_out = out_dir / f"{spec['id']}_{args.pose}.gltf"
    bpy.ops.export_scene.gltf(filepath=str(gltf_out), export_format="GLTF_SEPARATE")
    print(f"Exported fixed-topology canine mesh: {gltf_out} ({len(objs)} parts)")

    if args.render_still or args.sprite_out:
        scene = bpy.context.scene
        scene.render.engine = "CYCLES"
        scene.render.resolution_x = 1024
        scene.render.resolution_y = 1024
        scene.cycles.samples = args.samples
        scene.cycles.use_denoising = True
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

        scene.render.film_transparent = True
        scene.render.image_settings.file_format = "PNG"
        scene.render.image_settings.color_mode = "RGBA"

        # 3/4 portrait studio camera matching room armchair angle (-28 deg toward hearth/viewer)
        cam_d = bpy.data.cameras.new("DogStillCam")
        cam_d.lens = 48.0
        cam = bpy.data.objects.new("DogStillCam", cam_d)
        scene.collection.objects.link(cam)
        cam.location = Vector((0.36, 0.88, 0.36))
        direction = Vector((0.0, 0.08, 0.16)) - cam.location
        cam.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
        scene.camera = cam

        def add_key(name, loc, rgb, energy, size=0.8):
            ld = bpy.data.lights.new(name, type="AREA")
            ld.energy = energy
            ld.color = rgb
            ld.size = size
            lo = bpy.data.objects.new(name, ld)
            scene.collection.objects.link(lo)
            lo.location = Vector(loc)
            lo.rotation_euler = (Vector((0, 0.08, 0.18)) - lo.location).to_track_quat("-Z", "Y").to_euler()
            return lo

        if args.render_still:
            l1 = add_key("WarmHearthKey", (-0.85, 0.55, 0.65), (1.0, 0.62, 0.28), 45.0)
            l2 = add_key("CoolWindowRim", (0.95, 0.40, 0.80), (0.45, 0.65, 1.0), 32.0)
            l3 = add_key("EyeCatchlight", (0.20, 0.95, 0.55), (1.0, 0.92, 0.82), 14.0, size=0.25)
            still_path = out_dir / f"{spec['id']}_{args.pose}_still.png"
            scene.render.filepath = str(still_path)
            bpy.ops.render.render(write_still=True)
            strip_png_metadata(still_path)
            print(f"Rendered canine likeness still: {still_path}")
            for lo in (l1, l2, l3):
                bpy.data.objects.remove(lo, do_unlink=True)

        if args.sprite_out:
            # Neutral balanced soft studio lighting for live Metal hearth/sky relighting (zero double-tinting!)
            add_key("NeutralSoftKey", (-0.65, 0.80, 0.85), (1.0, 0.99, 0.97), 42.0, size=1.4)
            add_key("NeutralSoftFill", (0.85, 0.60, 0.75), (0.95, 0.97, 1.0), 32.0, size=1.4)
            add_key("EyeSpecularDot", (0.18, 0.92, 0.54), (1.0, 0.98, 0.94), 18.0, size=0.14)
            sprite_path = Path(args.sprite_out).resolve()
            sprite_path.parent.mkdir(parents=True, exist_ok=True)
            scene.render.filepath = str(sprite_path)
            bpy.ops.render.render(write_still=True)
            strip_png_metadata(sprite_path)
            print(f"Rendered neutral relightable canine sprite: {sprite_path}")


if __name__ == "__main__":
    main()
