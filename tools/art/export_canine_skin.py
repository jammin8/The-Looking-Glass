import bpy
import struct
import sys
from pathlib import Path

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
count = len(vertices) // 20
assert max(indices) < count < 65536
Path(sys.argv[-1]).write_bytes(struct.pack('<4sIII', b'SKN1', len(bones), count, len(indices)) + skeleton + vertices + struct.pack('<%dH' % len(indices), *indices))
