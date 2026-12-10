import argparse
import json
import math
import struct
import sys
import tempfile
import zlib
from pathlib import Path

import bpy
import numpy as np
import OpenImageIO as oiio
from bpy_extras.object_utils import world_to_camera_view
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree


LANDSCAPE = (2048, 1536)
PORTRAIT = (1536, 2048)
NEAR, FAR = 0.1, 30.0
FLOOR_BOUNDS = (-2.7, 4.9, 0.65, 24.5)
CAMERA_HEIGHT = 0.92
BACK = 13.65
FOCAL = 2048 * 30 / 36


def read_plate(path, sizes):
    reader = oiio.ImageInput.open(str(path))
    if not reader:
        raise ValueError(f"Unable to open {path.name}")
    try:
        spec = reader.spec()
        if (spec.width, spec.height) not in sizes or spec.nchannels not in (3, 4):
            dimensions = " or ".join(f"{w} × {h}" for w, h in sizes)
            raise ValueError(f"{path.name} must be a {dimensions} RGB or RGBA plate")
        pixels = reader.read_image(format=oiio.UINT8)
        if pixels is None:
            raise ValueError(f"Unable to decode {path.name}")
        return pixels[:, :, :3].copy()
    finally:
        reader.close()


def write_png(path, pixels):
    h, w = pixels.shape[:2]
    depth = pixels.dtype.itemsize * 8
    color_type = 2 if pixels.ndim == 3 else 0
    rows = np.ascontiguousarray(pixels.astype(">u2") if depth == 16 else pixels)
    rows = rows.view(np.uint8).reshape(h, -1)
    filtered = np.zeros((h, rows.shape[1] + 1), dtype=np.uint8)
    filtered[:, 0] = 1
    stride = (3 if color_type else 1) * depth // 8
    filtered[:, 1:1 + stride] = rows[:, :stride]
    filtered[:, 1 + stride:] = rows[:, stride:] - rows[:, :-stride]

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    header = struct.pack(">IIBBBBB", w, h, depth, color_type, 0, 0, 0)
    with path.open("wb") as stream:
        stream.write(b"\x89PNG\r\n\x1a\n")
        stream.write(chunk(b"IHDR", header))
        stream.write(chunk(b"IDAT", zlib.compress(filtered.tobytes(), 5)))
        stream.write(chunk(b"IEND", b""))


def sample_rgb(pixels, x, y):
    h, w = pixels.shape[:2]
    x = np.clip(x, 0, w - 1)
    y = np.clip(y, 0, h - 1)
    ix, iy = x.astype(int), y.astype(int)
    jx, jy = np.minimum(ix + 1, w - 1), np.minimum(iy + 1, h - 1)
    fx, fy = (x - ix)[..., None], (y - iy)[..., None]
    top = pixels[iy, ix] * (1 - fx) + pixels[iy, jx] * fx
    bottom = pixels[jy, ix] * (1 - fx) + pixels[jy, jx] * fx
    return np.rint(top * (1 - fy) + bottom * fy).astype(np.uint8)


def frame_plate(pixels, size):
    if pixels.shape[1::-1] == size:
        return pixels
    w, h = size
    x = (np.arange(w) + 0.5 - w / 2) * 1536 / h + 1023.5
    y = (np.arange(h) + 0.5) * 1536 / h - 0.5
    return sample_rgb(pixels, x[None, :], y[:, None])


class LandmarkRays:
    def intersect(self, pixel, axis, value):
        direction = self.ray(*pixel)
        return self.eye + direction * ((value - self.eye[axis]) / direction[axis])

    def floor(self, pixel, height=0):
        return self.intersect(pixel, 2, height)

    def at_y(self, pixel, distance):
        return self.intersect(pixel, 1, distance)


class PlateRegion(LandmarkRays):
    def __init__(self, camera, scale, offset):
        self.camera = camera
        self.eye = camera.eye
        self.scale = scale
        self.offset = offset

    def ray(self, u, v):
        return self.camera.ray(u * self.scale[0] + self.offset[0], v * self.scale[1] + self.offset[1])


class Camera(LandmarkRays):
    def __init__(self, scene, size, native_portrait):
        self.size = size
        self.native_portrait = native_portrait
        self.center = (768, 1024) if native_portrait else (1024, 768)
        self.focal = 1450 if native_portrait else FOCAL
        vanishing = (858, 1353) if native_portrait else (1190, 790)
        pitch = math.atan2(vanishing[1] - self.center[1], self.focal)
        yaw = math.atan2((self.center[0] - vanishing[0]) * math.cos(pitch), self.focal)
        self.render_focal = self.focal if native_portrait else FOCAL * size[1] / 1536
        self.right = Vector((math.cos(yaw), -math.sin(yaw), 0))
        self.forward = Vector((math.sin(yaw) * math.cos(pitch), math.cos(yaw) * math.cos(pitch), math.sin(pitch)))
        self.up = self.right.cross(self.forward)
        self.eye = Vector((0, 0, CAMERA_HEIGHT))
        data = bpy.data.cameras.new("HallCamera")
        data.sensor_fit = "VERTICAL"
        data.sensor_height = 27
        data.lens = self.render_focal * data.sensor_height / size[1] if native_portrait else 30
        data.clip_start, data.clip_end = NEAR, FAR
        self.obj = bpy.data.objects.new("HallCamera", data)
        scene.collection.objects.link(self.obj)
        pose = Matrix((self.right, self.up, -self.forward)).transposed().to_4x4()
        pose.translation = self.eye
        self.obj.matrix_world = pose
        scene.camera = self.obj
        scene.render.resolution_x, scene.render.resolution_y = size
        scene.render.resolution_percentage = 100
        scene.render.pixel_aspect_x = scene.render.pixel_aspect_y = 1
        bpy.context.view_layer.update()

    def ray(self, u, v):
        return self.forward + self.right * ((u - self.center[0]) / self.focal) + self.up * ((self.center[1] - v) / self.focal)

    def matrices(self):
        w, h = self.size
        view = self.obj.matrix_world.inverted()
        gl = self.obj.calc_matrix_camera(bpy.context.evaluated_depsgraph_get(), x=w, y=h)
        metal = Matrix.Identity(4)
        metal[2][2] = metal[2][3] = 0.5
        projection = metal @ gl

        def columns(matrix):
            return [float(value) for column in matrix.col for value in column]

        return dict(viewMatrix=columns(view), projectionMatrix=columns(projection),
                    viewProjectionMatrix=columns(projection @ view), cameraPosition=list(self.eye),
                    nearClip=NEAR, farClip=FAR, depthMinM=NEAR, depthMaxM=FAR, width=w, height=h,
                    depthConvention="positive axial camera depth in meters",
                    worldAxes="meters, +X right, +Y down hall, +Z up", gltfFromWorld=["x", "z", "-y"])


class Mesh:
    def __init__(self, name):
        self.name = name
        self.verts = []
        self.faces = []
        self.indices = {}

    def face(self, points):
        face = []
        for point in points:
            key = tuple(round(float(v), 6) for v in point)
            if key not in self.indices:
                self.indices[key] = len(self.verts)
                self.verts.append(key)
            index = self.indices[key]
            if index not in face:
                face.append(index)
        if len(face) >= 3:
            self.faces.append(face)

    def rings(self, rings, caps=True):
        rings = list(rings)
        for a, b in zip(rings, rings[1:]):
            for i in range(len(a)):
                self.face((a[i - 1], a[i], b[i], b[i - 1]))
        if caps:
            self.face(reversed(rings[0]))
            self.face(rings[-1])

    def slab(self, top, thickness):
        self.rings(([Vector(p) - Vector((0, 0, thickness)) for p in top], top))

    def box(self, x0, x1, y0, y1, z0, z1):
        self.slab([(x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)], z1 - z0)

    def tube(self, path, radii, sides=6):
        path = list(map(Vector, path))
        rings = []
        for i, center in enumerate(path):
            tangent = (path[min(i + 1, len(path) - 1)] - path[max(0, i - 1)]).normalized()
            if i == 0:
                axis = min((Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, 1))), key=lambda a: abs(a.dot(tangent)))
            axis = (axis - tangent * axis.dot(tangent)).normalized()
            second = tangent.cross(axis)
            rings.append([center + radii[i] * (axis * math.cos(t) + second * math.sin(t)) for t in angles(sides)])
        self.rings(rings)

    def leg(self, foot, top, radius, turned=False):
        a, b = Vector(foot), Vector(top)
        profile = [(0, 0.72), (0.12, 0.95), (0.34, 0.62), (0.66, 1.13), (1, 0.86)] if turned else [(0, 0.72), (1, 1)]
        self.tube([a.lerp(b, t) for t, _ in profile], [radius * r for _, r in profile], 6 if turned else 4)

    def build(self, scene):
        mesh = bpy.data.meshes.new(self.name)
        mesh.from_pydata(self.verts, [], self.faces)
        mesh.update()
        obj = bpy.data.objects.new(self.name, mesh)
        scene.collection.objects.link(obj)
        return obj


def angles(n):
    return [2 * math.pi * i / n for i in range(n)]


def grid(mesh, us, vs, mapper):
    lines = [[mapper(u, v) for u in us] for v in vs]
    for a, b in zip(lines, lines[1:]):
        for i in range(1, len(a)):
            mesh.face((a[i - 1], a[i], b[i], b[i - 1]))


def pointed(t, rise):
    return rise * math.sqrt(max(0, (1 - abs(t)) * (3 + abs(t))) / 3)


def arch(mesh, center, half, spring, rise, y, thickness, wall_left, wall_right, height):
    ts = np.linspace(-1, 1, 13)
    def curve(t, depth):
        return (center + half * t, depth, spring + pointed(t, rise))

    for depth in (y, y + thickness):
        grid(mesh, ts, (0, 1), lambda t, v: (center + t * half, depth, height if v else curve(t, depth)[2]))
        for outer, inner in ((wall_left, center - half), (wall_right, center + half)):
            mesh.face(((outer, depth, 0), (inner, depth, 0), (inner, depth, height), (outer, depth, height)))
    grid(mesh, ts, (y, y + thickness), curve)
    for t in (-1, 1):
        x = center + half * t
        mesh.face(((x, y, 0), (x, y, spring), (x, y + thickness, spring), (x, y + thickness, 0)))
    path = [(center - half, y, 0)] + [curve(t, y) for t in ts] + [(center + half, y, 0)]
    radius = min(0.085, half * 0.075)
    mesh.tube(path, [radius] * len(path), 5)


def vault(mesh, left, right, front, back, spring, rise):
    def surface(u, v):
        z = spring + rise * math.sqrt(max(0, 1 - min(u * u, v * v)))
        return (left + (right - left) * (u + 1) / 2, front + (back - front) * (v + 1) / 2, z)
    ticks = np.linspace(-1, 1, 5)
    grid(mesh, ticks, ticks, surface)
    for sign in (-1, 1):
        rib = [surface(t, t * sign) for t in ticks]
        mesh.tube(rib, [0.055] * len(rib), 4)


def portrait_window(walls, cam):
    left, _, front, _ = FLOOR_BOUNDS
    opening = [(199, 1327), (197, 340), (203, 285), (226, 215), (266, 151), (328, 79),
               (361, 109), (407, 171), (446, 262), (470, 354), (478, 459), (482, 1348)]
    glazing = [(221, 1313), (218, 355), (224, 303), (246, 230), (277, 170), (328, 107),
               (355, 131), (392, 190), (428, 273), (452, 363), (461, 469), (465, 1325)]
    rim = [cam.intersect(p, 0, left) for p in opening]
    pane = [cam.intersect(p, 0, left - 0.25) for p in glazing]
    outer = [(left, front, 0), (left, front, 17)]
    outer.extend((left, p.y, 17) for p in rim[2:-2])
    outer.extend(((left, BACK, 17), (left, BACK, 0)))
    walls.rings((outer, rim, pane), caps=False)
    walls.face(pane)
    bench_front, bench_back = rim[0].y, rim[-1].y
    walls.box(left, left + 0.43, bench_front, bench_back, 0, 0.48)
    bars = [
        [(264, 1315), (265, 387), (259, 326), (245, 290)],
        [(341, 1319), (335, 412), (329, 185), (317, 145)],
        [(412, 1325), (405, 498), (404, 414), (394, 384)],
        [(217, 388), (228, 347), (247, 317), (264, 348), (269, 392)],
        [(269, 392), (281, 350), (303, 324), (322, 350), (335, 412)],
        [(335, 412), (351, 370), (371, 351), (390, 379), (404, 414)],
        [(405, 498), (416, 460), (431, 438), (446, 459), (461, 498)],
        [(230, 293), (240, 245), (260, 205), (279, 236), (294, 279), (307, 325)],
        [(280, 236), (300, 211), (319, 194), (332, 234)],
        [(333, 279), (351, 227), (375, 201), (391, 230), (402, 271)],
        [(347, 371), (365, 325), (391, 293), (412, 324), (425, 370)],
        [(316, 145), (328, 120), (346, 137), (355, 163), (342, 180), (328, 185), (316, 145)],
    ]
    for bar in bars:
        path = [cam.intersect(p, 0, left - 0.21) for p in bar]
        walls.tube(path, [0.027] * len(path), 6)
    return bench_front, bench_back


def portrait_vault(walls, cam):
    boss = Vector((776, 109))
    corners = [(-300, -310), (57, 328), (574, 658), (1256, 599), (1254, 307), (1690, -230), (750, -430)]
    controls = [(330, -83), (340, -238), (587, 256), (1190, 213), (1167, 38), (1240, -189), (741, -65)]
    boundaries = [
        [(-20, -145)],
        [(150, 48), (328, 20), (572, 46)],
        [(656, 333), (990, 263), (1201, 321)],
        [(1270, 451)], [(1266, -115)], [(1200, -420)], [(298, -410)],
    ]
    left = FLOOR_BOUNDS[0]
    depths = [2.4, cam.intersect(corners[1], 0, left).y, cam.intersect(corners[2], 0, left).y,
              BACK - 0.10, 10.2, 5.0, 2.8]
    ticks = [i / 12 for i in range(13)]

    def curve(a, control, b, t):
        return (1 - t) ** 2 * a + 2 * t * (1 - t) * control + t * t * b

    for i, corner in enumerate(corners):
        j = (i + 1) % len(corners)
        a, b = Vector(corner), Vector(corners[j])
        edge = [a, *map(Vector, boundaries[i]), b]

        def surface(u, v):
            segments = (len(edge) - 1) // 2
            segment = min(int(u * segments), segments - 1)
            k = 2 * segment
            tip = curve(*edge[k:k + 3], u * segments - segment)
            control = Vector(controls[i]).lerp(Vector(controls[j]), u)
            pixel = curve(boss, control, tip, v)
            if i == 1:
                edge_depth = cam.intersect(tip, 0, FLOOR_BOUNDS[0]).y
            else:
                edge_depth = (1 - u) * depths[i] + u * depths[j]
            return cam.at_y(pixel, (1 - v) * 8.0 + v * edge_depth - 0.07)

        grid(walls, ticks, ticks, surface)
        walls.tube([surface(0, v) for v in ticks], [0.066] * len(ticks), 6)
        walls.tube([surface(u, 1) for u in ticks], [0.085] * len(ticks), 6)
    center = cam.at_y(boss, 7.76)
    boss_rim = [cam.at_y((boss.x + 39 * math.cos(t), boss.y + 32 * math.sin(t)), 7.84) for t in angles(16)]
    for i, point in enumerate(boss_rim):
        walls.face((center, boss_rim[i - 1], point))


def portrait_corridor(walls, cam, opening, jamb, half, end):
    left, right = opening.x - half - 0.015, opening.x + half + 0.015
    spans = [(BACK + 0.48, opening.z, jamb.z)]
    for y, peak, spring in ((16.1, 999, 1125), (19.2, 1069, 1164), (22.2, 1143, 1213)):
        peak_z, spring_z = [cam.at_y((856, v), y).z for v in (peak, spring)]
        spans.append((y, peak_z, spring_z))
        arch(walls, opening.x, half * 0.94, spring_z, peak_z - spring_z, y, 0.13, left, right, opening.z + 0.2)
    spans.append((end, spans[-1][1], spans[-1][2]))
    for x in (left, right):
        walls.box(x - 0.04, x + 0.04, spans[0][0], end, 0, opening.z + 0.2)
    for near, far in zip(spans, spans[1:]):
        def roof(t, side):
            y, peak, spring = (near, far)[side]
            return (opening.x + half * t, y, spring + pointed(t, peak - spring))
        grid(walls, np.linspace(-1, 1, 13), (0, 1), roof)
    far_y = end - 0.24
    peak = cam.at_y((858, 1196), far_y)
    spring = cam.at_y((835, 1222), far_y)
    arch(walls, peak.x, peak.x - spring.x, spring.z, peak.z - spring.z, far_y, 0.12,
         left - 0.1, right + 0.1, spans[-1][1] + 0.2)
    walls.box(left - 0.1, right + 0.1, end, end + 0.05, 0, spans[-1][1] + 0.2)
    walls.box(peak.x - 0.025, peak.x + 0.025, end - 0.11, end, 0.92, peak.z - 0.08)
    return peak.x


def architecture(cam):
    left, right, front, end = FLOOR_BOUNDS
    floor = Mesh("Hall_OakFloor")
    grid(floor, np.linspace(left, right, 9), np.geomspace(front, BACK, 16), lambda x, y: (x, y, 0))
    rug = Mesh("Hall_PersianRug")
    rug_corners = ((-610, 1822), (651, 1820), (876, 2335), (-790, 2335)) if cam.native_portrait else (
        (-900, 1310), (946, 1316), (1150, 1860), (-1040, 1860))
    rug_top = [cam.floor(p, 0.005) for p in rug_corners]
    for point in rug_top:
        point.x = max(left + 0.01, point.x)
    rug.slab(rug_top, 0.004)
    walls = Mesh("Hall_WallsAndVaults")
    outer_height = 17 if cam.native_portrait else 8.5
    if cam.native_portrait:
        window_front, window_back = portrait_window(walls, cam)
    else:
        frame = lambda p: cam.intersect(p, 0, left)
        window_front, window_back = frame((335, 770)).y, frame((794, 795)).y
        walls.box(left - 0.12, left, front, window_front, 0, outer_height)
        walls.box(left - 0.12, left, window_back, BACK, 0, outer_height)
        mid, half = (window_front + window_back) / 2, (window_back - window_front) / 2
        sill, spring, rise, recess = 0.90, 4.05, 2.50, 0.40
        ticks = np.linspace(-1, 1, 13)
        window = lambda t, x: (x, mid + half * t, spring + pointed(t, rise))
        grid(walls, ticks, (0, 1), lambda t, v: (left, mid + half * t, outer_height if v else window(t, left)[2]))
        glass_front, glass_back = [cam.intersect(p, 0, left - recess).y for p in ((435, 765), (707, 771))]
        glass_y = lambda t: glass_front + (glass_back - glass_front) * (t + 1) / 2
        glass_sill = 1.02
        def reveal(t, v):
            y = (1 - v) * (mid + half * t) + v * glass_y(t)
            return (left - recess * v, y, spring + pointed(t, rise))
        grid(walls, ticks, (0, 1), reveal)
        grid(walls, ticks, (0, 1), lambda t, v: (left - recess, glass_y(t), window(t, left)[2] if v else glass_sill))
        for t in (-1, 1):
            a, b = reveal(t, 0), reveal(t, 1)
            walls.face(((a[0], a[1], sill), (b[0], b[1], glass_sill), b, a))
        walls.face(((left, window_front, sill), (left, window_back, sill),
                    (left - recess, glass_back, glass_sill), (left - recess, glass_front, glass_sill)))
        walls.box(left - recess, left + 0.02, window_front, window_back, 0, sill)
        walls.box(left, left + 0.43, window_front, window_back, 0, 0.48)
        for px in (526, 636):
            y = cam.intersect((px, 770), 0, left - recess).y
            t = 2 * (y - glass_front) / (glass_back - glass_front) - 1
            walls.box(left - recess, left - recess + 0.065, y - 0.04, y + 0.04, glass_sill, window(t, left)[2])
    walls.box(right, right + 0.12, front, BACK, 0, outer_height)
    opening = cam.at_y((851, 931) if cam.native_portrait else (1191, 540), BACK)
    jamb = cam.at_y((720, 1096) if cam.native_portrait else (1083, 670), BACK)
    half = opening.x - jamb.x
    arch(walls, opening.x, half, jamb.z, opening.z - jamb.z, BACK, 0.48, left, right, outer_height)
    panel_rim = ((577, 655), (610, 522), (717, 378), (850, 300), (990, 267), (1111, 307),
                 (1205, 400), (1260, 600), (1250, 1370), (1010, 1370), (1010, 1094),
                 (997, 1027), (965, 960), (910, 895), (850, 860), (790, 889), (740, 937),
                 (705, 993), (679, 1087), (678, 1370), (580, 1370)) if cam.native_portrait else (
        (932, 0), (1510, 0), (1510, 462), (932, 462))
    panel_depth = BACK - (0.10 if cam.native_portrait else 0.018)
    panel = [cam.at_y(p, panel_depth) for p in panel_rim]
    walls.face(panel)
    if cam.native_portrait:
        for rim in (panel_rim[8:-1], ((703, 1370), (704, 1095), (721, 1016), (753, 970),
                    (797, 921), (851, 896), (904, 924), (952, 978), (985, 1046), (987, 1094), (988, 1370))):
            path = [cam.at_y(p, panel_depth - 0.05) for p in rim]
            walls.tube(path, [0.052] * len(path), 6)
    inner_left, inner_right = opening.x - half - 0.015, opening.x + half + 0.015
    grid(floor, (inner_left, opening.x, inner_right), np.linspace(BACK, end, 7), lambda x, y: (x, y, 0))
    if cam.native_portrait:
        far_center = portrait_corridor(walls, cam, opening, jamb, half, end)
    else:
        for x in (inner_left, inner_right):
            walls.box(x - 0.04, x + 0.04, BACK + 0.48, end, 0, 3.85)
        for y in (16.1, 19.2, 22.2):
            arch(walls, opening.x, half * 0.94, 1.76, 1.08, y, 0.13, inner_left, inner_right, 4.05)
        far_center = cam.at_y((1207, 660), end).x
        arch(walls, far_center, 0.31, 2.12, 0.60, end - 0.24, 0.12, inner_left - 0.1, inner_right + 0.1, 4.2)
        walls.box(inner_left - 0.1, inner_right + 0.1, end, end + 0.05, 0, 4.2)
        walls.box(far_center - 0.025, far_center + 0.025, end - 0.11, end, 0.92, 2.53)
    cabinet_left = cam.at_y((822, 1331) if cam.native_portrait else (1164, 794), end - 2.25)
    cabinet_right = cam.at_y((893, 1331) if cam.native_portrait else (1240, 794), end - 2.25)
    walls.box(cabinet_left.x, cabinet_right.x, end - 2.25, end - 1.8, 0, cabinet_left.z)
    far_sill = cam.at_y((858, 1307) if cam.native_portrait else (1207, 765), end - 0.24).z
    walls.box(far_center - 0.34, far_center + 0.34, end - 0.28, end, 0, far_sill)
    if cam.native_portrait:
        portrait_vault(walls, cam)
    else:
        for bay_start, bay_end in ((front, window_front), (window_front, window_back), (window_back, BACK)):
            vault(walls, left, right, bay_start, bay_end, 4.4, 2.8)
        for bay_start, bay_end in ((BACK, 16.1), (16.1, 19.2), (19.2, 22.2), (22.2, end)):
            vault(walls, inner_left, inner_right, bay_start, bay_end, 2.15, 1.28)
    return [floor, rug, walls], rug_top, (opening.x, half, window_front, window_back)


def turned_silhouette(mesh, cam, u, y, profile, sides=8):
    rings = []
    for v, pixel_radius in profile:
        center = cam.at_y((u, v), y)
        radius = (cam.at_y((u + pixel_radius, v), y) - center).length
        rings.append([(center.x + radius * math.cos(t), y + radius * math.sin(t), center.z)
                      for t in angles(sides)])
    mesh.rings(rings)


def candle(mesh, cam, u, y, tip, rim, base, width):
    turned_silhouette(mesh, cam, u, y, [(base, width * 1.8), (base - 4, width * 1.2),
                                       (rim + 4, width * 0.65), (rim, width * 1.4),
                                       (rim - 2, width), (tip, width * 0.74)], 6)


def buffet_and_painting(camera):
    cam = PlateRegion(camera, (0.74, 0.83), (-3, 702)) if camera.native_portrait else camera
    buffet = Mesh("Prop_WalnutBuffet")
    near = cam.floor((158, 1262))
    far = cam.floor((390, 1146))
    footprint = [Vector((near.x - 0.61, near.y, 0)), near, far, Vector((far.x - 0.61, far.y, 0))]
    levels = [(0.07, 0.97), (0.12, 1.02), (0.17, 0.99), (0.82, 0.99), (0.85, 1.02), (0.865, 1.04)]
    center = sum(footprint, Vector()) / 4
    top_heights = [cam.at_y((150, 815), near.y).z] * 2 + [cam.at_y((398, 826), far.y).z] * 2
    buffet.rings([[center + (p - center) * scale + Vector((0, 0, z * height / levels[-1][0]))
                   for p, height in zip(footprint, top_heights)] for z, scale in levels])
    buffet.box(near.x - 0.62, near.x - 0.02, near.y, near.y + 0.09, 0.008, 0.13)
    for p in footprint:
        buffet.leg(p, p + Vector((0, 0, 0.14)), 0.082)
    y = (near.y + far.y) / 2
    turned_silhouette(buffet, cam, 117, y, [(816, 50), (803, 43), (786, 62), (755, 72),
                                         (727, 59), (709, 34), (676, 43)], 10)
    turned_silhouette(buffet, cam, 236, y, [(817, 32), (810, 31), (804, 54), (785, 85)], 8)
    candle(buffet, cam, 303, y, 599, 663, 817, 6.1)
    candle(buffet, cam, 359, y, 620, 690, 824, 6.6)
    if camera.native_portrait:
        foliage = [(-28, 1142), (15, 1155), (9, 1129), (41, 1144), (62, 1110), (70, 1142),
                   (123, 1120), (113, 1143), (152, 1123), (149, 1159), (200, 1144),
                   (176, 1181), (211, 1174), (187, 1198), (207, 1217), (181, 1213),
                   (215, 1252), (178, 1240), (186, 1269), (141, 1249), (128, 1267),
                   (98, 1259), (62, 1266), (33, 1259), (13, 1278), (19, 1251), (-28, 1270)]
        crown = camera.at_y((88, 1198), y - 0.12)
        for i, pixel in enumerate(foliage):
            buffet.face((crown, camera.at_y(foliage[i - 1], y), camera.at_y(pixel, y)))
    painting = Mesh("Prop_SidePainting")
    frame = ((18, 722), (201, 852), (188, 1160), (10, 1132)) if camera.native_portrait else (
        (-12, 42), (278, 219), (266, 555), (-12, 678))
    corners = [camera.intersect(p, 0, -2.65) for p in frame]
    painting.rings((corners, [p + Vector((0.045, 0, 0)) for p in corners]))
    return buffet, painting


def chair(mesh, cam, feet, backs, seat_height, radius, arms=False):
    ground = [cam.floor(p) for p in feet]
    seat = [p + Vector((0, 0, seat_height)) for p in ground]
    center = sum(seat, Vector()) / 4
    mesh.slab([center + (p - center) * 1.12 for p in seat], 0.21 if arms else 0.054)
    for foot, top in zip(ground, seat):
        mesh.leg(foot, top, radius, arms)
    top_back = [cam.at_y(pixel, ground[i].y) for i, pixel in enumerate(backs)]
    back = [seat[0], seat[1], top_back[1], top_back[0]]
    mesh.rings((back, [p + (seat[2] - seat[1]).normalized() * 0.047 for p in back]))
    for i, j in ((0, 3), (1, 2)):
        mesh.tube((ground[i].lerp(seat[i], 0.26), ground[j].lerp(seat[j], 0.26)), [radius * 0.52] * 2, 5)
        if arms:
            post = seat[j] + Vector((0, 0, 0.115))
            mesh.leg(seat[j], post, radius * 0.65, True)
            rail = (seat[i].lerp(top_back[i], 0.38), post + Vector((0, 0, 0.045)), post)
            mesh.tube(rail, [radius * 0.86, radius, radius * 0.68], 7)


def portrait_armchair(mesh, cam):
    feet = [cam.floor(p) for p in ((318, 1624), (353, 1606), (467, 1625), (437, 1639))]
    corners = [(320, 1513), (359, 1493), (467, 1501), (439, 1516)]
    seat = [cam.at_y(p, foot.y) for p, foot in zip(corners, feet)]
    mesh.slab(seat, 0.13)
    for foot, top in zip(feet, seat):
        mesh.leg(foot, top, 0.036, True)
    back = [seat[0], seat[1], cam.at_y((339, 1335), feet[1].y),
            cam.at_y((310, 1326), feet[0].y), cam.at_y((279, 1320), feet[0].y)]
    mesh.rings((back, [p + Vector((0, 0.047, 0)) for p in back]))
    for i, j, start, finish in ((0, 3, (311, 1448), (438, 1458)), (1, 2, (352, 1442), (467, 1454))):
        rail = [cam.at_y(start, feet[i].y), cam.at_y(finish, feet[j].y)]
        mesh.leg(seat[j], rail[-1], 0.027, True)
        mesh.tube(rail, [0.031, 0.032], 7)
        mesh.tube((feet[i].lerp(seat[i], 0.24), feet[j].lerp(seat[j], 0.24)), [0.020] * 2, 6)


def dining(camera):
    red = Mesh("Prop_RedArmchair")
    if camera.native_portrait:
        portrait_armchair(red, camera)
    else:
        chair(red, camera, [(421, 1124), (495, 1091), (632, 1104), (592, 1126)],
              [(381, 735), (472, 728)], 0.44, 0.037, True)
    cam = PlateRegion(camera, (0.764, 0.809), (-76, 710)) if camera.native_portrait else camera
    table = Mesh("Prop_RefectoryTable")
    tabletop = [cam.floor(p, 0.76) for p in ((736, 827), (1043, 827), (1032, 821), (754, 822))]
    table.slab(tabletop, 0.055)
    trestles = []
    for u in (792, 957):
        foot = cam.floor((u, 987))
        head = cam.at_y((u + 11, 842), foot.y)
        table.leg(foot, head, 0.095, True)
        table.box(foot.x - 0.09, foot.x + 0.09, foot.y - 0.20, foot.y + 0.23, 0, 0.09)
        trestles.append(foot + Vector((0, 0, 0.105)))
    table.tube(trestles, [0.075, 0.075], 4)
    runner = [cam.at_y(p, tabletop[0].y - 0.015) for p in ((842, 825), (923, 825), (927, 934), (840, 934))]
    table.face(runner)
    center_y = sum(p.y for p in tabletop) / 4
    turned_silhouette(table, cam, 933, center_y, [(822, 22), (813, 12), (808, 7),
                                                 (801, 24), (790, 36), (773, 40)], 8)
    for u, tip, rim in ((851, 696, 733), (867, 676, 725), (895, 693, 737)):
        candle(table, cam, u, center_y, tip, rim, 823, 3.6)
    chairs = Mesh("Prop_DiningChairs")
    for feet, back in (
        ([(714, 981), (741, 969), (797, 958), (785, 976)], [(698, 790), (722, 792)]),
        ([(763, 958), (786, 947), (822, 944), (814, 960)], [(746, 790), (769, 793)]),
        ([(1075, 985), (1095, 966), (1021, 953), (995, 977)], [(1084, 786), (1107, 790)]),
        ([(1057, 963), (1071, 951), (1010, 943), (986, 962)], [(1066, 789), (1082, 789)]),
    ):
        chair(chairs, cam, feet, back, 0.43, 0.024)
    return red, table, chairs


def daybed(cam):
    mesh = Mesh("Prop_VelvetDaybed")
    outline = [(1051, 1107), (1080, 1082), (1131, 1056), (1212, 1033), (1366, 1003),
               (1513, 987), (1670, 982), (1940, 975), (2250, 977), (2470, 1055),
               (2460, 1300), (2210, 1608), (2048, 1504), (1760, 1390), (1425, 1260),
               (1200, 1172), (1080, 1132)]
    if cam.native_portrait:
        outline = [(725, 1660), (745, 1637), (789, 1614), (851, 1596), (963, 1560),
                   (1095, 1535), (1220, 1513), (1455, 1506), (1600, 1502), (1780, 1558),
                   (1830, 1820), (1730, 2017), (1536, 1945), (1340, 1869), (1070, 1772),
                   (860, 1699), (750, 1671)]
    upper = [cam.floor(p, 0.48) for p in outline]
    center = sum(upper, Vector()) / len(upper)
    def ring(scale, z):
        return [Vector((center.x + scale * (p.x - center.x), center.y + scale * (p.y - center.y), z)) for p in upper]
    def front_edge(points, height, anchors):
        for i, pixel in anchors.items():
            points[i] = cam.floor(pixel, height)
        return points
    if cam.native_portrait:
        cam = PlateRegion(cam, (0.78, 0.775), (-86, 797))
    rail_bottom = front_edge(ring(0.99, 0.25), 0.25,
                             {0: (1023, 1313), 16: (1072, 1336), 15: (1200, 1394),
                              14: (1425, 1493), 13: (1760, 1642), 12: (2048, 1771)})
    rail_top = front_edge(ring(1.01, 0.40), 0.40,
                          {0: (1021, 1207), 16: (1070, 1224), 15: (1200, 1275),
                           14: (1425, 1362), 13: (1760, 1494), 12: (2048, 1609)})
    cushion_base = [Vector(p) + Vector((0.008, 0.004, 0.006)) for p in rail_top]
    shoulder = ring(1.003, 0.447)
    shoulder[0] = cam.floor((1034, 1172), 0.447)
    mesh.rings([rail_bottom, rail_top])
    mesh.rings([cushion_base, shoulder, upper])
    for p in [cam.floor((1080, 1531)), upper[7], upper[9], upper[11]]:
        foot = Vector((p.x, p.y, 0))
        mesh.leg(foot, foot + Vector((0, 0, 0.31)), 0.054, True)
    arm_path = [cam.at_y(px, upper[i].y) for px, i in [((1939, 1032), 7), ((1960, 978), 7),
                ((1984, 899), 7), ((2010, 851), 8), ((2063, 827), 8), ((2240, 851), 9)]]
    mesh.tube(arm_path, [0.066, 0.091, 0.115, 0.13, 0.14, 0.14], 10)
    mesh.tube([upper[8] + Vector((0, 0, 0.12)), upper[9] + Vector((0, 0, 0.12))], [0.115] * 2, 14)
    return mesh


def portrait_pine(cam):
    pine = Mesh("Prop_CandlelitPine")
    depth = 8.5
    tips = [(958, 1484), (961, 1334), (1013, 1238), (977, 1142), (1055, 1059),
            (1060, 925), (1082, 814), (1146, 730), (1173, 625), (1173, 524),
            (1240, 425), (1213, 350), (1285, 282), (1321, 226), (1360, 180), (1387, 152)]
    base = cam.at_y((1468, 1484), depth)
    pine.leg((base.x, depth, 0), base, 0.15)
    rings = []
    for layer, (u, v) in enumerate(tips):
        axis = cam.at_y((1408 + 60 * (v - 152) / 1332, v), depth)
        tip = cam.at_y((u, v), depth)
        radius = axis.x - tip.x
        next_v = tips[layer + 1][1] if layer + 1 < len(tips) else 135
        lift = cam.at_y((u, next_v), depth).z - tip.z
        for width, height in ((0.59, -0.12), (1.0, 0.0), (0.61, 0.89)):
            ring = []
            for i, a in enumerate(angles(20)):
                taper = 0.92 + 0.08 * math.cos(i * math.pi) + 0.04 * math.sin(3 * a + layer) * math.sin(a)
                r = radius * width * taper
                z = tip.z + lift * (height + 0.13 * (1 - math.cos(i * math.pi)))
                ring.append((axis.x + r * math.cos(a), depth + r * 0.60 * math.sin(a), z))
            rings.append(ring)
    pine.rings(rings)
    star = [(1408, 38), (1414, 80), (1441, 62), (1422, 88), (1467, 97),
            (1422, 103), (1440, 133), (1415, 113), (1409, 156), (1403, 114),
            (1375, 135), (1394, 105), (1349, 96), (1393, 88), (1374, 62), (1401, 80)]
    center = cam.at_y((1408, 96), depth - 0.045)
    for i, corner in enumerate(star):
        pine.face((center, cam.at_y(star[i - 1], depth), cam.at_y(corner, depth)))
    return pine


def evergreen(cam):
    if cam.native_portrait:
        return portrait_pine(cam)
    pine = Mesh("Prop_CandlelitPine")
    y = 8.5
    axis = cam.at_y((1980, 973), y)
    pine.leg((axis.x, y, 0), (axis.x, y, 5.05), 0.15)
    tips = [(1314, 911), (1321, 793), (1340, 694), (1370, 600), (1334, 463),
            (1453, 405), (1436, 330), (1505, 228), (1456, 126), (1587, 53), (1640, -43), (1700, -105)]
    for layer, pixel in enumerate(tips):
        tip = cam.at_y(pixel, y)
        radius = axis.x - tip.x
        rings = []
        for factor, lift in ((0.31, 0.08), (1.0, 0), (0.19, 0.69)):
            ring = []
            for i, a in enumerate(angles(16)):
                noise = 0.92 + 0.08 * math.cos(i * math.pi) + 0.035 * math.sin(3 * a + layer) * math.sin(a)
                r = radius * factor * noise
                z = tip.z + lift + 0.105 * (1 - math.cos(i * math.pi)) * factor + 0.09 * math.sin(3 * a) * factor
                ring.append((axis.x + r * math.cos(a), y + r * 0.62 * math.sin(a), z))
            rings.append(ring)
        pine.rings(rings, caps=False)
    return pine


class Surfaces:
    def __init__(self, objects, scene, camera):
        self.points = []
        self.triangles = []
        self.owners = []
        self.edges = []
        self.screen = []
        self.objects = objects
        w, h = camera.size
        for owner, obj in enumerate(objects):
            mesh = obj.data
            mesh.calc_loop_triangles()
            offset = len(self.points)
            positions = [obj.matrix_world @ v.co for v in mesh.vertices]
            self.points.extend(positions)
            uv = mesh.uv_layers.new(name="CameraPlate")
            coords = [world_to_camera_view(scene, camera.obj, p) for p in positions]
            for loop in mesh.loops:
                uv.uv[loop.index].vector = coords[loop.vertex_index].xy
            self.screen.extend((p.x * w, (1 - p.y) * h, p.z) for p in coords)
            self.edges.extend(tuple(offset + v for v in edge.vertices) for edge in mesh.edges)
            for tri in mesh.loop_triangles:
                self.triangles.append(tuple(offset + v for v in tri.vertices))
                self.owners.append(owner)
        self.tree = BVHTree.FromPolygons(self.points, self.triangles, all_triangles=True)
        self.screen = np.array(self.screen)
        self.owners = np.array(self.owners)

    def passes(self, camera):
        w, h = camera.size
        depth = np.full((h, w), FAR, dtype=np.float32)
        hits = np.full((h, w), -1, dtype=np.int32)
        focal = camera.render_focal
        dx = camera.right / focal
        start = camera.forward + dx * (0.5 - w / 2)
        for row in range(h):
            base = start + camera.up * ((h / 2 - row - 0.5) / focal)
            for col in range(w):
                ray = base + dx * col
                point, _, index, _ = self.tree.ray_cast(camera.eye, ray, FAR * ray.length)
                if index is not None:
                    axial = (point - camera.eye).dot(camera.forward)
                    if NEAR <= axial <= FAR:
                        depth[row, col] = axial
                        hits[row, col] = index
        if np.any(hits < 0):
            raise ValueError(f"Camera has {np.count_nonzero(hits < 0)} uncovered pixels")
        return depth, hits

    def overlay(self, reference, depth):
        h, w = depth.shape
        rgb = reference.copy()
        for i, j in self.edges:
            start, finish = self.screen[[i, j]]
            if min(start[2], finish[2]) <= NEAR:
                continue
            delta = finish - start
            low, high = 0, 1
            for k, limit in ((0, w), (1, h)):
                if abs(delta[k]) > 1e-8:
                    a, b = sorted((-start[k] / delta[k], (limit - start[k]) / delta[k]))
                    low, high = max(low, a), min(high, b)
            if low > high:
                continue
            count = math.ceil(max(abs(delta[:2])) * (high - low)) + 1
            t = np.linspace(low, high, count)
            x = np.floor(start[0] + t * delta[0]).astype(int).clip(0, w - 1)
            y = np.floor(start[1] + t * delta[1]).astype(int).clip(0, h - 1)
            z = 1 / ((1 - t) / start[2] + t / finish[2])
            visible = z <= depth[y, x] + np.maximum(0.009, z * 0.003)
            x, y = x[visible], y[visible]
            rgb[y, x] = rgb[y, x] * 0.16 + np.array([0, 255, 255]) * 0.84
        return rgb


def rectangle(mesh):
    coords = np.asarray(mesh.verts)
    return [float(coords[:, 0].min()), float(coords[:, 0].max()),
            float(coords[:, 1].min()), float(coords[:, 1].max())]


def segment_hits_rectangle(start, end, bounds):
    enter, leave = 0.0, 1.0
    for axis, (low, high) in enumerate((bounds[:2], bounds[2:])):
        origin = start[axis]
        delta = end[axis] - origin
        if abs(delta) < 1e-9:
            if not low <= origin <= high:
                return False
        else:
            a, b = sorted(((low - origin) / delta, (high - origin) / delta))
            enter, leave = max(enter, a), min(leave, b)
    return enter <= leave


def navigation(cam, builds, surfaces, rug, passage):
    opening, half, bench_start, bench_end = passage
    by_name = {mesh.name: mesh for mesh in builds}
    obstacles = {zone: rectangle(by_name[name]) for zone, name in (
        ("buffet", "Prop_WalnutBuffet"), ("red_chair", "Prop_RedArmchair"), ("dining_table", "Prop_RefectoryTable"),
        ("pine_tree", "Prop_CandlelitPine"), ("daybed", "Prop_VelvetDaybed"))}
    dining_bounds = np.array([obstacles["dining_table"], rectangle(by_name["Prop_DiningChairs"])])
    obstacles["dining_table"] = [float(f(dining_bounds[:, i])) for i, f in enumerate((min, max, min, max))]
    left, right, front, end = FLOOR_BOUNDS
    corridor_left, corridor_right = opening - half * 0.88, opening + half * 0.88
    polygon = [[left, front], [right, front], [right, BACK], [corridor_right, BACK],
               [corridor_right, end - 2.5], [corridor_left, end - 2.5], [corridor_left, BACK], [left, BACK],
               [left, bench_end], [left + 0.44, bench_end], [left + 0.44, bench_start], [left, bench_start]]
    bed = cam.floor((1070, 1667) if cam.native_portrait else (1500, 1120), 0.48)
    tree_left = obstacles["pine_tree"][0]
    table = obstacles["dining_table"]
    waypoints = dict(daybed=[*bed.xy, 0.48], persian_rug=[*cam.floor((470, 1935) if cam.native_portrait else (690, 1400)).xy, 0],
                     tree_base=[tree_left - 0.20, 7.1, 0], window_seat=[*cam.floor((492, 1545) if cam.native_portrait else (672, 1020)).xy, 0],
                     corridor_arch=[opening, BACK + 0.8, 0])
    nodes = {**waypoints, "bed_step": [obstacles["daybed"][0] - 0.17, bed.y, 0],
             "front_aisle": [-0.64, 5.35, 0], "table_aisle": [table[1] + 0.28, 7.0, 0],
             "rear_aisle": [opening, 12.6, 0], "far_window": [opening, 21.85, 0]}
    edges = [("daybed", "bed_step"), ("bed_step", "persian_rug"), ("persian_rug", "front_aisle"),
             ("front_aisle", "window_seat"), ("front_aisle", "table_aisle"), ("table_aisle", "tree_base"),
             ("table_aisle", "rear_aisle"), ("rear_aisle", "corridor_arch"), ("corridor_arch", "far_window")]
    for zone, point in nodes.items():
        hit, _, index, _ = surfaces.tree.ray_cast((point[0], point[1], point[2] + 0.035), (0, 0, -1), 0.045)
        expected = "Prop_VelvetDaybed" if zone == "daybed" else "Hall_PersianRug" if zone == "persian_rug" else "Hall_OakFloor"
        support = surfaces.objects[surfaces.owners[index]].name if hit is not None else None
        if support != expected and not (zone == "bed_step" and support == "Hall_PersianRug"):
            raise ValueError(f"{zone} has no verified support on {expected}")
        if cam.native_portrait:
            point[2] = hit.z
    for a, b in edges:
        for label, bounds in obstacles.items():
            if label == "daybed" and a == "daybed":
                continue
            if segment_hits_rectangle(nodes[a], nodes[b], bounds):
                raise ValueError(f"Route {a} to {b} crosses {label}")
    return dict(polygon=polygon, obstacles=obstacles, obstacleOrder=["minX", "maxX", "minY", "maxY"],
                waypoints=waypoints, nodes=nodes, edges=edges, bidirectional=True,
                transitions=[dict(nodes=["daybed", "bed_step"], action="jump")],
                rugPolygon=[[p.x, p.y] for p in rug])


def floor_lightmap():
    left, right, front, back = FLOOR_BOUNDS
    x = left + (np.arange(64)[None, :] + 0.5) / 64 * (right - left)
    y = back - (np.arange(64)[:, None] + 0.5) / 64 * (back - front)
    color = np.broadcast_to([0.64, 0.55, 0.47], (64, 64, 3)).copy()
    for sx, sy, rx, ry, tint in ((-2.7, 7.8, 1.8, 3.6, [0.57, 0.68, 0.93]),
                                 (3.3, 8.4, 2.6, 3.1, [1.0, 0.70, 0.36]),
                                 (-1.5, 8.8, 1.1, 1.3, [1.0, 0.76, 0.48]),
                                 (-2.4, 3.8, 1.4, 1.4, [1.0, 0.72, 0.42]),
                                 (0.12, 19, 1.6, 3.8, [0.86, 0.65, 0.46])):
        weight = np.exp(-0.5 * (((x - sx) / rx) ** 2 + ((y - sy) / ry) ** 2))[..., None]
        color = color * (1 - weight) + np.array(tint) * weight
    return np.rint(color * 255).astype(np.uint8)


def plate_material(path, name, uv):
    image = bpy.data.images.load(str(path))
    image.name = name
    material = bpy.data.materials.new(name)
    nodes = material.node_tree.nodes
    nodes.clear()
    output = nodes.new("ShaderNodeOutputMaterial")
    texture = nodes.new("ShaderNodeTexImage")
    texture.image = image
    texture.extension = "EXTEND"
    lookup = nodes.new("ShaderNodeUVMap")
    lookup.uv_map = uv
    links = material.node_tree.links
    links.new(lookup.outputs["UV"], texture.inputs["Vector"])
    links.new(texture.outputs["Color"], output.inputs["Surface"])
    return material


def clip_polygon(vertices, distances):
    inside, outside = [], []
    for i, (point, distance) in enumerate(zip(vertices, distances)):
        previous = distances[i - 1]
        if previous * distance < 0:
            t = previous / (previous - distance)
            crossing = vertices[i - 1] + t * (point - vertices[i - 1])
            inside.append(crossing)
            outside.append(crossing)
        if distance >= 0:
            inside.append(point)
        if distance <= 0:
            outside.append(point)
    return np.array(inside), np.array(outside)


def as_triangles(polygon):
    for i in range(2, len(polygon)):
        yield polygon[[0, i - 1, i]]


def frame_triangles(triangle, size):
    w, h = size
    for axis, sign, offset in ((3, 1, 0), (3, -1, w), (4, 1, 0), (4, -1, h)):
        distances = triangle[:, axis] * sign + triangle[:, 5] * offset
        if np.all(distances >= 0):
            continue
        triangle, outside = clip_polygon(triangle, distances)
        for part in as_triangles(outside):
            yield part, False
        if len(triangle) < 3:
            return
    for part in as_triangles(triangle):
        yield part, True


def painted_surface_maps(camera, objects):
    width, height = camera.size
    matrix = np.reshape(camera.matrices()["viewProjectionMatrix"], (4, 4)).T
    depth = np.full((height, width), np.inf)
    floor = np.zeros((height, width), dtype=bool)

    def rasterize(triangle, is_floor):
        z = triangle[:, 3]
        xy = (triangle[:, :2] / z[:, None] * (0.5, -0.5) + 0.5) * (width, height)
        x0, y0 = np.maximum(0, np.floor(xy.min(axis=0)).astype(int))
        x1, y1 = np.minimum((width, height), np.ceil(xy.max(axis=0)).astype(int))
        if x1 <= x0 or y1 <= y0:
            return
        origin, second, third = xy
        basis = np.column_stack((second - origin, third - origin))
        if abs(np.linalg.det(basis)) < 1e-8:
            return
        inverse = np.linalg.inv(basis)
        dx = np.arange(x0, x1)[None, :] + 0.5 - origin[0]
        for row in range(y0, y1, 48):
            stop = min(y1, row + 48)
            dy = np.arange(row, stop)[:, None] + 0.5 - origin[1]
            b = inverse[0, 0] * dx + inverse[0, 1] * dy
            c = inverse[1, 0] * dx + inverse[1, 1] * dy
            a = 1 - b - c
            inside = (a >= 0) & (b >= 0) & (c >= 0)
            distance = np.divide(1, a / z[0] + b / z[1] + c / z[2], where=inside, out=np.full_like(a, np.inf))
            region = np.s_[row:stop, x0:x1]
            closer = (distance <= FAR) & (distance < depth[region])
            depth[region][closer] = distance[closer]
            floor[region][closer] = is_floor

    for obj in objects:
        mesh = obj.data
        mesh.calc_loop_triangles()
        positions = np.array([(*v.co, 1) for v in mesh.vertices])
        clip = positions @ np.array(obj.matrix_world).T @ matrix.T
        for face in mesh.loop_triangles:
            triangle = clip[list(face.vertices)]
            if triangle[:, 3].min() >= NEAR:
                rasterize(triangle, obj.name == "Hall_OakFloor")
            else:
                polygon, _ = clip_polygon(triangle, triangle[:, 3] - NEAR)
                for part in as_triangles(polygon):
                    rasterize(part, obj.name == "Hall_OakFloor")
    if not np.isfinite(depth).all():
        raise ValueError("Painted geometry does not cover the portrait camera")
    return depth, floor


class PaintTile:
    def __init__(self, xy, depth):
        self.xy = xy
        self.depth = depth
        edges = xy - np.roll(xy, 1, axis=0)
        axis = edges[np.argmax(np.linalg.norm(edges, axis=1))]
        axis = axis / np.linalg.norm(axis)
        rotated = xy @ np.array([[axis[0], -axis[1]], [axis[1], axis[0]]])
        points = min((xy, rotated), key=lambda p: np.prod(np.ptp(p, axis=0)))
        scale = min(2.2, 1.35 * np.sqrt(depth.max() / depth.min()), 4087 / max(np.ptp(points, axis=0)))
        self.local = (points - points.min(axis=0)) * scale + 3
        self.width, self.height = np.ceil(self.local.max(axis=0) + 3).astype(int)
        self.origin = (0, 0)
        self.page = 0

    def paint(self, atlas, plate, source_scale):
        a, b, c = self.local
        inverse = np.linalg.inv(np.column_stack((b - a, c - a)))
        homogeneous = np.column_stack((self.xy * self.depth[:, None] * source_scale, self.depth))
        dx, dy = inverse.T @ (homogeneous[1:] - homogeneous[0])
        start = homogeneous[0] + (0.5 - a[0]) * dx + (0.5 - a[1]) * dy
        x_axis = np.arange(self.width)[:, None] * dx
        x0, y0 = self.origin
        for row in range(0, self.height, 32):
            stop = min(self.height, row + 32)
            mapped = start + x_axis + np.arange(row, stop)[:, None, None] * dy
            denom = np.maximum(mapped[:, :, 2], 0.00001)
            atlas[y0 + row:y0 + stop, x0:x0 + self.width] = sample_rgb(
                plate, mapped[:, :, 0] / denom - 0.5, mapped[:, :, 1] / denom - 0.5)


def correction_tile(triangle):
    z = triangle[:, 5]
    xy = triangle[:, 3:5] / z[:, None]
    edges = xy - np.roll(xy, 1, axis=0)
    area = abs(np.linalg.det(np.array([edges[0], edges[1]])))
    ratio = np.sqrt(z / np.roll(z, 1))
    error = np.linalg.norm(edges, axis=1) * np.abs((ratio - 1) / (ratio + 1))
    if area < 0.05 or max(error) < 0.30:
        return None
    return PaintTile(xy, z)


def pack_tiles(tiles):
    pages = []
    shelves = []
    for tile in sorted(tiles, key=lambda t: (-t.height, -t.width)):
        for shelf in shelves:
            if tile.width + shelf[2] <= 4096 and tile.height <= shelf[3]:
                break
        else:
            if not pages or pages[-1][1] + tile.height > 4096:
                pages.append([0, 0])
            shelf = [len(pages) - 1, pages[-1][1], 0, tile.height]
            shelves.append(shelf)
            pages[-1][1] += tile.height
        tile.page, y, x, _ = shelf
        tile.origin = (x, y)
        shelf[2] += tile.width
        pages[tile.page][0] = max(pages[tile.page][0], shelf[2])
    return pages


def export_paint(scene, camera, surfaces, plate, hits, assets):
    visible = np.bincount(hits.ravel(), minlength=len(surfaces.triangles))
    faces = [[] for _ in surfaces.objects]
    tiles = []
    screen = surfaces.screen.copy()
    screen[:, :2] *= screen[:, 2:3]
    vertices = np.column_stack((np.array(surfaces.points), screen))
    for i, indices in enumerate(surfaces.triangles):
        triangle = vertices[list(indices)]
        pieces = frame_triangles(triangle, camera.size) if visible[i] else ((triangle, False),)
        for piece, in_frame in pieces:
            tile = correction_tile(piece) if in_frame else None
            if tile:
                tiles.append(tile)
            faces[surfaces.owners[i]].append((piece, tile))
    path = assets / "HallPlate.png"
    write_png(path, plate)
    materials = [plate_material(path, "HallPlate", "CameraPlate")]
    source_scale = 3 if camera.native_portrait else 1
    if source_scale > 1:
        width, height = camera.size
        roi = oiio.ROI(0, width * source_scale, 0, height * source_scale, 0, 1, 0, 3)
        plate = oiio.ImageBufAlgo.resize(oiio.ImageBuf(plate), "lanczos3", roi=roi).get_pixels(oiio.UINT8)
    pages = pack_tiles(tiles)
    for i, (width, height) in enumerate(pages):
        pixels = np.zeros((height, width, 3), dtype=np.uint8)
        for tile in tiles:
            if tile.page == i:
                tile.paint(pixels, plate, source_scale)
        name = f"HallPaint{i + 1}"
        path = assets / f"{name}.png"
        write_png(path, pixels)
        materials.append(plate_material(path, name, "PaintBake"))
    for obj, records in zip(surfaces.objects, faces):
        original = obj.data
        mesh = bpy.data.meshes.new(obj.name + "Projected")
        builder = Mesh(obj.name)
        assignments = []
        for piece, tile in records:
            before = len(builder.faces)
            builder.face(piece[:, :3])
            if len(builder.faces) > before:
                assignments.append(tile)
        mesh.from_pydata(builder.verts, [], builder.faces)
        mesh.update()
        obj.data = mesh
        bpy.data.meshes.remove(original)
        for material in materials:
            mesh.materials.append(material)
        mesh.uv_layers.new(name="CameraPlate")
        mesh.uv_layers.new(name="PaintBake")
        source = mesh.uv_layers["CameraPlate"]
        baked = mesh.uv_layers["PaintBake"]
        projected = [world_to_camera_view(scene, camera.obj, obj.matrix_world @ v.co).xy for v in mesh.vertices]
        for polygon, tile in zip(mesh.polygons, assignments):
            for corner, loop in enumerate(polygon.loop_indices):
                uv = projected[mesh.loops[loop].vertex_index]
                source.uv[loop].vector = uv
                if tile:
                    x, y = (tile.local[corner] + tile.origin) / pages[tile.page]
                    uv = (x, 1 - y)
                baked.uv[loop].vector = uv
            polygon.material_index = tile.page + 1 if tile else 0
    print(f"Exporting {sum(len(obj.data.polygons) for obj in surfaces.objects)} triangles with {len(pages)} painted atlases", flush=True)


def build(args, out):
    size = PORTRAIT if args.orientation == "portrait" else LANDSCAPE
    source = read_plate(args.clean_plate, (LANDSCAPE, PORTRAIT) if size == PORTRAIT else (LANDSCAPE,))
    source_size = source.shape[1::-1]
    plate = frame_plate(source, size)
    reference = frame_plate(read_plate(args.ref_plate, (source_size,)), size) if args.ref_plate else plate
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.view_settings.view_transform = "Standard"
    camera = Camera(scene, size, source_size == PORTRAIT)
    builds, rug, passage = architecture(camera)
    builds.extend([*buffet_and_painting(camera), *dining(camera), daybed(camera), evergreen(camera)])
    objects = [mesh.build(scene) for mesh in builds]
    bpy.context.view_layer.update()
    surfaces = Surfaces(objects, scene, camera)
    print(f"Built {len(objects)} meshes with {len(surfaces.triangles)} triangles", flush=True)
    nav = navigation(camera, builds, surfaces, rug, passage)
    depth, hits = surfaces.passes(camera)
    write_png(out / "winter_hall_wireframe_overlay.png", surfaces.overlay(reference, depth))
    write_png(out / "winter_hall_lightmap.png", floor_lightmap())
    metadata = dict(**camera.matrices(), floorBounds=list(FLOOR_BOUNDS), walkableNavMesh=nav,
                    lightmapOrigin="bottom left at minX,minY; PNG row zero at maxY", lightmapColorSpace="sRGB")
    (out / "winter_hall_scene.json").write_text(json.dumps(metadata, indent=2, allow_nan=False) + "\n", encoding="utf-8")
    with tempfile.TemporaryDirectory(dir=out) as assets:
        export_paint(scene, camera, surfaces, plate, hits, Path(assets))
        if camera.native_portrait:
            depth, floor_mask = painted_surface_maps(camera, objects)
        else:
            floor = objects.index(bpy.data.objects["Hall_OakFloor"])
            floor_mask = surfaces.owners[hits] == floor
        write_png(out / "winter_hall_depth16.png", np.rint((depth - NEAR) / (FAR - NEAR) * 65535).astype(np.uint16))
        write_png(out / "winter_hall_floor_mask.png", floor_mask.astype(np.uint8) * 255)
        result = bpy.ops.export_scene.gltf(filepath=str(out / "winter_hall_3d.glb"), export_format="GLB",
                                           export_cameras=True, export_yup=True, export_animations=False,
                                           export_image_format="AUTO", export_normals=False)
        if result != {"FINISHED"}:
            raise RuntimeError(f"glTF export failed: {result}")


def main():
    parser = argparse.ArgumentParser(description="Build the camera-matched painted winter hall in Blender 5.3")
    parser.add_argument("--clean-plate", type=Path, required=True, help="2048 × 1536 landscape or 1536 × 2048 native portrait clean plate")
    parser.add_argument("--ref-plate", type=Path, help="Alignment reference matching the clean plate dimensions")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--orientation", choices=["landscape", "portrait"], default="landscape",
                        help="Use the native camera for matching plates, or center-crop a landscape plate for portrait")
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])
    destination = args.out.resolve()
    destination.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination) as temporary:
        staging = Path(temporary)
        build(args, staging)
        for path in sorted(staging.iterdir()):
            path.replace(destination / path.name)


if __name__ == "__main__":
    main()
