import argparse
import hashlib
import json
import math
import random
import struct
import shutil
import tempfile
import sys
from contextlib import chdir
from pathlib import Path

import bmesh

import bpy
import numpy as np
import openvdb
from mathutils import Matrix, Vector


APOTHEM = 5.40
HALF_FACET = APOTHEM * math.tan(math.pi / 8)
CIRCUMRADIUS = APOTHEM / math.cos(math.pi / 8)
THICKNESS = 0.85
PASSAGE_START = 6.65
PASSAGE_END = PASSAGE_START + 16.0
YULE_POSITION = (4.18, -.22, 0)
FACETS = ("N", "NW", "W", "SW", "S", "SE", "E", "NE")
ROOT = Path("/tmp/octagonal-palace-3d")
TEXTURES = Path.home() / "LookingGlass-Private" / "textures"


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

    def build(self, scene):
        mesh = bpy.data.meshes.new(self.name)
        mesh.from_pydata(self.verts, [], self.faces)
        mesh.validate()
        if any(len(face)>4 for face in self.faces):
            bm = bmesh.new()
            bm.from_mesh(mesh)
            bmesh.ops.triangulate(bm,faces=[face for face in bm.faces if len(face.verts)>4])
            bm.to_mesh(mesh)
            bm.free()
            mesh.validate()
        mesh.update()
        obj = bpy.data.objects.new(self.name, mesh)
        scene.collection.objects.link(obj)
        return obj


def angles(n):
    return [2 * math.pi * i / n for i in range(n)]


def box(mesh, center, size):
    x, y, z = center
    a, b, c = (d / 2 for d in size)
    mesh.box(x - a, x + a, y - b, y + b, z - c, z + c)


def pipe(mesh, points, radius, sides=8):
    mesh.tube(points, [radius] * len(points), sides)


def lathe(mesh, x, y, profile, sides=16):
    mesh.rings([[(x + r * math.cos(a), y + r * math.sin(a), z) for a in angles(sides)] for z, r in profile])


def oval(mesh, center, radii, sides=14):
    x, y, z = center
    a, b, c = radii
    mesh.rings(
        [
            [
                (x + a * math.cos(v) * math.cos(t), y + b * math.cos(v) * math.sin(t), z + c * math.sin(v))
                for t in angles(sides)
            ]
            for v in np.linspace(-math.pi / 2, math.pi / 2, 9)
        ]
    )


def arch_height(t, half, rise):
    offset = (rise * rise - half * half) / (2 * half)
    if offset < 0:
        return rise * arch_height(t,1,1.14)/1.14
    return math.sqrt(max(0, (half + offset) ** 2 - (abs(t) * half + offset) ** 2))


def profile(half, rise, spring, count=32):
    return [
        (
            half * math.copysign(math.sin(abs(t) * math.pi / 2), t),
            spring + arch_height(math.sin(t * math.pi / 2), half, rise),
        )
        for t in np.linspace(-1, 1, count + 1)
    ]


def quatrefoil(mesh, mapper, x, z, radius, stroke):
    path = []
    for t in np.linspace(0, 2 * math.pi, 65):
        a = (t + math.pi / 4) % (math.pi / 2) - math.pi / 4
        r = radius * (math.cos(a) + math.sqrt(max(0, 0.51 - math.sin(a) ** 2))) / 1.714
        path.append(mapper(x + r * math.cos(t), z + r * math.sin(t)))
    pipe(mesh, path, stroke)


def baluster(mesh, x, y, height, radius):
    lathe(
        mesh,
        x,
        y,
        [
            (height * z, radius * r)
            for z, r in (
                (0, 0.90),
                (0.07, 1),
                (0.14, 0.73),
                (0.25, 0.63),
                (0.42, 1.09),
                (0.54, 0.94),
                (0.62, 0.64),
                (0.74, 0.59),
                (0.81, 1),
                (0.89, 0.88),
                (1, 0.92),
            )
        ],
    )


def frame(a, width, depth, height, timber, radius):
    wood = a.part(timber)
    for sx in (-1, 1):
        for sy in (-1, 1):
            baluster(a.part(timber, f"foot {sx} {sy}"), sx * (width / 2 - 0.069), sy * (depth / 2 - 0.069), height, radius)
    box(wood, (0, 0, height - 0.020), (width - 0.060, depth - 0.060, 0.046))
    for sy in (-1, 1):
        box(wood, (0, sy * (depth / 2 - 0.051), height - 0.043), (width, 0.084, 0.108))
        box(a.part("carving"), (0, sy * (depth / 2 - 0.015), height - 0.078), (width, 0.029, 0.024))
    for sx in (-1, 1):
        box(wood, (sx * (width / 2 - 0.051), 0, height - 0.043), (0.084, depth, 0.108))
        box(a.part("carving"), (sx * (width / 2 - 0.015), 0, height - 0.078), (0.029, depth, 0.024))


def cushion(a, label, color, width, depth, bottom, top, buttons, mapper):
    fabric = a.part(color, label)

    def rim(u, v):
        return u * (1 - 0.052 * abs(v) ** 7), v * (1 - 0.075 * abs(u) ** 7)

    def surface(u, v):
        x, y = rim(u, v)
        edge_roll = .026*(abs(u)**7+abs(v)**7)
        h = top+.027-edge_roll
        h -= .018*math.exp(-2.8*((u+.07)**2+(v-.13)**2))
        h += .0032*math.sin(29*u+2*math.sin(7*v))*abs(v)**6
        for i,(bx,by) in enumerate(buttons):
            dx,dy = (u-bx)*width*.5,(v-by)*depth*.5
            r = math.hypot(dx,dy)
            if r > .26:
                continue
            phase = i*2.399+.6*math.sin(bx*3+by)
            theta = math.atan2(dy,dx)
            h -= .038*math.exp(-(r/.036)**2)+.014*math.exp(-(r/.087)**2)
            phase += 1.7*r+.24*math.sin(3*theta+phase)+.22*math.sin(13*r+phase)
            groove = r*math.sin(3*theta+phase)
            width_m = .005+.026*r
            envelope = math.exp(-(r/(.106+.022*math.sin(theta+i)))**2)
            h += envelope*(.006*math.exp(-((abs(groove)-.013)/.009)**2)
                           -.011*math.exp(-(groove/width_m)**2))
        return mapper(x * width / 2, y * depth / 2, h)

    nu,nv = max(64,round(width*104)),max(48,round(depth*104))
    us,vs = np.linspace(-1,1,nu+1),np.linspace(-1,1,nv+1)
    rows = [[surface(u,v) for u in us] for v in vs]
    for near,far in zip(rows,rows[1:]):
        for i in range(nu):
            fabric.face([near[i],near[i+1],far[i+1],far[i]])
    edge = (
        [(u, -1) for u in us[:-1]]
        + [(1, v) for v in vs[:-1]]
        + [(u, 1) for u in us[:0:-1]]
        + [(-1, v) for v in vs[:0:-1]]
    )
    base = [
        mapper(x * width / 2 * 0.975, y * depth / 2 * 0.975, bottom) for x, y in (rim(u, v) for u, v in edge)
    ]
    shoulder = [mapper(x * width / 2, y * depth / 2, bottom + 0.034) for x, y in (rim(u, v) for u, v in edge)]
    crown = [surface(u, v) for u, v in edge]
    belly = [mapper(x*width*.505,y*depth*.505,bottom+.052) for x,y in (rim(u,v) for u,v in edge)]
    fabric.rings([base, shoulder, belly, crown], caps=False)
    pipe(a.part(color,label+" crown piping"),crown+crown[:1],.0042,7)
    stitch = a.part(color,label+" welt stitches")
    for i in range(0,len(crown)-1,2):
        p,q = Vector(crown[i]),Vector(crown[i+1])
        pipe(stitch,[p.lerp(q,.15),p.lerp(q,.82)],.00465,6)
    fabric.face(reversed(base))
    pipe(a.part(color, label + " welt"), shoulder + [shoulder[0]], 0.007, 6)
    for u, v in buttons:
        xyz = surface(u, v)
        oval(a.part(color,label+" covered buttons"),xyz,(.012,.012,.009),12)
    return surface


def tapestry_pillow(a, origin, angle):
    basis = Matrix.Translation(Vector(origin)) @ Matrix.Rotation(math.radians(angle),4,"Z")
    def point(u,v,side):
        fullness = max(0,(1-abs(u)**2.8)*(1-abs(v)**2.8))**.62
        tuck = .011*math.sin(23*u+9*v)*abs(v)**5
        return basis @ Vector((.26*u*(1-.085*v*v), .09*v+side*(.018+.103*fullness+tuck),
                               .22*v*(1-.075*u*u)))
    grid = np.linspace(-1,1,39)
    edge = [(u,-1) for u in grid[:-1]]+[(1,v) for v in grid[:-1]]+[(u,1) for u in grid[:0:-1]]+[(-1,v) for v in grid[:0:-1]]
    fabric = a.part("painted tapestry","embroidered cushion")
    for side in (-1,1):
        for u,w in zip(grid,grid[1:]):
            for v,h in zip(grid,grid[1:]):
                face = [point(x,z,side) for x,z in ((u,v),(w,v),(w,h),(u,h))]
                fabric.face(face if side==-1 else reversed(face))
    for u in (-1,1):
        for v in (-1,1):
            start = point(u,v,-1)
            for strand in range(8):
                t = strand*math.tau/8
                delta = Vector((u*.009+.007*math.cos(t),.006*math.sin(t),-.045))
                pipe(a.part("thread","corner tassels"),[start,start+delta*.45,start+delta],.0015,5)
    seam = [[point(u,v,side) for u,v in edge] for side in (-1,1)]
    fabric.rings(seam,caps=False)
    pipe(a.part("leather welt","pillow piping"),seam[0]+seam[0][:1],.005,8)


def chaise_throw(a, seat):
    fabric = a.part("wool","folded wool throw")
    def point(u,t):
        run = -.65+1.16*t
        x = -.52+.245*u+.10*t+.018*math.sin(5*t+u)
        edge = .431-.018*u+.018*math.sin(2*u)
        overhang = max(0,abs(run)-edge)
        ripple = .014*math.cos(10*u+3*t)+.007*math.cos(19*u-5*t)
        y = math.copysign(min(abs(run),edge)+.030*math.sin(min(1,overhang/.09)*math.pi/2),run)
        support = seat(x/.925,max(-1,min(1,run/.45)))[2]
        z = support+.024+ripple+.002*math.sin(7*t+2*u)
        if overhang:
            z -= .37*(overhang/.22)**1.13
            y += math.copysign(ripple*min(1,overhang/.06),run)
        return Vector((x,y,z))
    us,ts = np.linspace(-1,1,82),np.linspace(0,1,98)
    for u,w in zip(us,us[1:]):
        for t,v in zip(ts,ts[1:]):
            fabric.face([point(u,t),point(w,t),point(w,v),point(u,v)])
    for u in np.linspace(-1,1,51):
        p = point(u,0)
        length = .054+.012*math.cos(16*u)
        for side in (-1,1):
            strand = []
            for f in np.linspace(0,1,16):
                angle = 12*f+u*4
                strand.append(p+Vector((side*.0016*math.cos(angle)+.006*f*math.sin(8*u),
                                        side*.0016*math.sin(angle)-.005*f,-length*f)))
            pipe(a.part("wool","twisted fringe"),strand,.0015,5)


def chaise():
    a = Assembly("Victorian chaise", (.55, -2.85, 0), -10)
    frame(a, 1.85, 0.90, 0.345, "oak", 0.060)
    buttons = [
        (x, y) for y in (-0.57, 0, 0.57) for x in np.linspace(-0.72, 0.72, 5) + (0 if y == 0 else 0.08)
    ]
    seat = cushion(a, "seat", "olive", 1.85, 0.90, 0.34, 0.48, buttons, lambda x, y, z: (x, y, z))
    for sy in (-1, 1):
        for x in np.linspace(-0.76, 0.76, 11):
            oval(a.part("carving"), (x, sy * 0.451, 0.307), (0.052, 0.012, 0.023), 10)
    curve = [
        (0.63, 0.42),
        (0.74, 0.47),
        (0.80, 0.64),
        (0.82, 0.78),
        (0.88, 0.88),
        (0.98, 0.90),
        (1.04, 0.84),
        (1.035, 0.775),
        (0.99, 0.746),
        (0.949, 0.773),
        (0.96, 0.817),
    ]
    curve = [(0.63 + (x - 0.63) * 0.59, z) for x, z in curve]
    for sign in (-1,1):
        for x in np.linspace(-.75,.75,9):
            gothic_carving(a,x,sign*.455,.235,.087,.08)
    for y in (-0.402, 0.402):
        pipe(a.part("carving", "scroll rails"), [(x, y, z) for x, z in curve], 0.052, 12)
    body = a.part("olive", "scroll back")
    shape = curve[:9] + [(0.84, 0.66), (0.83, 0.48), (0.81, 0.345), (0.69, 0.345)]
    body.rings([[(x, y, z) for x, z in shape] for y in (-0.40, 0.40)])
    pipe(a.part("olive"), [(0.836, -0.42, 0.84), (0.836, 0.42, 0.84)], 0.068, 16)
    for x in np.linspace(-.79,.79,29):
        oval(a.part("brass","rail tacks"),(x,-.449,.329),(.009,.005,.009),8)
    chaise_throw(a,seat)
    tapestry_pillow(a,(.51,-.04,.70),-72)
    return a


def chair(name, location, angle, armchair):
    a = Assembly(name, location, angle)
    width, depth = (0.86, 0.84) if armchair else (0.47, 0.51)
    seat = 0.42 if armchair else 0.445
    frame(a, width, depth, seat - 0.105, "walnut", 0.046 if armchair else 0.034)

    def rods(z):
        x, y = width / 2 - 0.069, depth / 2 - 0.069
        for side in (-1, 1):
            pipe(a.part("carving"), [(side * x, -y, z), (side * x, y, z)], 0.018)
        pipe(a.part("carving"), [(-x, 0, z), (x, 0, z)], 0.021)

    rods(0.15)
    color = "wine" if armchair else "olive"
    marks = [(-0.46, -0.36), (0.46, -0.36), (0, 0.32)]
    cushion(a, "seat", color, width, depth, seat - 0.11, seat, marks, lambda x, y, z: (x, y, z))
    y = depth / 2 - 0.046
    crown = .91 if armchair else 1.01
    for side in (-1, 1):
        x = side * (width / 2 - 0.041)
        pipe(a.part("walnut"), [(x, y, 0.30), (x, y + 0.033, 0.62), (x, y + 0.015, crown)], 0.035)
        oval(a.part("carving"), (x, y + 0.015, crown + 0.012), (0.047, 0.047, 0.059), 12)
        if armchair:
            pipe(
                a.part("walnut"),
                [(x, -0.248, 0.32), (x, -0.248, 0.62), (x, -0.19, 0.67), (x, y + 0.05, 0.69)],
                0.036,
            )
            pipe(a.part("wine"), [(x, -0.20, 0.664), (x, y + 0.045, 0.697)], 0.046)
    box(a.part("carving"), (0, y + 0.015, crown - 0.04), (width, 0.069, 0.101))
    if armchair:
        cushion(
            a,
            "back",
            "wine",
            width - 0.08,
            0.45,
            0.00,
            0.074,
            [(-0.4, 0.15), (0.4, 0.15), (0, -0.48)],
            lambda x, v, z: (x, y + 0.015 + 0.08 * v - z, 0.715 + v),
        )
    else:
        for x in (-0.12, 0, 0.12):
            pipe(
                a.part("carving"),
                [(x, y + 0.014, 0.43), (x * 0.8, y + 0.061, 0.71), (x, y + 0.015, 0.98)],
                0.027,
            )
    if armchair:
        cushion(a,"outer back","wine",width-.11,.425,.006,.043,[(-.39,.21),(.39,.21),(0,-.32)],
                lambda x,v,z:(-x,y+.034+.08*v+z,.711+v))
    if not armchair:
        for x in (-.083,.083):
            gothic_carving(a,x,y,.61,.076,.35)
    else:
        for side in (-1,1):
            oval(a.part("wine"),(side*(width/2-.065),-.015,.558),(.064,.34,.132),20)
        tapestry_pillow(a,(-.03,.129,.641),-11)
        for x in np.linspace(-.34,.34,17):
            oval(a.part("brass","rail tacks"),(x,-.403,.303),(.008,.006,.008),8)
    return a


def candle_flame(a, x, y, wax_top, lights, group, scale=1):
    wick = a.part("charcoal wick")
    pipe(wick, [(x,y,wax_top-.002),(x+.001,y,wax_top+.009*scale)], .0018*scale, 7)
    flame = a.part("flame","burning wicks")
    flame.rings([[(x+scale*(drift+radius*math.cos(t)), y+scale*radius*.82*math.sin(t),
                   wax_top+scale*h) for t in angles(12)]
                 for h,radius,drift in ((.005,.002,0),(.010,.006,0),(.018,.008,.001),
                                        (.027,.005,.002),(.041,.001,.005),(.044,.0004,.006))])
    if lights is not None:
        lights.append((group,a.world((x+.001*scale,y,wax_top+.018*scale))))


def candlestick(a, x, y, z, height, lights, group):
    lathe(
        a.part("brass"),
        x,
        y,
        [
            (z + f * height, r)
            for f, r in (
                (0, 0.063),
                (0.05, 0.066),
                (0.13, 0.041),
                (0.23, 0.026),
                (0.47, 0.019),
                (0.55, 0.032),
                (0.59, 0.018),
                (0.64, 0.054),
                (0.67, 0.052),
            )
        ],
    )
    lathe(a.part("wax"), x, y, [(z + height * 0.65, 0.019), (z + height, 0.018)])
    for t in (.25,2.94,4.51):
        h = .036+.026*math.sin(t+x+y)
        tip = (x+.019*math.cos(t),y+.019*math.sin(t),z+height-.018-h)
        pipe(a.part("wax","wax runs"),[(tip[0],tip[1],z+height-.009),tip],.0045,6)
        oval(a.part("wax","wax runs"),tip,(.005,.005,.007),6)
    candle_flame(a,x,y,z+height,lights,group)


def buffet(lights):
    a = Assembly("Walnut buffet", (-5.06, .82, 0), 90)
    a.rescale((1, 0.60 / 0.78, 0.98 / 1.04))
    for x in (-0.81, 0.81):
        for y in (-0.285, 0.285):
            lathe(
                a.part("walnut", f"foot {x} {y}"),
                x,
                y,
                [(0, 0.072), (0.022, 0.084), (0.069, 0.105), (0.11, 0.089), (0.145, 0.065)],
            )
    box(a.part("walnut"), (0, 0, 0.558), (1.82, 0.68, 0.84))
    for z, w, d, h in ((0.145, 1.89, 0.73, 0.09), (0.971, 1.91, 0.75, 0.07), (1.018, 1.95, 0.78, 0.044)):
        box(a.part("carving"), (0, 0, z), (w, d, h))
    for sy in (-1, 1):
        for x in (-0.59, 0, 0.59):
            box(a.part("oak"), (x, sy * 0.35, 0.55), (0.53, 0.038, 0.63))
            quatrefoil(a.part("carving"), lambda u, v: (u, sy * 0.381, v), x, 0.55, 0.206, 0.018)
            gothic_carving(a,x,sy*.386,.275,.242,.56)
            if sy == -1:
                oval(a.part("brass"), (x + 0.18, -0.394, 0.73), (0.022, 0.021, 0.022))
    for sx in (-1, 1):
        box(a.part("oak"), (sx * 0.92, 0, 0.55), (0.038, 0.53, 0.63))
        quatrefoil(a.part("carving"), lambda u, v: (sx * 0.951, u, v), 0, 0.55, 0.20, 0.019)
    for x in (-0.74, 0.74):
        candlestick(a, x, -0.08, 1.04, 0.49, lights, "buffet")
    lathe(
        a.part("brass"),
        -0.31,
        0.03,
        [
            (1.04, 0.09),
            (1.08, 0.10),
            (1.16, 0.127),
            (1.25, 0.093),
            (1.29, 0.054),
            (1.32, 0.061),
            (1.32, 0.049),
            (1.28, 0.047),
        ],
    )
    rng = random.Random(8)
    for i, t in enumerate(angles(13)):
        length = rng.uniform(0.14, 0.28)
        start = Vector((-0.31, 0.03, 1.29))
        end = start + Vector((length * math.cos(t), length * math.sin(t), rng.uniform(0.18, 0.34)))
        pipe(a.part("walnut"), [start, end], 0.006, 6)
        for s in (0.42, 0.67, 0.89):
            p = start.lerp(end, s)
            q = p + Vector((0.053 * math.cos(t + 1), 0.053 * math.sin(t + 1), 0.031))
            oval(a.part("holly"), q, (0.042, 0.021, 0.022), 8)
        oval(a.part("fruit"), end, (0.013, 0.013, 0.014), 8)
    lathe(
        a.part("brass"),
        0.31,
        -0.075,
        [(1.04, 0.065), (1.071, 0.075), (1.12, 0.171), (1.128, 0.169), (1.083, 0.069)],
    )
    for i, t in enumerate(angles(6)):
        oval(
            a.part("fruit"),
            (0.31 + 0.098 * math.cos(t), -0.075 + 0.082 * math.sin(t), 1.145 + 0.013 * (i % 2)),
            (0.049, 0.046, 0.048),
        )
    return a


def dining(lights):
    a = Assembly("Refectory table", (-2.75, .65, 0), -45)
    box(a.part("oak"), (0, 0, 0.721), (0.92, 1.95, 0.078))
    for y in (-0.59, 0.59):
        box(a.part("carving", f"trestle foot {y}"), (0, y, 0.069), (0.69, 0.154, 0.138))
        for x in (-0.16, 0.16):
            baluster(a.part("walnut"), x, y, 0.70, 0.085)
        box(a.part("carving"), (0, y, 0.666), (0.72, 0.16, 0.09))
    box(a.part("oak"), (0, 0, 0.251), (0.10, 1.44, 0.11))
    for sy in (-1, 1):
        box(a.part("carving"), (0, sy * 0.715, 0.251), (0.16, 0.042, 0.145))
    lathe(
        a.part("brass"),
        0,
        0,
        [(0.76, 0.112), (0.81, 0.118), (0.86, 0.052), (0.94, 0.029), (1.08, 0.034), (1.13, 0.049)],
    )
    candlestick(a, 0, 0, 1.13, 0.27, lights, "table")
    for t in angles(4):
        x, y = 0.255 * math.cos(t), 0.255 * math.sin(t)
        pipe(
            a.part("brass"),
            [(0, 0, 1.09), (x * 0.48, y * 0.48, 1.006), (x * 0.8, y * 0.8, 1.02), (x, y, 1.105)],
            0.018,
        )
        candlestick(a, x, y, 1.105, 0.21, lights, "table")
    textile(a,(0,0),.39,1.83,lambda x,y,d:(x,y,.761+d))
    chairs = []
    for sign in (-1, 1):
        for row in (-1, 1):
            where = a.world((sign * 0.75, row * 0.45, 0))
            chairs.append(chair(f"Dining chair {sign} {row}", where, -sign * 90 - 45, False))
    return [a, *chairs]


def sconce(a, x, y, z, lights, group):
    plate = a.part("graphite")
    oval(plate, (x, y, z), (0.070, 0.035, 0.12))
    pipe(
        plate,
        [(x, y, z - 0.055), (x, y - 0.10, z - 0.12), (x, y - 0.19, z - 0.08), (x, y - 0.20, z + 0.07)],
        0.019,
    )
    lathe(plate, x, y - 0.20, [(z + 0.06, 0.032), (z + 0.085, 0.067), (z + 0.103, 0.06)])
    candlestick(a, x, y - 0.20, z + 0.10, 0.21, lights, group)


def light(name, kind, location, color, power, target=None, size=0.1, kelvin=None):
    data = bpy.data.lights.new(name, kind)
    data.energy = power
    data.color = color
    if kelvin is not None:
        data.use_temperature = True
        data.temperature = kelvin
    obj = bpy.data.objects.new(name, data)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = location
    if target is not None:
        obj.rotation_euler = (Vector(target) - Vector(location)).to_track_quat("-Z", "Y").to_euler()
    if kind == "POINT":
        data.shadow_soft_size = size
    elif kind == "SUN":
        data.angle = math.radians(size)
    return obj


PALETTE = {
    "charred bark": (.027,.022,.018), "split grain": (.105,.059,.029), "powder ash": (.28,.255,.22),
    "north ashlar": (.26,.22,.17), "aged pages": (.44,.30,.145), "charcoal wick": (.018,.011,.006), "seeded lantern glass": (.98,.90,.76),
    "oxblood calf": (.22,.024,.018), "forest calf": (.034,.11,.045), "walnut calf": (.123,.057,.027),
    "wool": (.31,.27,.22), "leather welt": (.15,.072,.041), "vault plaster": (.22,.18,.15),
    "fire iron": (.055,.049,.046), "blown glass": (.28,.072,.038),
    "cut limestone": (.285,.24,.187), "slate": (.052,.068,.082), "freestone": (.188, .162, .137), "hewn": (.284, .244, .203),
    "flint": (.122,.100,.081), "cinder": (.006,.0045,.0035),
    "burnstone": (.012,.0075,.005), "amber": (1,.405,.100),
    "limestone": (.265, .215, .171), "moulding": (.33, .274, .217),
    "ashlar": (.220, .181, .145), "mortar": (.135, .108, .084),
    "vault": (.22, .175, .124), "lapis": (.022, .078, .137),
    "gilt": (.68, .355, .074), "brass": (.50, .266, .078),
    "oak": (.19, .082, .031), "walnut": (.090, .040, .021),
    "carving": (.218, .098, .041), "olive": (.085, .095, .028),
    "wine": (.235, .019, .032), "rug": (.21, .022, .032),
    "thread": (.57, .32, .115), "parchment": (.65, .49, .29),
    "sage": (.105, .212, .15), "graphite": (.045, .043, .039),
    "brick": (.12, .052, .032), "soot": (.004, .003, .002),
    "wax": (.80, .60, .32), "flame": (1, .45, .089),
    "ember": (1, .155, .009), "hot": (1, .48, .055),
    "holly": (.032, .093, .043), "needles": (.012, .042, .020),
    "fir": (.043, .12, .071), "fruit": (.42, .039, .029),
    "canvas": (.039, .065, .053), "snow": (.65, .73, .80),
    "glass": (.88, .94, .90), "petal": (.58, .165, .115),
}
for index, scale in enumerate((.71, .85, .93, 1, 1.06, 1.19, 1.29)):
    PALETTE[f"stone{index}"] = tuple(v * scale for v in PALETTE["ashlar"])
    PALETTE[f"plank{index}"] = tuple(v * scale for v in (.087, .042, .022))


def texture(kind, color, name):
    n = 512
    y, x = np.mgrid[:n, :n] / n
    rng = np.random.default_rng(int.from_bytes(hashlib.sha256(name.encode()).digest()[:8], "big"))
    def noise(fx, fy):
        lattice = rng.standard_normal((fy, fx))
        xx, yy = x * fx, y * fy
        i, j = xx.astype(int), yy.astype(int)
        u, v = xx - i, yy - j
        u, v = u*u*(3-2*u), v*v*(3-2*v)
        def sample(dx, dy):
            return lattice[(j+dy) % fy, (i+dx) % fx]
        return (1-v)*((1-u)*sample(0,0)+u*sample(1,0)) + v*((1-u)*sample(0,1)+u*sample(1,1))
    fine = rng.standard_normal((n, n))
    if kind == "wood":
        bend = noise(3, 3) * .25 + noise(8, 2) * .12
        rings = np.sin(2*math.pi*(24*x + bend + 1.35*noise(4, 2)))
        knots = np.zeros_like(x)
        for cx,cy,stretch in ((.22,.33,1.1),(.68,.76,1.6)):
            dx,dy = (x-cx+.5)%1-.5,(y-cy+.5)%1-.5
            dist = np.sqrt((dx/.065)**2+(dy*stretch/.17)**2)
            knots += np.exp(-2.8*dist**2)*(.38+.13*np.cos(20*dist))
        grain = -knots + .16*noise(72, 4) + .11*noise(19, 3) - .17*(rings > .72) + .053*fine
    elif kind == "textile":
        grain = .07*noise(13, 17) + .08*np.sin(2*math.pi*96*x)*np.cos(2*math.pi*64*y) + .03*fine
    else:
        grain = .105*noise(4, 4) + .08*noise(14, 16) + .083*noise(45, 40) + .064*fine
    def packed_image(label, rgb, space):
        rgba = np.ones((n,n,4),np.float32)
        rgba[:,:,:3] = rgb
        img = bpy.data.images.new(name+" "+label,width=n,height=n,alpha=False)
        img.colorspace_settings.name = space
        img.pixels.foreach_set(rgba.ravel())
        img.pack()
        return img
    linear = np.clip(np.array(color)[None,None,:]*(1+grain[:,:,None]),.003,1)
    srgb = np.where(linear<=.0031308,12.92*linear,1.055*linear**(1/2.4)-.055)
    dy = (np.roll(grain,-1,0)-np.roll(grain,1,0))*.5
    dx = (np.roll(grain,-1,1)-np.roll(grain,1,1))*.5
    depth = {"stone":1.25,"textile":.45,"wood":.52}[kind]
    normals = np.stack((-dx*depth,-dy*depth,np.ones_like(grain)),axis=-1)
    normals /= np.linalg.norm(normals,axis=2,keepdims=True)
    return packed_image("surface",srgb,"sRGB"),packed_image("normal",normals*.5+.5,"Non-Color")


TEXTURE_IMAGES = {}
PLATES = {
    "celestial fresco": "sun_moon_fresco_tympanum",
    "floral oil": "dutch_floral_painting",
    "woven carpet": "persian_rug_heirloom",
    "painted tapestry": "medieval_tapestry",
    "vault": "aged_castle_limestone_tile",
    "hewn": "aged_castle_limestone_tile",
    "freestone": "aged_castle_limestone_tile",
}
PALETTE.update({"celestial fresco": (.37,.23,.11), "floral oil": (.17,.092,.051),
                "woven carpet": (.22,.037,.022), "painted tapestry": (.14,.14,.057),
                "charcoal": (.020,.018,.016), "pale starlight": (.49,.66,.91),
                "amber starlight": (.85,.65,.38), "star finial": (.90,.55,.14)})


SCAN_SETS = {}
STONE_SCANS = {
    "north ashlar": "medieval_blocks_02", "cut limestone": "large_sandstone_blocks_01", "limestone": "large_sandstone_blocks_01",
    "moulding": "large_sandstone_blocks_01", "freestone": "large_sandstone_blocks_01",
    "hewn": "medieval_blocks_02", "ashlar": "medieval_blocks_02", "flint": "medieval_blocks_02",
    "vault": "medieval_wall_02", "vault plaster": "medieval_wall_02",
    "soot": "castle_brick_01", "cinder": "castle_brick_01", "burnstone": "castle_brick_01"
}
WOOD_SCANS = {"walnut": "dark_wood", "carving": "wood_cabinet_worn_long", "oak": "oak_wood_planks", "split grain": "oak_wood_planks"}
FABRIC_SCANS = {"olive": "velour_velvet", "wine": "velour_velvet", "wool": "wool_boucle",
                "leather welt": "fabric_leather_01", **dict.fromkeys(("oxblood calf","forest calf","walnut calf"),"fabric_leather_01")}
METAL_SCANS = {"brass": "metal_plate_02", "gilt": "metal_plate_02", "star finial": "metal_plate_02",
               "graphite": "metal_plate_02", "fire iron": "rusty_metal_03"}


def load_scans(directory):
    SCAN_SETS.clear()
    if directory is None:
        return
    for folder in sorted(directory.glob("*")):
        paths = {key: folder / f"{folder.name}_{key}.jpg" for key in ("diffuse","nor_gl","rough","displacement")}
        if all(path.is_file() for path in paths.values()):
            maps = {}
            for key,path in paths.items():
                image = bpy.data.images.load(str(path.resolve()), check_existing=True)
                image.colorspace_settings.name = "sRGB" if key == "diffuse" else "Non-Color"
                maps[key] = image
            SCAN_SETS[folder.name] = maps
    print(f"Loaded {len(SCAN_SETS)} complete PBR scan sets from {directory}", flush=True)


def scan_for(name):
    if name.startswith("plank"):
        return "oak_wood_planks" if name.endswith(("2","6")) else "old_wood_floor"
    if name.startswith("stone"):
        return "medieval_blocks_02" if name.endswith(("1","3","6")) else "large_sandstone_blocks_01"
    if name == "charred bark":
        return "jolcham_oak_bark_01"
    return STONE_SCANS.get(name) or WOOD_SCANS.get(name) or FABRIC_SCANS.get(name) or METAL_SCANS.get(name)


def mapped_range(tree, source, low, high):
    node = tree.nodes.new("ShaderNodeMapRange")
    node.inputs["To Min"].default_value = low
    node.inputs["To Max"].default_value = high
    tree.links.new(source,node.inputs["Value"])
    return node.outputs[0]


def displacement(tree, height, scale):
    relief = tree.nodes.new("ShaderNodeDisplacement")
    relief.inputs["Scale"].default_value = scale
    tree.links.new(height,relief.inputs["Height"])
    tree.links.new(relief.outputs[0],tree.nodes["Material Output"].inputs["Displacement"])


def textile_finish(mat, shader, color, name):
    tree = mat.node_tree
    carpet = name=="woven carpet"
    if carpet:
        dye = tree.nodes.new("ShaderNodeHueSaturation")
        dye.inputs["Value"].default_value = .58
        dye.inputs["Saturation"].default_value = 1.18
        tree.links.new(color,dye.inputs["Color"])
        tree.links.new(dye.outputs[0],shader.inputs["Base Color"])
        shader.inputs["Specular IOR Level"].default_value = .08
        shader.inputs["Roughness"].default_value = .94
        shader.inputs["Sheen Weight"].default_value = .13
    weave = SCAN_SETS.get("wool_boucle")
    if not weave:
        return
    scale = tree.nodes.new("ShaderNodeVectorMath")
    scale.operation = "SCALE"
    scale.inputs["Scale"].default_value = 28 if carpet else 12
    tree.links.new(tree.nodes.new("ShaderNodeTexCoord").outputs["UV"],scale.inputs[0])
    def sample(key):
        node = tree.nodes.new("ShaderNodeTexImage")
        node.image = weave[key]
        tree.links.new(scale.outputs[0],node.inputs["Vector"])
        return node.outputs[0]
    normal = tree.nodes.new("ShaderNodeNormalMap")
    normal.inputs["Strength"].default_value = .78
    tree.links.new(sample("nor_gl"),normal.inputs["Color"])
    bump = tree.nodes.new("ShaderNodeBump")
    height = sample("displacement")
    bump.inputs["Distance"].default_value = .0022
    bump.inputs["Strength"].default_value = .36
    tree.links.new(height,bump.inputs["Height"])
    tree.links.new(normal.outputs[0],bump.inputs["Normal"])
    tree.links.new(bump.outputs[0],shader.inputs["Normal"])
    mat.displacement_method = "DISPLACEMENT"
    displacement(tree,height,.0025 if carpet else .0012)
    if not carpet:
        tree.links.new(mapped_range(tree,sample("rough"),.76,.94),shader.inputs["Roughness"])


def scanned_surface(mat, shader, name, maps):
    tree = mat.node_tree
    tex = {}
    for key,image in maps.items():
        node = tree.nodes.new("ShaderNodeTexImage")
        node.name = "Scan " + key
        node.image = image
        tex[key] = node.outputs["Color"]
    brushed = None
    rough = (.68,.92)
    depth, strength = .012, .94
    tint = {"medieval_blocks_02":(.70,.64,.51),"medieval_wall_01":(.27,.31,.33),
            "medieval_wall_02":(.87,.82,.74)}.get(scan_for(name),(.73,.64,.53))
    color = tex["diffuse"]
    if name.startswith("plank"):
        rough = (.15,.28) if "lane" in name else (.32,.46) if "edge" in name else (.22,.42)
        depth, strength = .0042,.78
        tint = (.18,.18,.17) if maps is SCAN_SETS.get("oak_wood_planks") else (.88,.69,.49)
        shader.inputs["Anisotropic"].default_value = .35
        shader.inputs["Coat IOR"].default_value = 1.32
        shader.inputs["IOR"].default_value = 1.44
        tangent = tree.nodes.new("ShaderNodeTangent")
        tangent.direction_type = "UV_MAP"
        tree.links.new(tangent.outputs[0], shader.inputs["Tangent"])
        tree.links.new(mapped_range(tree,tex["rough"],.33,.22),shader.inputs["Coat Weight"])
        tree.links.new(mapped_range(tree,tex["rough"],.10,.22),shader.inputs["Coat Roughness"])
    elif name in WOOD_SCANS:
        rough = (.25,.58)
        depth, strength, tint = .0025,.68,(.44,.34,.29)
        tree.links.new(mapped_range(tree,tex["rough"],.25,.08),shader.inputs["Coat Weight"])
    elif name in FABRIC_SCANS:
        depth, strength = .0009,.72
        rough = (.52,.85)
        tint = (.69,.61,.51) if name == "wool" else (.25,.16,.10)
        if name in ("olive","wine"):
            warp = tree.nodes.new("ShaderNodeVectorMath")
            warp.operation = "MULTIPLY"
            warp.inputs[1].default_value = (.83,2.1,1.65)
            tree.links.new(tree.nodes.new("ShaderNodeTexCoord").outputs["Object"],warp.inputs[0])
            nap = tree.nodes.new("ShaderNodeTexNoise")
            nap.inputs["Scale"].default_value = 5.8
            nap.inputs["Roughness"].default_value = .66
            nap.inputs["Detail"].default_value = 3.5
            nap.inputs["Distortion"].default_value = 1.3
            tree.links.new(warp.outputs[0],nap.inputs["Vector"])
            brushed = mapped_range(tree,shader_math(tree,"MULTIPLY_ADD",nap.outputs["Fac"],2.4,-.70),0,1)
            rough = (.68,.95)
            depth,strength = .004,.92
            shader.inputs["Specular IOR Level"].default_value = .19
            color = tree.nodes.new("ShaderNodeRGBToBW")
            tree.links.new(tex["diffuse"],color.inputs[0])
            fiber = tree.nodes.new("ShaderNodeTexNoise")
            fiber.inputs["Scale"].default_value = 315
            fiber.inputs["Detail"].default_value = 2.5
            tree.links.new(warp.outputs[0],fiber.inputs["Vector"])
            tuft = mapped_range(tree,shader_math(tree,"MULTIPLY_ADD",fiber.outputs["Fac"],2.8,-.90),.68,1.30)
            dye = shader_math(tree,"MULTIPLY",color.outputs[0],mapped_range(tree,brushed,.78,1.22))
            color = shader_math(tree,"MULTIPLY",dye,tuft)
            tint = (.68,.70,.26) if name == "olive" else (.97,.103,.129)
            shader.inputs["Sheen Weight"].default_value = 1
            shader.inputs["Sheen Tint"].default_value = (.42,.44,.24,1) if name == "olive" else (.50,.19,.17,1)
            tree.links.new(mapped_range(tree,brushed,.28,.52),shader.inputs["Sheen Roughness"])
        elif name == "wool":
            depth,strength = .005,.9
            rough = (.78,.96)
            shader.inputs["Sheen Weight"].default_value = .64
        elif name.endswith(" calf"):
            tint = PALETTE[name]
            rough = (.35,.63)
            depth = .0014
    elif name in METAL_SCANS:
        iron = name in ("graphite","fire iron")
        rough = (.36,.65) if iron else (.16,.40)
        depth, strength = .0018,.68
        shader.inputs["Metallic"].default_value = .90 if iron else .95
        tint = (.23,.23,.22) if iron else (.82,.48,.17)
        scale = tree.nodes.new("ShaderNodeMixRGB")
        scale.inputs[0].default_value = .62 if iron else .88
        scale.inputs[2].default_value = (.33,.31,.29,1) if iron else (.72,.68,.60,1)
        tree.links.new(color,scale.inputs[1])
        color = scale.outputs[0]
    elif name == "charred bark":
        depth, strength, tint = .008,.95,(.13,.10,.08)
    elif name in ("cinder","burnstone","soot"):
        tint = (.039,.030,.025)
    elif name != "north ashlar" and TEXTURE_IMAGES.get("aged_castle_limestone_tile"):
        patina = tree.nodes.new("ShaderNodeTexImage")
        patina.image = TEXTURE_IMAGES["aged_castle_limestone_tile"]
        mix = tree.nodes.new("ShaderNodeMixRGB")
        mix.inputs[0].default_value = .18
        tree.links.new(patina.outputs[0],mix.inputs[2])
        tree.links.new(color,mix.inputs[1])
        color = mix.outputs[0]
    if name.startswith("stone") or name in STONE_SCANS:
        hue = tree.nodes.new("ShaderNodeHueSaturation")
        hue.inputs["Saturation"].default_value = .78
        tree.links.new(color,hue.inputs["Color"])
        color = hue.outputs[0]
    pigment = tree.nodes.new("ShaderNodeMixRGB")
    pigment.blend_type = "MULTIPLY"
    pigment.inputs[0].default_value = 1
    pigment.inputs[2].default_value = (*tint,1)
    tree.links.new(color,pigment.inputs[1])
    color = pigment.outputs[0]
    if name in STONE_SCANS or name.startswith("stone") or name in ("brass","gilt","olive","wine"):
        ao = tree.nodes.new("ShaderNodeAmbientOcclusion")
        ao.inputs["Distance"].default_value = .14 if brushed is not None else .095
        ao.samples = 3
        tree.links.new(color,ao.inputs["Color"])
        color = ao.outputs["Color"]
    if name in ("cinder","burnstone","soot","freestone","hewn") or name.startswith("stone"):
        xyz = tree.nodes.new("ShaderNodeSeparateXYZ")
        tree.links.new(tree.nodes.new("ShaderNodeTexCoord").outputs["Object"],xyz.inputs[0])
        if name in ("cinder","burnstone","soot"):
            mask = mapped_range(tree,shader_math(tree,"MULTIPLY_ADD",xyz.outputs["Z"],3,-.75),.34,.91)
            stain = (.005,.004,.003)
        elif name in ("freestone","hewn"):
            width = shader_math(tree,"ABSOLUTE",xyz.outputs["X"])
            mask = shader_math(tree,"MULTIPLY",mapped_range(tree,width,.62,.0),
                               mapped_range(tree,shader_math(tree,"SUBTRACT",xyz.outputs["Z"],1.5),0,1))
            stain = (.041,.032,.025)
        else:
            mask = mapped_range(tree,shader_math(tree,"MULTIPLY",xyz.outputs["Z"],3.6),.42,0)
            stain = (.070,.060,.046)
        mix = tree.nodes.new("ShaderNodeMixRGB")
        tree.links.new(mask,mix.inputs[0])
        tree.links.new(color,mix.inputs[1])
        mix.inputs[2].default_value = (*stain,1)
        color = mix.outputs[0]
    tree.links.new(color,shader.inputs["Base Color"])
    r_sample = tex["rough"] if brushed is None else shader_math(tree,"MULTIPLY_ADD",brushed,.72,shader_math(tree,"MULTIPLY",tex["rough"],.28))
    tree.links.new(mapped_range(tree,r_sample,*rough),shader.inputs["Roughness"])
    normal = tree.nodes.new("ShaderNodeNormalMap")
    normal.name = "Scan relief"
    normal.inputs["Strength"].default_value = strength
    tree.links.new(tex["nor_gl"],normal.inputs["Color"])
    bump = tree.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = .31
    bump.inputs["Distance"].default_value = depth
    tree.links.new(tex["displacement"],bump.inputs["Height"])
    tree.links.new(normal.outputs[0],bump.inputs["Normal"])
    relief = bump.outputs[0]
    if brushed is not None:
        pile = tree.nodes.new("ShaderNodeBump")
        pile.inputs["Distance"].default_value = .00085
        pile.inputs["Strength"].default_value = .62
        tree.links.new(relief,pile.inputs["Normal"])
        tree.links.new(fiber.outputs["Fac"],pile.inputs["Height"])
        relief = pile.outputs[0]
    tree.links.new(relief,shader.inputs["Normal"])
    if name in ("wool","olive","wine"):
        mat.displacement_method = "DISPLACEMENT"
        displacement(tree,tex["displacement"],depth)
    mat["scan_tint"] = tint
    mat["scan_roughness"] = rough


def load_plates(directory):
    TEXTURE_IMAGES.clear()
    if directory:
        for name in sorted(set(PLATES.values())):
            path = directory / (name+".png")
            if path.is_file():
                TEXTURE_IMAGES[name] = bpy.data.images.load(str(path), check_existing=True)
            else:
                print(f"Using procedural finish for missing {path}", flush=True)


def shader_math(tree, operation, *arguments):
    node = tree.nodes.new("ShaderNodeMath")
    node.operation = operation
    for socket, value in zip(node.inputs, arguments):
        if isinstance(value, bpy.types.NodeSocket):
            tree.links.new(value, socket)
        else:
            socket.default_value = value
    return node.outputs[0]


def ramp(tree, source, stops):
    node = tree.nodes.new("ShaderNodeValToRGB")
    elements = node.color_ramp.elements
    for i, (position, color) in enumerate(stops):
        element = elements[i] if i < 2 else elements.new(position)
        element.position = position
        element.color = (*color, 1)
    tree.links.new(source, node.inputs[0])
    return node.outputs[0]


def masonry_surface(mat, shader, tex, name):
    tree = mat.node_tree
    ao = tree.nodes.new("ShaderNodeAmbientOcclusion")
    ao.inputs["Distance"].default_value = .19
    ao.samples = 4
    tree.links.new(tex.outputs["Color"], ao.inputs["Color"])
    coords = tree.nodes.new("ShaderNodeTexCoord")
    split = tree.nodes.new("ShaderNodeSeparateXYZ")
    tree.links.new(coords.outputs["Object"], split.inputs[0])
    if name == "vault":
        mask = shader_math(tree, "MULTIPLY_ADD", split.outputs["Z"], -.10, 1.35)
    elif name in ("hewn","freestone"):
        x = shader_math(tree,"ABSOLUTE",split.outputs["X"])
        width = shader_math(tree,"MULTIPLY_ADD",x,.95,.42)
        above = shader_math(tree,"SUBTRACT",split.outputs["Z"],2.1)
        plume = shader_math(tree,"MULTIPLY",above,above)
        mask = shader_math(tree,"MINIMUM",1,shader_math(tree,"MULTIPLY_ADD",plume,.14,width))
    else:
        mask = .91
    mix = tree.nodes.new("ShaderNodeMixRGB")
    mix.blend_type = "MULTIPLY"
    mix.inputs[0].default_value = 1
    tree.links.new(ao.outputs["Color"],mix.inputs[1])
    if isinstance(mask,float):
        mix.inputs[2].default_value = (mask,mask,mask,1)
    else:
        tree.links.new(mask,mix.inputs[2])
    pigment = mix.outputs[0]
    tree.links.new(pigment,shader.inputs["Base Color"])
    bump = tree.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = .24
    bump.inputs["Distance"].default_value = .028
    tree.links.new(tex.outputs["Color"],bump.inputs["Height"])
    tree.links.new(bump.outputs["Normal"],shader.inputs["Normal"])


def ember_surface(mat, shader, charred):
    tree = mat.node_tree
    cracks = tree.nodes.new("ShaderNodeTexVoronoi")
    cracks.feature = "DISTANCE_TO_EDGE"
    cracks.inputs["Scale"].default_value = 22 if charred else 30
    tree.links.new(tree.nodes.new("ShaderNodeTexCoord").outputs["Object"],cracks.inputs["Vector"])
    edge = ramp(tree,cracks.outputs["Distance"],[(0,(1,1,1)),(.046 if charred else .27,(0,0,0))])
    heat = shader_math(tree,"MULTIPLY_ADD",edge,100 if charred else 250,1250)
    color = tree.nodes.new("ShaderNodeBlackbody")
    tree.links.new(heat,color.inputs[0])
    tree.links.new(color.outputs[0],shader.inputs["Emission Color"])
    tree.links.new(shader_math(tree,"MULTIPLY",edge,2.3 if charred else 2.7),shader.inputs["Emission Strength"])
    bump = tree.nodes.new("ShaderNodeBump")
    bump.inputs["Distance"].default_value = .014
    tree.links.new(cracks.outputs["Distance"],bump.inputs["Height"])
    tree.links.new(bump.outputs[0],shader.inputs["Normal"])
    shader.inputs["Base Color"].default_value = (.020,.018,.016,1)


def volume_material(name):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    tree = mat.node_tree
    tree.nodes.remove(tree.nodes.get("Principled BSDF"))
    volume = tree.nodes.new("ShaderNodeVolumePrincipled")
    tree.links.new(volume.outputs[0],tree.nodes["Material Output"].inputs["Volume"])
    volume.inputs["Density"].default_value = 0
    volume.inputs["Density Attribute"].default_value = ""
    if name.endswith("haze"):
        volume.inputs["Density"].default_value = .0015 if name == "passage haze" else .00135
        volume.inputs["Anisotropy"].default_value = .55
        volume.inputs["Color"].default_value = (1,.88,.72,1)
        return mat
    coords = tree.nodes.new("ShaderNodeTexCoord").outputs["Generated"]
    split = tree.nodes.new("ShaderNodeSeparateXYZ")
    tree.links.new(coords,split.inputs[0])
    def calc(op,*args):
        return shader_math(tree,op,*args)
    x,y,z = [calc("MULTIPLY_ADD",value,2,-1) for value in split.outputs]
    noise = tree.nodes.new("ShaderNodeTexNoise")
    scale = tree.nodes.new("ShaderNodeVectorMath")
    scale.operation = "MULTIPLY"
    scale.inputs[1].default_value = (5,5,1.4)
    tree.links.new(coords,scale.inputs[0])
    tree.links.new(scale.outputs[0],noise.inputs["Vector"])
    noise.inputs["Scale"].default_value = 1.9
    noise.inputs["Detail"].default_value = 3.5
    noise.inputs["Distortion"].default_value = .65
    cloud = noise.outputs["Fac"]
    radius = calc("SQRT",calc("ADD",calc("MULTIPLY",x,x),calc("MULTIPLY",y,y)))
    angle = calc("ARCTAN2",y,x)
    winding = calc("LOGARITHM",calc("ADD",radius,.055),math.e)
    phase = calc("ADD",calc("MULTIPLY",angle,3),calc("MULTIPLY",winding,-5.35))
    phase = calc("MULTIPLY_ADD",cloud,1.6,phase)
    arms = calc("POWER",calc("MULTIPLY_ADD",calc("COSINE",phase),.5,.5),4)
    envelope = calc("MAXIMUM",0,calc("SUBTRACT",1,radius))
    thickness = calc("EXPONENT",calc("MULTIPLY",calc("MULTIPLY",z,z),-9))
    core = calc("EXPONENT",calc("MULTIPLY",radius,-11))
    dust = calc("ADD",calc("MULTIPLY",arms,cloud),core)
    strength = calc("MULTIPLY",calc("MULTIPLY",thickness,envelope),calc("MULTIPLY",dust,.68))
    color = ramp(tree,radius,[(0,(1,.69,.35)),(.48,(.84,.62,.39)),(.93,(.44,.56,.84))])
    tree.links.new(color,volume.inputs["Emission Color"])
    tree.links.new(strength,volume.inputs["Emission Strength"])
    return mat


def bake_hearth(cache):
    cache = cache.resolve()
    cache.mkdir(parents=True, exist_ok=True)
    with chdir(cache):
        return bake_hearth_frame(cache)


def bake_hearth_frame(cache):
    bpy.ops.mesh.primitive_cube_add(size=1)
    domain = bpy.context.object
    domain.dimensions = (1.9, .80, 1.35)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    modifier = domain.modifiers.new("Hearth convection", "FLUID")
    modifier.fluid_type = "DOMAIN"
    gas = modifier.domain_settings
    gas.cache_type = "MODULAR"
    gas.cache_resumable = True
    gas.cache_directory = str(cache.resolve())
    gas.cache_frame_end = 36
    gas.resolution_max = 80
    gas.vorticity = 1.8
    gas.flame_vorticity = 1.2
    gas.use_noise = True
    gas.noise_scale = 2
    gas.noise_strength = 1.4
    gas.noise_pos_scale = 1.35
    gas.flame_smoke = .10
    gas.burning_rate = .62
    gas.use_collision_border_top = False
    rng = random.Random(628)
    for i in range(7):
        bpy.ops.mesh.primitive_uv_sphere_add(segments=12, ring_count=8,
            location=(-.62 + i*.20, (-1)**i*.12+rng.uniform(-.04,.04), -.55+rng.uniform(-.025,.035)))
        log = bpy.context.object
        log.scale = (rng.uniform(.055,.13),rng.uniform(.035,.062),rng.uniform(.037,.068))
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        flow = log.modifiers.new("Volatiles from split oak", "FLUID")
        flow.fluid_type = "FLOW"
        source = flow.flow_settings
        source.flow_type = "FIRE"
        source.flow_behavior = "INFLOW"
        source.temperature = 1.7
        source.fuel_amount = rng.uniform(.48,1.05)
        source.surface_distance = 1
        source.use_initial_velocity = True
        source.velocity_coord = (rng.uniform(-.13,.13),rng.uniform(-.06,.06),rng.uniform(.57,1.30))
    bpy.context.view_layer.objects.active = domain
    bpy.context.scene.frame_set(1)
    result = bpy.ops.fluid.bake_data()
    if result != {"FINISHED"}:
        raise RuntimeError(f"Mantaflow bake failed in {cache}")
    base = cache / "data" / "fluid_data_0036.vdb"
    grids = {name:openvdb.read(str(base),name) for name in ("temperature","density","flame")}
    bpy.context.scene.frame_set(1)
    if bpy.ops.fluid.bake_noise() == {"FINISHED"}:
        detail = cache / "noise" / "fluid_noise_0036.vdb"
        for key in ("density","flame"):
            grid = openvdb.read(str(detail),key+"_noise")
            if grid.activeVoxelCount():
                grid.name = key
                grids[key] = grid
    if not grids["flame"].activeVoxelCount():
        raise ValueError("Empty simulated flame grid")
    frame = cache / "oak_fire.vdb"
    openvdb.write(str(frame),grids=list(grids.values()))
    return frame


def install_hearth_fire(frame):
    bpy.ops.object.volume_import(filepath=str(frame.resolve()))
    fire = bpy.context.object
    fire.name = "Hearth convection frame 36"
    fire.matrix_world = facet(7,"fire position").pose @ Matrix.Translation((-.95,-.08,.31))
    fire.data.render.step_size = .013
    mat = bpy.data.materials.new("Incandescent oak volatiles")
    mat.use_nodes = True
    tree = mat.node_tree
    tree.nodes.remove(tree.nodes["Principled BSDF"])
    gas = tree.nodes.new("ShaderNodeVolumePrincipled")
    grid = tree.nodes.new("ShaderNodeVolumeInfo")
    temperature = tree.nodes.new("ShaderNodeBlackbody")
    heat = tree.nodes.new("ShaderNodeAttribute")
    heat.attribute_name = "temperature"
    fuel = grid.outputs["Flame"]
    temperature_signal = shader_math(tree,"MULTIPLY",heat.outputs["Fac"],shader_math(tree,"MULTIPLY",fuel,.44))
    tree.links.new(mapped_range(tree,temperature_signal,1400,2600),temperature.inputs[0])
    tree.links.new(temperature.outputs[0],gas.inputs["Emission Color"])
    thin_fronts = shader_math(tree,"POWER",fuel,1.75)
    tree.links.new(shader_math(tree,"MULTIPLY",thin_fronts,19),gas.inputs["Emission Strength"])
    gas.inputs["Density"].default_value = .14
    gas.inputs["Color"].default_value = (.085,.075,.068,1)
    tree.links.new(gas.outputs[0],tree.nodes["Material Output"].inputs["Volume"])
    fire.data.materials.append(mat)
    proxy = bpy.data.objects.new("Hearth flame isosurface",bpy.data.meshes.new("Baked flame front"))
    bpy.context.scene.collection.objects.link(proxy)
    proxy.matrix_world = fire.matrix_world
    contour = proxy.modifiers.new("Incandescent gas boundary","VOLUME_TO_MESH")
    contour.object = fire
    contour.grid_name = "flame"
    contour.threshold = .13
    contour.use_smooth_shade = True
    bpy.context.view_layer.objects.active = proxy
    bpy.ops.object.modifier_apply(modifier=contour.name)
    if not proxy.data.polygons:
        raise ValueError("Empty simulated flame surface")
    proxy.data.materials.append(material("hot"))
    proxy.hide_render = True
    flame_grid = openvdb.read(str(frame),"flame")
    voxels = [(v.min,v.value) for v in flame_grid.citerOnValues() if v.value > .35 and v.count == 1]
    if not voxels:
        raise ValueError("No incandescent voxels in the hearth field")
    center = np.average([v[0] for v in voxels],axis=0,weights=[v[1] for v in voxels])
    voxel = min(voxels,key=lambda v:sum((n-c)**2 for n,c in zip(v[0],center)))
    anchor = flame_grid.transform.indexToWorld(voxel[0])
    lamp = light("Roaring oak flame core","POINT",fire.matrix_world @ Vector(anchor),(1,1,1),
                 590,size=.28,kelvin=1875)
    lamp.visible_glossy = False
    lamp.visible_transmission = False
    lamp["source"] = "hearth VDB"
    lamp["flame_voxel_value"] = voxel[1]
    lamp.data.driver_add("energy").driver.expression = "590*(1+.048*sin(frame*.43)+.028*sin(frame*.91))"


def atmosphere():
    a = Assembly("Candlelit air",collection="Atmosphere")
    a.part("room haze").rings([[(CIRCUMRADIUS*math.cos(t+math.pi/8),CIRCUMRADIUS*math.sin(t+math.pi/8),z)
                               for t in angles(8)] for z in (-.005,9.39)])
    a.part("passage haze").box(-1.48,1.48,APOTHEM+.006,PASSAGE_END+.10,-.12,3.98)
    return a


def galaxy():
    a = Assembly("Floating spiral galaxy",(.78,.88,7.15),0,"Night galaxy")
    a.pose = a.pose @ Matrix.Rotation(math.radians(-12),4,"X")
    a.part("spiral dust volume").box(-3.1,3.1,-3.1,3.1,-.27,.27)
    rng = random.Random(1867)
    for i in range(180):
        radius = math.sqrt(rng.random())*3.1
        angle = i%3*math.tau/3 + 5.35/3*math.log(radius/3.1+.055)+rng.gauss(0,.16)
        point = (radius*math.cos(angle),radius*math.sin(angle),rng.gauss(0,.062))
        size = rng.uniform(.004,.014)
        oval(a.part("pale starlight" if i%5==0 else "amber starlight","suspended motes"),point,(size,size,size),6)
    return a


def fireside_table(lights):
    a = Assembly("Armillary table",(2.21,-1.28,0),-18)
    frame(a,.74,.55,.47,"oak",.040)
    box(a.part("oak"),(0,0,.50),(.78,.59,.065))
    for j,(color,w,angle) in enumerate((("walnut calf",.34,-9),("forest calf",.31,6),("oxblood calf",.285,-4))):
        binding = a.part(color,f"volume {j} boards and spine")
        paper = a.part("aged pages",f"volume {j} leaves")
        bands = a.part("brass",f"volume {j} tooling")
        depth = .205+.011*(2-j)
        for dz in (.003,.046):
            box(binding,(0,0,dz),(w,depth,.006))
        box(paper,(0,.005,.0245),(w-.012,depth-.021,.037))
        spine = [(0,-depth/2+.008,.0245)]
        def spine_section(x,extra):
            return [(x,spine[0][1]-(.012+extra)*math.cos(t),.0245+(.0245+extra)*math.sin(t))
                    for t in np.linspace(-math.pi/2,math.pi/2,13)]
        binding.rings([spine_section(-w*.5,0),spine_section(w*.5,0)])
        for ratio in (-.39,-.23,.23,.39):
            x = w*ratio
            binding.rings([spine_section(x+d,r) for d,r in ((-.006,0),(-.003,.0025),(.003,.0025),(.006,0))])
            for side in (-1,1):
                pipe(bands,spine_section(x+side*.008,.0005),.00065,5)
        pose = Matrix.Translation((-.125+.008*math.sin(j),-.02,.533+j*.049)) @ Matrix.Rotation(math.radians(angle),4,"Z")
        for part in (binding,paper,bands):
            part.verts = [tuple(pose @ Vector(v)) for v in part.verts]
    candlestick(a,-.12,.198,.533,.47,lights,"reading")
    lathe(a.part("brass"),.19,.02,[(.533,.082),(.55,.09),(.58,.038),(.65,.026),(.67,.057)])
    center = Vector((.19,.02,.813))
    for incline,azimuth,r in ((0,0,.125),(90,0,.145),(68,54,.136),(33,28,.139)):
        tilt = Matrix.Rotation(math.radians(azimuth),3,"Z") @ Matrix.Rotation(math.radians(incline),3,"X")
        path = [center + tilt @ Vector((r*math.cos(t),r*math.sin(t),0)) for t in angles(64)]
        pipe(a.part("brass"),path+path[:1],.006,8)
    oval(a.part("gilt"),center,(.035,.035,.035),16)
    return a


def wood_basket():
    a = facet(7,"Wicker billet basket")
    a.pose = a.pose @ Matrix.Translation((-1.61,-1.17,0))
    rng = random.Random(601)
    for j in range(11):
        z = .032+j*.026
        path = [((.28+z*.16)*math.cos(t),(.19+z*.13)*math.sin(t),z+.004*math.sin(12*t)) for t in angles(72)]
        pipe(a.part("carving"),path+path[:1],.015,6)
    for t in angles(18):
        pipe(a.part("walnut"),[(.28*math.cos(t),.19*math.sin(t),.017),
                               (.33*math.cos(t),.23*math.sin(t),.32)],.011)
    for j in range(8):
        x = rng.uniform(-.16,.16)
        z = .112+.035*j
        pipe(a.part("oak"),[(x-.07,-.18,z),(x+.06,.17,z+.045)],.057,7)
    return a


def fresco_finish(mat, shader, plate):
    tree = mat.node_tree
    coords = tree.nodes.new("ShaderNodeTexCoord")
    split = tree.nodes.new("ShaderNodeSeparateXYZ")
    tree.links.new(coords.outputs["Object"],split.inputs[0])
    chart = tree.nodes.new("ShaderNodeCombineXYZ")
    tree.links.new(shader_math(tree,"MULTIPLY_ADD",split.outputs["X"],1/(2*HALF_FACET),.5),chart.inputs["X"])
    tree.links.new(shader_math(tree,"MULTIPLY_ADD",split.outputs["Z"],1/4.05,-4.10/4.05),chart.inputs["Y"])
    tree.links.new(chart.outputs[0],plate.inputs["Vector"])
    plate.extension = "EXTEND"
    flake = tree.nodes.new("ShaderNodeTexNoise")
    tree.links.new(coords.outputs["Object"],flake.inputs["Vector"])
    flake.inputs["Scale"].default_value = 2.8
    flake.inputs["Detail"].default_value = 6
    flake.inputs["Roughness"].default_value = .76
    weather = shader_math(tree,"MULTIPLY_ADD",flake.outputs["Fac"],1.65,-.82)
    height = shader_math(tree,"ADD",split.outputs["Z"],weather)
    mask = mapped_range(tree,shader_math(tree,"MULTIPLY_ADD",height,1.9,-8.10),0,.88)
    color = shader.inputs["Base Color"].links[0].from_socket
    pigment = tree.nodes.new("ShaderNodeMixRGB")
    tree.links.new(mask,pigment.inputs[0])
    tree.links.new(color,pigment.inputs[1])
    tree.links.new(plate.outputs["Color"],pigment.inputs[2])
    tree.links.new(pigment.outputs[0],shader.inputs["Base Color"])


def material(name):
    existing = bpy.data.materials.get(name)
    if existing:
        return existing
    if name.endswith(("volume","haze")):
        return volume_material(name)
    mat = bpy.data.materials.new(name)
    color = PALETTE["plank"+name[-1]] if name.startswith("plank") else PALETTE[name]
    mat.use_nodes = True
    mat.diffuse_color = (*color, 1)
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    shader = nodes.get("Principled BSDF")
    shader.inputs["Base Color"].default_value = (*color, 1)
    shader.inputs["Roughness"].default_value = .70
    wood = name.startswith("plank") or name in WOOD_SCANS or name == "charred bark"
    stone = name.startswith("stone") or name in STONE_SCANS or name in ("limestone", "ashlar", "moulding", "brick", "vault", "lapis", "freestone", "hewn", "flint", "cinder", "burnstone", "soot")
    cloth = name in FABRIC_SCANS or name in ("rug", "olive", "wine", "canvas", "sage", "woven carpet", "painted tapestry", "floral oil")
    scans = SCAN_SETS.get(scan_for(name))
    if scans:
        scanned_surface(mat, shader, name, scans)
        return mat
    if name=="celestial fresco":
        substrate = material("north ashlar")
        bpy.data.materials.remove(mat)
        mat = substrate.copy()
        mat.name = name
        tree = mat.node_tree
        shader = tree.nodes["Principled BSDF"]
        mapping = tree.nodes.new("ShaderNodeMapping")
        mapping.inputs["Scale"].default_value = (2*HALF_FACET*.58,5.68*.58,1)
        mapping.inputs["Location"].default_value = (-HALF_FACET*.58,2.90*.58,0)
        tree.links.new(tree.nodes.new("ShaderNodeTexCoord").outputs["UV"],mapping.inputs["Vector"])
        for node in list(tree.nodes):
            if node.type=="TEX_IMAGE":
                tree.links.new(mapping.outputs[0],node.inputs["Vector"])
        plate = tree.nodes.new("ShaderNodeTexImage")
        plate.image = TEXTURE_IMAGES.get(PLATES[name]) or texture("stone",color,name)[0]
        fresco_finish(mat,shader,plate)
        return mat
    if wood or stone or cloth or name in PLATES:
        kind = "wood" if wood else "stone" if stone else "textile"
        tex = nodes.new("ShaderNodeTexImage")
        grain = nodes.new("ShaderNodeTexImage")
        plate = TEXTURE_IMAGES.get(PLATES.get(name))
        tex.image,grain.image = texture(kind,color,name)
        if plate:
            tex.image = plate
        links.new(tex.outputs["Color"], shader.inputs["Base Color"])
        normal = nodes.new("ShaderNodeNormalMap")
        links.new(grain.outputs["Color"],normal.inputs["Color"])
        links.new(normal.outputs["Normal"],shader.inputs["Normal"])
    if wood:
        shader.inputs["Roughness"].default_value = .36 + .009*int(name[-1]) if name.startswith("plank") else .35
        shader.inputs["Coat Weight"].default_value = .14
        shader.inputs["Coat Roughness"].default_value = .25
    if name.startswith("plank"):
        roughness = .16 if "lane" in name else .30 if "edge" in name else .22
        shader.inputs["Roughness"].default_value = roughness + .003*(int(name[-1])-3)
        shader.inputs["Anisotropic"].default_value = .35
        shader.inputs["Coat IOR"].default_value = 1.32
        shader.inputs["IOR"].default_value = 1.44
        tangent = nodes.new("ShaderNodeTangent")
        tangent.direction_type = "UV_MAP"
        links.new(tangent.outputs[0], shader.inputs["Tangent"])
        shader.inputs["Anisotropic Rotation"].default_value = .25
        shader.inputs["Coat Weight"].default_value = .28
        shader.inputs["Coat Roughness"].default_value = .16
        normal.inputs["Strength"].default_value = .72
    if stone:
        shader.inputs["Roughness"].default_value = .86
    if cloth:
        shader.inputs["Sheen Weight"].default_value = 1.0 if name == "olive" else .35
    if name in ("olive","wine"):
        shader.inputs["Sheen Tint"].default_value = (.24,.30,.077,1) if name=="olive" else (.45,.091,.065,1)
        nap = nodes.new("ShaderNodeTexNoise")
        nap.inputs["Scale"].default_value = 85
        nap.inputs["Detail"].default_value = 2.5
        roughness = shader_math(mat.node_tree,"MULTIPLY_ADD",nap.outputs["Fac"],.31,.49)
        links.new(roughness,shader.inputs["Roughness"])
        bump = nodes.new("ShaderNodeBump")
        bump.inputs["Strength"].default_value = .18
        bump.inputs["Distance"].default_value = .0025
        links.new(nap.outputs["Fac"],bump.inputs["Height"])
        links.new(normal.outputs[0],bump.inputs["Normal"])
        links.new(bump.outputs[0],shader.inputs["Normal"])
    if name in METAL_SCANS:
        shader.inputs["Metallic"].default_value = .78
        shader.inputs["Roughness"].default_value = .32
    if name in ("flame", "ember", "hot", "amber"):
        shader.inputs["Emission Color"].default_value = (*color, 1)
        shader.inputs["Emission Strength"].default_value = {"flame":96, "ember":2.2, "hot":5.0, "amber":2.5}[name]
        if name in ("ember","hot"):
            coords = nodes.new("ShaderNodeTexCoord")
            separate = nodes.new("ShaderNodeSeparateXYZ")
            ramp = nodes.new("ShaderNodeValToRGB")
            for stop,position,factor in zip(ramp.color_ramp.elements,(0,1),(1.0,.23)):
                stop.position = position
                stop.color = (color[0]*factor,color[1]*factor**1.6,color[2]*factor**2,1)
            links.new(coords.outputs["Generated"],separate.inputs[0])
            links.new(separate.outputs["Z"],ramp.inputs[0])
            links.new(ramp.outputs[0],shader.inputs["Emission Color"])
    if name == "aged pages":
        page = nodes.new("ShaderNodeTexWave")
        page.bands_direction = "Z"
        page.inputs["Scale"].default_value = 145
        page.inputs["Distortion"].default_value = 1.9
        tooth = nodes.new("ShaderNodeBump")
        tooth.inputs["Distance"].default_value = .00032
        links.new(page.outputs["Fac"],tooth.inputs["Height"])
        links.new(tooth.outputs[0],shader.inputs["Normal"])
    if name == "wax":
        shader.inputs["Subsurface Weight"].default_value = .70
        shader.inputs["Subsurface Radius"].default_value = (.04,.022,.008)
        shader.inputs["Subsurface Scale"].default_value = 1
        shader.inputs["Roughness"].default_value = .39
    optical_surface = shader.outputs[0]
    if name == "seeded lantern glass":
        shader.inputs["Transmission Weight"].default_value = .92
        shader.inputs["IOR"].default_value = 1.52
        shader.inputs["Roughness"].default_value = .14
        coords = nodes.new("ShaderNodeTexCoord").outputs["Object"]
        wave = nodes.new("ShaderNodeTexNoise")
        links.new(coords,wave.inputs["Vector"])
        wave.inputs["Scale"].default_value = 32
        seeds = nodes.new("ShaderNodeTexVoronoi")
        links.new(coords,seeds.inputs["Vector"])
        seeds.inputs["Scale"].default_value = 125
        pinholes = shader_math(mat.node_tree,"LESS_THAN",seeds.outputs["Distance"],.16)
        bump = nodes.new("ShaderNodeBump")
        bump.inputs["Distance"].default_value = .00042
        links.new(shader_math(mat.node_tree,"MULTIPLY_ADD",pinholes,.36,wave.outputs["Fac"]),bump.inputs["Height"])
        links.new(bump.outputs[0],shader.inputs["Normal"])
        clear = nodes.new("ShaderNodeBsdfGlass")
        clear.inputs["Color"].default_value = (.98,.955,.91,1)
        clear.inputs["Roughness"].default_value = .14
        clear.inputs["IOR"].default_value = 1.52
        links.new(bump.outputs[0],clear.inputs["Normal"])
        bubbles = nodes.new("ShaderNodeMixShader")
        links.new(mapped_range(mat.node_tree,pinholes,.045,.82),bubbles.inputs[0])
        links.new(clear.outputs[0],bubbles.inputs[1])
        links.new(shader.outputs[0],bubbles.inputs[2])
        optical_surface = bubbles.outputs[0]
    if name in ("seeded lantern glass","glass"):
        shadow = nodes.new("ShaderNodeMixShader")
        links.new(nodes.new("ShaderNodeLightPath").outputs["Is Shadow Ray"],shadow.inputs[0])
        links.new(optical_surface,shadow.inputs[1])
        through = nodes.new("ShaderNodeBsdfTransparent")
        through.inputs[0].default_value = (.95,.91,.84,1) if name=="seeded lantern glass" else (.93,.95,.96,1)
        links.new(through.outputs[0],shadow.inputs[2])
        links.new(shadow.outputs[0],nodes["Material Output"].inputs["Surface"])
    if name == "glass":
        shader.inputs["Transmission Weight"].default_value = 1
        shader.inputs["IOR"].default_value = 1.52
        shader.inputs["Roughness"].default_value = .055
    if name in ("graphite","fire iron"):
        shader.inputs["Roughness"].default_value = .50
    if name in ("charcoal", "ember"):
        ember_surface(mat, shader, name == "charcoal")
    if name in ("vault", "hewn", "freestone"):
        masonry_surface(mat, shader, tex, name)
    if name in ("floral oil", "painted tapestry", "woven carpet"):
        shader.inputs["Roughness"].default_value = .43 if name == "floral oil" else .91
        shader.inputs["Sheen Weight"].default_value = .12 if name == "floral oil" else .40
    if name in ("woven carpet","painted tapestry"):
        textile_finish(mat,shader,tex.outputs["Color"],name)
    if name == "star finial":
        shader.inputs["Metallic"].default_value = .95
    if name in ("pale starlight", "amber starlight"):
        shader.inputs["Emission Color"].default_value = (*color, 1)
        shader.inputs["Emission Strength"].default_value = 2.2
    if name == "powder ash":
        shader.inputs["Roughness"].default_value = .96
    if name == "blown glass":
        shader.inputs["Transmission Weight"].default_value = .65
        shader.inputs["Metallic"].default_value = .28
        shader.inputs["Roughness"].default_value = .14
    return mat


def map_surface(mesh, key):
    timber = key.startswith("plank") or key in ("walnut", "oak", "carving")
    corners = np.empty(len(mesh.loops), dtype=np.int32)
    mesh.loops.foreach_get("vertex_index", corners)
    xyz = np.empty(len(mesh.vertices)*3, np.float32)
    mesh.vertices.foreach_get("co", xyz)
    coords = xyz.reshape(-1, 3)[corners]
    normals = np.empty(len(mesh.polygons)*3, np.float32)
    mesh.polygons.foreach_get("normal", normals)
    counts = np.empty(len(mesh.polygons), np.int32)
    mesh.polygons.foreach_get("loop_total", counts)
    axis = np.repeat(abs(normals.reshape(-1, 3)).argmax(axis=1), counts)
    uv = np.stack([np.where(axis == 0, coords[:, 1], coords[:, 0]),
                   np.where(axis == 2, coords[:, 1], coords[:, 2])], axis=1)
    if key in ("woven carpet", "painted tapestry", "floral oil", "celestial fresco"):
        if key == "woven carpet":
            uv = coords[:, [0, 1]]
        else:
            uv = coords[:, [0, 2]]
        if key == "celestial fresco":
            uv = np.stack([.5+coords[:,0]/(2*HALF_FACET),(coords[:,2]-2.90)/5.68],axis=1)
        else:
            uv = (uv - uv.min(axis=0)) / np.maximum(np.ptp(uv, axis=0), .00001)
    elif key.startswith("plank") and scan_for(key) in SCAN_SETS:
        uv = uv[:, ::-1] * (.40, .56)
        uv += (int(key[-1])*.173, int(key[-1])*.367)
    elif key in ("olive","wine"):
        uv *= 12
    elif key in ("wool","leather welt"):
        uv *= 2.5
    elif key in ("vault","vault plaster"):
        uv = coords[:, :2] * .46
    else:
        uv *= (1.35, .47) if timber else (.58, .58)
    mesh.uv_layers.new(name="Craft coordinates").data.foreach_set("uv", uv.ravel())


class Assembly:
    def __init__(self, name, at=(0, 0, 0), angle=0, collection="Chamber"):
        self.name = name
        self.collection = collection
        self.pose = Matrix.Translation(Vector(at)) @ Matrix.Rotation(math.radians(angle), 4, "Z")
        self.parts = {}
        self.objects = []

    def part(self, material_name, label=""):
        key = material_name, label
        if key not in self.parts:
            self.parts[key] = Mesh(" ".join(filter(None, (self.name, label, material_name))))
        return self.parts[key]

    def rescale(self, scale):
        self.pose = self.pose @ Matrix.Diagonal(Vector((*scale, 1)))

    def world(self, xyz):
        return self.pose @ Vector(xyz)

    def build(self, scene):
        collection = bpy.data.collections.get(self.collection)
        if not collection:
            collection = bpy.data.collections.new(self.collection)
            scene.collection.children.link(collection)
        self.root = bpy.data.objects.new(self.name, None)
        collection.objects.link(self.root)
        self.root.matrix_world = self.pose
        for (key, label), mesh in self.parts.items():
            if not mesh.faces:
                continue
            obj = mesh.build(scene)
            scene.collection.objects.unlink(obj)
            collection.objects.link(obj)
            obj.parent = self.root
            if key == "flame":
                obj.visible_shadow = False
            finish = material(key)
            obj.data.materials.append(finish)
            if any(node.type == "TEX_IMAGE" for node in finish.node_tree.nodes):
                map_surface(obj.data, key)
            if "foot " in label or key in ("wool","blown glass","painted tapestry","olive", "wine", "wax", "flame", "hot", "ember"):
                obj.data.polygons.foreach_set("use_smooth", np.ones(len(obj.data.polygons), dtype=bool))
            self.objects.append(obj)
        return self


def facet(index, title, collection=None):
    angle = index * math.pi / 4
    return Assembly(title, (-APOTHEM*math.sin(angle), APOTHEM*math.cos(angle), 0),
                    index*45, collection or ("Facet " + FACETS[index]))


def clip_polygon(poly, axis, limit, sign):
    result = []
    for a, b in zip(poly[-1:] + poly[:-1], poly):
        da, db = sign*(a[axis]-limit), sign*(b[axis]-limit)
        if (da > 0) != (db > 0):
            t = da / (da-db)
            result.append(tuple(v + t*(w-v) for v, w in zip(a, b)))
        if db >= 0:
            result.append(b)
    return result


def floorboards():
    a = Assembly("Quarter-sawn oak boards")
    polygon = [(CIRCUMRADIUS*math.cos(t+math.pi/8), CIRCUMRADIUS*math.sin(t+math.pi/8)) for t in angles(8)]
    rng = random.Random(201)
    for footprint in (polygon, [(-1.15, APOTHEM), (1.15, APOTHEM), (1.15, PASSAGE_END), (-1.15, PASSAGE_END)]):
        a.part("walnut", "subfloor").slab([(x,y,-.004) for x,y in footprint], .145)
        x = -5.55
        while x < APOTHEM:
            width = rng.uniform(.25, .40)
            strip = clip_polygon(clip_polygon(footprint, 0, x+.0015, 1), 0, x+width-.0015, -1)
            y = -8.1 + rng.uniform(-2, 0)
            while y < PASSAGE_END:
                end = y + rng.uniform(1.65, 3.6)
                board = clip_polygon(clip_polygon(strip, 1, y+.0015, 1), 1, end-.0015, -1)
                if len(board) >= 3:
                    center = np.mean(board, axis=0)
                    slope = math.tan(math.radians(rng.uniform(-.8, .8)))
                    top = [(u, v, (u-center[0])*slope) for u,v in board]
                    finish = "lane" if abs(x) < 1.15 else "edge" if abs(x) > 3.65 else "field"
                    board_mesh = a.part(f"plank{finish}{rng.randrange(7)}")
                    board_mesh.rings([[(u,v,-.005) for u,v in board],
                                      [(u,v,h-.002) for u,v,h in top],
                                      [(u+.002*np.sign(center[0]-u),v+.002*np.sign(center[1]-v),h) for u,v,h in top]])
                y = end
            x += width
    return a


class Arch:
    def __init__(self, half, sill, spring, peak, segmental=False):
        self.half, self.sill, self.spring, self.peak = half, sill, spring, peak
        self.rise = peak-spring
        self.segmental = segmental

    def width_at(self, z):
        if z >= self.peak:
            return 0
        if z <= self.spring:
            return self.half
        if self.segmental:
            r = (self.half**2 + self.rise**2)/(2*self.rise)
            return math.sqrt(max(0, r*r-(r+z-self.peak)**2))
        if self.rise < self.half:
            return self.half * Arch(1,0,0,1.14).width_at(1.14*(z-self.spring)/self.rise)
        shift = (self.rise**2-self.half**2)/(2*self.half)
        return math.sqrt(max(0, (self.half+shift)**2-(z-self.spring)**2))-shift

    def path(self, steps=48):
        if self.segmental:
            r = (self.half**2+self.rise**2)/(2*self.rise)
            return [(x, self.peak-r+math.sqrt(r*r-x*x)) for x in np.linspace(-self.half,self.half,steps+1)]
        return profile(self.half, self.rise, self.spring, steps)

    def border(self):
        return [(-self.half,self.sill), *self.path(), (self.half,self.sill)]


class TudorArch(Arch):
    def __init__(self, half, sill, spring, peak):
        super().__init__(half, sill, spring, peak)
        self.knee = .245 * half
        self.knee_x = half - self.knee
        self.crown_x = -.36 * half
        dx = self.knee_x - self.crown_x
        low, high = 0.0, half * 30
        for _ in range(52):
            drop = (low + high) / 2
            if math.hypot(dx, drop) + self.knee > math.hypot(self.crown_x, drop + self.rise):
                low = drop
            else:
                high = drop
        self.crown_z = spring - high
        self.radius = math.hypot(self.crown_x, peak - self.crown_z)
        self.join_z = spring + self.knee * high / math.hypot(dx, high)

    def width_at(self, z):
        if z <= self.spring:
            return self.half
        if z >= self.peak:
            return 0
        if z < self.join_z:
            return self.knee_x + math.sqrt(max(0, self.knee**2 - (z-self.spring)**2))
        return self.crown_x + math.sqrt(max(0, self.radius**2 - (z-self.crown_z)**2))

    def path(self, steps=48):
        heights = [self.spring + self.rise * math.sin(t) for t in np.linspace(0, math.pi/2, steps//2+1)]
        side = [(self.width_at(z), z) for z in heights]
        return [(-x,z) for x,z in side] + side[-2::-1]

    def expanded(self, amount):
        return TudorArch(self.half + amount, self.sill, self.spring, self.peak + amount)


WALL_ARCH = Arch(HALF_FACET, 0, 5.65, 8.30)
PORTAL = Arch(1.15, 0, 2.11, 3.87)
LANCET = Arch(1.275, .78, 5.35, 7.55)
FIREBOX = TudorArch(1.525, .18, 1.40, 2.03)
BLIND = Arch(1.36, .16, 3.52, 5.76)
DOOR = Arch(.88, 0, 1.91, 2.85)
NICHE = Arch(1.13, .22, 2.80, 4.35)


def stone_wall(a, width, height, depth, opening=None, octagonal=False, seed=0):
    rng = random.Random(seed)
    row_height = .275 if octagonal else .235
    def outer(z):
        return WALL_ARCH.width_at(z) if octagonal else width
    def outer_point(x, y, z):
        if octagonal:
            x += math.copysign(y*math.tan(math.pi/8)*max(0, (abs(x)-1.6)/(HALF_FACET-1.6)), x)
        return (x, y, z)
    for row in range(math.ceil(height/row_height)):
        bottom, top = row*row_height, min(height,(row+1)*row_height)
        xs = [-width]
        x = -width - rng.uniform(.05,.64)
        while x < width:
            x += rng.uniform(.47,.89)
            if -width+.105 < x < width-.105:
                xs.append(x)
        xs.append(width)
        for left, right in zip(xs, xs[1:]):
            facing = a.part(f"stone{rng.choices(range(7), (1,2,4,7,5,3,1))[0]}")
            divisions = {bottom, top}
            if opening:
                divisions.update(z for z in (opening.sill, opening.spring, opening.peak) if bottom < z < top)
            if octagonal and bottom < WALL_ARCH.spring < top:
                divisions.add(WALL_ARCH.spring)
            def spans(z, cut):
                edge = outer(z)
                if cut:
                    hole = opening.width_at(z)
                    return [(-edge,-hole),(hole,edge)]
                return [(-edge,edge)]
            levels = sorted(divisions)
            for z0, z1 in zip(levels, levels[1:]):
                cut = opening and opening.sill <= (z0+z1)/2 < opening.peak
                detail = 4 if (cut and z1 > opening.spring) or (octagonal and z1 > WALL_ARCH.spring) else 1
                zs = np.linspace(z0, z1, detail+1)
                bands = [spans(z,cut) for z in zs]
                for side in range(len(bands[0])):
                    poly = [(pair[side][0], z) for pair,z in zip(bands,zs)]
                    poly += [(pair[side][1], z) for pair,z in reversed(list(zip(bands,zs)))]
                    poly = clip_polygon(clip_polygon(poly,0,left,1),0,right,-1)
                    if len(poly) < 3 or max(p[0] for p in poly)-min(p[0] for p in poly)<.0001:
                        continue
                    cx,cz = (sum(p[i] for p in poly)/len(poly) for i in (0,1))
                    front = -rng.uniform(.0005,.004)
                    def course(shape,front_y,back_y,chamfer=True):
                        if len(shape)<3 or back_y<=front_y:
                            return
                        rings = ((.981,front_y),(1,front_y+.009),(1,back_y)) if chamfer else ((1,front_y),(1,back_y))
                        facing.rings([[outer_point(cx+(u-cx)*shrink,y,cz+(z-cz)*shrink) for u,z in shape]
                                      for shrink,y in rings])
                    if opening is FIREBOX and z0 >= FIREBOX.peak:
                        course(poly,front,.18)
                        course(poly,.50,depth,False)
                        for sign in (-1,1):
                            course(clip_polygon(poly,0,sign*.23,sign),.18,.50,False)
                    elif opening is LANCET and z1<=LANCET.sill:
                        course(poly,.41,depth,False)
                        for sign in (-1,1):
                            course(clip_polygon(poly,0,sign*LANCET.half,sign),front,.41)
                    else:
                        course(poly,front,depth)


def arch_trim(a, arch, breadth, depth=.16, moulded=True):
    outer = Arch(arch.half+breadth,arch.sill,arch.spring,arch.peak+breadth,arch.segmental)
    for sign in (-1,1):
        rows = max(1,round((arch.spring-arch.sill)/.33))
        for j in range(rows):
            dz = (arch.spring-arch.sill)/rows
            box(a.part("limestone"), (sign*(arch.half+breadth/2), .012-depth/2, arch.sill+(j+.5)*dz),
                (breadth,depth,dz-.003))
    inner, rim = arch.path(40), outer.path(40)
    for i in range(0,40,2):
        poly = inner[i:i+3]+list(reversed(rim[i:i+3]))
        center = np.mean(poly,axis=0)
        a.part("moulding" if i in (18,20) else "limestone").rings(
            [[(x,y,z) for x,z in (center+(np.array(poly)-center)*factor)]
             for factor,y in ((.978,-depth+.012),(1,-depth+.023),(1,.012))])
    if moulded:
        for fraction,r in ((.10,.027),(.45,.038),(.94,.047)):
            mould = Arch(arch.half+breadth*fraction,arch.sill,arch.spring,arch.peak+breadth*fraction)
            pipe(a.part("moulding"), [(x,-depth-.002,z) for x,z in mould.border()],r,10)


def panel(a, arch, mat, depth):
    a.part(mat).rings([[(x,d,z) for x,z in arch.border()] for d in (depth,depth+.025)])


def rosette(a, mat, center, radius, mapper, points=8, phase=0):
    x,z = center
    outline = [mapper(x+radius*(1 if i%2==0 else .35)*math.cos(t+phase),
                      z+radius*(1 if i%2==0 else .35)*math.sin(t+phase)) for i,t in enumerate(angles(2*points))]
    a.part(mat).face(outline)


def window(a, arch, depth, ornate):
    pane = Arch(arch.half-.065,arch.sill+.025,arch.spring,arch.peak-.11)
    for (x,z),(u,h),(v,k),(s,j) in zip(arch.border(),arch.border()[1:],pane.border(),pane.border()[1:]):
        a.part("limestone","splay").face([(x,.006,z),(u,.006,h),(s,depth,j),(v,depth,k)])
    a.part("limestone","sill").face([(-arch.half,0,arch.sill),(arch.half,0,arch.sill),
                                      (pane.half,depth,pane.sill),(-pane.half,depth,pane.sill)])
    if ornate:
        for j,(x,z,width) in enumerate(((0,pane.sill,2.27),(-.41,4.81,.22),(.41,4.81,.26),(0,6.24,.32))):
            snow = a.part("snow","wind-packed ledges")
            rings = []
            for u in np.linspace(-1,1,25):
                thickness = .022+.048*(1-u*u)*(.8+.2*math.sin(11*u+j))
                rings.append([(x+u*width/2,depth+.075+.095*math.cos(t),z+.014+thickness*math.sin(t)) for t in angles(12)])
            snow.rings(rings)
        span = 2*pane.half/3
        for i in (-1,0,1):
            x = i*span
            sub = Arch(span/2,pane.sill,4.78,5.60+.13*(i==0))
            for dx,r,dy in ((0,.052,.096),(-.040,.021,.070),(.040,.021,.070)):
                pipe(a.part("moulding"),[(x+u+dx,depth-dy,z) for u,z in sub.border()],r,12)
            for side in (-1,1):
                points = [(x+side*span*u,depth-.095,sub.peak+v)
                          for u,v in ((.42,-.47),(.31,-.39),(.19,-.36),(.11,-.40),(.16,-.27),(.14,-.19),(0,-.061))]
                pipe(a.part("limestone","trefoil cusps"),points,.032,10)
        for side in (-1,1):
            quatrefoil(a.part("moulding"),lambda u,z:(u,depth-.097,z),side*.50,5.99,.30,.049)
        for radius,stroke in ((.43,.042),(.49,.029)):
            path = [(radius*math.cos(t),depth-.10,6.68+radius*math.sin(t)) for t in angles(72)]
            pipe(a.part("moulding"),path+path[:1],stroke,10)
        path = []
        for t in np.linspace(0,math.tau,121):
            r = .325+.082*math.cos(6*t)
            path.append((r*math.cos(t),depth-.098,6.68+r*math.sin(t)))
        pipe(a.part("moulding","sexfoil rose"),path,.032,10)
    pane_outline = pane.border()
    rng = random.Random(193)
    dx,dz = .086,.148
    row = 0
    z = pane.sill
    glass = a.part("glass","crown glass quarries")
    lead = a.part("graphite","oxidized lead cames")
    while z < pane.peak+dz:
        for i in range(-math.ceil(pane.half/(2*dx))-1,math.ceil(pane.half/(2*dx))+2):
            x = (2*i+row%2)*dx
            diamond = [(x,z-dz),(x+dx,z),(x,z+dz),(x-dx,z)]
            if not all(pane.sill <= h <= pane.peak and abs(u)<=pane.width_at(h) for u,h in diamond):
                polygon = pane_outline
                for sign_x,sign_z in ((1,1),(-1,1),(-1,-1),(1,-1)):
                    clipped = []
                    for v,w in zip(polygon[-1:]+polygon[:-1],polygon):
                        d = sign_x*(v[0]-x)/dx+sign_z*(v[1]-z)/dz-1
                        e = sign_x*(w[0]-x)/dx+sign_z*(w[1]-z)/dz-1
                        if (d>0)!=(e>0):
                            clipped.append(tuple(m+(n-m)*d/(d-e) for m,n in zip(v,w)))
                        if e<=0:
                            clipped.append(w)
                    polygon = clipped
                diamond = polygon
            if len(diamond)<3:
                continue
            area = sum(u*k-v*h for (u,h),(v,k) in zip(diamond,diamond[1:]+diamond[:1]))
            if abs(area)<.000001:
                continue
            if area < 0:
                diamond.reverse()
            sx,sz = (rng.uniform(-.024,.024) for _ in range(2))
            face = [(u,depth+(u-x)*sx+(h-z)*sz,h) for u,h in diamond]
            glass.rings([[(u,y+.004,h) for u,y,h in face],face])
            for v,w in zip(diamond,diamond[1:]+diamond[:1]):
                if v[0] < w[0] and math.dist(v,w)>.001:
                    pipe(lead,[(u,depth-.005,h) for u,h in (v,w)],.005,6)
        z += dz
        row += 1
    for z in np.arange(pane.sill+.38,pane.peak,.38):
        extent = pane.width_at(z)
        pipe(a.part("graphite","saddle bars"),[(-extent,depth-.019,z),(extent,depth-.019,z)],.011)


def leaf(a, mat, start, end, width, normal=(0,-1,0)):
    p, q, n = Vector(start), Vector(end), Vector(normal)
    side = (q-p).cross(n).normalized()*width
    mid = p.lerp(q,.47)
    ridge = mid+n*width*.20
    for s in (-1,1):
        a.part(mat).face([p,mid+s*side,q,ridge])


def corner_pier(index):
    t = math.pi/8 + index*math.pi/4
    front = "Corner piers"
    a = Assembly(f"Respond {index+1:02}",(CIRCUMRADIUS*math.cos(t),CIRCUMRADIUS*math.sin(t),0),
                 math.degrees(t),front)
    lathe(a.part("limestone"),0,0,[(0,.355),(.12,.355),(.14,.37),(.20,.37),(.24,.32),(.32,.31),
                                  (.35,.33),(.41,.32),(.45,.275),(4.87,.275),(4.91,.32),(5.12,.38),
                                  (5.15,.41),(5.20,.41)],16)
    for u in angles(8):
        x,y = .228*math.cos(u),.228*math.sin(u)
        lathe(a.part("moulding"),x,y,[(.42,.106),(.46,.119),(.49,.113),(.52,.086),
                                      (4.84,.086),(4.88,.109),(4.92,.113),(4.95,.09)],12)
        for d in (-.15,.15):
            leaf(a,"moulding",(x*1.12,y*1.12,4.92),
                 (.37*math.cos(u+d),.37*math.sin(u+d),5.12),.052,(math.cos(u),math.sin(u),0))
    for mesh in a.parts.values():
        mesh.verts = [(x,y,float(np.interp(z,[0,.41,4.87,5.20],[0,.38,5.37,5.65]))) for x,y,z in mesh.verts]
    return a


def vault_point(index, u, t):
    edge = WALL_ARCH.spring+arch_height(u,HALF_FACET,WALL_ARCH.rise)
    arc = arch_height(t,1,1.34)/1.34
    z = edge + (9.38-edge)*arc
    x,y = t*u*HALF_FACET,t*APOTHEM
    theta = index*math.pi/4
    return Vector((x*math.cos(theta)-y*math.sin(theta),x*math.sin(theta)+y*math.cos(theta),z))


def vault():
    a = Assembly("Lierne vault and central foliate boss",collection="Vault")
    for i in range(8):
        us = np.sin(np.linspace(-math.pi/2,math.pi/2,39))
        ts = np.sin(np.linspace(0,math.pi/2,31))
        for u,v in zip(us,us[1:]):
            for r,s in zip(ts,ts[1:]):
                a.part("vault" if i%3 else "vault plaster").face([vault_point(i,w,t) for w,t in ((u,r),(v,r),(v,s),(u,s))])
        def rib(points, label, scale=1):
            core = a.part("limestone",label)
            rolls = a.part("moulding",label)
            spine = [p-Vector((0,0,.068*scale)) for p in points]
            pipe(core,spine,.104*scale,14)
            pipe(rolls,[p-Vector((0,0,.13*scale)) for p in spine],.060*scale,12)
            for side in (-1,1):
                flank = []
                for j,p in enumerate(spine):
                    tangent = spine[min(j+1,len(spine)-1)]-spine[max(0,j-1)]
                    normal = Vector((-tangent.y,tangent.x,0)).normalized()
                    flank.append(p+normal*(side*.080*scale)-Vector((0,0,.061*scale)))
                pipe(rolls,flank,.040*scale,10)
        rib([vault_point(i,u,1) for u in us],"wall ribs")
        rib([vault_point(i,1,t) for t in ts],"diagonal ribs")
        rib([vault_point(i,0,t) for t in ts],"ridge ribs",.76)
        for sign in (-1,1):
            path = []
            for f in np.sin(np.linspace(0,math.pi/2,37)):
                t = .55+.45*f
                path.append(vault_point(i,sign*f/t,t))
            rib(path,"tiercerons",.80)
        boss = vault_point(i,0,.55)-Vector((0,0,.13))
        oval(a.part("limestone","secondary bosses"),boss,(.22,.22,.16),24)
        for t in angles(8):
            leaf(a,"moulding",boss+Vector((.21*math.cos(t),.21*math.sin(t),.005)),
                 boss+Vector((.045*math.cos(t+.30),.045*math.sin(t+.30),-.14)),.052,(0,0,-1))
    oval(a.part("limestone","central boss"),(0,0,9.20),(.50,.50,.24),32)
    for t in angles(12):
        leaf(a,"gilt",(.45*math.cos(t),.45*math.sin(t),9.13),(.10*math.cos(t+.32),.10*math.sin(t+.32),8.98),
             .087,(0,0,-1))
    oval(a.part("gilt"),(0,0,8.98),(.11,.11,.055),24)
    return a


def mural(a, wall):
    paint = wall.part("celestial fresco","tympanum stone faces")
    base = wall.part("north ashlar","exposed lime bed")
    for (key,label), mesh in wall.parts.items():
        if not key.startswith("stone"):
            continue
        for face in mesh.faces:
            points = [mesh.verts[i] for i in face]
            if min(p[2] for p in points) >= 3.02 and max(p[1] for p in points) < .001:
                paint.face(points)
            else:
                base.face(points)
        mesh.faces.clear()
    if "sun_moon_fresco_tympanum" in TEXTURE_IMAGES:
        return
    motif=Assembly("Sun and crescent pigments")
    celestial=a
    a=motif
    cx,cz = -.31,5.88
    for i,t in enumerate(angles(24)):
        shape = []
        for r,d in ((.307,-.105),(.47,.0),(.68 if i%2==0 else .54,.09 if i%2 else 0),(.44,.12),(.30,.105)):
            shape.append((cx+r*math.cos(t+d),-.085,cz+r*math.sin(t+d)))
        a.part("gilt").face(shape)
    oval(a.part("thread"),(cx,-.10,cz),(.312,.025,.312),40)
    for s in (-1,1):
        pipe(a.part("carving"),[(cx+s*u,-.128,cz+v) for u,v in ((.047,.047),(.10,.065),(.16,.041))],.011)
        oval(a.part("carving"),(cx+s*.099,-.127,cz+.046),(.013,.009,.016),8)
    pipe(a.part("carving"),[(cx-.075,-.13,cz-.11),(cx,-.132,cz-.128),(cx+.075,-.13,cz-.11)],.012)
    path = [(.53+.295*math.cos(t),-.096,6.26+.295*math.sin(t)) for t in np.linspace(1.1,5.15,42)]
    a.part("parchment").tube(path,[.005+.091*math.sin(t)**1.2 for t in np.linspace(0,math.pi,42)],12)
    for (mat,label),mesh in motif.parts.items():
        target = celestial.part(mat,"painted heraldry")
        for face in mesh.faces:
            target.face([(1.63*x+.12,y*.36-.022,6.14+(z-5.93)*1.63) for i in face for x,y,z in [mesh.verts[i]]])


def botanical(a):
    box(a.part("canvas"),(0,-.051,2.10),(1.31,.06,1.39))
    for sign in (-1,1):
        for delta,d,thick,mat in ((0,.085,.080,"gilt"),(.052,.110,.021,"brass"),(.085,.096,.014,"parchment")):
            box(a.part(mat),(sign*(.69-delta),-d,2.10),(thick,.075,1.50-2*delta))
            box(a.part(mat),(0,-d,2.10+sign*(.71-delta)),(1.43-2*delta,.075,thick))
    if "dutch_floral_painting" in TEXTURE_IMAGES:
        a.part("floral oil").face([(x,-.09,z) for x,z in ((-.625,1.47),(.625,1.47),(.625,2.73),(-.625,2.73))])
        for side in (-1,1):
            for z in np.linspace(1.48,2.73,25):
                leaf(a,"gilt",(side*.656,-.131,z),(side*.686,-.135,z+.036),.014)
        return
    oval(a.part("carving"),(0,-.092,1.67),(.48,.012,.034),32)
    vase = [(-.14,1.66),(-.15,1.69),(-.09,1.73),(-.14,1.84),(-.13,1.92),(-.057,1.97),
            (-.077,2.015),(.077,2.015),(.057,1.97),(.13,1.92),(.14,1.84),(.09,1.73),(.15,1.69),(.14,1.66)]
    a.part("brass").face([(x,-.104,z) for x,z in vase])
    rng = random.Random(92)
    for i in range(19):
        x,z = rng.uniform(-.46,.46),rng.uniform(2.12,2.64)
        y = -.115-i*.0006
        origin,end = Vector((x*.12,y,1.98)),Vector((x,y,z))
        pipe(a.part("sage"),[origin,end],.007,5)
        for j in range(1,4):
            p = origin.lerp(end,j*.20)
            leaf(a,"olive",p,p+Vector(((-1)**(i+j)*.085,0,.085)),.024)
        for t in angles(6):
            leaf(a,"parchment" if i%4==0 else "petal",end,end+Vector((.048*math.cos(t),0,.048*math.sin(t))),
                 .017)
        oval(a.part("thread"),end,(.015,.008,.015),8)


def masonry_band(a, name, width, levels):
    a.part("hewn", name).rings([
        [(-width/2-inset, y, z), (width/2+inset, y, z),
         (width/2+inset, .015, z), (-width/2-inset, .015, z)]
        for z, y, inset in levels
    ])


def oak_spray(a, x, z, dx, dz, y, scale):
    spine = [Vector((x+dx*t, y-.016*math.sin(math.pi*t), z+dz*t+.035*math.sin(2*math.pi*t))) for t in np.linspace(0,1,17)]
    pipe(a.part("hewn", "oak stems"), spine, .012*scale, 8)
    tangent = Vector((dx,0,dz)).normalized()
    side = Vector((-tangent.z,0,tangent.x))
    for j in range(3,16,3):
        for sign in (-1,1):
            start = spine[j]
            direction = (.40*tangent + sign*side).normalized()
            lateral = Vector((-direction.z,0,direction.x))
            length = scale*(.13 + .06*math.sin(j*math.pi/18))
            edge = [(0,0),(.23,.11),(.20,.20),(.37,.18),(.42,.30),(.53,.22),
                    (.62,.31),(.66,.16),(.79,.21),(.84,.09),(1,0)]
            outline = edge + [(u,-v) for u,v in edge[-2:0:-1]]
            points = [start+length*(u*direction+v*lateral) for u,v in outline]
            ridge = start+length*.53*direction+Vector((0,-.030*scale,0))
            mesh = a.part("hewn", "lobed oak leaves")
            for p,q in zip(points, points[1:]+points[:1]):
                mesh.face([p,q,ridge])
        if j in (6,12):
            oval(a.part("freestone","acorns"),spine[j]+side*.045,(.029,.032,.043),10)


def relief(a, mat, label, outline, back, face, bevel=.90):
    center = np.mean(outline,axis=0)
    shape = np.array(outline)
    a.part(mat,label).rings([[(x,y,z) for x,z in center+(shape-center)*k]
                             for y,k in ((back,1),(face+.014,1),(face,bevel))])


def griffin(a, x, sign):
    def shape(label, coords, face):
        relief(a,"hewn",label,[(x+sign*u,2.83+v) for u,v in coords],-.34,face)
    shape("griffin body", [(-.31,-.09),(-.23,.04),(-.10,.08),(.05,.07),(.12,.17),(.12,.265),
          (.17,.22),(.21,.28),(.23,.19),(.34,.15),(.35,.091),(.27,.112),(.225,.07),(.20,-.035),
          (.11,-.10),(.17,-.18),(.28,-.18),(.30,-.22),(.13,-.22),(.02,-.135),
          (-.12,-.12),(-.18,-.17),(-.18,-.25),(-.09,-.27),(-.12,-.29),(-.23,-.28),(-.25,-.17)],-.425)
    def ridge(points,radius):
        pipe(a.part("freestone","griffin modelling"),[(x+sign*u,y,2.83+v) for u,y,v in points],radius,8)
    oval(a.part("freestone","griffin haunch"),(x-sign*.145,-.425,2.795),(.10,.042,.081),14)
    oval(a.part("freestone","griffin shoulder"),(x+sign*.083,-.428,2.846),(.088,.046,.113),14)
    oval(a.part("hewn","griffin head"),(x+sign*.193,-.438,2.977),(.066,.049,.070),14)
    shape("hooked beak",[(.213,.166),(.26,.171),(.322,.139),(.328,.101),(.30,.116),(.231,.126)],-.473)
    for j in range(7):
        u,v = -.418+j*.045,.299+.080*math.sin(j*.38)
        root=(.048-j*.012,-.026+j*.003)
        shape("griffin primaries",[root,(u+.086,v-.087),(u,v+.018),(u+.073,v-.016),
                                   (u+.093,v-.038),(.074,.049)],-.448-j*.004)
        ridge([(root[0],-.489,root[1]),(u+.14,-.482,v-.105),(u+.051,-.472,v-.026)],.007)
    for j in range(5):
        end = -.20+j*.044,.16+.036*math.sin(j*.6)
        leaf(a,"freestone",(x+sign*.03,-.494,2.835),
             (x+sign*end[0],-.501,2.83+end[1]),.030)
    for j in range(3):
        ridge([(.14+j*.013,-.457,.098),(.13+j*.016,-.467,.050),(.089+j*.02,-.453,-.006)],.009)
        for u,v in ((.24,-.20),(-.13,-.267)):
            ridge([(u-.025,-.431,v+.01),(u+.013,-.442,v+.016*j),(u+.040,-.432,v+.015*j-.013)],.007)
    tail = [(-.22,-.075),(-.32,-.16),(-.39,-.145),(-.43,-.083),(-.397,-.014),(-.345,-.002)]
    ridge([(u,-.426,v) for u,v in tail],.020)
    shape("tail tuft",[(-.376,-.024),(-.34,.016),(-.33,.082),(-.30,.039),(-.313,-.016)],-.451)
    oval(a.part("flint","griffin eye"),(x+sign*.215,-.485,3.001),(.014,.010,.012),10)


def overmantel(a):
    rng = random.Random(972)
    for sign in (-1,1):
        for j in range(6):
            z = .18+j*.37
            box(a.part("freestone","carved jamb"),(sign*1.795,-.144,z+.184),(.55,.36,.365))
        for k in range(3):
            x = sign*(1.685+k*.117)
            lathe(a.part("hewn","engaged jamb shafts"),x,-.331,
                  [(.18,.098),(.26,.104),(.30,.087),(.34,.091),(.40,.068),
                   (1.23,.067),(1.26,.083),(1.29,.078),(1.36,.102),(1.43,.119)],12)
            oak_spray(a,x,1.28,.017,.12,-.423,.31)
        box(a.part("hewn","jamb impost"),(sign*1.79,-.215,1.437),(.56,.48,.095))
    for k,(offset, breadth, y) in enumerate(((0,.085,-.10),(.085,.117,-.183),(.202,.122,-.258))):
        inner = FIREBOX.expanded(offset)
        outer = FIREBOX.expanded(offset+breadth)
        inside,outside = inner.path(72),outer.path(72)
        for i in range(0,72,3):
            shape = inside[i:i+4]+outside[i:i+4][::-1]
            relief(a, rng.choice(("hewn","freestone","freestone")), "Tudor voussoirs",shape,.015,y,.977)
        for edge, radius in ((.22,.018),(.76,.027)):
            path = FIREBOX.expanded(offset+breadth*edge).border()
            pipe(a.part("hewn","rolled orders"),[(x,y+.005,z) for x,z in path],radius,12)
    arch = FIREBOX.expanded(.325)
    for p,q in zip(arch.path(),arch.path()[1:]):
        a.part("freestone","spandrels").rings([[(p[0],y,p[1]),(q[0],y,q[1]),
                           (q[0],y,2.43),(p[0],y,2.43)] for y in (.02,-.236)])
    for sign in (-1,1):
        oak_spray(a,sign*1.78,2.01,-sign*.48,.27,-.264,.74)
        oak_spray(a,sign*1.77,2.22,-sign*.25,.04,-.264,.53)
    masonry_band(a,"frieze lower bed",3.98,[(2.36,-.247,0),(2.40,-.344,.04),(2.45,-.355,.04)])
    box(a.part("freestone","relief frieze"),(0,-.136,2.91),(4.15,.31,1.10))
    for x in (-1.48,-.50,.50,1.48):
        outline = [(x-.45,2.492),(x+.45,2.492),(x+.45,3.26),(x-.45,3.26)]
        relief(a,"flint","recessed carving field",outline,-.291,-.322,.984)
        for dx in (-.46,.46):
            pipe(a.part("hewn","panel frames"),[(x+dx,-.338,2.47),(x+dx,-.338,3.28)],.023,10)
        for z in (2.48,3.27):
            pipe(a.part("hewn","panel frames"),[(x-.464,-.338,z),(x+.464,-.338,z)],.022,10)
        if abs(x)>1:
            griffin(a,x,1 if x<0 else -1)
            oak_spray(a,x-.34,2.54,.22,.07,-.345,.52)
            oak_spray(a,x+.34,3.19,-.19,-.05,-.345,.48)
        else:
            oak_spray(a,x-.39,2.63,.77,.42,-.349,1.04)
            oak_spray(a,x+.37,2.65,-.26,.15,-.35,.71)
            oak_spray(a,x-.36,3.11,.27,-.09,-.35,.71)
    masonry_band(a,"carved cornice",3.99,[(3.30,-.31,0),(3.33,-.36,.03),(3.37,-.34,.02),
                                          (3.42,-.44,.08),(3.46,-.44,.08)])
    def hood(z):
        t = min(1,(z-3.46)/4.74)
        return 1.98 - 1.50*t, -.41+.32*t
    heights = np.linspace(3.46,8.32,19)
    for row,(bottom,top) in enumerate(zip(heights,heights[1:])):
        w0,y0 = hood(bottom)
        w1,y1 = hood(top)
        cuts = [-1,*np.arange(-1+(.32 if row%2 else .65)/w0,1-.10/w0,.66/w0),1]
        for left,right in zip(cuts,cuts[1:]):
            offset = rng.uniform(-.009,.003)
            a.part("freestone","battered hood courses").rings([
                [(left*w+.003,y+offset+.007,z),(left*w+.01,y+offset,z),(right*w-.01,y+offset,z),
                 (right*w-.003,y+offset+.007,z),(right*w-.003,.04,z),(left*w+.003,.04,z)]
                for w,y,z in ((w0,y0,bottom+.002),(w1,y1,top-.002))])
    for sign in (-1,1):
        for k in range(4):
            x = sign*(.29+.22*k)
            z = 4.30-.14*k
            oak_spray(a,x,z-.10,sign*.13,.25,-.419,.55)
        for j in range(7):
            x = sign*(.68+j*.185)
            z = 3.38
            oval(a.part("freestone","cornice corbels"),(x,-.346,z-.045),(.065,.064,.069),12)
            leaf(a,"hewn",(x,-.394,z-.08),(x+sign*.035,-.418,z+.016),.028)
    for z in (4.57,6.49):
        w,y=hood(z)
        masonry_band(a,"hood string course",2*w,[(z-.055,y,0),(z-.020,y-.036,.021),
                                                 (z+.021,y-.040,.024),(z+.044,y,.002)])
    for sign in (-1,1):
        pipe(a.part("hewn","hood weathering"),[(sign*(hood(z)[0]-.047),hood(z)[1]-.003,z)
                                               for z in heights],.048,10)
    outline = [(-.54,4.36),(-.24,4.33),(0,4.46),(.24,4.33),(.54,4.36),
               (.51,3.91),(.41,3.67),(.25,3.50),(0,3.36),(-.25,3.50),(-.41,3.67),(-.51,3.91)]
    relief(a,"hewn","crest rim",outline,-.37,-.53,.95)
    relief(a,"flint","escutcheon",[(x*.88,3.93+(z-3.93)*.88) for x,z in outline],-.52,-.55,.95)
    points=[((.242 if i%2==0 else .088)*math.sin(t),3.99+(.242 if i%2==0 else .088)*math.cos(t))
            for i,t in enumerate(angles(16))]
    for p,q in zip(points,points[1:]+points[:1]):
        a.part("hewn","compass star").face([(p[0],-.551,p[1]),(q[0],-.551,q[1]),(0,-.635,3.99)])
    for sign in (-1,1):
        oak_spray(a,sign*.13,3.51,sign*.73,.53,-.429,.90)
        oak_spray(a,sign*.65,3.80,sign*.40,-.18,-.426,.73)


def hearth_lantern(a,x,lights):
    z = 2.06
    iron = a.part("graphite","forged lantern")
    oval(iron,(x,-.35,z),(.081,.045,.15))
    pipe(iron,[(x,-.35,z-.10),(x,-.48,z-.17),(x,-.60,z-.10),(x,-.62,z+.02)],.023)
    for levels in ([(.00,.038),(.06,.141),(.09,.145)],[(.335,.163),(.366,.154),(.478,.048),(.507,.029)]):
        lathe(iron,x,-.62,[(z+h,r) for h,r in levels],6)
    for t,next_t in zip(angles(6),angles(6)[1:]+[math.tau]):
        def pane_corner(angle, height, radius):
            return (x+radius*math.cos(angle),-.62+radius*math.sin(angle),z+height)
        ends = ((t,.091,.124),(next_t,.091,.124),(next_t,.335,.15),(t,.335,.15))
        a.part("seeded lantern glass","six fitted panes").rings([
            [pane_corner(angle,h,r-inset) for angle,h,r in ends] for inset in (.0025,0)])
        pipe(iron,[pane_corner(t,h,r) for r,h in ((.124,.08),(.15,.35))],.009)
    lathe(a.part("wax","lantern beeswax pillars"),x,-.62,[(z+.09,.039),(z+.105,.044),
          (z+.193,.042),(z+.205,.040),(z+.199,.023)],24)
    candle_flame(a,x,-.62,z+.199,lights,"lantern",1.32)


def ironwork(a):
    iron = a.part("fire iron","forged hearth iron")
    for x in (-.82,.82):
        for sign in (-1,1):
            pipe(iron,[(x+sign*.114,-.066,.19),(x+sign*.09,-.055,.28),(x,-.02,.32)],.025)
        pipe(iron,[(x,-.02,.34),(x,.57,.34),(x,.60,.19)],.027)
        lathe(iron,x,-.02,[(.285,.04),(.34,.05),(.39,.025),(.57,.026),(.595,.049),(.63,.035)],12)
        oval(iron,(x,-.02,.68),(.068,.068,.073))
    for z in (.225,.39):
        pipe(iron,[(-1.31,.04,z),(-1.24,-.17,z),(1.24,-.17,z),(1.31,.04,z)],.019)
    for x in np.linspace(-1.21,1.21,19):
        lathe(iron,x,-.17,[(.19,.014),(.37,.012),(.41,.022),(.452,.004)],8)
    x,y = 1.71,-.60
    lathe(iron,x,y,[(.18,.115),(.20,.12),(.227,.055),(.252,.026),(.96,.022),(1.01,.038)],12)
    for j in range(3):
        u = x+(j-1)*.08
        pipe(iron,[(x,y,.89),(u,y-.035,.92)],.013)
        pipe(iron,[(u,y-.033,.98),(u,y-.055,.89),(u+.033,y-.09,.31)],.012)
        oval(iron,(u,y-.04,.98),(.021,.023,.042),10)
        if j==0:
            relief(a,"graphite","shovel blade",[(u,.34),(u+.061,.34),(u+.10,.23),(u-.016,.22)],y-.08,y-.115)
        else:
            pipe(iron,[(u+.033,y-.09,.31),(u+.03,y-.11,.24),(u+.061,y-.14,.27)],.011)


def hearth(a,summer,lights):
    overmantel(a)
    for sign in (-1,1):
        hearth_lantern(a,sign*1.84,lights)
    step = a.part("hewn","dressed hearthstep")
    for j in range(7):
        left = -2.125+j*4.25/7-(.001 if j==0 else 0)
        right = -2.125+(j+1)*4.25/7+(.001 if j==6 else 0)
        step.rings([[(left+.001,y,z),(right-.001,y,z),(right-.001,-.10,z),(left+.001,-.10,z)]
                    for y,z in ((-.866,0),(-.866,.10),(-.88,.13),(-.88,.165),(-.869,.18))])
    a.part("flint","hearthstone").box(-1.535,1.535,-.10,.97,.02,.18)
    rng = random.Random(56)
    for row in range(8):
        z = .18+row*.25
        bounds = [-1.55,*np.arange(-1.55+(.26 if row%2 else .50),1.50,.50),1.55]
        for u,v in zip(bounds,bounds[1:]):
            a.part(rng.choice(("cinder","soot","burnstone")),"fireback").box(u+.003,v-.003,.90,.96,z,z+.246)
        for side in (-1,1):
            for j in range(3):
                ends = sorted((side*1.525,side*1.558))
                a.part("cinder","lining").box(*ends,-.10+j/3,-.10+(j+1)/3-.003,z,z+.246)
    for p,q in zip(FIREBOX.path(),FIREBOX.path()[1:]):
        bands = [(-.10,.18),(.50,.90)] if abs(p[0]+q[0])/2 < .23 else [(-.10,.90)]
        for front,back in bands:
            a.part("cinder","arched soffit").face([(p[0],front,p[1]),(q[0],front,q[1]),
                                                  (q[0],back,q[1]),(p[0],back,p[1])])
    a.part("soot","smoke flue").rings([[(-.23,.18,z),(.23,.18,z),(.23,.50,z),(-.23,.50,z)]
                                       for z in (2.02,17.40)],caps=False)
    for layer in range(3):
        for i in range(3-layer):
            x = .94 + i*.161+layer*.0805
            z = .26 + layer*.144
            pipe(a.part("oak","stacked split billets"),[(x,.07,z),(x+.022,.65,z+.045)],.084,7)
    ironwork(a)
    if summer:
        summer_dressing(a,lights)
        return
    endpoints = (((-.79,.04,.33),(.43,.46,.39)),((-.49,.48,.36),(.68,.10,.34)),
                 ((-.69,.25,.34),(.30,-.035,.39)),((-.71,.40,.46),(.48,.05,.41)),
                 ((-.55,-.025,.45),(.49,.40,.65)),((.69,.09,.40),(-.32,.27,.69)))
    for j,pair in enumerate(endpoints):
        start,end = map(Vector,pair)
        cross = (end-start).cross(Vector((0,0,1))).normalized()
        outline = [(-.105,-.073),(.10,-.061),(.117,-.01),(.101,.054),(.054,.099),(-.02,.115),(-.095,.081)]
        rings = []
        for t in np.linspace(0,1,13):
            mid = start.lerp(end,t)
            mid.z += .024*math.sin(3.9*t+j)
            ring = []
            for k,(u,v) in enumerate(outline):
                grain = .010*math.sin(3*t+2*k+j)+rng.uniform(-.004,.004)
                ring.append(mid+cross*(u+grain)+Vector((0,0,v+grain)))
            rings.append(ring)
        for first,second in zip(rings,rings[1:]):
            for k in range(len(outline)):
                finish = "charcoal" if k == 1 else "split grain" if k == 0 else "charred bark"
                a.part(finish,"split oak").face([first[k-1],first[k],second[k],second[k-1]])
        a.part("split grain","end grain").face(reversed(rings[0]))
        a.part("split grain","end grain").face(rings[-1])
    for j in range(310):
        x,y = rng.uniform(-.91,.90),rng.uniform(-.04,.65)
        mound = max(0,1-(x/.95)**2-((y-.29)/.44)**2)
        h = .205+.086*mound+rng.uniform(0,.044)
        r = rng.uniform(.022,.079)
        oval(a.part("powder ash" if rng.random()<.18 else "ember","coal bed"),(x,y,h),(r,r*.77,r*.58),7)
    for j in range(45):
        z = rng.triangular(.53,1.82,.76)
        p = Vector((rng.gauss(0,.33),rng.uniform(.09,.52),z))
        r = rng.uniform(.0017,.0038)
        oval(a.part("hot","airborne sparks"),p,(r,r,2.4*r),6)


def door(a):
    sill = a.part("oak","threshold sill")
    sill.rings([[(-.97,-.15,z),(.97,-.15,z),(.97,.36,z),(-.97,.36,z)] for z in (-.04,.019)]
               + [[(-.958,-.135,.031),(.958,-.135,.031),(.958,.35,.031),(-.958,.35,.031)]])
    a.part("ashlar","vestibule backing").box(-1.32,1.32,.94,1.18,-.16,3.25)
    for i in range(14):
        u,v = -.88+1.76*i/14+.002,-.88+1.76*(i+1)/14-.002
        top = lambda x: DOOR.spring+arch_height(x/DOOR.half,DOOR.half,DOOR.rise)
        a.part("walnut" if i%3 else "oak").rings([[(u,d,0),(v,d,0),(v,d,top(v)),(u,d,top(u))]
                                                  for d in (.12,.22)])
    for x in (-.66,-.22,.22,.66):
        for z in (.60,1.62):
            shape=Arch(.158,z-.33,z+.21,z+.42)
            pipe(a.part("carving"),[(x+u,.082,h) for u,h in shape.border()],.023)
    for z in (.38,1.68):
        for sign in (-1,1):
            pipe(a.part("graphite"),[(sign*.87,.068,z),(sign*.37,.068,z)],.030)
            for j in (-1,1):
                pipe(a.part("graphite"),[(sign*.60,.068,z),(sign*.50,.068,z+j*.08),(sign*.48,.068,z+j*.11)],.015)
    for x in (-.085,.085):
        pipe(a.part("brass"),[(x+.052*math.cos(t),.048,1.15+.066*math.sin(t)) for t in np.linspace(0,2*math.pi,25)],.011)


def textile(a, center, width, height, mapper, tapestry=False):
    x,z = center
    def field(mat,px,pz,w,h,d):
        a.part(mat).face([mapper(px+u*w/2,pz+v*h/2,d) for u,v in ((-1,-1),(1,-1),(1,1),(-1,1))])
    heirloom = "painted tapestry" if tapestry else "woven carpet"
    if (tapestry or a.name == "Persian wool carpet") and PLATES[heirloom] in TEXTURE_IMAGES:
        if tapestry:
            def fold(u,v):
                depth = .026*math.cos(18*u+.30*v)+.006*math.sin(9*u+v)
                return mapper(x+u,z+v+.009*math.cos(12*u),depth)
            columns = np.linspace(-width/2,width/2,73)
            rows = np.linspace(-height/2,height/2,17)
            for left,right in zip(columns,columns[1:]):
                for low,high in zip(rows,rows[1:]):
                    a.part(heirloom).face([fold(u,v) for u,v in ((left,low),(right,low),(right,high),(left,high))])
        else:
            def pile(u,v):
                wave = .0025*math.sin(7*u+1.3*math.sin(3*v))*math.cos(4*v+.4*u)
                return mapper(x+u,z+v,wave)
            columns,rows = np.linspace(-width/2,width/2,82),np.linspace(-height/2,height/2,62)
            for left,right in zip(columns,columns[1:]):
                for low,high in zip(rows,rows[1:]):
                    a.part(heirloom).face([pile(u,v) for u,v in ((left,low),(right,low),(right,high),(left,high))])
        if not tapestry:
            for side in (-1,1):
                for t in np.linspace(-height/2+.01,height/2-.01,210):
                    end = width/2+.04+.008*math.cos(t*79)
                    for strand in (-1,1):
                        points = [pile(side*u,t+strand*dv) for u,dv in ((width/2,.003),
                                  (width/2+.008,.0006),(width/2+.011,-.002),(width/2+.015,0),(end,.0028))]
                        pipe(a.part("parchment","hand knotted fringe"),points,.0016,5)
        return
    for i,(inset,mat) in enumerate(((0,"rug"),(.026,"thread"),(.037,"lapis"),(.066,"parchment"),(.077,"rug"),
                                    (.16,"thread"),(.177,"lapis"),(.192,"thread"),(.204,"wine"))):
        field(mat,x,z,width-2*inset,height-2*inset,.00008*i)
    def ornament(cx,cz,r,outer,inner,points=8):
        rosette(a,outer,(cx,cz),r,lambda u,v:mapper(u,v,.0012),points)
        rosette(a,inner,(cx,cz),r*.51,lambda u,v:mapper(u,v,.0017),points,math.pi/points)
    for sign in (-1,1):
        for t in np.linspace(-width/2+.17,width/2-.17,max(3,round(width/.14))):
            ornament(x+t,z+sign*(height/2-.12),.044,"thread","sage",6)
        for t in np.linspace(-height/2+.19,height/2-.19,max(3,round(height/.14))):
            ornament(x+sign*(width/2-.115),z+t,.044,"thread","sage",6)
    wx,hz=width*.39,height*.35
    for sign in (-1,1):
        for row in (-1,0,1):
            for i in range(1,7):
                u=i/7
                cx,cz=x+wx*sign*u,z+row*hz*.71+.060*math.sin(i*1.6)
                ornament(cx,cz,.067 if i%2 else .041,"thread","lapis",6)
                leaf(a,"sage",mapper(cx,cz,.001),mapper(cx+sign*.078,cz+.077,.001),.026,
                     (0,-1,0) if tapestry else (0,0,1))
    if a.name == "Persian wool carpet":
        for sign in (-1,1):
            for row in (-1,1):
                path = []
                for j in range(97):
                    f = j/96
                    cx = x+sign*width*(.045+.395*f)
                    cz = z+row*height*(.27+.046*math.sin(4*math.pi*f))
                    path.append(mapper(cx,cz,.0022))
                    if j%8==4:
                        for side in (-1,1):
                            leaf(a,"thread",path[-1],mapper(cx+sign*.060,cz+side*.055,.0023),.013,(0,0,1))
                    if j%16==8:
                        ornament(cx,cz,.047,"parchment","sage",8)
                pipe(a.part("thread","flowering vines"),path,.004,5)
        for j in range(38):
            cx = x+width*(j/37-.5)*.90
            for sign in (-1,1):
                cz = z+sign*(height/2-.120)
                pipe(a.part("thread","guard borders"),[mapper(cx+u,cz+v,.0024)
                     for u,v in ((-.042,0),(0,.032),(.042,0),(0,-.032),(-.042,0))],.0035,5)
    for dx in (-.28,0,.28):
        ornament(x+width*dx,z,min(width,height)*(.208 if dx==0 else .102),"thread","lapis",12)
    if not tapestry:
        for sign in (-1,1):
            for t in np.linspace(-height/2+.02,height/2-.02,106):
                pipe(a.part("parchment"),[mapper(x+sign*width/2,z+t,0),mapper(x+sign*(width/2+.043),z+t+.005,0)],.003,4)




def gothic_carving(a, x, y, z, half, height):
    crown = Arch(half, z, z+height*.48, z+height)
    pipe(a.part("carving"),[(x+u,y,v) for u,v in crown.border()],min(.016,half*.095))
    for sign in (-1,1):
        tip = Vector((x+sign*.71*half,y,z+.69*height))
        leaf(a,"carving",tip,tip+Vector((-sign*.33*half,0,.12*height)),half*.08)


def summer_dressing(a,lights):
    rng = random.Random(73)
    for x,y,scale in ((-.72,.29,1.13),(-.14,.56,.85)):
        lathe(a.part("sage","glazed fern pots"),x,y,[(.18+h*scale,r*scale) for h,r in
              ((0,.14),(.04,.16),(.27,.23),(.31,.20),(.34,.23))])
        base = Vector((x,y,.18+.32*scale))
        for t in angles(21):
            reach = rng.uniform(.26,.44)*scale
            end = Vector((reach*math.cos(t),reach*math.sin(t),0))
            height = rng.uniform(.31,.61)*scale
            path = [base+end*f+Vector((0,0,height*math.sin(f*2.1))) for f in np.linspace(0,1,14)]
            pipe(a.part("olive","fern stems"),path,.005,5)
            for j,p in enumerate(path[2:-1],2):
                for sign in (-1,1):
                    side = Vector((-math.sin(t),math.cos(t),0))*sign*.143*math.sin(j/13*math.pi)
                    leaf(a,"fir",p,p+side+end*.21,.026,(0,0,1))
    lathe(a.part("freestone","flower crock"),.72,.42,[(.18,.10),(.23,.13),(.40,.16),(.46,.12)])
    for i in range(35):
        t = rng.random()*math.tau
        d = rng.uniform(.02,.25)
        tip = Vector((.72+d*math.cos(t),.42+d*math.sin(t),rng.uniform(.68,1.04)))
        stem = Vector((.72,.42,.42))
        pipe(a.part("sage","meadow stems"),[stem,tip],.004,5)
        leaf(a,"fir",stem.lerp(tip,.42),stem.lerp(tip,.67)+Vector((.069,0,0)),.018)
        for v in angles(5):
            leaf(a,("petal","parchment","wax")[i%3],tip,tip+Vector((.033*math.cos(v),-.009,.033*math.sin(v))),.013)
        oval(a.part("thread","pollen"),tip,(.010,.009,.010),8)
    for i,(x,y,h) in enumerate(((.12,-.32,.36),(.34,-.25,.51),(.53,-.34,.29),(.43,-.09,.63))):
        lathe(a.part("wax","beeswax pillars"),x,y,[(.18,.061),(.18+h-.006,.060),(.18+h,.054)])
        candle_flame(a,x,y,.18+h,lights,"summer pillar",1.3)


def bookcase(a):
    wood=a.part("oak","bookcase carcass")
    wood.box(-1.20,1.20,-.06,-.035,0,2.20)
    for x in (-1.168,1.168):
        box(wood,(x,-.215,1.10),(.064,.36,2.20))
    rng=random.Random(53)
    for j in range(6):
        z=.055+.42*j
        box(wood,(0,-.215,z),(2.40,.36,.07))
        x=-1.12
        while j<5 and x<1.03:
            width,height=rng.uniform(.047,.103),rng.uniform(.245,.371)
            depth=rng.uniform(.20,.28)
            cover=rng.choice(("wine","olive","lapis","walnut","oak","sage"))
            front=-.082-depth
            box(a.part(cover,"leather bindings"),(x+width/2,-.082-depth/2,z+.035+height/2),
                (width-.002,depth,height))
            for h in (.13,.19,.76,.82):
                box(a.part("brass","spine bands"),(x+width/2,front-.002,z+.035+height*h),(width-.006,.005,.005))
            x+=width


def housekeeping():
    a=Assembly("Household implements",(1.205,6.31,0),0)
    rng=random.Random(46)
    for j,height in enumerate((1.50,1.41,1.18)):
        x,y=.02,j*.225
        start=.27 if j<2 else .025
        p=Vector((x,y,start))
        q=Vector((x+.15*height,y+.035,height))
        pipe(a.part("oak"),[p,q],.017 if j<2 else .013,12)
        if j<2:
            for k in range(105):
                theta=rng.uniform(0,2*math.pi)
                r=rng.uniform(.015,.12)
                tip=(x+r*math.cos(theta),y+r*math.sin(theta),.004+rng.uniform(0,.018))
                base=(x+.02+r*.15*math.cos(theta),y+r*.15*math.sin(theta),.34 if j==0 else .23)
                mid=Vector(base).lerp(Vector(tip),.61)
                mid.x+=rng.uniform(-.013,.013)
                pipe(a.part("carving" if j==0 else "parchment"),[base,mid,tip],.0035 if j==0 else .005,5)
            lathe(a.part("thread" if j==0 else "graphite"),x+.015,y,[(.25,.029),(.29,.032)])
        else:
            for k in range(29):
                angle=rng.uniform(-math.pi,math.pi)
                root=q-Vector((.02,0,.19))
                tip=q+Vector((math.cos(angle)*.102,math.sin(angle)*.12,rng.uniform(-.035,.065)))
                leaf(a,"soot",root,tip,.027)
                for f in (.25,.4,.55,.70,.85):
                    p=root.lerp(tip,f)
                    for sign in (-1,1):
                        leaf(a,"walnut",p,p+Vector((sign*.034,0,.043)),.009)
    return a


def wall_shell(index,opening):
    a=facet(index,FACETS[index]+" masonry")
    stone_wall(a,HALF_FACET,WALL_ARCH.peak,THICKNESS,opening,True,91+index)
    if opening and index!=7:
        arch_trim(a,opening,.23 if index==0 else .155,.12 if index==0 else .08)
    return a


def chamber_walls(lights,summer):
    walls=[]
    for i,opening in enumerate((PORTAL,LANCET,None,None,DOOR,None,BLIND,FIREBOX)):
        walls.append(wall_shell(i,opening))
        a=facet(i,FACETS[i]+" fittings","Fittings")
        if i==0:
            mural(a,walls[-1])
        elif i==1:
            window(a,LANCET,.76,True)
            for sign in (-1,1):
                box(a.part("limestone","bench support"),(sign*.84,-.065,.222),(.25,.25,.444))
            box(a.part("limestone","window seat"),(0,.09,.443),(2.05,.58,.074))
            for sign,mat in ((-1,"wine"),(1,"olive")):
                cushion(a,"bench cushions",mat,.86,.47,.48,.57,[(0,0)],
                        lambda x,y,z:(x+sign*.48,y+.09,z))
        elif i==2:
            painting = facet(i,"Dutch still life","Fittings")
            painting.pose = painting.pose @ Matrix.Translation((.82,0,0)) @ Matrix.Translation((0,0,-.44)) @ Matrix.Diagonal(Vector((1,1,1.24,1)))
            botanical(painting)
            walls.append(painting)
        elif i==3:
            textile(a,(0,1.79),2.36,2.82,lambda x,z,d:(x,-.058-d+.018*math.cos(16*x),z),True)
            pipe(a.part("brass"),[(-1.31,-.082,3.25),(1.31,-.082,3.25)],.025)
        elif i==4:
            door(a)
        elif i==5:
            bookcase(a)
        elif i==6:
            back=facet(i,"Blind arch masonry","Facet E")
            back.pose=back.pose @ Matrix.Translation((0,.26,0))
            stone_wall(back,BLIND.half+.09,BLIND.peak+.05,.59,seed=42)
            walls.append(back)
        elif i==7:
            hearth(a,summer,lights)
        if i in (0,2,3,4,5,6):
            for sign in (-1,1):
                sconce(a,sign*(1.55 if i==6 else 1.64),-.043,2.34,lights,"wall")
        walls.append(a)
    return walls


def buttresses():
    groups=[]
    for i in range(8):
        theta=math.pi/8+i*math.pi/4
        radius=(APOTHEM+THICKNESS)/math.cos(math.pi/8)
        a=Assembly(f"Angle buttress {i+1}",(radius*math.cos(theta),radius*math.sin(theta),0),math.degrees(theta),"Buttresses")
        for z,h,length,w in ((0,.38,1.03,.90),(.38,2.47,.96,.79),(2.85,.17,.99,.83),
                              (3.02,2.27,.79,.69),(5.29,.17,.82,.73),(5.46,.40,.60,.61)):
            a.part("ashlar" if h>.4 else "limestone").box(-.18,length-.18,-w/2,w/2,z,z+h)
        groups.append(a)
    a=facet(7,"Chimney buttress and stack","Chimney")
    for sign in (-1,1):
        ends = sorted((sign*1.53,sign*1.83))
        a.part("ashlar","chimney cheeks").box(*ends,.85,1.62,0,3.46)
    a.part("ashlar","chimney back").box(-1.53,1.53,.96,1.62,0,3.46)
    a.part("ashlar","chimney shoulder").rings([
        [(-w,.85,z),(w,.85,z),(w,back,z),(-w,back,z)]
        for w,back,z in ((1.83,1.62,3.46),(1.09,1.46,4.94),(.85,1.37,6.18))])
    for z0,z1,w,front,back in ((6.18,8.30,.71,.85,1.33),(8.30,17.24,.55,.05,1.04),(17.24,17.40,.62,.01,1.10)):
        mesh=a.part("stone3")
        if front>=.50:
            mesh.box(-w,w,front,back,z0,z1)
        else:
            mesh.box(-w,-.23,front,back,z0,z1)
            mesh.box(.23,w,front,back,z0,z1)
            mesh.box(-.23,.23,front,.18,z0,z1)
            mesh.box(-.23,.23,.50,back,z0,z1)
    groups.append(a)
    return groups


def pier(a, x, y, spring, scale):
    col = a.part("limestone")
    for dx, dy, r in ((0, 0, 0.19), (0.13, 0, 0.088), (-0.13, 0, 0.088), (0, 0.13, 0.088), (0, -0.13, 0.088)):
        lathe(
            col,
            x + dx * scale,
            y + dy * scale,
            [
                (0, r * scale * 1.32),
                (0.17 * scale, r * scale * 1.32),
                (0.25 * scale, r * scale),
                (spring - 0.26 * scale, r * scale),
                (spring - 0.21 * scale, r * scale * 1.32),
                (spring - 0.13 * scale, r * scale * 1.16),
                (spring - 0.055 * scale, r * scale * 1.53),
                (spring, r * scale * 1.53),
            ],
            12,
        )


def vaulted_bays(name, half, stations, spring, rise, scale):
    roof, ribs = Assembly(name + " webs"), Assembly(name + " ribs")
    sides = [Assembly(name + " west springers"), Assembly(name + " east springers")]
    crown = spring + rise

    def h(t):
        return arch_height(t, half, rise)

    for y in stations:
        span = profile(half, rise, spring)
        for dy, r in ((0, 0.11), (-0.091, 0.041), (0.091, 0.041)):
            pipe(ribs.part("limestone"), [(x, y + dy * scale, z) for x, z in span], r * scale, 10)
        for side, sign in zip(sides, (-1, 1)):
            pier(side, sign * half, y, spring, scale)
    for y0, y1 in zip(stations, stations[1:]):
        mid, length = (y0 + y1) / 2, (y1 - y0) / 2

        def pos(u, v):
            return (u * half, mid + v * length, spring + max(h(u), h(v)))

        for sx in (-1, 1):
            for sy in (-1, 1):
                us = np.sin(np.linspace(0, math.pi / 2, 11))
                for cross in (False, True):

                    def cell(i, j):
                        u, v = (us[i], us[j]) if cross else (us[j], us[i])
                        return pos(sx * u, sy * v)

                    web = roof.part("vault" if sx*sy==1 else "vault plaster")
                    for i in range(1, len(us)):
                        for j in range(i):
                            polygon = [cell(i - 1, j), cell(i, j), cell(i, j + 1)]
                            if j < i - 1:
                                polygon.append(cell(i - 1, j + 1))
                            top = [(x, y, z + 0.22 * scale) for x, y, z in polygon]
                            web.face(polygon)
                            web.face(top)
                            for k, (x, y, z) in enumerate(polygon):
                                u, v, _ = polygon[k - 1]
                                boundary = (abs(x) == half and x == u) or (
                                    (math.isclose(y, stations[0]) or math.isclose(y, stations[-1]))
                                    and math.isclose(y, v)
                                )
                                if boundary:
                                    web.face([polygon[k - 1], polygon[k], top[k], top[k - 1]])
                    for i in range(1, 7):
                        t = (i - 0.45) / 7
                        u, v = (t, 0.42 * t) if cross else (0.42 * t, t)
                        star = roof.part("gilt")
                        rim = []
                        for k, ang in enumerate(angles(8)):
                            dx = (0.057 if k % 2 == 0 else 0.016) * scale * math.cos(ang)
                            dy = (0.057 if k % 2 == 0 else 0.016) * scale * math.sin(ang)
                            px, py, pz = pos(sx * u + dx / half, sy * v + dy / length)
                            rim.append((px, py, pz - 0.005))
                        star.slab(rim, 0.008 * scale)
                pipe(ribs.part("moulding"), [pos(sx * t, sy * t) for t in us], 0.081 * scale, 10)
        pipe(ribs.part("limestone"), [(0, y0, crown), (0, y1, crown)], 0.075 * scale)
        pipe(ribs.part("limestone"), [(-half, mid, crown), (half, mid, crown)], 0.065 * scale)
        for k in range(8):
            t = 2 * math.pi * k / 8
            oval(
                ribs.part("moulding"),
                (0.123 * scale * math.cos(t), mid + 0.123 * scale * math.sin(t), crown - 0.07 * scale),
                (0.095 * scale, 0.095 * scale, 0.092 * scale),
            )
        oval(
            ribs.part("limestone"),
            (0, mid, crown - 0.095 * scale),
            (0.15 * scale, 0.15 * scale, 0.14 * scale),
        )
        for side, sign in zip(sides, (-1, 1)):
            pipe(
                side.part("limestone"),
                [pos(sign, t) for t in np.sin(np.linspace(-math.pi / 2, math.pi / 2, 41))],
                0.095 * scale,
                10,
            )
    return [roof, ribs, *sides]


def spruce(a, height, radius, seed, season=False, lights=None):
    rng = random.Random(seed)
    lathe(
        a.part("walnut", "trunk"),
        0,
        0,
        [
            (0, radius * 0.113),
            (0.27 * height, radius * 0.09),
            (0.88 * height, radius * 0.025),
            (height, 0.006),
        ],
    )
    layers = 34 if season else 24
    boughs = 17 if season else 12
    for i in range(layers):
        level = (i + 1) / (layers + (1 if season else 2))
        z = height * (0.073 + 0.92 * level)
        length = radius * (1 - level) ** 0.78
        for k in range(boughs):
            t = (k / boughs + i * 0.076 + rng.uniform(-0.027, 0.027)) * 2 * math.pi
            ux, uy = math.cos(t), math.sin(t)
            reach = length * rng.uniform(0.89, 1.09)
            tip = Vector((ux * reach, uy * reach, z - 0.06 * height * (1 - level)))
            pipe(a.part("walnut", "branches"), [(0, 0, z), tip], max(0.008, 0.026 * (1 - level)), 6)
            for j in range(5):
                part = j / 5
                c = Vector((tip.x * part, tip.y * part, z + (tip.z - z) * part))
                w = reach * (0.18 - 0.096 * part)
                end = c + Vector((ux * reach * 0.32, uy * reach * 0.32, -w * 0.69))
                ridge = c + Vector((0, 0, w * 0.55))
                for sign in (-1, 1):
                    spur = end + Vector((-uy * sign * w, ux * sign * w, w * 0.10))
                    for spray in range(5):
                        base = c.lerp(end,spray/6)
                        hanging = spur.lerp(end,.18*spray)+Vector((ux*w*.14,uy*w*.14,-w*rng.uniform(.4,1.8)))
                        leaf(a,"fir" if rng.random()<.19 else "needles",base,hanging,w*rng.uniform(.07,.18),(0,0,1))
                for twig in range(5):
                    f=(twig+.4)/5
                    stem=c.lerp(end,f)
                    for side in (-1,1):
                        lateral=Vector((-uy,ux,0))*side*w*(1.13-f*.66)
                        needle=stem+lateral+Vector((ux,uy,.38))*reach*.13
                        leaf(a,"fir" if (k+j)%4==0 else "needles",stem,needle,max(.007,w*.12),(0,0,1))
                if not season and (k+i+j)%3!=1:
                    cap = a.part("snow","frosted branches")
                    ring = [c+Vector((0,0,.006)),spur,end,spur-Vector((-uy,ux,0))*w*1.43]
                    crest = ridge.lerp(end,.43)+Vector((0,0,.025+.075*w))
                    for p,q in zip(ring[-1:]+ring[:-1],ring):
                        cap.face([p,q,crest])
            if season and (k+3*i)%10==0:
                oval(a.part("blown glass","baubles"),tip-Vector((0,0,.096)),(.050,.050,.059),20)
                lathe(a.part("wax","tree tapers"),tip.x,tip.y,[(tip.z,.012),(tip.z+.095,.011)],8)
                candle_flame(a,tip.x,tip.y,tip.z+.095,lights,"yule",.78)
                lathe(a.part("brass","spring clips"),tip.x,tip.y,[(tip.z-.04,.008),(tip.z-.03,.015),(tip.z,.022),(tip.z+.008,.015)],10)
                for phi in (t,t+2):
                    p = Vector((tip.x+.012*math.cos(phi),tip.y+.012*math.sin(phi),tip.z+.086))
                    pipe(a.part("wax","taper drips"),[p,p-Vector((0,0,.017+.009*math.sin(t)))],.0035,6)
    if season:
        path = []
        for i in range(16):
            r = 0.19 if i % 2 == 0 else 0.077
            t = i * math.pi / 8 + math.pi / 2
            path.append((r * math.cos(t), 0, height + 0.12 + r * math.sin(t)))
        for side in (-1,1):
            for previous,point in zip(path[-1:]+path[:-1],path):
                a.part("star finial","repousse finial").face([previous,point,(0,side*.085,height+.12)])


CROSSING_Y = PASSAGE_END - 2
WING_HALF = 1.32
WING_LENGTH = 6.0


def crossing_wing(sign, lights):
    label = "East gallery" if sign == 1 else "West gallery"
    entrance = Assembly(label + " portal",(sign*1.15,CROSSING_Y,0),-sign*90,"Passage")
    opening = Arch(WING_HALF,0,PORTAL.spring,PORTAL.peak)
    stone_wall(entrance,2,4.0,.43,opening,seed=73+sign)
    arch_trim(entrance,opening,.12,.08)
    local = vaulted_bays(label,WING_HALF,[0,3,WING_LENGTH],opening.spring,opening.rise,.64)
    floor = Assembly(label + " boards")
    floor.part("walnut","subfloor").box(-WING_HALF,WING_HALF,0,WING_LENGTH,-.145,-.006)
    rng = random.Random(981+sign)
    for j in range(9):
        u = -WING_HALF+2*WING_HALF*j/9
        v = u+2*WING_HALF/9
        y = 0
        while y < WING_LENGTH:
            end = min(y+rng.uniform(1.4,2.9),WING_LENGTH)
            part = floor.part(f"plankfield{rng.randrange(7)}")
            part.rings([[(u+.001,y+.001,-.006),(v-.001,y+.001,-.006),(v-.001,end-.001,-.006),(u+.001,end-.001,-.006)],
                        [(u+.003,y+.002,0),(v-.003,y+.002,0),(v-.003,end-.002,0),(u+.003,end-.002,0)]])
            y = end
    local.append(floor)
    for wall_sign in (-1,1):
        wall = Assembly(label + " flank " + str(wall_sign),(wall_sign*WING_HALF,WING_LENGTH/2,0),-wall_sign*90)
        stone_wall(wall,WING_LENGTH/2,4,.38,seed=80+wall_sign)
        local.append(wall)
    end_wall = Assembly(label + " end wall",(0,WING_LENGTH,0))
    stone_wall(end_wall,WING_HALF+.38,4,.38,seed=54)
    local.append(end_wall)
    for piece in local:
        piece.pose = entrance.pose @ piece.pose
        piece.collection = "Passage"
    fixture = Assembly(label + " corner light",(sign*(1.15+2.5),CROSSING_Y+WING_HALF-.045,0),0,"Passage")
    sconce(fixture,0,0,1.68,lights,"crossing")
    arcade = Assembly(label+" crossing arcade",(sign*1.35,CROSSING_Y-1.22,0),-sign*48,"Passage")
    diagonal = Arch(.62,0,1.78,2.83)
    arch_trim(arcade,diagonal,.12,.13)
    for side in (-1,1):
        pier(arcade,side*.69,0,1.77,.42)
    return [entrance,*local,fixture,arcade]


def passage_foundations():
    a = Assembly("Passage substructure",collection="Passage")
    masonry = a.part("mortar","continuous bedding")
    masonry.box(-1.72,1.72,APOTHEM,PASSAGE_END+.52,-.24,-.012)
    masonry.box(-1.15-WING_LENGTH-.38,1.15+WING_LENGTH+.38,CROSSING_Y-WING_HALF-.38,
                CROSSING_Y+WING_HALF+.38,-.24,-.013)
    for sign in (-1,1):
        x0,x1 = sorted((sign*1.145,sign*1.58))
        masonry.box(x0,x1,APOTHEM+THICKNESS,CROSSING_Y-WING_HALF,-.19,.018)
    return a


def corridor(lights):
    stations=[PASSAGE_START+4*i for i in range(5)]
    roof,ribs,*sides=vaulted_bays("North passage",1.15,stations,PORTAL.spring,PORTAL.rise,.68)
    groups=[roof,ribs,*sides,passage_foundations()]
    for assembly in groups:
        assembly.collection="Passage"
    for sign in (-1,1):
        start = APOTHEM+THICKNESS if sign == -1 else 7.17
        end = PASSAGE_END-4
        length = end-start
        side = Assembly("Passage wall "+str(sign),(sign*1.15,(end+start)/2,0),-sign*90,"Passage")
        stone_wall(side,length/2,3.86,.43,seed=29+sign)
        if sign == 1:
            side.part("ashlar","implement recess").box(length/2,length/2+.92,.28,.48,0,3.86)
        groups.extend([side,*crossing_wing(sign,lights)])
    for y in stations[:-1]:
        for sign in (-1,1):
            mounted=Assembly("Passage sconce",(sign*.997,y+.25,0),-sign*90,"Passage")
            sconce(mounted,0,0,1.99,lights,"passage")
            groups.append(mounted)
    back=Assembly("Terminal lancet",(0,PASSAGE_END,0),0,"Passage")
    lantern=Arch(.49,1.02,2.31,3.13)
    stone_wall(back,1.55,3.9,.50,lantern,seed=18)
    arch_trim(back,lantern,.13,.08)
    window(back,lantern,.39,False)
    box(back.part("oak","altar console"),(0,-.44,.79),(1.46,.53,.10))
    for x in (-.59,.59):
        for y in (-.63,-.25):
            baluster(back.part("oak"),x,y,.75,.050)
    for x in (-.52,-.28,.28,.52):
        candlestick(back,x,-.45,.84,.43 if abs(x)>.3 else .28,lights,"altar")
    groups.append(back)
    throat_roof=Assembly("Entrance tunnel",collection="Passage")
    for (x,z),(u,v) in zip(PORTAL.path(),PORTAL.path()[1:]):
        throat_roof.part("ashlar").face([(x,APOTHEM,z),(u,APOTHEM,v),(u,PASSAGE_START,v),(x,PASSAGE_START,z)])
    groups.append(throat_roof)
    return groups


def court():
    glass=Vector((-(APOTHEM+.76)/math.sqrt(2),(APOTHEM+.76)/math.sqrt(2),0))
    groups=[]
    for i,(distance,bearing,height) in enumerate(((3.8,282,5.3),(5.8,309,6.8),(4.8,341,5.8))):
        theta=math.radians(bearing)
        p=glass+Vector((math.sin(theta),math.cos(theta),0))*distance
        a=Assembly(f"Garth snow pine {i+1}",p,0,"Courtyard")
        spruce(a,height,.24*height,873+i)
        groups.append(a)
    a=Assembly("Cloister garth",collection="Courtyard")
    a.part("snow","snow lawn").box(-42,-2,2,43,-.17,-.03)
    a.part("ashlar","cloister walk").box(-25.4,-21.2,3,39,-.06,.02)
    west=glass.x-24/math.sqrt(2)
    north=glass.y+24/math.sqrt(2)
    arch=Arch(1.61,0,2.80,5.22)
    for j in range(-5,6):
        arcade=Assembly(f"West cloister arcade {j+6}",(west,north+j*3.65,0),90,"Courtyard")
        stone_wall(arcade,1.825,5.78,.62,arch,seed=71+j)
        arch_trim(arcade,arch,.115,.072)
        groups.append(arcade)
    a.part("ashlar","west range").box(west-6,west-4,north-20,north+20,0,6.15)
    roof=a.part("soot","roof slates")
    roof.rings([[(west+x,y,z) for x,z in ((.25,5.78),(-2.0,6.8),(-5.85,5.78))]
                for y in (north-20.08,north+20.08)])
    tx,ty=glass.x-45/math.sqrt(2),glass.y+45/math.sqrt(2)
    tower=Assembly("Gothic bell turret",(tx,ty,0),0,"Courtyard")
    tower.part("ashlar").box(-1.68,1.68,-1.68,1.68,0,16.25)
    for dx in (-1.43,1.43):
        for dy in (-1.43,1.43):
            tower.part("moulding").box(dx-.25,dx+.25,dy-.25,dy+.25,16.25,20.20)
    for i in range(4):
        t=i*math.pi/2
        face=Assembly("Belfry opening",tower.world((-1.65*math.sin(t),1.65*math.cos(t),16.25)),i*90,"Courtyard")
        belfry=Arch(.94,0,1.65,3.57)
        stone_wall(face,1.68,3.97,.18,belfry,seed=i+14)
        groups.append(face)
    tower.part("soot").rings([[(r*math.cos(t+math.pi/4),r*math.sin(t+math.pi/4),z) for t in angles(4)]
                              for r,z in ((2.58,20.2),(.018,23.0))])
    groups.extend((a,tower))
    return groups


def camera(label,eye,look,lens,shift=0,ortho=0):
    data=bpy.data.cameras.new(label)
    obj=bpy.data.objects.new(label,data)
    bpy.context.scene.collection.objects.link(obj)
    obj.location=eye
    obj.rotation_euler=(Vector(look)-Vector(eye)).to_track_quat("-Z","Y").to_euler()
    data.sensor_fit="HORIZONTAL"
    data.dof.use_dof = not ortho
    data.dof.aperture_fstop = 4.0
    data.dof.focus_distance = 4.8
    data.lens=lens
    data.shift_y=shift
    data.clip_start=.035
    data.clip_end=180
    if ortho:
        data.type="ORTHO"
        data.ortho_scale=ortho
    return obj


def lighting(scene,lights,summer):
    world=bpy.data.worlds.new("Highland blue hour")
    scene.world=world
    world.use_nodes=True
    sky=world.node_tree.nodes["Background"]
    sky.inputs[0].default_value=(.025,.065,.24,1)
    sky.inputs[1].default_value=.40
    watts = {"crossing":48,"wall":18,"table":7,"buffet":9,"passage":11,"altar":6,
             "reading":22,"lantern":21,"corona":14,"yule":2,"summer pillar":10}
    for i,(group,location) in enumerate(lights):
        lamp = light(f"Beeswax {group} {i}","POINT",location,(1,1,1),watts[group],
                     size=.03 if group=="lantern" else .014,kelvin=2050 if group in ("lantern","yule") else 2110)
        if group=="lantern":
            lamp.visible_glossy = False
            lamp.visible_transmission = False
        lamp["source"] = group
        if group == "yule":
            scene.collection.objects.unlink(lamp)
            bpy.data.collections["Season_WinterYule"].objects.link(lamp)
    window_frame = facet(1,"NW moon direction")
    moon = light("Moon beyond NW crown glass","SUN",window_frame.world((.32,1.5,4.86)),(1,1,1),
                 1.95,target=window_frame.world((-1.50,-7.02,-.08)),size=2.5,kelvin=10200)
    moon["source"] = "exterior moon"




def refectory_corona(lights):
    a = Assembly("Gothic wheel corona",(0,0,.40),collection="Suspended lights")
    metal = a.part("graphite","pierced corona")
    for z,r,thick in ((6.28,.95,.016),(6.42,.95,.017),(6.45,.90,.016)):
        path = [(r*math.cos(t),r*math.sin(t),z) for t in angles(96)]
        pipe(metal,path+path[:1],thick,10)
    for i,t in enumerate(angles(12)):
        def radial(r,z,angle=0):
            return (r*math.cos(t+angle),r*math.sin(t+angle),z)
        for start in (0,.26):
            pipe(metal,[radial(.95,6.28,start),radial(.95,6.35,start+.06),
                        radial(.95,6.40,start+.13),radial(.95,6.35,start+.20),radial(.95,6.28,start+.26)],.013)
        pipe(metal,[radial(.90,6.44),radial(.96,6.32),radial(1.05,6.38)],.016)
        x,y,z = radial(1.05,6.38)
        lathe(metal,x,y,[(z-.012,.030),(z+.004,.045),(z+.017,.072),(z+.026,.076),(z+.022,.059)],20)
        candlestick(a,x,y,z,.24+.025*math.sin(i*9),lights,"corona")
        if i%3==0:
            pipe(metal,[radial(.93,6.43),radial(.61,6.77),radial(.32,7.19),radial(.056,7.56)],.014)
    lathe(metal,0,0,[(7.45,.037),(7.53,.082),(7.60,.040)],12)
    for i in range(14):
        z = 7.62+i*.08
        path = [(.032*math.cos(t)*(i%2),.032*math.cos(t)*(1-i%2),z+.057*math.sin(t)) for t in angles(16)]
        pipe(a.part("graphite","suspension chain"),path+path[:1],.009,8)
    return a


def make_room(summer, night=False):
    lights=[]
    rug=Assembly("Persian wool carpet")
    textile(rug,(-.70,-1.57),4.28,3.04,lambda x,y,d:(x,y,.008+d))
    pine=Assembly("Yule evergreen",YULE_POSITION,0,"Season_WinterYule")
    spruce(pine,5.2,1.25,748,True,lights)
    floor=floorboards()
    shells=chamber_walls(lights,summer)
    furnishings=[chaise(),chair("Crimson fauteuil",(.55,.43,0),138,True),buffet(lights),*dining(lights),fireside_table(lights)]
    groups=[floor,refectory_corona(lights),*shells,*buttresses(),*(corner_pier(i) for i in range(8)),vault(),*corridor(lights),
            *court(),pine,rug,wood_basket(),housekeeping(),atmosphere(),*furnishings]
    if night:
        groups.append(galaxy())
    scene=bpy.context.scene
    for a in groups:
        a.build(scene)
    lighting(scene,lights,summer)
    bpy.context.view_layer.update()
    return groups,furnishings


def proof_cameras():
    eye = Vector((-.55,-4.95,1.32))
    def level(name,yaw,lens,shift):
        t = math.radians(yaw)
        return camera(name,eye,eye+Vector((math.sin(t),math.cos(t),0)),lens,shift)
    portrait = level("Level portrait",6.4,22,.135)
    landscape = level("Level landscape",1.6,18,.077)
    detail = camera("Fireside upholstery and split oak",(-1.58,-4.78,1.14),(1.90,.05,.96),33,.014)
    crossing = camera("North passage crossing",(.04,CROSSING_Y-1.50,1.40),(0,CROSSING_Y+.62,1.50),12.5)
    crossing.data.dof.focus_distance = 3.25
    reverse = camera("North threshold looking south", (0,5.43,1.68), (0,-5,1.68), 7.6)
    reverse.data.type = "PANO"
    reverse.data.panorama_type = "EQUIRECTANGULAR"
    reverse.data.longitude_min,reverse.data.longitude_max = map(math.radians,(-180,180))
    reverse.data.latitude_min,reverse.data.latitude_max = map(math.radians,(-80,85))
    return [
        ("01_hero_portrait_moody_winter", portrait, 1536, 2048),
        ("02_hero_portrait_moody_galaxy", portrait, 1536, 2048),
        ("03_hero_landscape_moody_winter", landscape, 2048, 1536),
        ("04_macro_fabrics_fire_shadows", detail, 1200, 1200),
        ("05_corridor_tjunction_moody", crossing, 1200, 900),
        ("06_reverse_from_corridor_clean", reverse, 1200, 900),
    ]


def cycles_settings(scene):
    scene.render.engine = "CYCLES"
    scene.render.compositor_device = "CPU"
    scene.cycles.denoising_use_gpu = False
    scene.cycles.device = "CPU"
    scene.cycles.samples = 112
    scene.cycles.use_adaptive_sampling = True
    scene.cycles.sample_clamp_indirect = 8
    scene.cycles.volume_bounces = 0
    scene.cycles.adaptive_threshold = .015
    scene.cycles.denoiser = "OPENIMAGEDENOISE"
    scene.cycles.denoising_input_passes = "RGB_ALBEDO_NORMAL"
    scene.view_layers[0].cycles.denoising_store_passes = True
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 10
    scene.cycles.diffuse_bounces = 6
    scene.cycles.glossy_bounces = 6
    scene.cycles.transmission_bounces = 8
    scene.cycles.transparent_max_bounces = 8
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGB"
    scene.render.resolution_percentage = 100
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "AgX - Medium High Contrast"
    scene.view_settings.use_white_balance = True
    scene.view_settings.white_balance_temperature = 2950
    scene.view_settings.white_balance_tint = -6
    scene.view_settings.exposure = .12
    tree = bpy.data.node_groups.new("Candlelit print", "CompositorNodeTree")
    scene.compositing_node_group = tree
    tree.interface.new_socket(name="Image",in_out="OUTPUT",socket_type="NodeSocketColor")
    render = tree.nodes.new("CompositorNodeRLayers")
    glow = tree.nodes.new("CompositorNodeGlare")
    glow.inputs["Type"].default_value = "Fog Glow"
    glow.inputs["Threshold"].default_value = 2.0
    glow.inputs["Strength"].default_value = .075
    tree.links.new(render.outputs["Image"],glow.inputs["Image"])
    mask = tree.nodes.new("CompositorNodeEllipseMask")
    mask.inputs["Size"].default_value = (1.02,1.30)
    blur = tree.nodes.new("CompositorNodeBlur")
    blur.inputs["Size"].default_value = (270,270)
    tree.links.new(mask.outputs[0],blur.inputs[0])
    grade = tree.nodes.new("CompositorNodeColorBalance")
    grade.inputs["Factor"].default_value = .20
    grade.inputs[6].default_value = (1.018,1.0,.977,1)
    tree.links.new(glow.outputs["Image"],grade.inputs["Image"])
    exposure = tree.nodes.new("CompositorNodeExposure")
    tree.links.new(grade.outputs[0],exposure.inputs["Image"])
    falloff = shader_math(tree,"MULTIPLY_ADD",blur.outputs[0],.35,-.35)
    tree.links.new(falloff,exposure.inputs["Exposure"])
    grain = tree.nodes.new("ShaderNodeTexWhiteNoise")
    pixels = tree.nodes.new("CompositorNodeImageCoordinates")
    tree.links.new(pixels.outputs["Pixel"],grain.inputs["Vector"])
    gain = shader_math(tree,"MULTIPLY_ADD",grain.outputs["Value"],.025,.9875)
    mix = tree.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    mix.blend_type = "MULTIPLY"
    mix.inputs[0].default_value = 1
    tree.links.new(exposure.outputs[0],mix.inputs[6])
    tree.links.new(gain,mix.inputs[7])
    tree.links.new(mix.outputs[2],tree.nodes.new("NodeGroupOutput").inputs["Image"])


def section_mesh(obj, axis, limit):
    world = obj.matrix_world
    normal = Vector(axis)
    heights = [normal.dot(world @ Vector(p)) for p in obj.bound_box]
    if max(heights) <= limit:
        return
    if min(heights) >= limit:
        obj.hide_render = True
        return
    old = obj.data
    obj.data = old.copy()
    bm = bmesh.new()
    bm.from_mesh(old)
    cut = bmesh.ops.bisect_plane(bm,geom=[*bm.verts,*bm.edges,*bm.faces],
                                 plane_co=world.inverted() @ (normal*limit),
                                 plane_no=world.to_3x3().transposed() @ normal,clear_outer=True)
    edges = [e for e in cut["geom_cut"] if isinstance(e,bmesh.types.BMEdge) and e.is_boundary]
    if edges:
        cap_index = len(obj.data.materials)
        obj.data.materials.append(material("cut limestone"))
        for face in bmesh.ops.holes_fill(bm,edges=edges,sides=0)["faces"]:
            face.material_index = cap_index
            if face.normal.dot(normal)<0:
                face.normal_flip()
    bm.to_mesh(obj.data)
    bm.free()


def cutaway(scene):
    for obj in scene.objects:
        if obj.type != "MESH":
            continue
        collection = obj.users_collection[0].name
        group = obj.parent.name if obj.parent else ""
        if collection in ("Vault","Courtyard","Passage","Season_WinterYule","Suspended lights","Atmosphere","Night galaxy") or group == "Household implements":
            obj.hide_render = True
        elif group == "Quarter-sawn oak boards":
            section_mesh(obj,(0,1,0),APOTHEM+THICKNESS)
        elif collection.startswith("Facet ") or collection in ("Corner piers","Buttresses","Chimney","Fittings"):
            if collection in ("Corner piers","Buttresses"):
                front = obj.parent.location.y < -.10
            else:
                front = group.split()[0] in ("S","SE","SW","W","E") or group in ("Blind arch masonry","Dutch still life")
            section_mesh(obj,(0,0,1),.57 if front else 4.78)
    caps = Assembly("Exposed compound pier cores")
    stone = caps.part("cut limestone")
    for i in range(8):
        root = bpy.data.objects[f"Respond {i+1:02}"]
        x,y = root.location.xy
        z = (.57 if y<-.10 else 4.78)+.008
        stone.face([(x+.276*math.cos(t),y+.276*math.sin(t),z) for t in angles(16)])
        for j,u in enumerate(angles(8)):
            cx,cy = x+.228*math.cos(u),y+.228*math.sin(u)
            stone.face([(cx+.086*math.cos(t),cy+.086*math.sin(t),z+.001) for t in angles(12)])
    caps.build(scene)
    chimney = facet(7,"Exposed chimney section")
    stone = chimney.part("cut limestone")
    contour = [(-HALF_FACET,0),(HALF_FACET,0),(HALF_FACET+THICKNESS*math.tan(math.pi/8),THICKNESS),
               (-HALF_FACET-THICKNESS*math.tan(math.pi/8),THICKNESS)]
    for shape in (clip_polygon(contour,0,-.23,-1),clip_polygon(contour,0,.23,1),
                  [(-.23,0),(.23,0),(.23,.18),(-.23,.18)],
                  [(-.23,.50),(.23,.50),(.23,.85),(-.23,.85)]):
        stone.face([(x,y,4.783) for x,y in shape])
    chimney.build(scene)
    ground = Assembly("Section ground")
    ground.part("slate").box(-100,100,-100,100,-.23,-.18)
    ground.build(scene)



def render_proofs(scene, views, directory, with_tree=False, night=False):
    directory.mkdir(exist_ok=True,parents=True)
    winter = bpy.data.collections["Season_WinterYule"]
    night_collection = bpy.data.collections.get("Night galaxy")
    for index,(name,cam,width,height) in enumerate(views):
        if index == 1 and not night:
            continue
        scene.camera = cam
        scene.render.resolution_x,scene.render.resolution_y = width,height
        winter.hide_render = not with_tree or index >= 3
        if night_collection:
            night_collection.hide_render = index != 1
        destination = directory/(name+".png")
        with tempfile.TemporaryDirectory(dir=directory) as staging:
            image = Path(staging)/destination.name
            scene.render.filepath = str(image.resolve())
            result = bpy.ops.render.render(write_still=True)
            if result != {"FINISHED"} or not image.is_file():
                raise RuntimeError(f"Render failed for {name} using {cam.name}")
            image.replace(destination)


def verify_turnoffs():
    scene = bpy.context.scene
    depsgraph = bpy.context.evaluated_depsgraph_get()
    north = [[0,APOTHEM,0]]+[[0,PASSAGE_START+4*i,0] for i in range(4)]+[[0,CROSSING_Y,0]]
    wings = {name:[[0,CROSSING_Y,0],[sign*1.15,CROSSING_Y,0],[sign*3.65,CROSSING_Y,0],
                   [sign*(1.15+WING_LENGTH-.40),CROSSING_Y,0]]
             for name,sign in (("east",1),("west",-1))}
    def obstruction(start,end):
        start,end = Vector(start),Vector(end)
        direction = (end-start).normalized()
        while (end-start).dot(direction) > .0001:
            hit,point,_,_,obj,_ = scene.ray_cast(depsgraph,start,direction,distance=(end-start).length)
            if not hit:
                return None
            if obj.users_collection[0].name != "Atmosphere":
                return obj
            start = point+direction*.001
        return None
    for route in (north,*wings.values()):
        for start,end in zip(route,route[1:]):
            a,b = Vector(start),Vector(end)
            across = (b-a).cross(Vector((0,0,1))).normalized()
            for side in (-.61,0,.61):
                for z in (.11,.90,1.78):
                    offset = across*side+Vector((0,0,z))
                    obj = obstruction(a+offset,b+offset)
                    if obj:
                        raise ValueError(f"Blocked walking segment {start} to {end} at {obj.name}")
            for t in np.linspace(0,1,13):
                point = a.lerp(b,t)
                hit,z,_,_,obj,_ = scene.ray_cast(depsgraph,point+Vector((0,0,.15)),(0,0,-1),distance=.18)
                if not hit or abs(z.z)>.008:
                    raise ValueError(f"Missing walking surface at {point}")
    cameras = {"north_threshold":(0,APOTHEM-.1,1.6),"winter_portrait":(-.55,-4.95,1.32)}
    for route in wings.values():
        x,y,_ = route[-2]
        for camera_location in cameras.values():
            for dx in (-.36,.36):
                for dy in (-.36,.36):
                    for height in (.04,.25,1,1.8):
                        if not obstruction(camera_location,(x+dx,y+dy,height)):
                            raise ValueError(f"Actor visible around corner at {x}, {y} from {camera_location}")
    routes = {"north":north,**wings}
    gltf = {label:[[x,z,-y] for x,y,z in path] for label,path in routes.items()}
    return {"coordinates":"Blender world XYZ, metres, Z up",**routes,
            "gltf_y_up_m":gltf,"tested_actor_width_m":1.22,"tested_head_height_m":1.78,
            "sightline_origins_m":cameras,"occluded_from_north_door_at_x_m":[-3.65,3.65]}



def fireside_lanes():
    from collections import deque
    from mathutils.geometry import convex_hull_2d

    spacing = .05
    axis = np.arange(-APOTHEM,APOTHEM+spacing/2,spacing)
    xx,yy = np.meshgrid(axis,axis)
    free = np.full(xx.shape,np.inf)
    for i,t in enumerate(angles(8)):
        distance = APOTHEM-(-math.sin(t)*xx+math.cos(t)*yy)
        if i in (0,4):
            half = .88 if i==4 else 1.15
            distance = np.where(abs(xx)<half,np.hypot(half-abs(xx),np.maximum(0,distance)),distance)
        free = np.minimum(free,distance)

    fixtures = {"NW fittings":"window seat","NE fittings":"hearthstep","SE fittings":"bookcase carcass"}
    furniture = {"Victorian chaise","Crimson fauteuil","Walnut buffet","Refectory table","Armillary table",
                 "Wicker billet basket","Yule evergreen","Household implements"}
    polygons = {}
    for root in bpy.context.scene.objects:
        if root.name not in furniture|fixtures.keys() and not root.name.startswith("Dining chair "):
            continue
        pieces = []
        for obj in root.children:
            if obj.type!="MESH" or fixtures.get(root.name,"") not in obj.name:
                continue
            xyz = np.empty(len(obj.data.vertices)*3,np.float32)
            obj.data.vertices.foreach_get("co",xyz)
            pose = np.asarray(obj.matrix_world)
            xyz = xyz.reshape(-1,3) @ pose[:3,:3].T+pose[:3,3]
            pieces.extend(map(tuple,xyz[xyz[:,2]<1,:2]))
        if not pieces:
            continue
        points = list(set(pieces))
        poly = np.asarray([points[i] for i in convex_hull_2d([Vector(p) for p in points])])
        if np.sum(poly[:,0]*np.roll(poly[:,1],-1)-poly[:,1]*np.roll(poly[:,0],-1))<0:
            poly = poly[::-1]
        polygons[root.name] = poly
        inside = np.ones(free.shape,dtype=bool)
        dist = np.full(free.shape,np.inf)
        for a,b in zip(poly,np.roll(poly,-1,axis=0)):
            dx,dy = b-a
            u,v = xx-a[0],yy-a[1]
            inside &= dx*v-dy*u>=0
            t = np.clip((u*dx+v*dy)/(dx*dx+dy*dy),0,1)
            dist = np.minimum(dist,np.hypot(u-t*dx,v-t*dy))
        free = np.minimum(free,np.where(inside,0,dist))

    def separation(first,second):
        def from_vertices(points,edges):
            gap = np.inf
            for a,b in zip(edges,np.roll(edges,-1,axis=0)):
                d = b-a
                frac = np.clip((points-a) @ d/(d@d),0,1)
                gap = min(gap,np.linalg.norm(points-a-frac[:,None]*d,axis=1).min())
            return gap
        return min(from_vertices(first,second),from_vertices(second,first))

    chair = polygons["Crimson fauteuil"]
    gaps = {name:float(separation(chair,other)) for name,other in polygons.items() if name!="Crimson fauteuil"}
    waypoints = {"south door":(0,-5.10),"north corridor":(0,5.10),"chaise aisle":(.30,-1.49),
                 "south of chair":(.40,-.89),"hearth apron":(2.58,2.57),"north of chair":(.52,1.82),
                 "dining aisle":(-.74,.42),"east of chair":(1.92,.45)}
    cells = {name:(int(round((y+APOTHEM)/spacing)),int(round((x+APOTHEM)/spacing)))
             for name,(x,y) in waypoints.items()}
    diameter = 1.22
    available = free>=diameter/2+spacing*math.sqrt(2)/2
    start = cells["south door"]
    queue = deque([start])
    reached = {start}
    while queue:
        row,col = queue.popleft()
        for r,c in ((row-1,col),(row+1,col),(row,col-1),(row,col+1)):
            if 0<=r<len(axis) and 0<=c<len(axis) and available[r,c] and (r,c) not in reached:
                reached.add((r,c))
                queue.append((r,c))
    blocked = [name for name,cell in cells.items() if cell not in reached]
    if blocked:
        raise ValueError(f"Blocked {diameter} m dog lane at {blocked}, local diameters {[(k,round(2*free[v],2)) for k,v in cells.items()]}")
    return dict(verified_diameter_m=diameter,grid_spacing_m=spacing,connected_waypoints_xy_m=waypoints,
                chair_to_obstacle_m=gaps)


def practical_light_audit():
    from mathutils.bvhtree import BVHTree

    scene = bpy.context.scene
    flames = [(obj.matrix_world.inverted(),BVHTree.FromObject(obj,bpy.context.evaluated_depsgraph_get()))
              for obj in scene.objects if obj.type=="MESH" and obj.active_material and obj.active_material.name=="flame"]
    def inside_wick_flame(lamp):
        for inverse,mesh in flames:
            center = inverse @ lamp.matrix_world.translation
            point,normal,_,_ = mesh.find_nearest(center,.015)
            if point is not None and (center-point).dot(normal)<0:
                return True
        return False

    sources = {}
    for obj in scene.objects:
        if obj.type!="LIGHT":
            continue
        source = obj.get("source")
        if source=="exterior moon":
            where = facet(1,"moon coordinates").pose.inverted() @ obj.location
            if obj.data.type!="SUN" or where.y<=.764:
                raise ValueError("Moon direction must originate outside the NW panes")
        elif source=="hearth VDB":
            if obj.data.type!="POINT" or obj.get("flame_voxel_value",0)<=.35:
                raise ValueError("Firelight requires an incandescent VDB voxel")
        elif not source or obj.data.type!="POINT" or not inside_wick_flame(obj):
            raise ValueError(f"Light outside a modeled emitter: {obj.name}")
        sources.setdefault(source,[]).append(dict(name=obj.name,xyz_m=list(obj.location),type=obj.data.type,
            kelvin=obj.data.temperature,power=obj.data.energy,
            radius_m=obj.data.shadow_soft_size if obj.data.type=="POINT" else None))
    return sources


def verify_chamber():
    def local_vertices(root):
        return [v.co for obj in root.children if obj.type == "MESH" for v in obj.data.vertices]

    floor = bpy.data.objects["Quarter-sawn oak boards subfloor walnut"]
    corners = {tuple(v.co.xy) for v in floor.data.vertices
               if abs(v.co.z+.004)<1e-5 and abs(v.co.xy.length-CIRCUMRADIUS)<1e-5}
    if len(corners) != 8:
        raise ValueError("Expected eight finished-floor corners")
    center_errors, widths, apothems = {}, [], []
    for index,name in enumerate(FACETS):
        root = bpy.data.objects[name+" masonry"]
        inverse = root.matrix_world.inverted()
        ends = sorted((inverse @ Vector((*p,0)) for p in corners),key=lambda v: abs(v.y))[:2]
        midpoint = (ends[0]+ends[1])/2
        widths.append((ends[0]-ends[1]).length)
        apothems.append((root.matrix_world @ midpoint).xy.length)
        surface = [p.x for p in local_vertices(root) if -.006<p.y<.001 and p.z<1.8]
        center_errors[name] = (midpoint-Vector(((min(surface)+max(surface))/2,0,0))).length
    if max(center_errors.values())>=.001 or max(widths)-min(widths)>1e-5:
        raise ValueError(f"Facet alignment failed {center_errors}")
    if max(abs(v-5.4) for v in apothems)>1e-5:
        raise ValueError(f"Octagon apothems differ from plan {apothems}")
    feet = {}
    for root in bpy.context.scene.objects:
        if root.parent or not (root.name in ("Victorian chaise","Crimson fauteuil","Walnut buffet","Refectory table","Armillary table")
                               or root.name.startswith("Dining chair ")):
            continue
        rests = [min((obj.matrix_world @ v.co).z for v in obj.data.vertices)
                 for obj in root.children if "foot " in obj.name]
        if len(rests) != (2 if root.name=="Refectory table" else 4) or max(map(abs,rests))>1e-5:
            raise ValueError(f"Floor contacts failed for {root.name} {rests}")
        feet[root.name] = rests
    if len(feet)!=9:
        raise ValueError(f"Missing furniture contacts {list(feet)}")
    hearth = bpy.data.objects["NE fittings"]
    def bounds(label):
        return np.array([v.co[:] for o in hearth.children if label in o.name for v in o.data.vertices])
    step = bounds("dressed hearthstep")
    frieze = bounds("relief frieze")
    soffit = bounds("arched soffit")
    fireback = bounds("fireback")
    depth = float(min(fireback[:,1])-min(soffit[:,1]))
    width = float(np.ptp(soffit[:,0]))
    height = float(max(soffit[:,2])-max(step[:,2]))
    step_size = np.ptp(step,axis=0)
    if not np.allclose([width,height,depth,*step_size,*np.ptp(frieze,axis=0)[[0,2]]],
                       [3.05,1.85,1.00,4.25,.78,.18,4.15,1.10],atol=.003):
        raise ValueError("Hearth dimensions differ from plan")
    gaps = {}
    for name in ("Persian wool carpet","Victorian chaise","Crimson fauteuil"):
        root = bpy.data.objects[name]
        transform = hearth.matrix_world.inverted() @ root.matrix_world
        nearest = max((transform @ v for v in local_vertices(root)),key=lambda p:p.y)
        gaps[name] = float(min(step[:,1])-nearest.y)
    if min(gaps.values()) < 1:
        raise ValueError(f"Hearthside clearance failed {gaps}")
    sources = practical_light_audit()
    chair_root = bpy.data.objects["Crimson fauteuil"]
    forward = chair_root.matrix_world.to_3x3() @ Vector((0,-1,0))
    return dict(dog_lanes=fireside_lanes(),crimson_fauteuil=dict(xyz_m=list(chair_root.location),forward_world=list(forward),
                bearing_degrees_east_of_north=math.degrees(math.atan2(forward.x,forward.y))),
                light_sources=sources,corridor_waypoints_m=verify_turnoffs(),
                facet_center_error_m=center_errors, facet_widths_m=widths, across_flats_m=2*np.mean(apothems),
                feet_z_m=feet, opening_m=[width,height,depth], frieze_width_height_m=np.ptp(frieze,axis=0)[[0,2]].tolist(),
                step_m=step_size.tolist(), clearance_m=gaps, hood_top_m=float(max(bounds("hood courses")[:,2])))


def baked_pigment(mat, obj):
    tree = mat.node_tree
    original_scene = bpy.context.scene
    studio = bpy.data.scenes.new("Albedo bake")
    studio.collection.objects.link(obj)
    studio.render.engine = "CYCLES"
    studio.cycles.samples = 1
    bpy.context.window.scene = studio
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    image = bpy.data.images.new(mat.name+" export albedo",2048,2048,alpha=False)
    target = tree.nodes.new("ShaderNodeTexImage")
    target.image = image
    tree.nodes.active = target
    emit = tree.nodes.new("ShaderNodeEmission")
    shader = tree.nodes["Principled BSDF"]
    surface = tree.nodes["Material Output"].inputs["Surface"]
    original = surface.links[0].from_socket
    tree.links.new(shader.inputs["Base Color"].links[0].from_socket,emit.inputs["Color"])
    tree.links.new(emit.outputs[0],surface)
    try:
        if bpy.ops.object.bake(type="EMIT",margin=12)!={"FINISHED"}:
            raise RuntimeError(f"Failed to bake {mat.name}")
        image.pack()
    finally:
        tree.links.new(original,surface)
        tree.nodes.remove(emit)
        tree.nodes.remove(target)
        bpy.context.window.scene = original_scene
        bpy.data.scenes.remove(studio)
    return image


def export_chamber(destination):
    winter = bpy.data.collections["Season_WinterYule"]
    winter.hide_render = False
    pigments = {}
    for name in ("celestial fresco","woven carpet"):
        mat = bpy.data.materials.get(name)
        obj = next((o for o in bpy.context.scene.objects if o.type=="MESH" and o.active_material==mat),None)
        if mat and obj:
            pigments[name] = baked_pigment(mat,obj)
    for obj in bpy.context.scene.objects:
        if obj.users_collection[0].name == "Atmosphere" or (obj.type=="MESH" and obj.active_material and obj.active_material.name.endswith("volume")):
            obj.select_set(False)
            continue
        obj.select_set(obj.type in ("EMPTY","MESH") or (obj.type=="LIGHT" and obj.data.type!="AREA"))
    restore = []
    temporary = []
    baked = {}
    def connect(tree,socket,source):
        original = socket.links[0].from_socket if socket.is_linked else None
        restore.append((tree,socket,original))
        tree.links.new(source,socket)
    def export_image(tree, source, kind, settings):
        key = (source.name,kind,tuple(settings))
        if key not in baked:
            data = source.copy()
            scale = min(1,1024/max(source.size))
            data.scale(max(1,round(source.size[0]*scale)),max(1,round(source.size[1]*scale)))
            pixels = np.empty(len(data.pixels),np.float32)
            data.pixels.foreach_get(pixels)
            rgb = pixels.reshape(-1,4)[:,:3]
            if kind == "roughness":
                rgb[:] = settings[0]+(settings[1]-settings[0])*rgb
            else:
                rgb[:] = np.where(rgb<=.04045,rgb/12.92,((rgb+.055)/1.055)**2.4)
                if kind == "velvet":
                    rgb[:] = (rgb @ [.2126,.7152,.0722])[:,None]
                if kind == "metal":
                    blend = settings[0]
                    rgb[:] = rgb*(1-blend)+blend*np.array(settings[1:])
                rgb[:] = np.where(rgb<.0031308,rgb*12.92,1.055*np.maximum(0,rgb)**(1/2.4)-.055)
            width,height = data.size[:]
            bpy.data.images.remove(data)
            data = bpy.data.images.new(f"{source.name} {kind} {len(baked)}",width,height,alpha=False)
            data.colorspace_settings.name = "Non-Color" if kind == "roughness" else "sRGB"
            data.pixels.foreach_set(pixels)
            data.pack()
            baked[key] = data
        node = tree.nodes.new("ShaderNodeTexImage")
        node.image = baked[key]
        temporary.append((tree,node))
        return node.outputs[0]
    for mat in bpy.data.materials:
        tree = mat.node_tree
        if not tree or "Principled BSDF" not in tree.nodes:
            continue
        shader = tree.nodes["Principled BSDF"]
        if mat.name in ("glass","seeded lantern glass"):
            connect(tree,tree.nodes["Material Output"].inputs["Surface"],shader.outputs[0])
        if "scan_tint" in mat:
            name = mat.name
            source = tree.nodes["Scan diffuse"]
            diffuse = source.outputs[0]
            if name in ("olive","wine"):
                diffuse = export_image(tree,source.image,"velvet",())
            if name in METAL_SCANS:
                iron = name in ("graphite","fire iron")
                diffuse = export_image(tree,source.image,"metal",(.62,.33,.31,.29) if iron else (.88,.72,.68,.60))
            connect(tree,shader.inputs["Base Color"],diffuse)
            connect(tree,shader.inputs["Normal"],tree.nodes["Scan relief"].outputs[0])
            rough_image = tree.nodes["Scan rough"].image
            connect(tree,shader.inputs["Roughness"],export_image(tree,rough_image,"roughness",mat["scan_roughness"]))
            if name.startswith("plank"):
                for socket,limits in (("Coat Weight",(.33,.22)),("Coat Roughness",(.10,.22))):
                    connect(tree,shader.inputs[socket],export_image(tree,rough_image,"roughness",limits))
            if name in ("olive","wine"):
                connect(tree,shader.inputs["Sheen Roughness"],export_image(tree,rough_image,"roughness",(.30,.50)))
        elif mat.name in ("vault","hewn","freestone"):
            connect(tree,shader.inputs["Base Color"],tree.nodes["Image Texture"].outputs[0])
            connect(tree,shader.inputs["Normal"],tree.nodes["Normal Map"].outputs[0])
        if mat.name in pigments:
            node = tree.nodes.new("ShaderNodeTexImage")
            node.image = pigments[mat.name]
            temporary.append((tree,node))
            connect(tree,shader.inputs["Base Color"],node.outputs["Color"])
    try:
        result = bpy.ops.export_scene.gltf(filepath=str(destination),export_format="GLB",use_selection=True,
                                          export_animations=False,export_cameras=False,export_lights=True,
                                          export_tangents=True,export_yup=True)
    finally:
        for tree,socket,source in reversed(restore):
            if source:
                tree.links.new(source,socket)
            else:
                tree.links.remove(socket.links[0])
        for tree,node in temporary:
            tree.nodes.remove(node)
        for image in (*baked.values(),*pigments.values()):
            bpy.data.images.remove(image)
    if result != {"FINISHED"}:
        raise RuntimeError(f"Chamber export failed {result}")
    with destination.open("rb") as stream:
        magic,version,size,length,chunk = struct.unpack("<4sIII4s",stream.read(20))
        if (magic,version,size,chunk) != (b"glTF",2,destination.stat().st_size,b"JSON"):
            raise ValueError("Invalid GLB header")
        model = json.loads(stream.read(length))
        binary = stream.read()
    for mat in model["materials"]:
        original = bpy.data.materials.get(mat["name"])
        if original and "scan_tint" in original and mat["name"] not in pigments:
            mat["pbrMetallicRoughness"]["baseColorFactor"] = [*original["scan_tint"],1]
        if mat["name"] in ("hot","ember"):
            mat["emissiveFactor"] = list(PALETTE[mat["name"]])
    for lamp in model.get("extensions",{}).get("KHR_lights_punctual",{}).get("lights",[]):
        color = lamp.get("color",(1,1,1))
        peak = max(color)
        if peak > 1:
            lamp["color"] = [channel/peak for channel in color]
            lamp["intensity"] *= peak
    full = model["scenes"][model["scene"]]
    seasonal = {o.name for o in winter.objects if o.parent is None}
    winter_nodes = [i for i in full["nodes"] if model["nodes"][i].get("name") in seasonal]
    if len(winter_nodes)!=len(seasonal):
        raise ValueError("Incomplete winter scene in GLB")
    night = bpy.data.collections.get("Night galaxy")
    night_names = {obj.name for obj in night.objects if obj.parent is None} if night else set()
    daylight = [i for i in full["nodes"] if model["nodes"][i].get("name") not in night_names]
    model["scenes"] = [dict(name="Permanent chamber",nodes=[i for i in daylight if i not in winter_nodes]),
                       dict(name="Winter Yule chamber",nodes=daylight)]
    if night:
        model["scenes"].append(dict(name="Winter Yule chamber at night",nodes=full["nodes"]))
    model["scene"] = 0
    contents = json.dumps(model,separators=(",",":")).encode()
    contents += b" " * (-len(contents)%4)
    with destination.open("wb") as stream:
        stream.write(struct.pack("<4sIII4s",magic,version,20+len(contents)+len(binary),len(contents),chunk))
        stream.write(contents)
        stream.write(binary)


def main():
    args = argparse.ArgumentParser()
    args.add_argument("--summer-hearth",action="store_true")
    args.add_argument("--textures-dir",type=Path,default=TEXTURES/"octagonal-hall")
    args.add_argument("--pbr-dir",type=Path,default=TEXTURES/"pbr-scans-4k")
    args.add_argument("--with-yule-tree",action="store_true")
    args.add_argument("--night-galaxy",action="store_true")
    args.add_argument("--out",type=Path,default=ROOT)
    options = args.parse_args(sys.argv[sys.argv.index("--")+1:] if "--" in sys.argv else [])
    options.out.mkdir(parents=True,exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    flame_frame = options.out/"hearth_frame_36.vdb"
    if not options.summer_hearth and not flame_frame.is_file():
        with tempfile.TemporaryDirectory(dir=options.out) as cache:
            shutil.copyfile(bake_hearth(Path(cache)),flame_frame)
        bpy.ops.wm.read_factory_settings(use_empty=True)
    load_scans(options.pbr_dir)
    load_plates(options.textures_dir)
    make_room(options.summer_hearth,options.night_galaxy)
    if not options.summer_hearth:
        install_hearth_fire(flame_frame)
    scene = bpy.context.scene
    measurements = verify_chamber()
    cycles_settings(scene)
    views = proof_cameras()
    with tempfile.TemporaryDirectory(dir=options.out) as staging:
        model = Path(staging)/"octagonal_palace_chamber.glb"
        export_chamber(model)
        model.replace(options.out/model.name)
        report = Path(staging)/"chamber_measurements.json"
        report.write_text(json.dumps({"blender":measurements},indent=2)+"\n")
        report.replace(options.out/report.name)
    render_proofs(scene,views,options.out/"qa_v4",options.with_yule_tree,options.night_galaxy)


if __name__ == "__main__":
    main()
