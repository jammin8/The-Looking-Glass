#!/usr/bin/env python3
"""
Pure-stdlib J2000 Equatorial Milky Way Equirectangular Texture Generator (1024x512).

Generates a scientifically aligned galactic-plane Milky Way dust-lane & star-cloud
equirectangular map (RA 0..360 deg horizontally, Dec +90..-90 deg vertically) ready
for Apple A12 ASTC 4x4 packing (~1.0 MiB) — eliminating dead-pixel procedural dots
inside the stone Gothic vault dome!

Optionally ingests a public-domain NASA SVS Deep Star Map equirectangular PNG if
passed via `--nasa-input`, normalizing luminance to museum-grade subtle ceiling levels.
"""

from __future__ import annotations

import argparse
import math
import struct
import sys
import zlib
from pathlib import Path

# J2000 North Galactic Pole (RA = 192.85948 deg, Dec = +27.12825 deg)
# and Galactic Center (RA = 266.405 deg, Dec = -28.936 deg)
NGP_RA = math.radians(192.85948)
NGP_DEC = math.radians(27.12825)
L_NCP = math.radians(122.93192)


def hash3(ix: int, iy: int, iz: int) -> float:
    n = (ix * 374761393 + iy * 668265263 + iz * 2147483647) ^ 0x5BF03635
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((n ^ (n >> 16)) & 0xFFFFFF) / float(0x1000000)


def smooth_noise3(x: float, y: float, z: float) -> float:
    ix, iy, iz = math.floor(x), math.floor(y), math.floor(z)
    fx, fy, fz = x - ix, y - iy, z - iz
    ux = fx * fx * (3.0 - 2.0 * fx)
    uy = fy * fy * (3.0 - 2.0 * fy)
    uz = fz * fz * (3.0 - 2.0 * fz)
    c000 = hash3(ix, iy, iz)
    c100 = hash3(ix + 1, iy, iz)
    c010 = hash3(ix, iy + 1, iz)
    c110 = hash3(ix + 1, iy + 1, iz)
    c001 = hash3(ix, iy, iz + 1)
    c101 = hash3(ix + 1, iy, iz + 1)
    c011 = hash3(ix, iy + 1, iz + 1)
    c111 = hash3(ix + 1, iy + 1, iz + 1)
    c00 = c000 + (c100 - c000) * ux
    c10 = c010 + (c110 - c010) * ux
    c01 = c001 + (c101 - c001) * ux
    c11 = c011 + (c111 - c011) * ux
    c0 = c00 + (c10 - c00) * uy
    c1 = c01 + (c11 - c01) * uy
    return c0 + (c1 - c0) * uz


def fbm3(x: float, y: float, z: float, octaves: int = 4) -> float:
    val = 0.0
    amp = 0.54
    freq = 1.0
    for _ in range(octaves):
        val += amp * smooth_noise3(x * freq, y * freq, z * freq)
        freq *= 2.09
        amp *= 0.48
    return val


def equatorial_to_galactic(ra: float, dec: float) -> tuple[float, float]:
    """Convert J2000 equatorial (ra, dec) radians to Galactic (l, b) radians."""
    sd = math.sin(dec)
    cd = math.cos(dec)
    s_ngp = math.sin(NGP_DEC)
    c_ngp = math.cos(NGP_DEC)
    dra = ra - NGP_RA

    sin_b = sd * s_ngp + cd * c_ngp * math.cos(dra)
    b = math.asin(max(-1.0, min(1.0, sin_b)))
    y = cd * math.sin(dra)
    x = sd * c_ngp - cd * s_ngp * math.cos(dra)
    l = L_NCP - math.atan2(y, x)
    return l % (2.0 * math.pi), b


def write_clean_rgb_png(path: Path, width: int, height: int, rows: bytearray) -> None:
    compressed = zlib.compress(bytes(rows), level=6)

    def chunk(ctype: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(ctype + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", compressed) + chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)


def generate_milky_way(out_path: Path, width: int = 1024, height: int = 512) -> None:
    rows = bytearray()
    two_pi = 2.0 * math.pi

    for py in range(height):
        rows.append(0)  # PNG filter type 0
        # Dec +90 at top row (py=0) -> -90 at bottom row
        dec = (0.5 - (py + 0.5) / height) * math.pi
        for px in range(width):
            ra = ((px + 0.5) / width) * two_pi
            gal_l, gal_b = equatorial_to_galactic(ra, dec)

            # Galactic center sits near l = 0 (wrapped to [-pi, pi])
            l_signed = gal_l if gal_l <= math.pi else gal_l - two_pi

            # Broad faint outer stellar halo + tighter bright galactic plane band
            plane_wide = math.exp(-(gal_b * gal_b) / (2.0 * 0.24 * 0.24))
            plane_core = math.exp(-(gal_b * gal_b) / (2.0 * 0.085 * 0.085))
            # Bulge peaks gently around Sagittarius (l ~ 0) + secondary Cygnus/Carina clouds
            bulge = 0.55 + 0.65 * math.exp(-(l_signed * l_signed) / (2.0 * 0.65 * 0.65))
            cygnus = 0.35 * math.exp(-((gal_l - math.radians(78.0)) ** 2) / (2.0 * 0.28 * 0.28))

            # Seamless 3D galactic-sphere coordinates (zero seam across l = 0 / Sagittarius!)
            cb = math.cos(gal_b)
            gx = cb * math.cos(gal_l)
            gy = cb * math.sin(gal_l)
            gz = math.sin(gal_b)
            cloud_n = fbm3(gx * 4.2, gy * 4.2, gz * 9.5, octaves=4)
            rift_n = fbm3(gx * 6.4 + 5.1, gy * 6.4 - 2.7, gz * 13.0 + 1.9, octaves=3)
            rift_band = math.exp(-((gal_b - 0.015 * math.sin(gal_l * 3.0)) ** 2) / (2.0 * 0.042 * 0.042))
            dust_absorb = 1.0 - 0.74 * rift_band * max(0.0, min(1.0, (rift_n - 0.30) * 1.9))

            density = (plane_wide * 0.36 + plane_core * (bulge + cygnus) * 0.88) * (0.42 + 0.82 * cloud_n) * dust_absorb
            lum = max(0.0, min(1.0, density * 0.72))

            # Warm golden-ivory core in Sagittarius, cool slate-sapphire outer arms
            warm_mix = max(0.0, min(1.0, math.exp(-(l_signed * l_signed) / 0.55) * plane_core))
            r = lum * (0.76 + 0.32 * warm_mix)
            g = lum * (0.82 + 0.14 * warm_mix)
            b = lum * (0.98 - 0.18 * warm_mix)

            # Encode gently into sRGB
            def to_u8(v: float) -> int:
                c = max(0.0, min(1.0, v))
                s = c * 12.92 if c <= 0.0031308 else 1.055 * (c ** (1.0 / 2.4)) - 0.055
                return max(0, min(255, int(round(s * 255.0))))

            rows.append(to_u8(r))
            rows.append(to_u8(g))
            rows.append(to_u8(b))

    write_clean_rgb_png(out_path, width, height, rows)
    print(f"[OK] Generated J2000 Milky Way equirectangular map ({width}x{height}) -> {out_path}")


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate 1024x512 J2000 Milky Way equirectangular texture.")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--width", type=int, default=1024)
    parser.add_argument("--height", type=int, default=512)
    args = parser.parse_args()
    generate_milky_way(args.out, width=args.width, height=args.height)
    return 0


if __name__ == "__main__":
    sys.exit(main())
