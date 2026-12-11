#!/usr/bin/env python3
from __future__ import annotations

import argparse
import json
import math
import struct
import sys
import tempfile
import time
import zlib
from contextlib import nullcontext
from pathlib import Path

LIGHT_GROUPS = ("sky", "key", "hearth", "candles", "yule")
DIMENSIONS = {"portrait": (1536, 2048), "landscape": (2048, 1536)}
REC709_TO_DISPLAY_P3_3X3 = [
    [0.822462, 0.177538, 0.000000],
    [0.033194, 0.966806, 0.000000],
    [0.017083, 0.072397, 0.910520],
]


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
    parser = argparse.ArgumentParser(description="Bake five linear Cycles light groups and an optional fire atlas.")
    parser.add_argument("--out-root", type=Path, required=True)
    parser.add_argument("--samples", type=int, default=72)
    parser.add_argument("--orientations", nargs="+", default=list(DIMENSIONS), choices=DIMENSIONS)
    parser.add_argument("--validate-compositing", action=argparse.BooleanOptionalAction, default=True)
    parser.add_argument("--fire-flipbook", action="store_true")
    parser.add_argument("--fire-only", action="store_true")
    parser.add_argument("--room-pack", type=Path)
    parser.add_argument("--exr-root", type=Path)
    parser.add_argument("--encode-exrs", action="store_true")
    parser.add_argument("--calibration", type=Path)
    args = parser.parse_args(argv)
    if args.samples < 1:
        parser.error("--samples must be positive")
    if (args.fire_flipbook or args.fire_only) and args.room_pack is None:
        parser.error("--fire-flipbook requires --room-pack for the firebox bounds")
    if args.encode_exrs and args.exr_root is None:
        parser.error("--encode-exrs requires --exr-root")
    return args


def write_clean_rgb_png(path, rgb):
    height, width, channels = rgb.shape
    assert channels == 3
    raw = b"".join(b"\x00" + row.tobytes() for row in rgb)

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    header = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b""))


def linear_to_srgb(linear):
    import numpy as np

    linear = np.clip(linear, 0.0, 1.0)
    return np.where(linear <= 0.0031308, linear * 12.92, 1.055 * linear ** (1.0 / 2.4) - 0.055)


def srgb_to_linear(srgb):
    import numpy as np

    return np.where(srgb <= 0.04045, srgb / 12.92, ((srgb + 0.055) / 1.055) ** 2.4)


def pack_linear_layer_to_srgb_u8(linear):
    import numpy as np

    if not np.isfinite(linear).all():
        raise ValueError("Non-finite values in linear light layer")
    peak = float(np.max(linear))
    if peak <= 1e-6:
        raise ValueError("Empty linear light layer")
    nonzero = np.max(linear, axis=-1)
    nonzero = nonzero[nonzero > 1e-6]
    scale = round(min(peak, max(12.0, float(np.percentile(nonzero, 99.99)) * 1.15)), 6)
    return np.rint(linear_to_srgb(linear / scale) * 255.0).astype(np.uint8), scale


def classify_object_light_group(obj):
    source = obj.get("source")
    if source == "exterior moon":
        return "key"
    if source == "hearth VDB" or obj.type == "VOLUME":
        return "hearth"
    if source == "yule" or any(collection.name == "Season_WinterYule" for collection in obj.users_collection):
        return "yule"
    if obj.type == "MESH" and any(slot.material and slot.material.name in {"charcoal", "ember", "hot"} for slot in obj.material_slots):
        return "hearth"
    return "candles"


def configure_scene_light_groups(scene, view_layer):
    for name in LIGHT_GROUPS:
        if name not in view_layer.lightgroups:
            view_layer.lightgroups.add(name=name)
    scene.world.lightgroup = "sky"
    counts = dict.fromkeys(LIGHT_GROUPS, 0)
    counts["sky"] = 1
    for obj in scene.objects:
        if obj.type in {"LIGHT", "VOLUME", "MESH"} and not obj.hide_render:
            group = classify_object_light_group(obj)
            obj.lightgroup = group
            counts[group] += 1
            if group == "key":
                obj.data.use_temperature = False
    view_layer.update_render_passes()
    return counts


def find_camera(scene, orientation):
    return next(obj for obj in scene.objects if obj.type == "CAMERA" and obj.name.lower() == f"level {orientation}")


def make_exr_output(tree, directory, name, socket):
    output = tree.nodes.new("CompositorNodeOutputFile")
    output.directory = str(directory)
    output.file_name = name
    output.save_as_render = False
    output.format.media_type = "IMAGE"
    output.format.file_format = "OPEN_EXR"
    output.format.color_mode = "RGB"
    output.format.color_depth = "32"
    output.format.exr_codec = "ZIP"
    output.file_output_items.clear()
    output.file_output_items.new("RGBA", "Image")
    tree.links.new(socket, output.inputs["Image"])


def light_group_exr_paths(directory, validate):
    names = list(LIGHT_GROUPS)
    if validate:
        names.extend([f"raw_{name}" for name in LIGHT_GROUPS] + ["beauty"])
    return {name: directory / f"{name}Image.exr" for name in names}


def build_compositor_exr_outputs(scene, view_layer, directory, validate):
    import bpy

    tree = bpy.data.node_groups.new("Linear light group exports", "CompositorNodeTree")
    scene.compositing_node_group = tree
    render = tree.nodes.new("CompositorNodeRLayers")
    render.layer = view_layer.name
    for name in LIGHT_GROUPS:
        group = render.outputs[f"Combined_{name}"]
        if validate:
            make_exr_output(tree, directory, f"raw_{name}", group)
        denoise = tree.nodes.new("CompositorNodeDenoise")
        tree.links.new(group, denoise.inputs["Image"])
        tree.links.new(render.outputs["Denoising Albedo"], denoise.inputs["Albedo"])
        tree.links.new(render.outputs["Denoising Normal"], denoise.inputs["Normal"])
        make_exr_output(tree, directory, name, denoise.outputs["Image"])
    if validate:
        make_exr_output(tree, directory, "beauty", render.outputs["Image"])
    return tree


def load_exr_linear_rgb(path):
    import bpy
    import numpy as np

    image = bpy.data.images.load(str(path), check_existing=False)
    try:
        image.colorspace_settings.name = "Non-Color"
        width, height = image.size
        pixels = np.empty(width * height * 4, dtype=np.float32)
        image.pixels.foreach_get(pixels)
        return pixels.reshape(height, width, 4)[::-1, :, :3].copy()
    finally:
        bpy.data.images.remove(image)


def relative_rmse(reference, reconstructed):
    import numpy as np

    scale = max(1e-5, float(np.sqrt(np.mean(reference ** 2))))
    return float(np.sqrt(np.mean((reconstructed - reference) ** 2))) / scale


def display_tone_curve(linear):
    return linear / (1.0 + 0.82 * linear)


def encode_light_groups(orientation, out_dir, directory, validate, calibration):
    import numpy as np

    width, height = DIMENSIONS[orientation]
    out_dir.mkdir(parents=True, exist_ok=True)
    paths = light_group_exr_paths(directory, validate)
    raw_sum = np.zeros((height, width, 3), dtype=np.float32)
    calibrated_raw_sum = np.zeros_like(raw_sum)
    denoised_sum = np.zeros_like(raw_sum)
    decoded_sum = np.zeros_like(raw_sum)
    exposure_scales = {}
    for name in LIGHT_GROUPS:
        gains = np.asarray(calibration.get(name, (1.0, 1.0, 1.0)), dtype=np.float32)
        linear = np.maximum(load_exr_linear_rgb(paths[name]), 0.0) * gains
        packed, scale = pack_linear_layer_to_srgb_u8(linear)
        write_clean_rgb_png(out_dir / f"lg_{name}.png", packed)
        exposure_scales[name] = scale
        if validate:
            raw = load_exr_linear_rgb(paths[f"raw_{name}"])
            raw_sum += raw
            calibrated_raw_sum += raw * gains
            denoised_sum += linear
            decoded_sum += srgb_to_linear(packed.astype(np.float32) / 255.0) * scale
        print(f"{orientation} {name}: peak={linear.max():.5g} exposure={scale:.6f}", flush=True)
    manifest = {
        "orientation": orientation,
        "width": width,
        "height": height,
        "groups": list(LIGHT_GROUPS),
        "exposureScales": exposure_scales,
        "srgbToDisplayP3": REC709_TO_DISPLAY_P3_3X3,
        "ipsLcdNightToe": {"minNightPercentile5": round(12.0 / 255.0, 6), "warmShadowTint": [1.0, 0.88, 0.78]},
    }
    if calibration:
        manifest["linearRGBGains"] = {name: calibration.get(name, [1.0, 1.0, 1.0]) for name in LIGHT_GROUPS}
    if validate:
        beauty = load_exr_linear_rgb(paths["beauty"])
        manifest.update(
            rawGroupSumRelRMSE=round(relative_rmse(beauty, raw_sum), 6),
            reconstructionRelRMSE=round(relative_rmse(calibrated_raw_sum, decoded_sum), 6),
            encodingRelRMSE=round(relative_rmse(denoised_sum, decoded_sum), 6),
            displayEncodingRelRMSE=round(relative_rmse(display_tone_curve(denoised_sum), display_tone_curve(decoded_sum)), 6),
        )
        print(f"{orientation} reconstruction: {manifest}", flush=True)
    (out_dir / "light_groups_manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")


def bake_light_groups(scene, view_layer, orientation, out_dir, validate, calibration, exr_dir=None):
    import bpy

    scene.camera = find_camera(scene, orientation)
    scene.render.resolution_x, scene.render.resolution_y = DIMENSIONS[orientation]
    out_dir.mkdir(parents=True, exist_ok=True)
    started = time.monotonic()
    work_directory = nullcontext(exr_dir) if exr_dir else tempfile.TemporaryDirectory(dir=out_dir, prefix="_cycles_")
    with work_directory as work:
        Path(work).mkdir(parents=True, exist_ok=True)
        original_tree = scene.compositing_node_group
        tree = build_compositor_exr_outputs(scene, view_layer, Path(work), validate)
        try:
            bpy.ops.render.render()
        finally:
            scene.compositing_node_group = original_tree
            bpy.data.node_groups.remove(tree)
        encode_light_groups(orientation, out_dir, Path(work), validate, calibration)
    print(f"{orientation} light groups baked in {time.monotonic() - started:.2f}s", flush=True)


def configure_cycles(scene, view_layer, samples):
    scene.render.engine = "CYCLES"
    scene.render.compositor_device = "CPU"
    scene.render.resolution_percentage = 100
    scene.render.use_border = False
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_denoising = False
    scene.cycles.denoising_use_gpu = False
    scene.cycles.denoiser = "OPENIMAGEDENOISE"
    view_layer.cycles.denoising_store_passes = True
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"
    scene.view_settings.use_white_balance = False
    scene.view_settings.exposure = 0.0


def gate_camera_fire(fire):
    tree = fire.data.materials[0].node_tree
    volume = next(node for node in tree.nodes if node.type == "PRINCIPLED_VOLUME")
    emission = volume.inputs["Emission Strength"]
    emission_source = emission.links[0].from_socket
    camera_ray = tree.nodes.new("ShaderNodeLightPath").outputs["Is Camera Ray"]
    gate = tree.nodes.new("ShaderNodeMath")
    gate.operation = "SUBTRACT"
    gate.inputs[0].default_value = 1.0
    tree.links.new(camera_ray, gate.inputs[1])
    emission_for_secondary_rays = tree.nodes.new("ShaderNodeMath")
    emission_for_secondary_rays.operation = "MULTIPLY"
    tree.links.new(gate.outputs[0], emission_for_secondary_rays.inputs[0])
    tree.links.new(emission_source, emission_for_secondary_rays.inputs[1])
    tree.links.new(emission_for_secondary_rays.outputs[0], emission)
    return tree, emission, emission_source


def hearth_rect(room_pack, orientation):
    return json.loads((room_pack / orientation / "candle_emitters.json").read_text())["hearthArchRect"]


def firebox_occluders(room, fire, orientations, room_pack):
    from bpy_extras.object_utils import world_to_camera_view
    from mathutils import Vector

    meshes = [
        obj for obj in room.objects
        if obj.type == "MESH" and not obj.hide_render and all(not c.hide_render for c in obj.users_collection)
    ]
    bounds = {obj: [obj.matrix_world @ Vector(corner) for corner in obj.bound_box] for obj in meshes}
    cameras = [find_camera(room, orientation) for orientation in orientations]
    candidates = set()
    original_size = (room.render.resolution_x, room.render.resolution_y)
    try:
        for orientation, camera in zip(orientations, cameras, strict=True):
            room.render.resolution_x, room.render.resolution_y = DIMENSIONS[orientation]
            u, v, half_width, half_height = hearth_rect(room_pack, orientation)
            depth = world_to_camera_view(room, camera, fire.matrix_world.translation).z + 2.0
            padding = 0.02
            x0, x1 = u - half_width - padding, u + half_width + padding
            y0, y1 = v - half_height - padding, v + half_height + padding
            for obj in meshes:
                projected = [world_to_camera_view(room, camera, corner) for corner in bounds[obj]]
                if min(p.z for p in projected) > depth or max(p.z for p in projected) <= 0:
                    continue
                overlaps_x = min(p.x for p in projected) <= x1 and max(p.x for p in projected) >= x0
                overlaps_y = min(p.y for p in projected) <= y1 and max(p.y for p in projected) >= y0
                if min(p.z for p in projected) <= 0 or overlaps_x and overlaps_y:
                    candidates.add(obj)
    finally:
        room.render.resolution_x, room.render.resolution_y = original_size
    return [*cameras, *(obj for obj in meshes if obj in candidates)]


def make_fire_scene(room, fire, orientations, room_pack):
    import bpy

    scene = bpy.data.scenes.new("Emission-only hearth atlas")
    scene.render.engine = "CYCLES"
    scene.render.use_persistent_data = True
    scene.render.use_compositing = False
    scene.render.use_border = True
    scene.render.use_crop_to_border = True
    scene.render.fps = 24
    scene.cycles.seed = 0
    scene.render.image_settings.file_format = "OPEN_EXR"
    scene.render.image_settings.color_mode = "RGB"
    scene.render.image_settings.color_depth = "32"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 24
    scene.cycles.use_adaptive_sampling = False
    scene.cycles.use_denoising = True
    scene.cycles.denoising_use_gpu = False
    scene.cycles.denoiser = "OPENIMAGEDENOISE"
    scene.cycles.denoising_input_passes = "RGB"
    scene.cycles.max_bounces = 0
    scene.cycles.volume_bounces = 0
    scene.view_settings.view_transform = "Raw"
    scene.view_settings.look = "None"
    if room.render.threads_mode == "FIXED":
        scene.render.threads_mode = "FIXED"
        scene.render.threads = room.render.threads

    black = bpy.data.materials.new("Firebox atlas occluder")
    black.use_nodes = True
    nodes = black.node_tree.nodes
    output = next(node for node in nodes if node.type == "OUTPUT_MATERIAL")
    emission = nodes.new("ShaderNodeEmission")
    emission.inputs["Color"].default_value = (0.0, 0.0, 0.0, 1.0)
    black.node_tree.links.new(emission.outputs[0], output.inputs["Surface"])

    visible = firebox_occluders(room, fire, orientations, room_pack)
    copies = {}
    for obj in [*visible, fire]:
        duplicate = obj.copy()
        duplicate.animation_data_clear()
        duplicate.parent = None
        duplicate.matrix_world = obj.matrix_world
        scene.collection.objects.link(duplicate)
        copies[obj.name] = duplicate
        if obj.type != "MESH":
            continue
        for slot in duplicate.material_slots:
            if slot.material and slot.material.name.endswith("haze"):
                continue
            slot.link = "OBJECT"
            slot.material = black
    return scene, copies


def resize_fire_tile(image, tile_size):
    import numpy as np

    height, width = image.shape[:2]
    x = np.clip((np.arange(tile_size) + 0.5) * width / tile_size - 0.5, 0, width - 1)
    y = np.clip((np.arange(tile_size) + 0.5) * height / tile_size - 0.5, 0, height - 1)
    x0, y0 = x.astype(int), y.astype(int)
    dx, dy = (x - x0)[None, :, None], (y - y0)[:, None, None]
    columns = image[:, x0] * (1 - dx) + image[:, np.minimum(x0 + 1, width - 1)] * dx
    return columns[y0] * (1 - dy) + columns[np.minimum(y0 + 1, height - 1)] * dy


def render_fire_frames(scene, fire, path, frame_count):
    import bpy
    import numpy as np

    original_matrix = fire.matrix_world.copy()
    scene.render.filepath = str(path)
    for frame in range(frame_count):
        phase = math.tau * frame / 64
        fire.delta_location = (
            0.018 * math.sin(phase * 2.0),
            0.015 * math.sin(phase * 3.0),
            0.028 * math.sin(phase),
        )
        fire.delta_scale = (
            1.0 + 0.05 * math.sin(phase * 2.0),
            1.0 + 0.05 * math.sin(phase * 3.0),
            1.0 + 0.09 * math.sin(phase * 2.0),
        )
        bpy.ops.render.render(scene=scene.name, write_still=True)
        yield np.maximum(load_exr_linear_rgb(path), 0.0)
    fire.delta_location = (0.0, 0.0, 0.0)
    fire.delta_scale = (1.0, 1.0, 1.0)
    fire.matrix_world = original_matrix


def bake_fire_flipbook(scene, camera, fire, orientation, out_dir, room_pack, calibration):
    import numpy as np

    started = time.monotonic()
    frame_count, grid_size, tile_size = 64, 8, 256
    center_x, center_y, half_width, half_height = hearth_rect(room_pack, orientation)
    scene.camera = camera
    scene.render.resolution_x, scene.render.resolution_y = DIMENSIONS[orientation]
    scene.render.border_min_x, scene.render.border_max_x = center_x - half_width, center_x + half_width
    scene.render.border_min_y, scene.render.border_max_y = center_y - half_height, center_y + half_height
    out_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out_dir, prefix="_fire_") as work:
        frames = np.asarray([
            resize_fire_tile(frame, tile_size)
            for frame in render_fire_frames(scene, fire, Path(work) / "frame.exr", frame_count)
        ])
    gains = np.asarray(calibration.get("fire", (1.0, 1.0, 1.0)))
    frames *= gains
    luminance = np.mean(frames @ np.array([0.2126, 0.7152, 0.0722]), axis=(1, 2))
    if not np.isfinite(luminance).all() or np.min(luminance) <= 1e-6:
        raise ValueError(f"Empty or invalid {orientation} fire flipbook frame")
    display_frames = display_tone_curve(frames)
    scale = round(float(np.max(display_frames)), 6)
    packed = np.rint(linear_to_srgb(display_frames / scale) * 255.0).astype(np.uint8)
    atlas = packed.reshape(grid_size, grid_size, tile_size, tile_size, 3).transpose(0, 2, 1, 3, 4)
    write_clean_rgb_png(out_dir / "hearth_fire_flipbook.png", atlas.reshape(grid_size * tile_size, grid_size * tile_size, 3))
    manifest = {
        "fps": scene.render.fps,
        "frameCount": frame_count,
        "gridSize": grid_size,
        "tileSize": tile_size,
        "exposureScale": scale,
        "luminanceCurve": np.round(luminance / np.mean(luminance), 6).tolist(),
    }
    (out_dir / "hearth_fire_luminance.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(f"{orientation} fire flipbook baked in {time.monotonic() - started:.2f}s", flush=True)


def main():
    import bpy

    args = parse_args()
    calibration = json.loads(args.calibration.read_text()) if args.calibration else {}
    scene = bpy.context.scene
    view_layer = bpy.context.view_layer
    if args.fire_flipbook or args.fire_only:
        fire = next(obj for obj in scene.objects if obj.type == "VOLUME" and obj.name.startswith("Hearth convection"))
    if args.encode_exrs:
        for orientation in args.orientations:
            encode_light_groups(orientation, args.out_root / orientation, args.exr_root / orientation, args.validate_compositing, calibration)
    elif not args.fire_only:
        configure_cycles(scene, view_layer, args.samples)
        print(f"Assigned Cycles light groups: {configure_scene_light_groups(scene, view_layer)}", flush=True)
        if args.fire_flipbook:
            tree, emission, original_emission = gate_camera_fire(fire)
        for orientation in args.orientations:
            exr_dir = args.exr_root / orientation if args.exr_root else None
            bake_light_groups(scene, view_layer, orientation, args.out_root / orientation, args.validate_compositing, calibration, exr_dir)
        if args.fire_flipbook:
            tree.links.new(original_emission, emission)
    if args.fire_flipbook or args.fire_only:
        fire_scene, copies = make_fire_scene(scene, fire, args.orientations, args.room_pack)
        for orientation in args.orientations:
            camera = copies[find_camera(scene, orientation).name]
            bake_fire_flipbook(fire_scene, camera, copies[fire.name], orientation, args.out_root / orientation, args.room_pack, calibration)


if __name__ == "__main__":
    main()
