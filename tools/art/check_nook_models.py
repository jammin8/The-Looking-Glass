import argparse
import json
import sys
from pathlib import Path

import bpy
from mathutils import Vector


def column_major(matrix):
    return [matrix[r][c] for c in range(4) for r in range(4)]


def check_model(path):
    bpy.ops.wm.open_mainfile(filepath=str(path), load_ui=False, use_scripts=False)
    if bpy.data.libraries or any(
        image.filepath and not image.packed_file for image in bpy.data.images
    ):
        raise ValueError("External assets in " + path.name)
    scene = bpy.context.scene
    deps = bpy.context.evaluated_depsgraph_get()
    anchors = bpy.data.collections["Dog anchors"].objects
    nodes = {}
    for obj in anchors:
        point = obj.matrix_world.translation
        if obj.name == "window_focus":
            continue
        found, hit, normal, _, support, _ = scene.ray_cast(
            deps, point + Vector((0, 0, 0.15)), Vector((0, 0, -1)), distance=0.22
        )
        if not found or abs(hit.z - point.z) > 0.03 or normal.z < 0.85:
            raise ValueError(f"{path.stem} invalid support for {obj.name} at {point}")
        if obj.name == "daybed" and not support.name.startswith("Box cushion"):
            raise ValueError("Unexpected seat surface")
        nodes[obj.name] = list(hit)
    for name, size in (("Landscape", (2048, 1536)), ("Portrait", (1536, 2048))):
        view = bpy.data.scenes[name]
        camera = view.camera
        if (
            camera.name != name.lower()
            or (view.render.resolution_x, view.render.resolution_y) != size
        ):
            raise ValueError("Incorrect camera or render size")
        if not view.view_layers[0].use_pass_z:
            raise ValueError("No depth pass")
        mx = camera.matrix_world.inverted()
        projection = camera.calc_matrix_camera(deps, x=size[0], y=size[1])
        vp = projection @ mx
        for key, point in nodes.items():
            clip = vp @ Vector((*point, 1))
            if clip.w <= 0 or abs(clip.x) >= clip.w or abs(clip.y) >= clip.w:
                raise ValueError(f"{path.stem} {name} clips {key}")
        metadata = {
            "viewMatrix": column_major(mx),
            "projectionMatrix": column_major(projection),
            "viewProjectionMatrix": column_major(vp),
            "cameraPosition": list(camera.matrix_world.translation),
            "nearClip": camera.data.clip_start,
            "farClip": camera.data.clip_end,
            "depthMinM": 0.1,
            "depthMaxM": 12.0,
            "width": size[0],
            "height": size[1],
            "floorBounds": [-2.3, 2.3, -4.2, 2.0],
            "walkableNavMesh": {
                "nodes": nodes,
                "edges": [["daybed", "chaise_aisle"], ["chaise_aisle", "persian_rug"]],
                "transitions": [
                    {"nodes": ["daybed", "chaise_aisle"], "action": "jump"}
                ],
            },
        }
        directory = path.parent / name.lower()
        directory.mkdir(exist_ok=True)
        (directory / "base_scene.json").write_text(
            json.dumps(metadata, indent=2, allow_nan=False) + "\n"
        )
    print(
        path.stem,
        len(scene.objects),
        "objects, two cameras, three grounded anchors",
        flush=True,
    )


if __name__ == "__main__":
    if not bpy.app.background:
        raise RuntimeError("Run this checker in background mode")
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    args = parser.parse_args(
        sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else None
    )
    for style in ("stone-hearth", "botanical-conservatory", "sunlit-cottage"):
        check_model(args.root.resolve() / style / (style + ".blend"))
