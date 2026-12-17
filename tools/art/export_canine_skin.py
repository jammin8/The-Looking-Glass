import bpy
import struct
import sys
from pathlib import Path

def cluster_skin(vertices, indices):
    count = len(vertices) // 20
    triangles = list(zip(indices[::3], indices[1::3], indices[2::3]))
    incident = [set() for _ in range(count)]
    for face, corners in enumerate(triangles):
        for v in corners:
            incident[v].add(face)
    pending = set(range(len(triangles)))
    packed = bytearray()
    order = {}
    result = []
    active = {}
    first = 0
    while pending:
        if active:
            def priority(f):
                a, b, c = triangles[f]
                hits = (a in active) + (b in active) + (c in active)
                degree = len(incident[a])+len(incident[b])+len(incident[c])
                return 7 * hits - degree, f
            candidates = set().union(*(incident[v] for v in active))
        else:
            candidates = set()
        if candidates:
            face = max(candidates, key=priority)
        else:
            while first not in pending:
                first += 1
            face = first
        pending.remove(face)
        for v in triangles[face]:
            incident[v].discard(face)
            if v not in order:
                order[v] = len(order)
                packed.extend(vertices[v*20:v*20+20])
            result.append(order[v])
            active.pop(v, None)
            active[v] = None
        while len(active) > 16:
            del active[next(iter(active))]
    assert len(packed) == len(vertices)
    return packed, result


def ramp(value, low, high):
    t = min(1, max(0, (value-low)/(high-low)))
    return t*t*(3-2*t)


def paw_weights(xyz, weights):
    x, y, z = xyz
    hind = x < 0
    joint = (33 if hind else 19) + (5 if z > 0 else 0)
    height = .114 if hind else .074
    blend = 1-ramp(y, height+.005, height+.038)
    if not blend:
        return weights
    toe = 1-ramp(y, .026, .056)
    shin = ramp(y, height-.020, height+.023)
    influence = {i: w*(1-blend) for w, i in weights}
    for i, w in [(joint-1, shin), (joint, (1-shin)*(1-toe)), (joint+1, (1-shin)*toe)]:
        influence[i] = influence.get(i, 0) + blend*w
    return [(w, i) for i, w in influence.items() if w > 0]


rig = next(o for o in bpy.context.scene.objects if o.type == "ARMATURE")
rig.data.pose_position = 'REST'
bpy.context.view_layer.update()
bones = list(rig.data.bones)
names = [b.name for b in bones]
assert len(bones) == 40
vertices = bytearray()
indices = []
skeleton = bytearray()


def axes(p):
    return -p.y, p.z, -p.x


for b in bones:
    skeleton.extend(struct.pack('<6f', *axes(b.head_local), *axes(b.tail_local)))
print(names)
for o in sorted(bpy.context.scene.objects, key=lambda obj: obj.name == 'Canine integument'):
    body = o.name == 'Canine integument'
    if not body and (not o.parent_bone or not o.name.startswith(('Left iris', 'Right iris', 'Left palpebral', 'Right palpebral', 'Nasal', 'Anterior lip', 'Philtrum', 'Commissure'))):
        continue
    material = 0 if body else 1 if 'iris' in o.name else 2 if 'Nasal' in o.name else 3
    if o.type == 'MESH' and not body:
        reduce = o.modifiers.new('Mobile', 'DECIMATE')
        reduce.ratio = 0.34
        reduce.use_collapse_triangulate = True
    ev = o.evaluated_get(bpy.context.evaluated_depsgraph_get())
    mesh = ev.to_mesh()
    transform = rig.matrix_world.inverted() @ ev.matrix_world
    normal = transform.to_3x3().inverted().transposed()
    offset = len(vertices) // 20
    for v in mesh.vertices:
        xyz = axes(transform @ v.co)
        n = axes((normal @ v.normal).normalized())
        weights = [(g.weight, names.index(o.vertex_groups[g.group].name)) for g in v.groups if g.weight > 0] if body else [(1, 8)]
        if body:
            weights = paw_weights(xyz, weights)
        weights = sorted(weights, reverse=True)[:4]
        total = sum(w for w, _ in weights)
        assert total > 0
        weights += [(0, 0)] * (4 - len(weights))
        codes = [round(255 * w / total) for w, _ in weights]
        codes[0] += 255 - sum(codes)
        vertices.extend(struct.pack('<4h4b8B', *[round(x * 32768) for x in xyz], material, *[round(x * 127) for x in n], 0, *[i for _, i in weights], *codes))
    mesh.calc_loop_triangles()
    for tri in mesh.loop_triangles:
        indices.extend(offset + i for i in tri.vertices)
    print(o.name, len(mesh.vertices), [tuple(round(x, 4) for x in axes(transform @ __import__('mathutils').Vector(p))) for p in [ev.bound_box[0], ev.bound_box[6]]])
    ev.to_mesh_clear()
vertices, indices = cluster_skin(vertices, indices)
count = len(vertices) // 20
assert max(indices) < count < 65536
Path(sys.argv[-1]).write_bytes(struct.pack('<4sIII', b'SKN1', len(bones), count, len(indices)) + skeleton + vertices + struct.pack('<%dH' % len(indices), *indices))
