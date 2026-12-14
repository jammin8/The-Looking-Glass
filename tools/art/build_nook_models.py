import argparse
import math
import random
import sys
from pathlib import Path

import bpy
from mathutils import Matrix, Vector

pi = math.pi
sin = math.sin
cos = math.cos
rng = random.Random(907)
styles = ("stone-hearth", "botanical-conservatory", "sunlit-cottage")


def material(name, color, grain=0, metal=0, glow=0, velvet=False):
    m = bpy.data.materials.new(name)
    if not m.node_tree:
        m.use_nodes = True
    nodes = m.node_tree.nodes
    link = m.node_tree.links.new
    shader = nodes.get("Principled BSDF")
    rgb = tuple((v / 255) ** 2.2 for v in bytes.fromhex(color))
    m.diffuse_color = (*rgb, 1)
    shader.inputs["Base Color"].default_value = m.diffuse_color
    shader.inputs["Metallic"].default_value = metal
    shader.inputs["Roughness"].default_value = 0.34 if metal else 0.68
    if velvet:
        shader.inputs["Sheen Weight"].default_value = 0.28
        shader.inputs["Sheen Tint"].default_value = (*rgb, 1)
    if glow:
        shader.inputs["Emission Color"].default_value = (*rgb, 1)
        shader.inputs["Emission Strength"].default_value = glow
    if grain:
        noise = nodes.new("ShaderNodeTexNoise")
        noise.inputs["Scale"].default_value = grain
        noise.inputs["Detail"].default_value = 5
        coords = nodes.new("ShaderNodeTexCoord")
        link(coords.outputs["Object"], noise.inputs["Vector"])
        ramp = nodes.new("ShaderNodeValToRGB")
        for e, k, v in zip(ramp.color_ramp.elements, (0.23, 0.76), (0.45, 1.26)):
            e.position = k
            e.color = (*[x * v for x in rgb], 1)
        link(noise.outputs["Fac"], ramp.inputs[0])
        link(ramp.outputs[0], shader.inputs["Base Color"])
        bump = nodes.new("ShaderNodeBump")
        bump.inputs["Strength"].default_value = 0.34
        bump.inputs["Distance"].default_value = min(0.025, 0.15 / grain)
        link(noise.outputs[0], bump.inputs["Height"])
        link(bump.outputs[0], shader.inputs["Normal"])
    return m


def group(name):
    global collection
    collection = bpy.data.collections.new(name)
    scene.collection.children.link(collection)


def put(data, name, pos=(0, 0, 0)):
    obj = bpy.data.objects.new(name, data)
    collection.objects.link(obj)
    obj.location = pos
    return obj


def mesh(name, verts, faces, mat, pos=(0, 0, 0), smooth=False):
    data = bpy.data.meshes.new(name)
    data.from_pydata(verts, [], faces)
    data.materials.append(mat)
    data.update()
    if smooth:
        for poly in data.polygons:
            poly.use_smooth = True
    return put(data, name, pos)


def box(name, pos, size, mat, bevel=0, angle=0):
    x, y, z = (n / 2 for n in size)
    vs = [
        (i * x, j * y, k * z)
        for k in (-1, 1)
        for i, j in ((-1, -1), (1, -1), (1, 1), (-1, 1))
    ]
    faces = [(3, 2, 1, 0), (4, 5, 6, 7)] + [
        (i, (i + 1) % 4, (i + 1) % 4 + 4, i + 4) for i in range(4)
    ]
    o = mesh(name, vs, faces, mat, pos)
    o.rotation_euler.z = angle
    if bevel:
        mod = o.modifiers.new("Rounded edges", "BEVEL")
        mod.width = min(bevel, min(size) * 0.49)
        mod.segments = 4 if bevel > 0.025 else 2
        mod.harden_normals = True
    return o


def lathe(name, pos, rings, mat, n=20, ratio=1):
    verts = [
        (r * cos(i * 2 * pi / n), ratio * r * sin(i * 2 * pi / n), z)
        for r, z in rings
        for i in range(n)
    ]
    faces = [
        (j * n + i, j * n + (i + 1) % n, (j + 1) * n + (i + 1) % n, (j + 1) * n + i)
        for j in range(len(rings) - 1)
        for i in range(n)
    ]
    faces += [tuple(reversed(range(n))), tuple(range(len(verts) - n, len(verts)))]
    return mesh(name, verts, faces, mat, pos, True)


def oval(name, pos, radii, mat, n=14):
    x, y, z = radii
    return lathe(
        name,
        pos,
        [(x * cos(t * pi / 10), z * sin(t * pi / 10)) for t in range(-5, 6)],
        mat,
        n,
        y / x,
    )


def line(name, pts, r, mat, loop=False):
    curve = bpy.data.curves.new(name, "CURVE")
    curve.dimensions = "3D"
    curve.bevel_depth = r
    curve.bevel_resolution = 2
    curve.use_fill_caps = True
    spline = curve.splines.new("POLY")
    spline.points.add(len(pts) - 1)
    for pt, v in zip(spline.points, pts):
        pt.co = (*v, 1)
    spline.use_cyclic_u = loop
    curve.materials.append(mat)
    return put(curve, name)


def light(name, pos, power, color, size, target=None):
    data = bpy.data.lights.new(name, "AREA" if target else "POINT")
    data.energy = power
    data.color = color
    o = put(data, name, pos)
    if target:
        data.size = size
        o.rotation_euler = (
            (Vector(target) - Vector(pos)).to_track_quat("-Z", "Y").to_euler()
        )
    else:
        data.shadow_soft_size = size


def shell():
    group("Architecture")
    for i in range(17):
        for j in range(6):
            x = -2.95 + j * 1.04 + (i % 2) * 0.52
            y = -4.24 + i * 0.385
            box(
                "Oak boards" if cottage else "Flagstones",
                (x, y, -0.06),
                (1.038, 0.383, 0.119),
                rng.choice(oaks if cottage else stones),
                0.004,
            )
    for side in (-1, 1):
        box("Side wall", (side * 2.38, -1, 1.72), (0.16, 6.6, 3.44), wall)
    box("Ceiling", (0, -1, 3.46), (4.85, 6.6, 0.12), wall)
    for y in (-2.9, -1.6, -0.3, 1.0, 2.0):
        box("Hand hewn beam", (0, y, 3.22), (4.8, 0.17, 0.26), wood, 0.024)
        if botanical:
            for s in (-1, 1):
                line(
                    "Vault rib",
                    [
                        (s * 2.32 * cos(a * pi / 48), y, 1.30 + 1.94 * sin(a * pi / 48))
                        for a in range(25)
                    ],
                    0.105,
                    stone,
                )
    x = window
    z = 0.78 if cottage else 0.66
    radius = 0.83 if cottage else 0.74
    top = 2.68 if cottage else 3.08
    for a, b in ((-2.48, x - radius), (x + radius, 2.48)):
        box("Window return", ((a + b) / 2, 2.14, 1.72), (b - a, 0.24, 3.44), wall)
    box("Dado", (x, 2.14, z / 2), (2 * radius, 0.24, z), wall)
    box("Lintel", (x, 2.14, (3.5 + top) / 2), (2 * radius, 0.24, 3.5 - top), wall)
    group("Window")
    box("Deep sill", (x, 1.95, z), (2 * radius + 0.24, 0.55, 0.105), trim, 0.018)
    for i in range(4):
        xx = x - radius + 2 * radius * i / 3
        box("Mullion", (xx, 2, (z + top) / 2), (0.06, 0.14, top - z), trim, 0.009)
    for i in range(1, 4):
        box(
            "Crossbar",
            (x, 1.98, z + (top - z) * i / 4),
            (radius * 2, 0.09, 0.038),
            trim,
            0.006,
        )
    if cottage:
        for i in range(2):
            xx = x + radius * (1 + i * 0.58)
            box(
                "Open casement",
                (xx, 1.91 - i * 0.7, 1.72),
                (0.045, 0.07, 1.88),
                wood,
                0.01,
            )
        for zz in (0.8, 1.32, 1.82, 2.22, 2.65):
            line(
                "Hinged rail",
                [(x + radius, 1.91, zz), (x + radius * 1.58, 1.21, zz)],
                0.023,
                wood,
            )
    else:
        for side in (-1, 1):
            arch = [
                (
                    x + side * radius * cos(t * pi / 48),
                    1.98,
                    top - 0.94 + 0.94 * sin(t * pi / 48),
                )
                for t in range(25)
            ]
            line("Carved archivolt", arch, 0.097, stone)
            mesh(
                "Spandrel",
                arch + [(x + side * radius, 1.98, top)],
                [tuple(range(26))],
                wall,
            )
        for slope in (-1, 1):
            for i in range(-9, 18):
                start = i * 0.24
                low, high = (
                    max(0, -start / 1.6),
                    min(2 * radius, (top - z - start) / 1.6),
                )
                if high > low:
                    line(
                        "Leaded diamond",
                        [
                            (x + slope * (t - radius), 2.04, z + start + 1.6 * t)
                            for t in (low, high)
                        ],
                        0.006,
                        iron,
                    )
    group("Garden")
    box("Distant sky", (x, 5.3, 2.5), (12, 0.1, 8), sky)
    for i in range(23):
        xx = x + rng.uniform(-2.8, 2.8)
        yy = rng.uniform(3.4, 4.9)
        h = rng.uniform(0.9, 2.55)
        line("Garden tree", [(xx, yy, 0), (xx + 0.08, yy, h)], 0.035, wood)
        for j in range(4):
            oval(
                "Canopy",
                (xx + rng.uniform(-0.32, 0.32), yy, h + rng.uniform(-0.25, 0.25)),
                (0.36, 0.29, 0.37),
                rng.choice(greens),
            )
    group("Daylight")
    light(
        "Window sky",
        (x, 1.86, 2.15),
        410 if cottage else 245,
        (1, 0.87, 0.68) if cottage else (0.59, 0.76, 1),
        1.45,
        (chair, 0, 0.45),
    )
    light(
        "Bounce",
        (-0.65, -2.7, 2.1),
        110 if cottage else 57,
        (1, 0.79, 0.62),
        2.7,
        (0, 0, 0.7),
    )


def tufted_back(x):
    vertices = []
    faces = []
    buttons = [
        (x + (j - 2 + 0.5 * (i % 2)) * 0.211, 0.74 + i * 0.195)
        for i in range(4)
        for j in range(5 - i % 2)
    ]
    for i in range(73):
        v = i / 72
        for j in range(97):
            u = j / 96
            xx = x + (u - 0.5) * (1.12 + 0.15 * v)
            crest = (0.054 if botanical else 0.118) * sin(pi * u) ** 2
            zz = 0.46 + v * (0.966 + crest)
            puff = max(0, sin(pi * u) * sin(pi * v)) ** 0.34
            dent = min((xx - a) ** 2 + (zz - b) ** 2 for a, b in buttons)
            depression = 0.048 * math.exp(-dent * 290)
            y = 0.239 + 0.12 * (zz - 0.87) - puff * (0.109 - depression)
            vertices.append((xx, y, zz))
            k = i * 97 + j
            if i and j:
                faces.append((k - 98, k - 97, k, k - 1))
    panel = mesh("Tufted backrest", vertices, faces, fabric, smooth=True)
    mod = panel.modifiers.new("Batting", "SOLIDIFY")
    mod.thickness = 0.09
    line("Scalloped piping", vertices[-97:], 0.009, welt)
    for xx, zz in buttons:
        point = min(vertices, key=lambda pt: (pt[0] - xx) ** 2 + (pt[2] - zz) ** 2)
        oval("Covered button", (xx, point[1] - 0.009, zz), (0.018, 0.015, 0.018), welt)


def seat():
    group("Upholstery")
    x = chair
    box("Sofa frame", (x, 0, 0.245), (1.46, 1.01, 0.23), fabric, 0.095)
    box("Box cushion", (x, -0.105, 0.422), (1.19, 0.93, 0.217), fabric, 0.106)
    back = box("Padded back", (x, 0.389, 0.87), (1.30, 0.36, 1.18), fabric, 0.175)
    back.rotation_euler.x = -0.12
    if not cottage:
        tufted_back(x)
    for side in (-1, 1):
        ax = x + side * 0.66
        box("Rounded arm", (ax, -0.025, 0.529), (0.25, 1.08, 0.54), fabric, 0.118)
        roll = lathe(
            "Scroll arm",
            (ax, -0.59, 0.775),
            [(0.125, 0), (0.152, 0.046), (0.137, 0.25), (0.126, 0.58), (0.148, 1)],
            fabric,
            32,
        )
        roll.rotation_euler.x = -pi / 2
        wing = box(
            "Wing",
            (ax, 0.26, 1.035),
            (0.195, 0.415, 0.827 if botanical else 0.99),
            fabric,
            0.093,
        )
        if cottage:
            wing.scale.z = 0.35
            wing.location.z = 0.79
        wing.rotation_euler.y = side * (0.17 if not botanical else 0.10)
        wing.rotation_euler.x = -0.19
        line(
            "Arm piping",
            [
                (
                    ax + 0.119 * cos(i * pi / 24),
                    -0.594,
                    0.775 + 0.119 * sin(i * pi / 24),
                )
                for i in range(48)
            ],
            0.006,
            gold,
            True,
        )
        for i in range(16):
            a = i * pi / 8
            oval(
                "Tack",
                (ax + 0.098 * cos(a), -0.595, 0.775 + 0.098 * sin(a)),
                (0.008, 0.006, 0.008),
                gold,
                8,
            )
        for y in (-0.408, 0.399):
            lathe(
                "Turned foot",
                (ax, y, 0),
                [
                    (0.052, 0),
                    (0.059, 0.022),
                    (0.043, 0.049),
                    (0.073, 0.10),
                    (0.065, 0.17),
                ],
                wood,
            )
    for z in (0.389, 0.455):
        line(
            "Welt",
            [
                (
                    x + 0.589 * (1 if cos(t) >= 0 else -1) * abs(cos(t)) ** 0.21,
                    -0.104 + 0.462 * (1 if sin(t) >= 0 else -1) * abs(sin(t)) ** 0.21,
                    z,
                )
                for t in [i * pi / 48 for i in range(96)]
            ],
            0.005,
            welt,
            True,
        )
    if botanical:
        verts = []
        faces = []
        for i in range(41):
            t = i / 40
            y = 0.57 - 0.66 * t
            z = 1.491 + 0.013 * sin(t * 5)
            if t > 0.74:
                y = 0.082 - (t - 0.74) * 0.18
                z = 1.484 - (t - 0.74) * 2.1
            for j in range(17):
                verts.append(
                    (
                        x + 0.225 + j * 0.021,
                        y + 0.012 * sin(j * 1.4),
                        z + 0.014 * cos(j * 1.4),
                    )
                )
                k = i * 17 + j
                if i and j:
                    faces.append((k - 18, k - 17, k, k - 1))
        throw = mesh("Draped wool throw", verts, faces, rust, smooth=True)
        throw.modifiers.new("Hem thickness", "SOLIDIFY").thickness = 0.006
        for row in (34, 36, 37):
            line(
                "Woven stripe",
                [
                    (xx, yy - 0.005, zz)
                    for xx, yy, zz in verts[row * 17 : (row + 1) * 17]
                ],
                0.005,
                linen,
            )
        for xx, yy, zz in verts[-17:]:
            line("Fringe", [(xx, yy, zz), (xx - 0.008, yy, zz - 0.044)], 0.004, rust)
    group("Rug")
    lathe("Woven ground", (0, -0.63, 0.001), [(1.96, 0), (1.96, 0.016)], rug, 96, 0.70)
    for i in range(19):
        radius = 1.92 - i * 0.042 if i < 9 else 1.44 - (i - 9) * 0.118
        line(
            "Braided border",
            [
                (
                    radius * cos(k * pi / 64),
                    -0.63 + radius * 0.70 * sin(k * pi / 64),
                    0.018,
                )
                for k in range(128)
            ],
            0.008,
            [rust, linen, welt][i % 3],
            True,
        )
    for j in range(36):
        a = j * pi / 18
        line(
            "Woven lozenge",
            [
                (r * cos(t), -0.63 + r * 0.70 * sin(t), 0.02)
                for r, t in [(1.18, a), (1.36, a - 0.073), (1.55, a), (1.36, a + 0.073)]
            ],
            0.007,
            linen,
            True,
        )


def foliage(x, y, z, h, flowers=False):
    lathe(
        "Flowerpot",
        (x, y, z),
        [(0.088, 0), (0.148, 0.22), (0.155, 0.25), (0.13, 0.25), (0.127, 0.22)],
        clay,
    )
    for i in range(13):
        a = i * 2.4
        d = rng.uniform(0.09, 0.275)
        tip = Vector(
            (x + d * cos(a), y + d * sin(a), z + 0.23 + h * rng.uniform(0.42, 1))
        )
        base = Vector((x, y, z + 0.23))
        line("Stem", [base, tip], 0.004, greens[0])
        for j in range(3):
            pt = base.lerp(tip, 0.45 + 0.22 * j)
            b = a + j * 2.7
            direction = Vector((cos(b), sin(b), 0.38))
            leaf = oval(
                "Leaf",
                pt + direction * 0.063,
                (0.086, 0.032, 0.009),
                rng.choice(greens),
                8,
            )
            leaf.rotation_euler = direction.to_track_quat("X", "Z").to_euler()
        if flowers:
            for k in range(5):
                petal = oval(
                    "Petal",
                    tip + Vector((0.028 * cos(k * 1.257), 0.028 * sin(k * 1.257), 0)),
                    (0.03, 0.018, 0.014),
                    blossom,
                    8,
                )
                petal.rotation_euler.z = k * 1.257
            oval("Pollen", tip, (0.018, 0.018, 0.019), gold, 8)


def shelves(x, y, width):
    group("Apothecary" if botanical else "Library")
    box("Bookcase back", (x, y + 0.19, 1.32), (width, 0.055, 2.64), wood)
    for side in (-1, 1):
        box("Stile", (x + side * width / 2, y, 1.32), (0.055, 0.45, 2.64), wood, 0.01)
    for row in range(7):
        z = 0.10 + 0.403 * row
        box("Shelf", (x, y, z), (width + 0.08, 0.49, 0.053), wood, 0.009)
        if row == 6:
            break
        count = int((width - 0.08) / (0.16 if botanical else 0.071))
        for i in range(count):
            xx = x - width / 2 + 0.05 + (i + 0.5) * (width - 0.1) / count
            h = rng.uniform(0.21, 0.335)
            if botanical:
                lathe(
                    "Tincture",
                    (xx, y - 0.06, z + 0.027),
                    [
                        (0.053, 0),
                        (0.06, 0.04),
                        (0.06, h * 0.72),
                        (0.035, h * 0.86),
                        (0.032, h),
                    ],
                    rng.choice([gold, greens[0], clay]),
                )
                lathe(
                    "Cork",
                    (xx, y - 0.06, z + 0.027 + h),
                    [(0.03, 0), (0.034, 0.025)],
                    linen,
                )
            else:
                box(
                    "Binding",
                    (xx, y, z + 0.027 + h / 2),
                    (0.065, 0.341, h),
                    rng.choice(books),
                    0.007,
                )
                for level in (0.18, 0.78):
                    box(
                        "Gilt tooling",
                        (xx, y - 0.171, z + 0.027 + h * level),
                        (0.052, 0.004, 0.006),
                        gold,
                    )


def hearth():
    group("Carved limestone")
    x = -1.39
    y = 0.57
    box("Hearthstone", (x, y, 0.067), (1.67, 1.04, 0.132), stone, 0.027)
    box("Fireback", (x, y + 0.38, 0.75), (1.38, 0.08, 1.38), iron)
    for side in (-1, 1):
        for i in range(6):
            box(
                "Jamb block",
                (x + side * 0.623, y, 0.218 + i * 0.177),
                (0.298, 0.71, 0.176),
                rng.choice(stones),
                0.009,
            )
        lathe(
            "Mantel column",
            (x + 0.63 * side, y - 0.36, 0.127),
            [
                (0.101, 0),
                (0.12, 0.086),
                (0.084, 0.146),
                (0.074, 0.84),
                (0.107, 0.92),
                (0.11, 1.04),
            ],
            stone,
        )
    for i in range(13):
        a = (i + 0.5) * pi / 13
        b = box(
            "Voussoir",
            (x + 0.55 * cos(a), y, 0.94 + 0.375 * sin(a)),
            (0.17, 0.687, 0.116),
            rng.choice(stones),
            0.009,
        )
        b.rotation_euler.y = -a
    for z, w, d, h in [
        (1.425, 1.57, 0.75, 0.245),
        (1.575, 1.71, 0.83, 0.08),
        (1.63, 1.76, 0.865, 0.058),
    ]:
        box("Carved shelf", (x, y, z), (w, d, h), stone, 0.015)
    for i in range(11):
        oval(
            "Rosette",
            (x - 0.65 + i * 0.13, y - 0.38, 1.432),
            (0.051, 0.03, 0.051),
            stone,
        )
    for i in range(11):
        for j in range(7):
            a = j * 2 * pi / 7
            petal = oval(
                "Carved petal",
                (
                    x - 0.65 + i * 0.13 + 0.033 * cos(a),
                    y - 0.402,
                    1.432 + 0.033 * sin(a),
                ),
                (0.029, 0.014, 0.012),
                stone,
                8,
            )
            petal.rotation_euler.y = -a
    box("Chimney breast", (x, y + 0.20, 2.52), (1.41, 0.427, 1.73), wall, 0.03)
    for side in (-1, 1):
        box(
            "Hood return",
            (x + 0.579 * side, y, 1.231),
            (0.36, 0.64, 0.204),
            stone,
            0.01,
        )
    group("Fire")
    for i in range(6):
        line(
            "Iron grate",
            [
                (x - 0.37 + i * 0.148, y - 0.25, 0.34),
                (x - 0.37 + i * 0.148, y - 0.15, 0.19),
                (x - 0.37 + i * 0.148, y + 0.20, 0.19),
            ],
            0.017,
            iron,
        )
    for i in range(4):
        line(
            "Charred oak",
            [
                (x - 0.385, y - 0.14 + 0.047 * i, 0.23 + 0.045 * i),
                (x + 0.385, y + 0.14 - 0.049 * i, 0.23 + 0.044 * i),
            ],
            0.05,
            wood,
        )
    for i in range(14):
        height = rng.uniform(0.12, 0.41)
        flame = lathe(
            "Flame",
            (x + rng.uniform(-0.32, 0.32), y + rng.uniform(-0.12, 0.10), 0.32),
            [(0.038, 0), (0.057, 0.09), (0.013, height * 0.87), (0.001, height)],
            fire,
        )
        flame.rotation_euler.y = rng.uniform(-0.35, 0.35)
        for pt in flame.data.vertices:
            pt.co.x += 0.028 * sin(17 * pt.co.z + i) * pt.co.z / height
            pt.co.y *= 0.7
    light("Embers", (x, y - 0.15, 0.62), 82, (1, 0.26, 0.035), 0.23)
    for offset in (-0.49, 0.41):
        lathe(
            "Candlestick",
            (x + offset, y, 1.66),
            [(0.095, 0), (0.048, 0.04), (0.021, 0.235), (0.056, 0.29)],
            gold,
        )
        lathe("Candle", (x + offset, y, 1.95), [(0.033, 0), (0.031, 0.175)], linen)
        oval("Wick", (x + offset, y, 2.15), (0.012, 0.012, 0.031), fire)
        light("Candlelight", (x + offset, y, 2.17), 5, (1, 0.55, 0.18), 0.05)


def furnish():
    if cottage:
        group("Window garden")
        for i in range(4):
            foliage(window - 0.52 + i * 0.37, 1.80, 0.834, 0.41, True)
        group("Oak trim")
        for z in (0.11, 0.61):
            box("Dado rail", (0, 1.99, z), (4.64, 0.10, 0.075), wood, 0.01)
    elif botanical:
        shelves(-1.51, 1.68, 1.18)
        group("Potting bench")
        box("Work surface", (-1.53, 0.12, 0.84), (1.39, 0.74, 0.085), wood, 0.02)
        for xx in (-2.10, -0.95):
            for yy in (-0.11, 0.38):
                lathe(
                    "Bench foot",
                    (xx, yy, 0),
                    [
                        (0.052, 0),
                        (0.078, 0.12),
                        (0.044, 0.24),
                        (0.06, 0.71),
                        (0.086, 0.80),
                    ],
                    wood,
                )
        for i in range(3):
            foliage(-2 + i * 0.48, 0.15, 0.883, 0.53, i == 1)
        for i in range(3):
            foliage(window - 0.42 + i * 0.423, 1.79, 0.713, 0.46)
        for i in range(5):
            foliage(-2.05 + i * 0.91, 1.37, 0.01, 0.63)
        group("Hanging lantern")
        line("Chain", [(1.54, 0.31, 3.35), (1.54, 0.31, 2.12)], 0.012, iron)
        for z in (1.76, 2.12):
            lathe(
                "Brass cap",
                (1.54, 0.31, z),
                [(0.161, 0), (0.15, 0.053), (0.068, 0.09)],
                gold,
                8,
            )
        for i in range(8):
            x, y = 1.54 + 0.14 * cos(i * pi / 4), 0.31 + 0.14 * sin(i * pi / 4)
            line("Lantern bar", [(x, y, 1.78), (x, y, 2.12)], 0.008, gold)
        oval("Lantern flame", (1.54, 0.31, 1.97), (0.052, 0.052, 0.117), fire)
        light("Lantern", (1.54, 0.31, 1.97), 29, (1, 0.52, 0.17), 0.16)
    else:
        hearth()
        shelves(-0.42, 1.70, 1.76)
        group("Mantel garden")
        foliage(-1.41, 0.52, 1.66, 0.36)


def vine(start, length):
    x, y, z = start
    nodes = [
        (x + 0.044 * sin(i * 0.63), y + 0.031 * cos(i * 0.52), z - i * 0.052)
        for i in range(length)
    ]
    line("Ivy runner", nodes, 0.005, greens[0])
    for i, (x, y, z) in enumerate(nodes):
        dx = (1 if i % 2 else -1) * rng.uniform(0.038, 0.075)
        dy = rng.uniform(-0.045, 0.045)
        leaf = mesh(
            "Ivy leaf",
            [
                (0, 0, 0),
                (dx * 0.4, 0, 0.02),
                (dx, dy, -0.016),
                (dx * 0.87, dy, -0.028),
                (1.18 * dx, dy, -0.077),
                (0.28 * dx, dy, -0.044),
                (-0.14 * dx, 0, -0.046),
                (dx * 0.53, dy - 0.018, -0.021),
            ],
            [(j, (j + 1) % 7, 7) for j in range(7)],
            rng.choice(greens),
            (x, y, z),
            True,
        )
        leaf.rotation_euler.y = rng.uniform(-0.48, 0.48)


def detail():
    group("Joinery")
    for side in (-1, 1):
        for z in (0.11, 2.97, 3.08):
            box(
                "Wall moulding",
                (side * 2.267, -1, z),
                (0.109, 6.02, 0.111),
                wood,
                0.017,
            )
        if botanical:
            for y in (-2.9, -1.6, -0.3, 1.0, 2.0):
                lathe(
                    "Vault pier",
                    (side * 2.244, y, 0),
                    [
                        (0.159, 0),
                        (0.167, 0.158),
                        (0.104, 0.226),
                        (0.095, 1.14),
                        (0.166, 1.26),
                        (0.172, 1.35),
                    ],
                    stone,
                )
                for k in range(4):
                    vine(
                        (side * (2.073 - k * 0.125), y - 0.121, 1.92 + 0.149 * k),
                        rng.randint(7, 19),
                    )
    if botanical:
        group("Conservatory glasshouse")
        glass = material("Terrarium glass", "b8d3c7")
        bsdf = glass.node_tree.nodes.get("Principled BSDF")
        bsdf.inputs["Transmission Weight"].default_value = 0.96
        bsdf.inputs["Roughness"].default_value = 0.04
        x, y = -1.53, 0.15
        for s in (-1, 1):
            box("Glazing", (x + 0.232 * s, y, 1.345), (0.003, 0.48, 0.905), glass)
            box("Glazing", (x, y + 0.24 * s, 1.345), (0.468, 0.003, 0.905), glass)
            for t in (-1, 1):
                line(
                    "Terrarium frame",
                    [
                        (x + 0.232 * s, y + 0.24 * t, 0.883),
                        (x + 0.232 * s, y + 0.24 * t, 1.79),
                        (x, y + 0.24 * t, 2.00),
                    ],
                    0.009,
                    gold,
                )
            line(
                "Brass lintel",
                [(x + 0.232 * s, y - 0.24, 1.79), (x + 0.232 * s, y + 0.24, 1.79)],
                0.009,
                gold,
            )
            roof = box(
                "Glass ridge", (x + 0.116 * s, y, 1.895), (0.312, 0.48, 0.004), glass
            )
            roof.rotation_euler.y = s * 0.735
        line("Ridge", [(x, y - 0.24, 2), (x, y + 0.24, 2)], 0.011, gold)
        for x in (-1.94, -1.78, -1.27, -0.96):
            vine((x, 1.409, 2.55), rng.randint(8, 25))
        for i in range(9):
            x = window - 0.69 + i * 0.171
            vine(
                (
                    x,
                    1.81,
                    2.23 + 0.81 * math.sqrt(max(0, 1 - ((x - window) / 0.74) ** 2)),
                ),
                rng.randint(4, 12),
            )
    elif cottage:
        group("Cottage embroidery")
        for row in range(4):
            for col in range(6):
                x = 0.47 + col * 0.197 - 0.486
                z = 0.656 + 0.184 * row
                y = 0.203 + 0.121 * (z - 0.87)
                for i in range(5):
                    a = i * pi * 0.4
                    oval(
                        "Stitched petal",
                        (x + 0.018 * cos(a), y, z + 0.018 * sin(a)),
                        (0.012, 0.005, 0.011),
                        linen,
                        8,
                    )
                oval("Stitched bud", (x, y - 0.003, z), (0.01, 0.005, 0.011), rust, 8)
        group("Cottage table")
        x, y = -1.31, 0.55
        lathe(
            "Tripod table",
            (x, y, 0.013),
            [
                (0.28, 0),
                (0.27, 0.034),
                (0.10, 0.088),
                (0.052, 0.21),
                (0.082, 0.45),
                (0.067, 0.57),
                (0.22, 0.663),
                (0.416, 0.665),
                (0.43, 0.722),
            ],
            wood,
            48,
        )
        for i in range(3):
            box(
                "Field journal",
                (x - 0.11, y, 0.755 + i * 0.043),
                (0.32, 0.23, 0.042),
                books[i],
                0.006,
                i * 0.13,
            )
        foliage(x + 0.16, y + 0.114, 0.735, 0.29, True)
        group("Botanical print")
        box("Frame", (0.82, 1.93, 2.02), (0.72, 0.077, 0.91), wood, 0.018)
        box("Paper", (0.82, 1.881, 2.02), (0.61, 0.027, 0.79), linen)
        line(
            "Stem",
            [(0.75, 1.86, 1.73), (0.84, 1.86, 2.01), (0.87, 1.86, 2.32)],
            0.005,
            greens[0],
        )
        for i in range(8):
            s = 1 if i % 2 else -1
            leaf = oval(
                "Pressed leaf",
                (0.78 + i * 0.012 + 0.07 * s, 1.854, 1.85 + 0.06 * i),
                (0.092, 0.007, 0.029),
                greens[i % 4],
                12,
            )
            leaf.rotation_euler.y = -0.64 * s
        light(
            "Casement sun",
            (window - 0.2, 2.75, 2.56),
            490,
            (1, 0.79, 0.52),
            0.14,
            (0.43, -0.25, 0.15),
        )
    else:
        group("Trailing ivy")
        for x in (-1.563, -1.49, -1.322):
            line("Vine", [(x, 0.5, 1.89), (x, 0.116, 1.68)], 0.008, greens[1])
            vine((x, 0.116, 1.68), rng.randint(6, 13))
        group("Library trim")
        for i in range(4):
            box(
                "Cabinet panel",
                (-1.10 + i * 0.451, 1.415, 0.48),
                (0.424, 0.055, 0.88),
                wood,
                0.016,
            )
            oval("Knob", (-1.10 + i * 0.451, 1.371, 0.74), (0.025, 0.023, 0.025), gold)
        for y in (0.08, 0.128):
            line(
                "Fender",
                [
                    (-1.83, y, 0.164),
                    (-1.83, y, 0.339),
                    (-0.95, y, 0.339),
                    (-0.95, y, 0.164),
                ],
                0.012,
                iron,
            )
        for i in range(13):
            x = -1.81 + i * 0.07
            line("Fender upright", [(x, 0.102, 0.144), (x, 0.102, 0.351)], 0.009, iron)
        group("Window urn")
        lathe(
            "Urn",
            (window, 1.84, 0.714),
            [(0.11, 0), (0.06, 0.041), (0.13, 0.16), (0.055, 0.31), (0.072, 0.344)],
            gold,
            28,
        )
    for name in ("Upholstery", "Cottage embroidery"):
        section = bpy.data.collections.get(name)
        if section:
            pivot = Vector((chair, 0, 0))
            turn = (
                Matrix.Translation(pivot)
                @ Matrix.Rotation(-0.27 if botanical else -0.17, 4, "Z")
                @ Matrix.Translation(-pivot)
            )
            bpy.context.view_layer.update()
            for part in section.objects:
                part.matrix_world = turn @ part.matrix_world


def build(style, args):
    global \
        scene, \
        botanical, \
        cottage, \
        chair, \
        window, \
        wood, \
        wall, \
        stone, \
        stones, \
        trim, \
        fabric, \
        welt
    global greens, rust, linen, sky, iron, gold, fire, rug, clay, books, oaks, blossom
    bpy.ops.wm.read_factory_settings(use_empty=True)
    rng.seed(909 + styles.index(style))
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    botanical = style == styles[1]
    cottage = style == styles[2]
    chair, window = [(0.51, 1.35), (0.84, 0.115), (0.47, -1.36)][styles.index(style)]
    stones = [
        material("Stone " + c, c, 6) for c in ("968575", "a09280", "887969", "807161")
    ]
    oaks = [material("Oak " + c, c, 9) for c in ("b98552", "b18354", "986743")]
    stone = stones[1]
    wood = material("Oiled timber", "ad7344" if cottage else "593622", 7)
    wall = material(
        "Lime plaster" if cottage else "Aged sandstone",
        "edd7b0" if cottage else "867d69",
        3,
    )
    trim = wood if cottage else stone
    fabric = material(
        "Upholstery",
        ["832531", "8e4d27", "999759"][styles.index(style)],
        125,
        velvet=True,
    )
    if botanical:
        surface = fabric.node_tree.nodes.get("Principled BSDF")
        surface.inputs["Roughness"].default_value = 0.39
        surface.inputs["Sheen Weight"].default_value = 0.035
    welt = material("Piping", "cab47a" if cottage else "50231b", 49)
    linen = material("Linen", "d9bc8f", 84)
    iron = material("Black iron", "342d2a", 12, 0.7)
    gold = material("Brass", "cf943e", 14, 0.76)
    fire = material("Fire", "ff922d", glow=7)
    sky = material("Sky", "b9d6f2", glow=1.4 if cottage else 0.68)
    rug = material("Knotted wool", "b5804a" if cottage else "633132", 66)
    rust = material("Madder", "bb522d", 71)
    clay = material("Terracotta", "ae5838", 27)
    blossom = material("Hollyhock", "f092a5", 20)
    greens = [
        material("Leaves " + c, c, 14) for c in ("415329", "74833d", "aab65a", "6e8c47")
    ]
    books = [
        material("Leather " + c, c, 18)
        for c in ("533021", "425448", "773733", "342838")
    ]
    shell()
    seat()
    furnish()
    detail()
    group("Dog anchors")
    for name, point in {
        "daybed": (chair, -0.14, 0.53),
        "chaise_aisle": (chair, -1.08, 0.02),
        "persian_rug": (-0.42, -1.26, 0.02),
        "window_focus": (window, 1.78, 1.56),
    }.items():
        anchor = put(None, name, point)
        anchor.empty_display_size = 0.06
    group("Cameras")
    scene.world = bpy.data.worlds.new("Ambient sky")
    scene.world.color = (0.17, 0.20, 0.25)
    scene.render.engine = "CYCLES"
    layer = scene.view_layers[0]
    layer.use_pass_z = True
    layer.use_pass_normal = True
    layer.use_pass_object_index = True
    for obj in scene.objects:
        if obj.name.startswith(
            ("Knotted wool", "Woven ground", "Braided border", "Woven lozenge")
        ):
            obj.pass_index = 1
        elif obj.name.startswith(("Oak boards", "Flagstones")):
            obj.pass_index = 2
        elif obj.name.startswith("Box cushion"):
            obj.pass_index = 3
    scene.cycles.samples = args.samples
    scene.cycles.max_bounces = 4
    scene.cycles.use_denoising = True
    scene.render.threads_mode = "FIXED"
    scene.render.threads = 3
    scene.render.image_settings.file_format = "PNG"
    scene.render.resolution_percentage = max(1, args.percent)
    out = Path(args.out).resolve() / style
    out.mkdir(parents=True, exist_ok=True)
    for orientation in ("landscape", "portrait"):
        portrait = orientation == "portrait"
        cam = put(
            bpy.data.cameras.new(orientation),
            orientation,
            (0, -4.1 if not portrait else -4.95, 1.32),
        )
        cam.data.lens = 35 if not portrait else 36
        cam.data.sensor_width = 36
        cam.rotation_euler = (
            (
                Vector((0.17 if portrait else 0, 0, 1.13 if portrait else 0.94))
                - cam.location
            )
            .to_track_quat("-Z", "Y")
            .to_euler()
        )
        scene.camera = cam
        scene.render.resolution_x, scene.render.resolution_y = (
            (1536, 2048) if portrait else (2048, 1536)
        )
        scene.render.filepath = str(out / (orientation + ".png"))
        bpy.context.view_layer.update()
        if args.percent:
            bpy.ops.render.render(write_still=True)
    scene.render.resolution_percentage = 100
    scene.render.filepath = "//portrait.png"
    scene.cycles.samples = 64
    scene.render.use_persistent_data = False
    scene.name = "Portrait"
    landscape = scene.copy()
    landscape.name = "Landscape"
    landscape.camera = bpy.data.objects["landscape"]
    landscape.render.resolution_x = 2048
    landscape.render.resolution_y = 1536
    landscape.render.filepath = "//landscape.png"
    landscape.use_fake_user = True
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=str(out / (style + ".blend")), compress=True)
    print(style, len(scene.objects), "objects", flush=True)


if __name__ == "__main__":
    if not bpy.app.background:
        raise RuntimeError("Run this generator in background mode")
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True)
    parser.add_argument("--style", choices=styles)
    parser.add_argument("--percent", type=int, default=25)
    parser.add_argument("--samples", type=int, default=5)
    args = parser.parse_args(
        sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else None
    )
    for style in [args.style] if args.style else styles:
        build(style, args)
