#!/usr/bin/env python3
"""
Phase 0C-1 Code-Generated Painterly Room Pipeline (Blender 5.x + Cycles Metal/CPU).

Builds the camera-calibrated 4:3 intimate cottage corner nook (docs/art-bible.md §1)
with Fable's decluttered sunlit-day + cream-sheepskin contrast upgrades, renders
four linear light passes (sun, sky, fire, candle) + glass mask at 2048x1536, applies
a shared-layout painterly Anisotropic Kuwahara gouache finish, and strips PNG metadata.

Usage:
  blender -b --python tools/art/generate_room_blender.py -- \
    --style stone-hearth --out App/Resources/Rooms/stone-hearth --samples 48
"""

from __future__ import annotations

import argparse
import math
import os
import random
import struct
import sys
from pathlib import Path

import bpy
from mathutils import Euler, Vector


def parse_args() -> argparse.Namespace:
    argv = sys.argv
    if "--" in argv:
        argv = argv[argv.index("--") + 1 :]
    else:
        argv = []
    parser = argparse.ArgumentParser(description="Generate painterly 4-pass room textures.")
    parser.add_argument("--style", choices=["stone-hearth", "sunlit-cottage"], default="stone-hearth")
    parser.add_argument("--out", required=True, help="Output directory for PNG passes")
    parser.add_argument("--width", type=int, default=2048)
    parser.add_argument("--height", type=int, default=1536)
    parser.add_argument("--samples", type=int, default=48)
    parser.add_argument("--preview-only", action="store_true")
    return parser.parse_args(argv)


def strip_png_metadata(path: Path) -> None:
    """Remove tEXt/zTXt/iTXt/eXIf metadata chunks so public repo PNG hygiene always passes."""
    data = path.read_bytes()
    if not data.startswith(b"\x89PNG\r\n\x1a\n"):
        return
    out = bytearray(data[:8])
    offset = 8
    forbidden = {b"tEXt", b"zTXt", b"iTXt", b"eXIf"}
    while offset + 8 <= len(data):
        length = struct.unpack(">I", data[offset : offset + 4])[0]
        ctype = data[offset + 4 : offset + 8]
        chunk_end = offset + 12 + length
        if ctype not in forbidden:
            out.extend(data[offset:chunk_end])
        offset = chunk_end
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
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGB"
    scene.render.image_settings.color_depth = "8"

    scene.cycles.samples = samples
    scene.cycles.use_adaptive_sampling = True
    scene.cycles.adaptive_threshold = 0.025
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 6
    scene.cycles.diffuse_bounces = 3
    scene.cycles.glossy_bounces = 2
    scene.cycles.transparent_max_bounces = 4

    # Prefer Apple Silicon Metal GPU when available
    try:
        prefs = bpy.context.preferences.addons["cycles"].preferences
        prefs.compute_device_type = "METAL"
        prefs.get_devices()
        enabled_gpu = False
        for d in prefs.devices:
            if d.type == "METAL":
                d.use = True
                enabled_gpu = True
        if enabled_gpu:
            scene.cycles.device = "GPU"
        else:
            scene.cycles.device = "CPU"
    except Exception:
        scene.cycles.device = "CPU"

    # Keep scene-linear color management clean (AgX/Standard)
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"
    scene.view_settings.exposure = 0.0


def setup_camera() -> bpy.types.Object:
    """Exact camera model from docs/art-bible.md §1.1 (32mm, Z=0.95m, level, shift_y=-0.09229)."""
    cam_data = bpy.data.cameras.new("CottageCamera")
    cam_data.lens = 32.0
    cam_data.sensor_width = 36.0
    cam_data.sensor_fit = "HORIZONTAL"
    cam_data.shift_x = 0.0
    cam_data.shift_y = -0.09229
    cam_data.clip_start = 0.1
    cam_data.clip_end = 100.0

    cam_obj = bpy.data.objects.new("CottageCamera", cam_data)
    bpy.context.scene.collection.objects.link(cam_obj)
    cam_obj.location = Vector((0.0, 0.0, 0.95))
    cam_obj.rotation_euler = Euler((math.radians(90.0), 0.0, 0.0), "XYZ")
    bpy.context.scene.camera = cam_obj
    return cam_obj


# MARK: - Procedural Painterly Materials

def make_textured_material(
    name: str,
    color_a: tuple[float, float, float],
    color_b: tuple[float, float, float],
    roughness: float = 0.78,
    noise_scale: float = 8.0,
    bump_strength: float = 0.18,
    metallic: float = 0.0,
    sheen: float = 0.0,
    anisotropic_scale: tuple[float, float, float] = (1.0, 1.0, 1.0),
) -> bpy.types.Material:
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    if "Sheen Weight" in bsdf.inputs:
        bsdf.inputs["Sheen Weight"].default_value = sheen

    texcoord = nt.nodes.new("ShaderNodeTexCoord")
    mapping = nt.nodes.new("ShaderNodeMapping")
    mapping.inputs["Scale"].default_value = anisotropic_scale

    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = noise_scale
    noise.inputs["Detail"].default_value = 6.0
    noise.inputs["Roughness"].default_value = 0.65

    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].position = 0.25
    ramp.color_ramp.elements[0].color = (*color_a, 1.0)
    ramp.color_ramp.elements[1].position = 0.78
    ramp.color_ramp.elements[1].color = (*color_b, 1.0)

    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = bump_strength
    bump.inputs["Distance"].default_value = 0.02

    nt.links.new(texcoord.outputs["Object"], mapping.inputs["Vector"])
    nt.links.new(mapping.outputs["Vector"], noise.inputs["Vector"])
    nt.links.new(noise.outputs["Fac"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(noise.outputs["Fac"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def make_emissive_material(name: str, color: tuple[float, float, float], strength: float) -> bpy.types.Material:
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*color, 1.0)
    em.inputs["Strength"].default_value = strength
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    return mat


def add_box(
    name: str,
    location: tuple[float, float, float],
    scale: tuple[float, float, float],
    material: bpy.types.Material,
    rotation_deg: tuple[float, float, float] = (0.0, 0.0, 0.0),
    bevel: float = 0.012,
) -> bpy.types.Object:
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=location)
    obj = bpy.context.active_object
    obj.name = name
    obj.scale = scale
    obj.rotation_euler = Euler(tuple(math.radians(a) for a in rotation_deg), "XYZ")
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    if bevel > 0:
        mod = obj.modifiers.new("Bevel", "BEVEL")
        mod.width = bevel
        mod.segments = 2
    obj.data.materials.append(material)
    return obj


def add_cylinder(
    name: str,
    location: tuple[float, float, float],
    radius: float,
    depth: float,
    material: bpy.types.Material,
    rotation_deg: tuple[float, float, float] = (0.0, 0.0, 0.0),
    vertices: int = 20,
) -> bpy.types.Object:
    bpy.ops.mesh.primitive_cylinder_add(vertices=vertices, radius=radius, depth=depth, location=location)
    obj = bpy.context.active_object
    obj.name = name
    obj.rotation_euler = Euler(tuple(math.radians(a) for a in rotation_deg), "XYZ")
    obj.data.materials.append(material)
    return obj


# MARK: - Architectural Corner Nook Builder

def build_room_geometry(style: str) -> dict[str, bpy.types.Object]:
    is_cottage = (style == "sunlit-cottage")
    rng = random.Random(20261209)

    # Style-tuned linear Rec.709 albedos (Fable sunlit-midkey upgrade + Opus palette)
    if is_cottage:
        wall_mat = make_textured_material("PlasterWall", (0.42, 0.37, 0.30), (0.62, 0.56, 0.45), roughness=0.88, noise_scale=5.0, bump_strength=0.14)
        stone_mat = make_textured_material("Limestone", (0.38, 0.33, 0.25), (0.54, 0.47, 0.37), roughness=0.84, noise_scale=7.5, bump_strength=0.25)
        oak_mat = make_textured_material("HoneyOak", (0.24, 0.14, 0.075), (0.36, 0.23, 0.125), roughness=0.52, noise_scale=12.0, bump_strength=0.10, anisotropic_scale=(1.0, 6.0, 1.0))
        chair_mat = make_textured_material("SageVelvet", (0.14, 0.22, 0.15), (0.26, 0.34, 0.24), roughness=0.82, noise_scale=22.0, bump_strength=0.06, sheen=0.7)
    else:
        wall_mat = make_textured_material("StoneWall", (0.20, 0.16, 0.12), (0.34, 0.28, 0.21), roughness=0.86, noise_scale=6.0, bump_strength=0.28)
        stone_mat = make_textured_material("HearthStone", (0.28, 0.22, 0.155), (0.42, 0.34, 0.24), roughness=0.82, noise_scale=7.0, bump_strength=0.26)
        oak_mat = make_textured_material("OldOak", (0.14, 0.082, 0.042), (0.24, 0.145, 0.075), roughness=0.48, noise_scale=12.0, bump_strength=0.10, anisotropic_scale=(1.0, 6.0, 1.0))
        chair_mat = make_textured_material("BurgundyVelvet", (0.18, 0.015, 0.032), (0.34, 0.042, 0.068), roughness=0.78, noise_scale=24.0, bump_strength=0.06, sheen=0.85)

    walnut_mat = make_textured_material("Walnut", (0.075, 0.035, 0.018), (0.14, 0.072, 0.038), roughness=0.55, noise_scale=14.0, bump_strength=0.08, anisotropic_scale=(1.0, 5.0, 1.0))
    crimson_rug_mat = make_textured_material("CrimsonRug", (0.22, 0.028, 0.030), (0.42, 0.14, 0.085), roughness=0.92, noise_scale=30.0, bump_strength=0.16)
    sheepskin_mat = make_textured_material("CreamSheepskin", (0.64, 0.58, 0.47), (0.80, 0.75, 0.64), roughness=0.95, noise_scale=34.0, bump_strength=0.35, sheen=0.45)
    cushion_mat = make_textured_material("PaleSageCushion", (0.26, 0.32, 0.21), (0.40, 0.46, 0.33), roughness=0.86, noise_scale=20.0, bump_strength=0.10, sheen=0.35)
    iron_mat = make_textured_material("WroughtIron", (0.025, 0.025, 0.028), (0.055, 0.055, 0.060), roughness=0.45, noise_scale=18.0, bump_strength=0.12, metallic=0.85)
    brass_mat = make_textured_material("AgedBrass", (0.58, 0.42, 0.16), (0.76, 0.58, 0.28), roughness=0.32, noise_scale=16.0, bump_strength=0.06, metallic=0.92)
    parchment_mat = make_textured_material("Parchment", (0.62, 0.52, 0.36), (0.78, 0.69, 0.52), roughness=0.75, noise_scale=18.0, bump_strength=0.06)
    ivy_mat = make_textured_material("IvyLeaf", (0.045, 0.095, 0.032), (0.11, 0.19, 0.065), roughness=0.62, noise_scale=22.0, bump_strength=0.12)
    log_mat = make_textured_material("CharredLog", (0.04, 0.025, 0.018), (0.12, 0.065, 0.035), roughness=0.90, noise_scale=16.0, bump_strength=0.30)
    wax_mat = make_textured_material("CandleWax", (0.68, 0.60, 0.44), (0.80, 0.73, 0.56), roughness=0.42, noise_scale=12.0, bump_strength=0.04)
    soot_mat = make_textured_material("FireboxSoot", (0.022, 0.018, 0.016), (0.048, 0.038, 0.032), roughness=0.95, noise_scale=10.0, bump_strength=0.28)
    ember_mat = make_emissive_material("HearthEmbers", (1.0, 0.42, 0.06), 14.0)
    flame_mat = make_emissive_material("CandleFlame", (1.0, 0.62, 0.16), 18.0)

    book_mats = [
        make_textured_material("BookCrimson", (0.24, 0.035, 0.035), (0.36, 0.065, 0.055), roughness=0.72),
        make_textured_material("BookForest", (0.04, 0.12, 0.065), (0.08, 0.18, 0.10), roughness=0.74),
        make_textured_material("BookWalnut", (0.16, 0.085, 0.042), (0.26, 0.145, 0.072), roughness=0.70),
        make_textured_material("BookNavy", (0.04, 0.065, 0.15), (0.08, 0.11, 0.22), roughness=0.74),
        make_textured_material("BookOchre", (0.34, 0.22, 0.08), (0.48, 0.34, 0.14), roughness=0.72),
    ]

    # 1. Floorboards (individual planks for real seam highlights & shadow grooves!)
    for idx in range(28):
        px = -2.1 + idx * 0.165
        add_box(f"FloorPlank_{idx}", (px, 3.2, -0.02), (0.158, 4.6, 0.04), oak_mat, bevel=0.004)

    # 2. Ceiling + Timber Beams (frames top edge warmly)
    add_box("Ceiling", (0.0, 3.4, 2.72), (5.2, 4.4, 0.12), wall_mat, bevel=0.0)
    for by in (2.3, 3.4, 4.3):
        add_box(f"CeilingBeam_{by}", (0.0, by, 2.58), (5.0, 0.18, 0.20), walnut_mat, bevel=0.015)

    # 3. Back Wall (Y = 4.45) with real cutouts for Bookshelf Niche (X: -0.62..0.30) and Tall Lancet Window (X: 0.47..1.71, Z: 0.46..2.22)
    add_box("BackWall_Left", (-1.55, 4.50, 1.35), (1.88, 0.22, 2.75), wall_mat, bevel=0.01)
    add_box("BackWall_Pier", (0.385, 4.50, 1.35), (0.17, 0.22, 2.75), wall_mat, bevel=0.01)
    add_box("BackWall_Right", (2.10, 4.50, 1.35), (0.80, 0.22, 2.75), wall_mat, bevel=0.01)
    add_box("BackWall_WindowHeader", (1.09, 4.50, 2.48), (1.30, 0.22, 0.56), wall_mat, bevel=0.01)
    add_box("BackWall_UnderWindow", (1.09, 4.50, 0.23), (1.30, 0.22, 0.46), wall_mat, bevel=0.01)

    # Left & Right Side Walls (Right wall has arched doorway exit at Y: 3.28..4.12)
    add_box("LeftWall", (-2.05, 2.8, 1.35), (0.20, 4.4, 2.75), wall_mat, bevel=0.0)
    add_box("RightWall_Front", (1.92, 2.25, 1.35), (0.22, 2.06, 2.75), wall_mat, bevel=0.01)
    add_box("RightWall_Back", (1.92, 4.36, 1.35), (0.22, 0.48, 2.75), wall_mat, bevel=0.01)
    add_box("RightWall_DoorHeader", (1.92, 3.70, 2.38), (0.22, 0.90, 0.72), wall_mat, bevel=0.01)
    # Ajar oak door leaf (reads as a cozy passage beyond!)
    add_box("DoorFrame_L", (1.90, 3.28, 1.02), (0.16, 0.08, 2.04), walnut_mat, bevel=0.01)
    add_box("DoorFrame_R", (1.90, 4.12, 1.02), (0.16, 0.08, 2.04), walnut_mat, bevel=0.01)
    add_box("DoorFrame_Top", (1.90, 3.70, 2.04), (0.18, 0.92, 0.10), walnut_mat, bevel=0.01)
    add_box("OakDoorLeaf", (2.22, 4.02, 1.00), (0.78, 0.06, 1.98), oak_mat, rotation_deg=(0, 0, -18), bevel=0.008)

    # 4. Diagonal Corner Stone Hearth (docs/art-bible.md §1.3: angled -46° across left corner)
    hearth_center = Vector((-1.275, 3.85, 0.0))
    hearth_rot = (0.0, 0.0, -44.0)
    # Left & right carved stone jamb piers + carved stone breast above lintel
    add_box("Hearth_JambL", (-1.70, 3.45, 0.65), (0.42, 0.56, 1.30), stone_mat, rotation_deg=hearth_rot, bevel=0.025)
    add_box("Hearth_JambR", (-0.84, 4.25, 0.65), (0.42, 0.56, 1.30), stone_mat, rotation_deg=hearth_rot, bevel=0.025)
    add_box("Hearth_Lintel", (-1.275, 3.85, 1.12), (1.68, 0.62, 0.36), stone_mat, rotation_deg=hearth_rot, bevel=0.022)
    add_box("Hearth_ChimneyBreast", (-1.34, 3.92, 2.05), (1.56, 0.56, 1.48), stone_mat, rotation_deg=hearth_rot, bevel=0.025)
    add_box("Hearth_MantelShelf", (-1.22, 3.80, 1.35), (1.80, 0.34, 0.10), stone_mat, rotation_deg=hearth_rot, bevel=0.018)
    add_box("Hearth_Apron", (-1.12, 3.68, 0.04), (1.76, 0.52, 0.08), stone_mat, rotation_deg=hearth_rot, bevel=0.015)
    add_box("Hearth_BackFirebox", (-1.52, 4.10, 0.52), (1.05, 0.16, 1.04), soot_mat, rotation_deg=hearth_rot, bevel=0.01)

    # Stacked oak logs + glowing ember bed + wrought-iron fender
    add_cylinder("Log1", (-1.34, 3.92, 0.18), 0.065, 0.48, log_mat, rotation_deg=(90, 0, -35))
    add_cylinder("Log2", (-1.38, 3.96, 0.24), 0.055, 0.44, log_mat, rotation_deg=(78, 12, -55))
    add_cylinder("Log3", (-1.30, 3.88, 0.15), 0.050, 0.40, log_mat, rotation_deg=(88, -8, -22))
    add_box("EmberBed", (-1.34, 3.92, 0.11), (0.42, 0.24, 0.08), ember_mat, rotation_deg=hearth_rot, bevel=0.03)
    add_box("FenderRail", (-1.07, 3.64, 0.15), (0.98, 0.025, 0.025), iron_mat, rotation_deg=hearth_rot, bevel=0.004)
    for fi in range(-4, 5):
        off = fi * 0.10
        fx = -1.07 + off * math.cos(math.radians(-44.0))
        fy = 3.64 + off * math.sin(math.radians(-44.0))
        add_cylinder(f"FenderBar_{fi}", (fx, fy, 0.11), 0.008, 0.14, iron_mat)

    # Decluttered Mantel: two brass candlesticks with pillar candles + small trailing ivy sprig
    candle_positions = [(-1.55, 3.55, 1.40, 0.16), (-0.98, 4.08, 1.40, 0.20)]
    for idx, (cx, cy, cz, ch) in enumerate(candle_positions):
        add_cylinder(f"Candlestick_{idx}", (cx, cy, cz + 0.04), 0.045, 0.08, brass_mat)
        add_cylinder(f"Candle_{idx}", (cx, cy, cz + 0.08 + ch * 0.5), 0.028, ch, wax_mat)
        add_cylinder(f"Flame_{idx}", (cx, cy, cz + 0.08 + ch + 0.025), 0.011, 0.045, flame_mat)

    # 5. Heirloom Crimson Rug + High-Contrast Cream Sheepskin Hearth Pelt (Fable's black-dog hero ground!)
    add_box("CrimsonRug", (-0.42, 2.75, 0.006), (1.62, 1.24, 0.012), crimson_rug_mat, bevel=0.004)
    # Sculpted fluffy cream sheepskin oval near hearth_rug_left (-1.02, 2.98)
    bpy.ops.mesh.primitive_cylinder_add(vertices=32, radius=0.46, depth=0.024, location=(-0.98, 2.98, 0.018))
    sheep = bpy.context.active_object
    sheep.name = "CreamSheepskinPelt"
    sheep.scale = (1.18, 0.82, 1.0)
    sheep.rotation_euler = Euler((0, 0, math.radians(-28)), "XYZ")
    bpy.ops.object.transform_apply(scale=True)
    sub = sheep.modifiers.new("Subsurf", "SUBSURF")
    sub.levels = 2
    sub.render_levels = 2
    sheep.data.materials.append(sheepskin_mat)

    # 6. Sculpted Burgundy Velvet Wingback Armchair at (-0.15, 3.55), yaw -33.4° (docs/art-bible.md §1.3)
    chair_yaw = -33.4
    cy_rad = math.radians(chair_yaw)
    def chair_local(lx: float, ly: float, lz: float) -> tuple[float, float, float]:
        wx = -0.15 + lx * math.cos(cy_rad) - ly * math.sin(cy_rad)
        wy = 3.55 + lx * math.sin(cy_rad) + ly * math.cos(cy_rad)
        return (wx, wy, lz)

    # Seat cushion, high tufted backrest, two cozy wings, rolled arms, four turned walnut legs
    add_box("Wingback_Base", chair_local(0.0, 0.0, 0.28), (0.72, 0.70, 0.20), chair_mat, rotation_deg=(0, 0, chair_yaw), bevel=0.05)
    add_box("Wingback_SeatCushion", chair_local(0.0, -0.02, 0.42), (0.62, 0.62, 0.14), chair_mat, rotation_deg=(0, 0, chair_yaw), bevel=0.055)
    add_box("Wingback_Backrest", chair_local(0.0, 0.28, 0.78), (0.68, 0.18, 0.72), chair_mat, rotation_deg=(8, 0, chair_yaw), bevel=0.06)
    add_box("Wingback_WingL", chair_local(-0.34, 0.16, 0.80), (0.12, 0.30, 0.54), chair_mat, rotation_deg=(0, 0, chair_yaw + 14), bevel=0.04)
    add_box("Wingback_WingR", chair_local(0.34, 0.16, 0.80), (0.12, 0.30, 0.54), chair_mat, rotation_deg=(0, 0, chair_yaw - 14), bevel=0.04)
    add_box("Wingback_ArmL", chair_local(-0.35, -0.02, 0.52), (0.13, 0.66, 0.24), chair_mat, rotation_deg=(0, 0, chair_yaw), bevel=0.05)
    add_box("Wingback_ArmR", chair_local(0.35, -0.02, 0.52), (0.13, 0.66, 0.24), chair_mat, rotation_deg=(0, 0, chair_yaw), bevel=0.05)
    for lx in (-0.28, 0.28):
        for ly in (-0.26, 0.26):
            add_cylinder(f"ChairLeg_{lx}_{ly}", chair_local(lx, ly, 0.09), 0.028, 0.18, walnut_mat)

    # 7. Recessed Walnut Bookshelf Niche (X: -0.62..0.30, Y: 4.44..4.74) with ~22 decluttered hand-sized books & brass lamp
    add_box("Shelf_Back", (-0.16, 4.74, 1.15), (0.96, 0.06, 2.30), walnut_mat, bevel=0.005)
    add_box("Shelf_SideL", (-0.63, 4.58, 1.15), (0.06, 0.34, 2.30), walnut_mat, bevel=0.008)
    add_box("Shelf_SideR", (0.31, 4.58, 1.15), (0.06, 0.34, 2.30), walnut_mat, bevel=0.008)
    for sz in (0.15, 0.62, 1.05, 1.48, 1.92, 2.28):
        add_box(f"ShelfBoard_{sz}", (-0.16, 4.58, sz), (0.94, 0.32, 0.045), walnut_mat, bevel=0.006)
    # Decluttered books on upper shelves (visible above wingback)
    for sz in (1.075, 1.505, 1.945):
        bx = -0.54
        while bx < 0.20:
            bw = rng.uniform(0.038, 0.065)
            bh = rng.uniform(0.24, 0.33)
            tilt = rng.uniform(-5.0, 5.0) if rng.random() < 0.25 else 0.0
            add_box(f"Book_{sz}_{bx:.2f}", (bx + bw * 0.5, 4.56, sz + bh * 0.5), (bw, 0.20, bh), rng.choice(book_mats), rotation_deg=(0, tilt, 0), bevel=0.005)
            bx += bw + rng.uniform(0.006, 0.025)

    # Brass library reading lamp rising warmly above the wingback's left wing (-0.40, 4.50, 1.18)
    add_cylinder("LampBase", (-0.40, 4.50, 1.10), 0.06, 0.04, brass_mat)
    add_cylinder("LampStem", (-0.40, 4.50, 1.24), 0.012, 0.24, brass_mat)
    bpy.ops.mesh.primitive_cone_add(vertices=24, radius1=0.11, radius2=0.055, depth=0.13, location=(-0.40, 4.50, 1.38))
    shade = bpy.context.active_object
    shade.name = "LampShade"
    shade.data.materials.append(parchment_mat)

    # 8. Splayed Stone Two-Light Lancet Window (X: 0.47..1.71, glass plane Y = 4.82) + Oak Window Bench + Pale Sage Cushion
    add_box("WindowJamb_L", (0.49, 4.66, 1.38), (0.14, 0.44, 1.84), stone_mat, bevel=0.018)
    add_box("WindowJamb_R", (1.69, 4.66, 1.38), (0.14, 0.44, 1.84), stone_mat, bevel=0.018)
    add_box("WindowMullion_Center", (1.09, 4.78, 1.38), (0.09, 0.22, 1.80), stone_mat, bevel=0.012)
    add_box("WindowTransom", (1.09, 4.80, 1.22), (1.16, 0.08, 0.05), iron_mat, bevel=0.006)
    add_box("WindowLedge_Ext", (1.09, 4.92, 0.48), (1.30, 0.26, 0.08), stone_mat, bevel=0.015)

    # Diamond lead cames strictly ABOVE the iron transom (Z > 1.22), leaving lower owl pane crystal clear!
    for di in range(-5, 7):
        x0 = 0.62 + di * 0.14
        add_box(f"LeadA_{di}", (x0, 4.82, 1.66), (0.012, 0.012, 0.92), iron_mat, rotation_deg=(0, 34, 0), bevel=0.0)
        add_box(f"LeadB_{di}", (x0, 4.82, 1.66), (0.012, 0.012, 0.92), iron_mat, rotation_deg=(0, -34, 0), bevel=0.0)

    # Oak window bench + pale sage cushion (hero light-ground spot for dark coats!)
    add_box("WindowBench_Box", (1.09, 4.38, 0.22), (1.28, 0.72, 0.44), oak_mat, bevel=0.015)
    add_box("WindowBench_Lid", (1.09, 4.35, 0.455), (1.34, 0.78, 0.045), oak_mat, bevel=0.012)
    add_box("WindowBench_Cushion", (1.09, 4.36, 0.51), (1.22, 0.66, 0.08), cushion_mat, bevel=0.032)

    # Trailing botanical ivy cluster on the top window hood (cozy enchanted storybook touch)
    for iv in range(14):
        ix = 0.55 + (iv / 13.0) * 1.05
        iz = 2.15 - abs(ix - 1.09) * 0.12 - rng.uniform(0.0, 0.18)
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=rng.uniform(0.04, 0.075), location=(ix, 4.52, iz))
        leaf = bpy.context.active_object
        leaf.name = f"Ivy_{iv}"
        leaf.scale = (1.2, 0.5, 0.9)
        leaf.data.materials.append(ivy_mat)

    # 9. Exterior Window Backing Plane (used purely to render an exact binary glass mask pass!)
    bpy.ops.mesh.primitive_plane_add(size=1.0, location=(1.09, 5.05, 1.38))
    glass_plane = bpy.context.active_object
    glass_plane.name = "WindowMaskPlane"
    glass_plane.scale = (1.35, 1.95, 1.0)
    glass_plane.rotation_euler = Euler((math.radians(90.0), 0.0, 0.0), "XYZ")
    bpy.ops.object.transform_apply(scale=True)
    glass_plane.hide_render = True

    return {"glass_mask_plane": glass_plane}


# MARK: - Four Calibrated White-Light Passes (Colors Applied in Linear P3 at Runtime)

def build_light_groups() -> dict[str, list[bpy.types.Object]]:
    def add_area(name: str, loc: tuple[float, float, float], rot: tuple[float, float, float], energy: float, size_x: float, size_y: float) -> bpy.types.Object:
        ld = bpy.data.lights.new(name, type="AREA")
        ld.energy = energy
        ld.shape = "RECTANGLE"
        ld.size = size_x
        ld.size_y = size_y
        ld.color = (1.0, 1.0, 1.0)
        obj = bpy.data.objects.new(name, ld)
        bpy.context.scene.collection.objects.link(obj)
        obj.location = Vector(loc)
        obj.rotation_euler = Euler(tuple(math.radians(a) for a in rot), "XYZ")
        return obj

    def add_point(name: str, loc: tuple[float, float, float], energy: float, radius: float) -> bpy.types.Object:
        ld = bpy.data.lights.new(name, type="POINT")
        ld.energy = energy
        ld.shadow_soft_size = radius
        ld.color = (1.0, 1.0, 1.0)
        obj = bpy.data.objects.new(name, ld)
        bpy.context.scene.collection.objects.link(obj)
        obj.location = Vector(loc)
        return obj

    def add_sun(name: str, rot: tuple[float, float, float], energy: float, angle_deg: float) -> bpy.types.Object:
        ld = bpy.data.lights.new(name, type="SUN")
        ld.energy = energy
        ld.angle = math.radians(angle_deg)
        ld.color = (1.0, 1.0, 1.0)
        obj = bpy.data.objects.new(name, ld)
        bpy.context.scene.collection.objects.link(obj)
        obj.rotation_euler = Euler(tuple(math.radians(a) for a in rot), "XYZ")
        return obj

    return {
        "sun": [
            add_sun("WindowSun", rot=(58.0, 0.0, 148.0), energy=6.0, angle_deg=3.5),
            add_area("WindowSunBounce", loc=(0.85, 3.30, 0.15), rot=(0.0, 0.0, 0.0), energy=18.0, size_x=1.1, size_y=0.9),
        ],
        "sky": [
            add_area("WindowSkyPortal", loc=(1.09, 4.72, 1.38), rot=(-90.0, 0.0, 0.0), energy=95.0, size_x=1.12, size_y=1.65),
            add_area("RoomSoftFill", loc=(0.0, 0.9, 1.8), rot=(72.0, 0.0, 0.0), energy=22.0, size_x=2.6, size_y=1.4),
        ],
        "fire": [
            add_point("HearthFireCore", loc=(-1.24, 3.78, 0.34), energy=140.0, radius=0.18),
            add_area("HearthFireMouth", loc=(-1.12, 3.66, 0.42), rot=(86.0, 0.0, -44.0), energy=55.0, size_x=0.68, size_y=0.52),
        ],
        "candle": [
            add_point("MantelCandleL", loc=(-1.55, 3.55, 1.66), energy=18.0, radius=0.05),
            add_point("MantelCandleR", loc=(-0.98, 4.08, 1.70), energy=20.0, radius=0.05),
            add_point("ReadingLampGlow", loc=(-0.40, 4.46, 1.34), energy=36.0, radius=0.08),
            add_area("DoorwaySconce", loc=(2.05, 3.72, 1.45), rot=(82.0, 0.0, 90.0), energy=28.0, size_x=0.5, size_y=0.7),
        ],
    }


def setup_painterly_compositor(enable_kuwahara: bool = True) -> None:
    """Applies Blender's native Anisotropic Kuwahara painterly gouache filter consistently."""
    scene = bpy.context.scene
    scene.use_nodes = True
    # Blender 5.x uses scene.compositing_node_group or scene.node_tree depending on API
    nt = getattr(scene, "compositing_node_group", None) or getattr(scene, "node_tree", None)
    if nt is None:
        return
    nt.nodes.clear()

    rl = nt.nodes.new("CompositorNodeRLayers")
    comp = nt.nodes.new("CompositorNodeComposite")

    if enable_kuwahara:
        try:
            kuw = nt.nodes.new("CompositorNodeKuwahara")
            if hasattr(kuw, "variation"):
                kuw.variation = "ANISOTROPIC"
            if "Size" in kuw.inputs:
                kuw.inputs["Size"].default_value = 5.0
            if "Uniformity" in kuw.inputs:
                kuw.inputs["Uniformity"].default_value = 4
            if "Sharpness" in kuw.inputs:
                kuw.inputs["Sharpness"].default_value = 0.65
            if "Eccentricity" in kuw.inputs:
                kuw.inputs["Eccentricity"].default_value = 1.4
            nt.links.new(rl.outputs["Image"], kuw.inputs["Image"])
            nt.links.new(kuw.outputs["Image"], comp.inputs["Image"])
            return
        except Exception:
            pass

    nt.links.new(rl.outputs["Image"], comp.inputs["Image"])


def set_only_group(groups: dict[str, list[bpy.types.Object]], active: str | None) -> None:
    for name, objs in groups.items():
        hide = (name != active)
        for obj in objs:
            obj.hide_render = hide


def main() -> None:
    args = parse_args()
    out_dir = Path(args.out).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    reset_scene()
    configure_cycles(args.width, args.height, args.samples)
    setup_camera()
    specials = build_room_geometry(args.style)
    groups = build_light_groups()

    # Keep world pitch black so each light pass is purely isolated
    world = bpy.data.worlds.new("DarkWorld")
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs[0].default_value = (0.0, 0.0, 0.0, 1.0)
        bg.inputs[1].default_value = 0.0
    bpy.context.scene.world = world

    # Render the 4 painterly light passes
    setup_painterly_compositor(enable_kuwahara=True)
    passes = ["sun", "sky", "fire", "candle"] if not args.preview_only else ["sky"]
    for group_name in passes:
        set_only_group(groups, group_name)
        out_path = out_dir / f"room_{group_name}.png"
        bpy.context.scene.render.filepath = str(out_path)
        bpy.ops.render.render(write_still=True)
        strip_png_metadata(out_path)
        print(f"Rendered painterly pass: {out_path}")

    # Render clean binary window glass mask (no Kuwahara blur on mask!)
    setup_painterly_compositor(enable_kuwahara=False)
    set_only_group(groups, None)
    mask_plane = specials["glass_mask_plane"]
    mask_plane.hide_render = False
    white_em = make_emissive_material("MaskWhite", (1.0, 1.0, 1.0), 1.0)
    mask_plane.data.materials.clear()
    mask_plane.data.materials.append(white_em)
    bpy.context.scene.cycles.samples = 8
    mask_path = out_dir / "mask_window.png"
    bpy.context.scene.render.filepath = str(mask_path)
    bpy.ops.render.render(write_still=True)
    strip_png_metadata(mask_path)
    print(f"Rendered glass mask: {mask_path}")


if __name__ == "__main__":
    main()
