import math
import struct
import unittest
from pathlib import Path


class CanineSkinTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.data = (Path(__file__).resolve().parents[2] / 'App/Resources/Canine.skin').read_bytes()
        cls.magic, cls.bones, cls.count, cls.indices = struct.unpack_from('<4sIII', cls.data)
        cls.end = 976 + cls.count * 20

    def test_layout(self):
        self.assertEqual(self.magic, b'SKN1')
        self.assertEqual(self.bones, 40)
        self.assertLess(self.count, 65536)
        self.assertEqual(self.indices % 3, 0)
        self.assertEqual(len(self.data), self.end + 2 * self.indices)
        for bone in struct.iter_unpack('<6f', self.data[16:976]):
            self.assertTrue(all(math.isfinite(c) for c in bone))
            self.assertGreater(math.dist(bone[:3], bone[3:]), 0.001)

    def test_influences(self):
        for point in struct.iter_unpack('<4h4b8B', self.data[976:self.end]):
            self.assertIn(point[3], range(4))
            self.assertLess(max(point[8:12]), self.bones)
            self.assertEqual(sum(point[12:]), 255)

    def test_distal_joints_and_toes(self):
        counts = dict.fromkeys([19, 24, 33, 38], 0)
        for v in struct.iter_unpack('<4h4b8B', self.data[976:self.end]):
            x, y, z = v[:3]
            joint = (33 if x < 0 else 19) + (5 if z > 0 else 0)
            if y < 0.025 * 32768:
                self.assertEqual((v[8], v[12]), (joint + 1, 255))
            if v[8] == joint and v[12] >= 160:
                counts[joint] += 1
        for count in counts.values():
            self.assertGreater(count, 30)

    def test_triangle_locality(self):
        cache = {}
        misses = 0
        for (index,) in struct.iter_unpack('<H', self.data[self.end:]):
            if index not in cache:
                misses += 1
            cache.pop(index, None)
            cache[index] = None
            if len(cache) > 32:
                del cache[next(iter(cache))]
        self.assertLess(misses, self.count * 1.4)

    def test_connected_body(self):
        materials = list(self.data[982:self.end:20])
        parent = list(range(self.count))

        def root(i):
            while parent[i] != i:
                parent[i] = parent[parent[i]]
                i = parent[i]
            return i

        for a, b, c in struct.iter_unpack('<3H', self.data[self.end:]):
            self.assertLess(max(a,b,c), self.count)
            self.assertEqual(materials[a], materials[b])
            self.assertEqual(materials[a], materials[c])
            parent[root(b)] = root(a)
            parent[root(c)] = root(a)
        self.assertEqual(len({root(i) for i, m in enumerate(materials) if m == 0}), 1)


if __name__ == '__main__':
    unittest.main()
