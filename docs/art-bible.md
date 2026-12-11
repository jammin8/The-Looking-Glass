# The Looking Glass — Art Bible & Phase 0C-1 Visual Design Specification

Status: Draft v1 (Phase 0C-1). This is the public, sanitized art direction. It names no person and copies no franchise, set, or likeness. Coat and likeness notes for specific dogs live only in the private workspace outside the repo. This document defines coat *archetypes* only.

---

## 0. North Star

> A small stone cottage nook at the edge of a woodland. A carved corner hearth burns on the left. A tall leaded lancet window glows cool on the right. Between them sit walnut bookshelves, a burgundy velvet wingback, and a crimson heirloom rug. Three dogs live there. The painting is warm stone against cool twilight, in gouache on cold-press paper.

**Principles**
1. **Chiaroscuro with two temperatures.** Warm amber from the hearth (left) and cool slate from the window (right) meet on the dogs. Every hero spot sits where both reach.
2. **Never black, never clipped.** The deepest paint is Ink Umber (L* ≈ 7.6). White fur and snow top out at warm ivory, never at the display's white.
3. **Still-painting first.** With nothing moving, the frame must still read as a finished painting. Motion is a gift, not a requirement.
4. **Handmade at 326 ppi.** Every mark is a deliberate brushstroke sized for a 6.3 × 4.7 in painting held at arm's length. Nothing should read as noise, blur, or CGI sheen.
5. **Original.** The references set mood and materials only. We translate them into our own motifs (table below).

### Reference → original translation

| Mood ingredient (from private refs) | Our original motif |
| --- | --- |
| Great carved stone fireplace, banners, portraits | **Diagonal corner hearth** of honey limestone, plain chamfered jambs, a leaf-and-acorn incised lintel band, a stone mantel with five mismatched candles. No banners, crests, portraits, or heraldry. |
| Tall leaded diamond-pane gothic windows | **Two-light lancet window** in a deep splayed stone embrasure. Diamond quarries above an iron transom, one large crown-glass casement pane per light below it, and a pierced quatrefoil between the lancet heads. |
| Snowy owl on a winter window ledge | **An occasional wild snowy-owl visitor** perched on the *exterior* ledge, seen through the lower-left casement pane. It never carries anything and wears no collar or tag. |
| Castle silhouettes and loch at sunset | **Woodland valley**: blue-violet hills, a silver lake strip, an old orchard, a dark yew hedge, and a dry-stone garden wall. No towers, spires, or castles. |
| Crimson rugs, burgundy velvet chairs | **One** burgundy velvet wingback and **one** crimson-madder-indigo rug with a medallion. No house colours or emblems. |
| Antique bookshelves, brass lamp | Walnut bookshelves recessed into a stone niche, with a brass oil reading lamp under a parchment-silk shade, botanical jars, and trailing ivy. |
| Botanical arched stone room, sunbeams | Ivy on the window hood, herb jars, and slanting sunbeams with dust motes. |
| Grand holiday trees | **One modest potted fir**, configurable and December-only, tucked between the armchair and the window. Warm micro-lights, paper stars, brass-wire topper. |

---

## 1. Composition Blueprint (2048 × 1536, 4:3, 6.3 × 4.7 in)

### 1.1 Camera & projection (single source of truth)

World frame (Blender and scene): metres, **Z-up**. The camera sits at the origin looking along **+Y**. +X is screen-right.

| Constant | Value |
| --- | --- |
| Camera location | `(0, 0, 0.95)` m (a seated person's eye height, intimate and slightly above a sitting dog) |
| Camera rotation | `(90°, 0, 0)` XYZ Euler. Level, so **verticals stay vertical**. |
| Lens / sensor | 32 mm, sensor width 36 mm, `sensor_fit = HORIZONTAL` (HFOV 58.72°, VFOV 45.75°) |
| Lens shift | `shift_x = 0`, `shift_y = −0.09229` (frames the floor; horizon at screen y = 0.62305) |
| Reference depth | `Y_ref = 2.60` m. This is `foreground_welcome`, `depthScale = 1.0`. |
| Scale at Y_ref | 1 m = **700.2 px** = 2.148 in. The frame is 2.194 m tall at Y_ref. |

Normalized screen coordinates match `ScenePoint`: x from 0 (left) to 1, y from 0 (bottom) to 1. Pixel row = (1 − y) × 1536.

```
x = 0.5 + (X / Y) · 0.888889            // 32/36
y = 0.62305 + ((Z − 0.95) / Y) · 1.185185   // 32/27
depthScale = 2.60 / Y
floor point from screen:  Y = 1.125926 / (0.62305 − y);  X = (x − 0.5) · Y / 0.888889
```

Paint and calibrate on a flattened perspective: the long-ish lens keeps it calm and storybook. Depth runs only 2.1–4.9 m, so the scale range is about 1.0 → 0.54.

### 1.2 Mat-safe zones

| Band (from each edge) | Use |
| --- | --- |
| 0–4 % | **Lip.** Assume the mat hides it. Paint continues (bleed), with a darkening vignette. |
| 4–10 % | **Soft.** Architecture, the chimney end, the rug fringe, the window hood apex, the doorway exit. No faces. |
| 10–15 % | **Secondary.** Props, candles, dog bodies in transit. |
| ≥ 15 % (x 0.15–0.85, y 0.15–0.88) | **Hero.** Dog heads and eyes, the owl, the flame core, the sun patch. |

### 1.3 Set-piece placement (world → screen → physical)

All projections below come from the constants in §1.1. The numbers are verified, not eyeballed.

| # | Element | World (m) | Screen x | Screen y | Size on glass |
| --- | --- | --- | --- | --- | --- |
| 1 | **Corner chimney breast** face (diagonal) | (−1.85, 3.30) → (−0.70, 4.40), length 1.591, face normal (0.6912, −0.7226) | 0.00–0.36 | floor line 0.28–0.37 | full height |
| 2 | Firebox opening (0.86 W × 0.82 H × 0.42 D, centre (−1.275, 3.85)) | jambs (−1.60, 3.61) / (−0.95, 4.16) | 0.106–0.297 | 0.36–0.59 | 1.20 × 1.08 in |
| 2a | Flame core | (−1.36, 3.94, 0.30) | 0.193 | 0.428 | hero |
| 3 | Raised hearth apron (0.40 deep, 0.08 high) | along the face | 0.06–0.36 | 0.30–0.37 | |
| 4 | Stone mantel shelf (Z 1.30–1.40, 0.24 deep) | along the face | 0.00–0.36 | 0.74–0.78 | |
| 4a | Candles (2 tapers on brass sticks, 3 pillars), flame tips | see §5.5 | 0.111, 0.155, 0.273, 0.298, 0.325 | 0.80–0.91 | ~0.3 in |
| 5 | **Burgundy velvet wingback** (W 0.72 × D 0.74 × H 1.05), centre (−0.15, 3.55), yaw −33.4° (faces viewer-left, toward the hearth) | | 0.33–0.58 | 0.25–0.66 | 1.6 × 1.9 in |
| 6 | **Walnut bookshelves** in a stone niche, X −0.62…0.30, recess Y 4.40→4.72, Z 0–2.25 | | 0.375–0.561 | 0.367–0.97 | |
| 6a | Brass oil reading lamp (shade centre) | (−0.40, 4.50, 1.18) | 0.421 | 0.684 | rises just above the chair's left wing |
| 6b | Ivy pot and botanical jars | top shelf Z 2.02 | 0.40–0.55 | 0.90–0.95 | |
| 7 | **Window embrasure** (splayed, wall face X 0.47…1.71 at Y 4.40) | | 0.595–0.845 | 0.505–0.99 | |
| 7a | **Glass** (two lancets, glass plane Y 4.85, X 0.55…1.63) | | **0.601–0.799** | **0.528–0.914** | **1.25 × 1.86 in** |
| 7b | Mullion (X 1.04…1.14) / transom (Z 1.22) | | 0.691–0.709 | transom 0.689 | |
| 7c | Lower-left casement pane, the **owl pane** (X 0.55…1.04, Z 0.56…1.22) | | 0.601–0.691 | 0.528–0.689 | 0.57 × 0.76 in |
| 7d | Window bench (oak lid, X 0.47…1.71, Y 4.05…4.85, top 0.46, sage cushion to 0.52) | | 0.595–0.845 | 0.36–0.505 | |
| 8 | **Owl** (exterior ledge, feet (0.80, 4.97, 0.53), height 0.58 m) | | 0.611–0.675 | 0.523–0.661 | **212 px = 0.65 in** |
| 9 | Right-wall **arched oak doorway** (opening Y 3.28…4.12, round head apex 2.05, leaf ajar outward 75°) | | 0.899–1.00 | 0.35–0.975 | exit edge |
| 10 | **Crimson rug** X −1.20…0.40, Y 2.10…3.30 | front edge off the bottom (y 0.087) | 0.00–0.67 front / 0.18–0.61 back | 0.087–0.282 | |
| 11 | Oak floorboards (0.16 m planks running along Y, converging on (0.5, 0.623)) | | | 0–0.37 | |
| 12 | December fir (pot at (0.22, 4.08); foliage cone r 0.27, Z 0.30→1.50; topper to 1.60) | | 0.50–0.60 | 0.33–0.81 | 2.3 in tall |
| 13 | Log basket (repoussoir, r 0.20, h 0.35) | (−1.30, 2.25) | −0.01–0.08 | 0.20–0.33 | lip and soft zone only |

**Physical dog scale:** at `foreground_welcome` a sitting 1.0 m dog (ear tips) measures 700 px = 2.15 in, and a 0.80 m sitting medium dog measures 1.72 in. On the window seat (0.605) the 1.0 m dog measures 1.30 in. This matches the spec band of 1.5–2.2 in for foreground companions.

**Thumbnail (schematic, not to scale):**

```
y1.0 ┌─────────────────────────────────────────────────────────────────┐
     │ chimney ▓▓▓  candles*  │ walnut niche │     ╱\  ╱\      │  ║door║│
     │ ▓▓▓▓▓▓▓▓▓▓ ▓ mantel ═══│ ivy  jars    │    │◊◊||◊◊│     │  ║arch║│
     │ ▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓│ books  (lamp)│    │◊◊||◊◊│     │  ║    ║│
y0.6 │ ▓▓ ┌──firebox──┐ ▓▓▓▓▓│ ██wingback██ ^tree│──┼┼──│     │  ║    ║│
     │ ▓▓ │  🔥 fire  │ ▓▓▓▓▓│ ██ [A]chair ██ /\ │🦉 ||  │     │  ║    ║│
     │ ▓▓ └───────────┘ ▓▓▓▓▓│ ████████████ /  \[W]seat──┘     │  ║ [D]║│
y0.3 │ ░apron░░░░░[L]░░░░░░  │                    sun patch [S]       →G
     │ basket  ░░░[C]░░░ crimson rug ░░░░[F]░░░░░  oak boards          │
y0.0 └─────────────────────────────────────────────────────────────────┘
      x0.0          0.25          0.5           0.75              1.0
  L hearth_rug_left  C hearth_rug_center  F foreground_welcome  A armchair_cushion
  W window_seat  S sunlit_floor  D doorway_threshold  G garden_offscreen
```

### 1.4 Light geography (where the passes land)

* **hearthFire:** a warm fan from screen-left across the apron, rug-left, and rug-centre. It rakes the armchair's left side and the chimney face. It cannot reach the window bench, except as a faint bounce.
* **candlelight:** a soft high-left glow from the mantel, a pool on the chair back and the niche from the reading lamp, and a warm sliver through the doorway (passage sconce).
* **windowSun:** comes from back-right with the light travelling toward −X. The patch falls on the oak boards around `sunlit_floor` and on the bench top. A low sun throws long golden streaks to the bottom edge.
* **exteriorSky:** a soft slate-blue key from the window. It rims every dog's right side and fills the bench.
* **moonlight:** comes from back-left through the glass with the light travelling toward +X. The patch falls right of the window, toward `doorway_threshold`, and cool rims land on dogs at the right spots.

### 1.5 Layer & z-order stack (back → front)

Dogs and the room are depth-tested per pixel using the baked room depth (§5.7). `RoomSpot.zOrder` is used only to break ties between dogs.

| z | Layer | Bounds / clip |
| --- | --- | --- |
| 0 | Exterior sky (procedural gradient, stars, moon disc) | `windowGlassMask` |
| 1 | Exterior far hills and lake (seasonal plate) | glass mask |
| 2 | Exterior mid: orchard, garden wall (seasonal) | glass mask |
| 3 | Exterior near: **yew hedge band** behind the owl, exterior ivy fringe, exterior ledge | glass mask |
| 4 | Exterior weather particles (rain, snow, leaves, petals, mist bands) | glass mask + scissor |
| 5 | Owl (visitor) | glass mask ∩ owl-pane mask |
| 6 | Glass effects: crown-glass wobble, rain-on-glass, frost, came snow wedges, night interior reflection | glass mask |
| 7 | Room light-pass composite (cames, mullion, and stone are part of the room) | full frame. Glass pixels have alpha 0. |
| 8 | Dogs (per-dog cached albedo, fire-response, depth) with contact shadows | depth-tested against room depth |
| 9 | Interior emissives: flames, candle flames, lamp-shade glow, tree micro-lights | depth-tested |
| 10 | Interior particles: embers, sunbeam dust motes, apparition | depth-tested where anchored |
| 11 | Tonemap → paper grain → dither → output | full frame |

### 1.6 RoomGraph alignment: proposed `cottageCornerNook` update

Today's spots were placed before a camera existed. Their `depthScale` values (0.76–1.0) imply a depth ratio of 1.3. With them, the hearth, mantel, and window cannot all fit in frame at dog scale. Worse, the old `armchair_cushion` at (0.20, 0.44) lands inside the firebox mouth. The proposal below derives every spot from a world position through §1.1.

| id | old (x, y, depth, z) | **new (x, y, depth, z)** | world (X, Y, Z) | facing | note |
| --- | --- | --- | --- | --- | --- |
| hearth_rug_left | 0.28, 0.30, 0.94, 20 | **0.165, 0.254, 0.852, 20** | (−1.15, 3.05, 0) | towardHearth | Lies parallel to the hearth with the head toward +X. The head lands at x ≈ 0.29, inside the hero zone. |
| hearth_rug_center | 0.46, 0.27, 0.96, 22 | **0.316, 0.221, 0.929, 22** | (−0.58, 2.80, 0) | towardViewer | 0.61 m from `foreground_welcome` |
| armchair_cushion | 0.20, 0.44, 0.84, 14 | **0.454, 0.464, 0.743, 17** | (−0.183, 3.50, 0.48) seat | towardViewer | Rename label to "Burgundy Wingback". Curled dog faces the room. |
| window_seat | 0.72, 0.46, 0.80, 12 | **0.725, 0.505, 0.605, 12** | (1.09, 4.30, 0.52) cushion | towardWindow | Sits in front of the right light. The owl is in the left light. |
| sunlit_floor | 0.66, 0.29, 0.92, 21 | **0.719, 0.277, 0.800, 19** | (0.80, 3.25, 0) | left | Bare oak, inside the sun patch for elevations 10–40° |
| foreground_welcome | 0.50, 0.19, 1.00, 26 | **0.500, 0.190, 1.000, 26** (unchanged) | (0.00, 2.60, 0) | towardViewer | defines `Y_ref` |
| doorway_threshold | 0.86, 0.36, 0.85, 16 | **0.848, 0.319, 0.703, 16** | (1.45, 3.70, 0) | left | |
| garden_offscreen | 1.08, 0.38, 0.82, 10 | **1.089, 0.319, 0.703, 10** | (2.45, 3.70, 0) | left | through the opening, off-frame right |

Neighbour lists and capacities stay the same. Clearances in the floor plan: every spot centre is ≥ 0.44 m from the chair footprint and ≥ 0.25 m (perpendicular) from the apron edge, and floor spots are ≥ 0.55 m apart.

**Recommended code shape (PortraitCore, pure Swift):**

```swift
public struct SceneCamera: Sendable, Equatable {
    public static let cottage = SceneCamera(heightM: 0.95, focalMM: 32, sensorWidthMM: 36,
                                            sensorHeightMM: 27, horizonY: 0.62305, referenceDepthM: 2.60)
    public func project(_ w: WorldPoint) -> ScenePoint      // §1.1 formulas
    public func depthScale(depthM: Double) -> Double         // referenceDepthM / depthM
}
// RoomSpot gains `world: WorldPoint` (metres, Z-up). `position` and `depthScale` stay stored for
// Codable stability, but a unit test asserts |stored − SceneCamera.cottage.project(world)| ≤ 0.002
// for every spot and that zOrder is monotonic in depthScale among on-screen spots.
```

Facing → world yaw (the dog's front is −Y at yaw 0, facing the camera):

| Facing | Yaw |
| --- | --- |
| `towardViewer` | 0° |
| `left` | dog faces −X |
| `right` | dog faces +X |
| `towardHearth` | aim at the flame core (−1.36, 3.94) |
| `towardWindow` | aim at the owl-pane centre (0.80, 4.85) |

PortraitMotion → world axis mapping: `world = (pm.x, −pm.z, pm.y)`. This preserves handedness, and the dog's +z front faces the camera.

---

## 2. Display-P3 Palette, Five Light Passes, Tonemapping

### 2.1 Colour pipeline

* **Working space:** linear Display-P3, RGBA16F.
* **Output:** `CAMetalLayer.pixelFormat = .bgra8Unorm_srgb` with `colorspace = displayP3` (sRGB transfer curve), no EDR. Evaluate `.bgr10_xr_srgb` later in the Phase 0A probe; the default stays 8-bit plus dither.
* **Blender renders** linear Rec.709 (its default scene-linear) with **white** lights. The packer converts each pass 709→P3 with the matrix `[[0.8225,0.1774,0],[0.0332,0.9669,0],[0.0171,0.0724,0.9108]]`. Light colours are applied **at runtime in linear P3**, which is how fire amber and candle honey get beyond sRGB.
* **Pass storage** (A12 ASTC is LDR): store `pass / peak` in **sRGB-encoded ASTC**. Use 4×4 blocks for `hearthFire`, `candlelight`, and `moonlight` (dark-dominant, banding-sensitive) and 6×6 for `windowSun*` and `exteriorSky`. Record `peak` and `passGain` in `pass_manifest.json`.

### 2.2 Material & paint palette

Hex values are display-encoded P3. Linear values are what shaders and Blender use. L* is CIELAB lightness.

| Swatch | Hex (P3) | linear P3 | **Blender albedo (lin Rec.709)** | L* |
| --- | --- | --- | --- | --- |
| Ink Umber (deepest paint, the floor colour) | `#1C1513` | 0.0116, 0.0075, 0.0065 | — | 7.6 |
| Walnut shadow | `#2E1D14` | 0.0273, 0.0123, 0.0070 | — | 12.8 |
| Walnut | `#4A2F1F` | 0.0685, 0.0284, 0.0137 | 0.0775, 0.0267, 0.0115 | 22.5 |
| Old Oak floor | `#6E4C30` | 0.1559, 0.0723, 0.0296 | 0.1550, 0.0850, 0.0400 (waxed) | 35.6 |
| Hearth Stone (honey limestone) | `#8E7C66` | 0.2705, 0.2016, 0.1329 | 0.3000, 0.2350, 0.1650 | 53.2 |
| Stone wall (darker rubble) | `#3F352C`→`#6A5A48` | — | 0.2200, 0.1700, 0.1200 | 23–40 lit |
| Crimson Rug field | `#7C1F24` | 0.2016, 0.0137, 0.0176 | 0.2500, 0.0220, 0.0250 | 28.7 |
| Rug madder accent | `#A8402E` | 0.3916, 0.0513, 0.0273 | 0.4000, 0.0500, 0.0250 | 42.4 |
| Rug indigo border | `#26304A` | 0.0194, 0.0296, 0.0685 | 0.0171, 0.0300, 0.0725 | 20.2 |
| Rug ivory line | `#C9B894` | — | 0.5500, 0.4800, 0.3600 | ~75 |
| Burgundy Velvet (lit) | `#8A2638` | 0.2542, 0.0194, 0.0395 | 0.2000, 0.0100, 0.0300 + sheen | 32.9 |
| Burgundy Velvet (shadow) | `#4A1220` | 0.0685, 0.0060, 0.0144 | — | 16.0 |
| Aged Brass (F0, metallic) | `#B48C48` | 0.4564, 0.2623, 0.0648 | 0.7200, 0.5500, 0.2800 | 60.9 |
| Parchment | `#EADCBF` | 0.8228, 0.7157, 0.5210 | 0.6200, 0.5200, 0.3600 (pages/shade) | 88.2 |
| Ivy Sage | `#5B6E45` | 0.1046, 0.1559, 0.0595 | 0.0400, 0.0750, 0.0250 (leaf) | 43.7 |
| Muted Sage (cushion) | `#8C9A78` | 0.2623, 0.3231, 0.1878 | 0.2000, 0.2400, 0.1500 | 61.5 |
| Slate Twilight (window-rim paint) | `#6D86AA` | 0.1529, 0.2384, 0.4020 | — | 55.3 |
| Dusk Violet | `#5E5280` | 0.1119, 0.0844, 0.2159 | — | 38.0 |
| Midnight Blue | `#141E3A` | 0.0070, 0.0130, 0.0423 | — | 11.9 |
| Snow / Owl White | `#F1EEE6` | 0.8796, 0.8550, 0.7913 | 0.7800, 0.7700, 0.7200 (owl) | 94.1 |
| Owl Eye Amber (runtime colour, outside sRGB) | `#F0B23A` | 0.8714, 0.4452, 0.0423 | — | 76.7 |
| Ember Amber (emissive, outside sRGB) | `#FF9338` | 1.0000, 0.2918, 0.0395 | — | 71.8 |
| Candle Honey (emissive) | `#FFC66E` | 1.0000, 0.5647, 0.1559 | — | 83.5 |
| Gold-leaf (apparition) | `#FFE08A` | 1.0000, 0.7454, 0.2542 | — | 90.1 |
| Verdigris (apparition edge, outside sRGB) | `#7FD3B5` | 0.2122, 0.6514, 0.4621 | — | 78.2 |

Lead came `0.035, 0.036, 0.040` (709). Iron `0.030, 0.030, 0.030`. Needles `0.018, 0.045, 0.025`. Candle wax `0.70, 0.62, 0.47` with subsurface.

### 2.3 Light colours (linear P3, luminance-normalised to Y = 1)

| Light | Colour (linear P3) | Source |
| --- | --- | --- |
| hearthFire (normal) | **2.243, 0.693, 0.088** | 1900 K |
| hearthFire (banked embers, overnight) | **2.339, 0.663, 0.070** × deepened to 2.60, 0.58, 0.04 | 1800 K → 1600 K |
| candlelight (candles) | **2.155, 0.720, 0.107** | 2000 K |
| candlelight (oil lamp, passage sconce) | **1.875, 0.803, 0.194** | 2400 K |
| holiday micro-lights | **2.003, 0.766, 0.149** | 2200 K |
| windowSun dawn | **1.317, 0.922, 0.764** | rose |
| windowSun morning / afternoon | **1.283, 0.950, 0.620** | 4200 K |
| windowSun midday | **1.102, 0.979, 0.891** | 5600 K |
| windowSun golden hour | **1.718, 0.846, 0.265** → 1.594, 0.879, 0.338 | 2700 → 3000 K |
| exteriorSky day | **0.858, 0.988, 1.512** | 12000 K |
| exteriorSky golden hour | **1.032, 0.986, 1.031** | 6500 K |
| exteriorSky dawn / dusk | **0.966, 0.920, 1.794** | dusk violet |
| exteriorSky night | **0.696, 0.956, 2.260** | midnight |
| moonlight | **0.769, 1.015, 1.538** | cool slate |
| rug bounce (dog fill, derived) | **2.080, 0.693, 0.555** | crimson |

Interpolate colours in linear space by solar elevation. Never interpolate by phase label, because labels snap.

### 2.4 Pass calibration (bake normalisation)

Each pass is rendered with white lights at arbitrary watts. The packer then computes a `passGain` so that an **18 % grey Lambert card at chest height (0.30 m)** reads the luminance below at weight 1.0.

| Pass | Reference card | Target luminance |
| --- | --- | --- |
| hearthFire | at `hearth_rug_left`, facing the flame core | **0.40** |
| candlelight | at `armchair_cushion`, facing the mantel | **0.10** |
| windowSun (High and Low each) | at `sunlit_floor`, facing the glass centre | **0.90** |
| exteriorSky | at `window_seat`, facing the glass | **0.45** |
| moonlight | at `doorway_threshold`, facing the glass | **0.12** |
| holidayTree | at `armchair_cushion`, facing the tree | **0.05** |

This decouples look-dev from Blender light powers. Almanac weights then carry their meaning directly.

### 2.5 Composite equation (linear, premultiplied, pre-tonemap)

```
s      = smoothstep(8°, 30°, solarElevation)
Sun    = mix(SunLow, SunHigh, s)
Fire   = mix(FireL, FireR, 0.5 + 0.5·sway(t)) · flicker(t)
Room   = Σ_g  w_g · color_g(elev) · gain_g · Pass_g          // g ∈ {sun, sky, moon, fire, candle(+tree)}
SlowCache (RGBA16F, once per minute) = sun + sky + moon terms
Frame  = SlowCache + fire term + candle term + Emissives(t)   // per frame
Out    = Grain(Tonemap(E · Frame)) + Dither
```

The equation is linear by construction. The painterly stylizer (§3.2) must preserve that linearity.

### 2.6 Time-of-day table

Sample Almanac weights assume cloud cover 0.25 and moon illumination 0.6. Starting E values come from the auto-exposure formula in §2.8.

| Phase (sun elev) | sun | sky | fire | candle | moon | sun colour | sky colour | E | Black floor (linear P3) | Look |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Dawn (−3°) | 0.02 | 0.28 | 0.90 | 0.45 | 0.48 | rose | dusk violet → day | ~1.05 | 0.0050, 0.0048, 0.0060 | lavender window, low embers, fire re-kindled |
| Morning (15°) | 0.42 | 0.83 | 0.64 | 0.05 | 0 | 4200 K | 12000 K | ~0.75 | 0.0060, 0.0050, 0.0042 | long sun streaks, dust motes |
| Midday (45°) | 0.84 | 0.93 | 0.32 | 0.05 | 0 | 5600 K | 12000 K | ~0.65 | 0.0060, 0.0050, 0.0042 | bright window (blooms to pale), short sun patch |
| Golden hour (5°) | 0.20 | 0.52 | 0.81 | 0.45 | 0 | 2700–3000 K | 6500 K | ~0.85 | 0.0060, 0.0050, 0.0042 | amber everywhere, longest streaks |
| Dusk (−4°) | 0 | 0.25 | 0.90 | 0.85 | 0.48 | — | dusk violet | ~0.90 | 0.0055, 0.0050, 0.0058 | **signature frame**: violet glass vs amber hearth |
| Evening (−10°) | 0 | 0.06 | 0.90 | 0.85 | 0.48 | — | midnight | ~0.92 | 0.0050, 0.0050, 0.0065 | fire-dominant, slate rims |
| Night (−25°) | 0 | 0.06 | 0.90 | 0.85 | 0.48 | — | midnight | ~0.92 | 0.0045, 0.0052, 0.0075 | moon patch near the door |
| **Overnight dim** (window 00:00–06:00, backlight **0.08**) | 0 | 0.06 | **0.27** (embers) | **0.04** (lamp low only) | 0.48 | — | midnight | ~1.6 (cap 1.8) | **0.0075, 0.0078, 0.0095** (≈ 22/255) | embers, moon, sleeping dogs; saturation 0.80 |

### 2.7 Flicker (deterministic, seeded; `n()` is smooth 1D value noise in [−1, 1])

* **Fire:** `flicker = clamp(1 + 0.085·n(0.9 Hz) + 0.045·n(2.3 Hz) + 0.020·n(5.1 Hz), 0.80, 1.18)`, and `sway = 0.35·n(0.35 Hz)`. Add pops at Poisson λ = 1/40 s: +12 % for 0.35 s with exponential decay, plus 3–7 ember sprites. Overnight, multiply the amplitudes by 0.4 and the frequencies by 0.5. Evaluate at 30 Hz active and 12 Hz idle, linearly interpolated (never stepped).
* **Candles:** each flame sprite runs its own `n(1.7 Hz)·0.04`, clamped to [0.92, 1.06]. The candlelight **pass** uses the mean of the candle flickers. A rare gutter dip (λ = 1/120 s) drops it −20 % for 0.6 s.
* **Holiday micro-lights:** fixed brightness ±20 % per light from the seed. 10 % of lights "breathe" on a 7–13 s period at ±12 %. Lights never blink and never change colour.

### 2.8 Exposure & tonemapping (clamped warm black floor)

```
L_key = mean over 5 hero spots of Σ_g w_g·gain_g·probeIrradiance_g(spot)   // from spot_light_probes.json
E     = clamp( (0.18 / L_key)^0.55 , 0.60 , 1.80 ) · phaseBias   // partial adaptation: night stays darker than day
        phaseBias: dusk/evening/night 0.95, overnight 1.10, else 1.00. E eases over 90 s.
x     = E · Frame
Y     = lumP3(x) = 0.2290R + 0.6917G + 0.0793B
Yt    = Y·(1 + Y/16) / (1 + Y)                       // extended Reinhard, white point Lw = 4.0
c     = x · (Yt / max(Y, 1e-5))
c     = mix(c, Yt, 0.45 · smoothstep(0.80, 1.40, Y))  // highlights roll toward warm white (fire core), no orange clipping
c     = mix(Yt, c, saturation)                          // 1.0 day/evening, 0.80 overnight
out   = floorRGB + (1 − floorRGB) · c                   // floor from §2.6; nothing ever reaches #000000
```

The floor is applied to **everything**, dogs included, before grain and dither. Pure `#000000` is therefore impossible by construction.

### 2.9 Chiaroscuro & rim strategy for dark and piebald coats

**Problem.** A jet-black coat multiplies diffuse light almost to zero. A white-and-black piebald coat spans the whole value range at once. Both must read *lush and warm* against the dark rug and stone.

**Solution.** Shape black fur through specular sheen and rim light, which take their colour from the light, not the albedo. Compress white fur. Feed the dog shader from **spot light probes** that match the room bake (§5.8).

**Coat archetypes** (public; likenesses are private):

| Archetype | Albedo (lin P3) | Sheen | Notes |
| --- | --- | --- | --- |
| **A — Jet Gloss** (short smooth black double coat) | 0.020, 0.0175, 0.016 (never below 0.016) | primary 0.35, secondary 0.12 | warm-neutral black (L* ≈ 14) |
| **B — Piebald Ticked** (white base, large black patches, dense small ticking) | white 0.68, 0.65, 0.59 (warm ivory, L* ≈ 86, never > 0.72); black 0.020, 0.018, 0.017 | black areas use the A sheen | white areas use sheen 0.10 |
| Neutral Fawn (public demo) | 0.36, 0.22, 0.12 | 0.15 | |

**Fur shading (Metal, per fragment).** Inputs: `N`, fur tangent `T`, `V`, `albedo`, `glossMask` (from coat texture), `strokeSheenMask` (brush-shaped highlight texture). Per group g: weighted colour `Lc_g = w_g·color_g·gain_g`, and SH-L2 probe `P_g` interpolated by inverse screen distance across the two nearest spots. `d_g = normalize(P_g.L1)` and directionality `k_g = |P_g.L1| / P_g.L0`.

```
diffuse = albedo · Σ Lc_g · SHIrradiance(P_g, N)
fill    = albedo · (0.5 + 0.5·dot(N,V)) · Σ Lc_g · f_g · P_g.L0          // painter's fill: f_fire .10, f_candle .15, f_sky .22, f_sun .10, f_moon .12
bounce  = albedo · saturate(−N.z) · rugBounce · 0.04 · (w_fire·gain_fire + 0.5·w_sun·gain_sun)   // crimson under-chin glow
H_g     = normalize(d_g + V);  th = dot(T, H_g)
sheen   = Σ Lc_g·k_g·glossMask·strokeSheenMask·( 0.35·pow(sqrt(1−(th+0.08)²), 48)          // primary, light-coloured
                                               + 0.12·albedoTint·pow(sqrt(1−(th−0.10)²), 12) )  // secondary
sheen   = sheen · smoothstep(0.15, 0.55, sheen/(Lc_luma+1e-4))      // breaks the highlight into painted shapes, not plastic
band    = smoothstep(0.62, 0.86, 1 − saturate(dot(N,V)))
rim     = Σ Lc_g·k_g·kRim_g·band·smoothstep(−0.05, 0.45, dot(N, d_g)) · mix(1.0, 0.35, saturate(lum(albedo)/0.70))
          kRim: fire 0.55, candle 0.30, sky 0.35, moon 0.45, sun 0.50
color   = max(diffuse + fill + bounce + sheen + rim, 0.0035 · dominantTint)   // pre-exposure fur floor
```

* **Rim geography.** Rims come from the probes, not from screen side. At the hearth spots the fire rims the left flank in amber and the window rims the right flank in slate. On the window seat it reverses: slate dominates and the fire becomes a faint warm edge on the left. A rim band at depth 1.0 is **3–6 px** wide. It scales with `depthScale` and never drops below 2 px.
* **Eyes.** Iris albedo is amber (0.42, 0.18, 0.05), with an "iris warmth" term of `iris·(fire+candle irradiance)·1.25`. The pupil sits at L* ≈ 6 and is never black.
  * **Primary catchlight:** one disc of radius **1.6–2.6 px** at depth 1.0 (minimum 1.2 px), placed 0.35–0.45 eye-radius from centre toward the screen direction of the strongest `Lc_g·k_g`. Its colour is that light's colour, with encoded luma **≥ 190/255** in active hours and ≥ 120/255 overnight.
  * **Secondary catchlight:** opposite rim light, 55 % radius, 45 % intensity. Never more than two.
  * The nose gets a 1–2 px wet specular.
* **Contact shadow.** A multiply ellipse at 1.1× the footprint in Ink-Umber tint `(0.30, 0.24, 0.22)`, opacity 0.45 by day and 0.35 by night. Never pure black.
* **Separation rules (paint and stylizer).** Behind each hero spot, the local background mid-value must differ from the dog's dominant value by **ΔL* ≥ 15**. Evening targets:

  | Area | Target L* |
  | --- | --- |
  | Rug field | 25–38 |
  | Fire-lit stone | 45–60 |
  | Black coat body | 10–18 |
  | Black coat rims and sheen | 40–65 |
  | White coat body | 62–80 (never > 92) |

**Acceptance metrics** (automated snapshot test on the dog mask, evening and midday presets, encoded P3 luma):

| Coat | Percentile | Requirement |
| --- | --- | --- |
| Archetype A | 1st | **≥ 14/255** |
| Archetype A | median | **28–55/255** |
| Archetype A | rim-band peak | **≥ 90/255** |
| Archetype A | catchlight | ≥ 190/255 |
| Archetype B, white areas | 99th | **≤ 236/255**, with fire tint R > G > B under the hearth |
| Archetype B, black areas | | same as Archetype A |
| Overnight preset (content before backlight) | dog 1st | ≥ 18/255 |
| Overnight preset | eye catchlights | ≥ 120/255 |

### 2.10 Proposed Almanac follow-ups (behavioural, small)

1. **Banked embers overnight.** During `isNightDimWindow`, set `hearthFire *= 0.30`, `candlelight = 0.04` (lamp turned low, candles snuffed). Today fire stays at 0.90 and candles at 0.30 all night.
2. **Seasonal hearth.** Scale the hearth by season and time:

   | Season | Factor |
   | --- | --- |
   | Winter | 1.0 |
   | Autumn | 0.9 |
   | Spring | 0.7 |
   | Summer, day | 0.0 |
   | Summer, evening | 0.35 |

   A summer midday fire at 0.32 reads wrong. When the fire is 0, the firebox shows a cold grate with a jug of meadow flowers (prop variant).
3. **Expose `solarElevationDegrees` and `moonIllumination`** in `LightingWeights`, or pass them alongside, so colours interpolate by elevation (§2.3).

---

## 3. Painterly Gouache Surface & Metal Shader Parameters

### 3.1 Brushstroke scale at 326 ppi (1 mm = 12.83 px)

| Class | Width (px) | Length | Where |
| --- | --- | --- | --- |
| Accent | 3–6 | 2–3× w | catchlights, came highlights, candle wicks, brass glints, owl barring |
| Detail | 6–12 | 2.5–3.5× w | fur clumps (fg), ivy leaves, ornaments, book spines, rug motifs |
| Medium | 12–24 | 3–4× w | stone blocks, velvet folds, mid fur, floor-plank grain, tree tiers |
| Broad | 28–64 | 3–4× w | walls, sky, shadow masses, rug field, window reveal |

* **Depth falloff (painter's, not optical):** `width = base · lerp(1, depthScale, 0.5)`. Background strokes shrink only half as fast as perspective, which keeps the back wall painterly and puts detail on the hero.
* **Coverage:** 1.6–2.2× overlap.
* **Per-stroke jitter:**

  | Property | Range |
  | --- | --- |
  | Value | ±3 % L* |
  | Hue | ±2.5° |
  | Chroma | ±6 % |
  | Curvature | ≤ 0.15 rad per width |

* **Edges:** 1.2 px feather. 15–25 % of strokes get dry-brush break-up, thresholded by the paper height field. Edges are **hard where ΔL* > 25** (lost-and-found) and soft elsewhere.
* **Orientation fields:**

  | Surface | Orientation |
  | --- | --- |
  | Stone | bed joints ±8° |
  | Floor | along plank perspective lines |
  | Rug | along the weft, with motif-following strokes in the medallion |
  | Walls | loose crosshatch ±35° |
  | Sky | horizontal ±10° |
  | Fur | follows hair flow (coat tangent map) |
  | Velvet | follows fold direction |

* **Anti-noise rule:** strokes are **static**. Room strokes come from one seeded layout. Dog strokes are anchored barycentrically to the mesh, so they move with the body at 12 Hz and never "boil."

### 3.2 Stroke layout linearity

The offline stylizer generates **one** stroke list from the beauty preview, normals, and object IDs. For each pass it samples that pass's colour under each stroke footprint and splats with a **fixed order and fixed per-stroke alpha**. Fixed-order "over" compositing is linear in colour. Therefore `Σ stylize(pass_g) = stylize(Σ pass_g)` and runtime relighting stays exact. Paper and pigment texture is multiplicative and identical in every pass, or applied once after the sum.

### 3.3 Dog silhouette cards (4× MSAA alpha-to-coverage)

* **Count:** 1,000–2,500 cards per dog, generated on the fixed-topology mesh along silhouette-prone regions. Each card fades in by `smoothstep(0.35, 0.15, |N·V|)`.
* **Card size** (screen px at depth 1.0, scaled by `depthScale`):

  | Area | Width | Length |
  | --- | --- | --- |
  | Body | 7–12 | 20–36 |
  | Ears, tail plume | 5–9 | 14–28 |
  | Muzzle and paws | 4–7 | 8–16 |

  Below 3 px width, fade cards out and rely on the mesh silhouette.
* **Atlas:** 16 hand-drawn stroke alpha shapes in a 1024² R8 atlas (64 × 256 per cell, ASTC 4×4). Mips are coverage-preserving: scale alpha per mip so coverage at a 0.5 threshold matches mip 0.
* **Shader:** `a = saturate((a − 0.5)/max(fwidth(a), 1e-4) + 0.5)` (alpha sharpening). Alpha-to-coverage on, cards write depth, and the cards are opaque. 4× MSAA renders into the per-dog cache at **1:1 screen resolution** (sRGB albedo premultiplied, R8 fire-response, R16F depth), then resolves.
* **Rim on cards:** cards inherit `band = 1`, so silhouettes carry the rim colours naturally. This is the main reason the black coat's outline reads.

### 3.4 Paper grain, dither, vignette (final, static)

* **Paper:** 512² tiling cold-press height field (R8). Tooth feature size is **3–5 px** (0.25–0.4 mm). Apply `c *= 1 + g·amp`, with `amp = 0.025 · 4c(1 − c)` per channel (strongest in midtones, ≈ 0.012 near the ends). The grain is canvas-registered, never animated, and shared by room and dogs.
* **Dither:** 64² blue-noise, TPDF ±1 LSB of 8-bit, applied *after* the sRGB encoding: `enc + (bn1 + bn2 − 1)/255`. It is static.
* **Mat vignette:** −6 % luminance at the outer 4 % with a warm Ink-Umber tint and a smooth falloff to 12 %.

### 3.5 Luminous Apparition & rare-event harmony

* **Form (original):** a drifting constellation of **600–1,200 gold-leaf brushstrokes**. For a few seconds it coheres into the *suggestion* of a small long-eared woodland creature, then disperses into pollen motes. It is **not** a translucent silvery-blue animal spirit. Gold leaf, verdigris, and visible brushwork are its identity.
* **Palette** (linear P3, pre-tonemap):

  | Part | Colour |
  | --- | --- |
  | Stroke centres | ivory 1.0, 0.93, 0.78 × 2.2 |
  | Body | gold-leaf 1.0, 0.745, 0.254 × 1.6 |
  | Edges | verdigris 0.212, 0.651, 0.462 × 0.9 |

  The gold sits between hearth amber and candle honey. Verdigris complements the slate window. This is the **only** element allowed beyond sRGB in the greens.
* **Blend:** additive pre-tonemap. Cap peak luminance at **1.2 × the flame-core luminance** of the current frame. Floor the peak at `1.4/E` so it stays visible by day.
* **Light on the scene:**
  * **Dogs:** a moving point light, colour gold-leaf, falloff `1/(1 + (d/0.6 m)²)`.
  * **Room:** a half-resolution screen-space deferred light using the baked `DiffCol`, `Normal`, and `Z` (§5.7): `DiffCol · L · saturate(N·l) · falloff`.
* **Motion:** stroke positions update on twos (12 Hz). Shimmer runs at 0.3–0.6 Hz, ±15 %. **No luminance modulation above 2 Hz** (photosensitivity). Duration is 60–120 s. Paper grain applies after the apparition.
* **Siblings:**

  | Event | Look |
  | --- | --- |
  | `woodlandFireflies` | 20–40 green-gold motes (0.85, 1.0, 0.35), exterior only, plus 3–5 drifting inside |
  | `starlightSnowfall` | exterior flakes get a 1–2 px ivory sparkle (12 % of flakes) and 2–4 flakes cross the glass into the room |

* **Aftermath traces:**

  | Trace | Look |
  | --- | --- |
  | `luminousPawprints` | gold-leaf stroke prints on oak and rug, alpha decaying to 0 by the morning expiry |
  | `frostFernsOnGlass` | fern frost (§4.3) at 1.6× coverage |
  | `glowingPollenMotes` | 30 slow motes in the sun patch |

---

## 4. Seasonal, Weather & Occasional-Delight Layer Map

### 4.1 Window anatomy (for masks)

* **Lights:** two lancets, each 0.49 m wide, with a 0.10 m stone mullion between them. The heads are equilateral pointed arches (springline Z 1.72, apex 2.14). A pierced quatrefoil sits in the spandrel (centre (1.09, 4.85, 2.05), Ø 0.22).
* **Upper zone** (Z 1.22 → heads): diamond quarries **0.1225 m wide × 0.18 m tall**, which project to ≈ 46 × 68 px. Lead cames are 0.014 m (≈ 5 px).
* **Iron transom** at Z 1.22.
* **Lower zone** (Z 0.56–1.22): **one crown-glass pane per light** in an iron casement frame. The left one is the **owl pane** (x 0.601–0.691, y 0.528–0.689). Crown-glass wobble is capped at 0.8 px there so the owl stays crisp. The upper quarries get 1.5 px.
* **Glass scissor rect** (px, top-left origin): **x 1224–1642, y 126–731**. All exterior and glass layers are multiplied by `windowGlassMask` (R8, from Blender film alpha) **and** clipped to this rect. No exterior pixel may land outside the mask; this is tested.
* **Masks exported:**

  | Mask | Covers |
  | --- | --- |
  | `windowGlassMask` | glass pixels |
  | `cameMask` | leading, mullion, transom, iron |
  | `owlPaneMask` | the lower-left casement pane |
  | `upperQuarryMask` | the diamond-quarry zone |
  | `sillSnowMask` | exterior ledge top surface |
  | `cameSnowWedgeMask` | upward-facing V of each quarry |

### 4.2 Exterior composition through the glass

The horizon sits at screen y **0.623**, a quarter of the way up the glass. The lower quarter shows land and the upper three quarters show sky.

* **E1 far:** blue-violet hills, peaks at y 0.64–0.70.
* **E2 mid:** a silver lake strip at y 0.60–0.62 and an old orchard.
* **E3 near:** a **dark yew hedge band at y 0.52–0.60** directly behind the owl pane, so the white owl always has ΔL* ≥ 35 behind it in every season. Also a dry-stone garden-wall cap and exterior ivy fringing the embrasure outside.
* **Lighting the plates:** exterior plates are painted in three lighting states (day, golden/dusk, night), cross-faded by solar elevation, and multiplied by `0.6 + 0.4·exteriorSky`.
* **Brightness relative to the room:** by day the window is brighter than the room (≈ 3–6× the interior mean, compressing to luminous pale). At night it is darker than the fire-lit interior, in deep blue.

### 4.3 Seasonal layers

| Season | Exterior plates | Glass and sill | Interior touches |
| --- | --- | --- | --- |
| **Spring** | apple blossom (white-pink 0.95, 0.80, 0.82), fresh green, primroses at the wall foot | 2–4 petals drifting per minute | ivy new-leaf tips lighter; jar of cut blossom on the bench |
| **Summer** | deep greens, foxgloves, hay-gold far fields, haze band | none | cold hearth by day (§2.10), meadow-flower jug |
| **Autumn** | amber/rust orchard, low mist bands (2 layers, drift 6 px/s), falling leaves 6–14 px | occasional leaf on the ledge | apples on the bench, log basket full |
| **Winter** | snow fields, bare orchard, blue snow shadows, yew darker | **snow on the ledge** (up to 0.05 m ≈ 19 px), **came snow wedges** (amount 0–1 by snow depth), **frost** growing from pane corners and cames inward (coverage 0–35 % by temperature proxy; fern dendrites 6–20 px) | wool throw on the chair |

### 4.4 Weather (from `WeatherKind`, intensity 0–1; all particles clipped by the glass mask)

| Kind | Exterior | On glass | Interior |
| --- | --- | --- | --- |
| clear | — | — | dust motes in the sun patch (sun > 0.25) |
| partlyCloudy | cloud strokes drifting 2–4 px/s, sun patch modulated ±25 % (slow) | — | — |
| overcast | flat sky, plates −15 % contrast | — | — |
| mist | 2 mist bands over E1–E2, far hills fade 60 % | faint condensation at the bottom 15 % | — |
| drizzle | fine streaks 1 px × 15–30 px, α 0.08 | 30–60 static beads (2–4 px) | — |
| rain | 3 depths: 1 px × 20–40 px α 0.08; 1.5 px × 40–80 px α 0.15; 2 px × 70–120 px α 0.22; angle 0–15° by wind | droplets plus 4–10 runnels (3–5 px wide, 8–20 px/s) | if sun > 0.1, droplet shadows in the sun patch |
| snow | 3 depths: 2–3 px @ 25 px/s; 4–6 px @ 45 px/s; 7–10 px @ 70 px/s (soft); counts 180 / 90 / 30 per glass area at intensity 1 | accumulation rules from §4.3 | — |
| windy | sway in the orchard and hedge (0.2 Hz, 2–4 px), rain/snow angle up to 35° | — | fire sway amplitude ×1.4 |

Particles step at 15 Hz minimum while active and drop to 10–12 Hz in idle mode.

### 4.5 Snowy-owl visitor (new occasional delight)

* **Placement:** the exterior ledge, feet at (0.80, 4.97, 0.53). The toes are tucked about 8 px behind the frame. The owl spans **0.611–0.675 × 0.523–0.661** (212 px, 0.65 in) entirely inside the owl pane, with no came crossing its face.
* **Design** (silhouette first at 0.65 in):
  * a large round head, about 38 % of total height, with a soft facial disc
  * two amber eyes, each about 6–7 px across, with a 1–2 px catchlight
  * 8–14 dark barring flecks on the breast and wings
  * a small dark beak
  * no ear tufts, no props
* **Schedule** (deterministic, from the hash of world seed and day):
  * **Season:** late autumn and winter, Nov–Feb, roughly one visit every 5–9 days.
  * **Hours:** between civil dusk and dusk + 2 h, or the 90 min before dawn.
  * **Duration:** 6–20 min.
  * **Weather:** skipped when rain or snow intensity > 0.7.
  * **Arrival:** a 1.2 s wing-settle shot on twos.
  * **Idle:** slow blinks every 6–15 s and head swivels (±70°) every 20–60 s, sometimes toward a window-seat dog.
  * **Departure:** a 1.0 s take-off, plus 2 down-feather motes.
* **Dogs:** any dog with `watchWindow` within the `window_seat` / `sunlit_floor` neighbourhood may perk its ears or orient toward x 0.643.
* **Optional enchanted variant (later phase):** the owl pane swings outward 35° (render variant `casementOpen`), letting 3–6 snow motes drift in.
* **Suggested PortraitCore surface:** `VisitorKind.snowyOwl` scheduled like the rare-event windows, but with no ledger requirement.

### 4.6 December holiday tree & garland (configurable)

* **Config:** `holidayDecor: off | dec1ToJan6 (default) | custom range`. The **December room variant** is a full pass set, because the tree and garland change lighting and occlusion.
* **Tree:**
  * an oak half-tub pot, r 0.17, h 0.30
  * a slim fir, foliage r 0.27 at Z 0.30 tapering to Z 1.50, built from 9 noisy tiers
  * a brass-wire eight-point star topper to Z 1.60
  * **120 micro-lights** on a golden-angle spiral, 2200 K, each a 3–5 px core with a 10–14 px glow at depth 0.637
  * 24 glass baubles (crimson, brass, ivory, deep green; r 0.025–0.035), 12 parchment paper stars, 8 dried-orange slices
  * three brown-paper parcels with twine and crimson ribbon at the base
* **Mantel garland:** evergreen with 7 hanging parchment cards with blank faces.
* **Lights:** the tree's lights are light group `holidayTree`, weighted `candlelight · enabled · 0.9`. They are on from dusk and off in the overnight dim window.
* **Placement guarantees** (asserted by the generator): the tree never overlaps the glass mask above y 0.528, never touches the owl bbox, never occludes the firebox, and its foliage stays ≥ 0.15 m clear of the wingback's back-right corner (0.35, 3.66).

---

## 5. Phase 0C-1 Blender `bpy` Generator Blueprint

### 5.1 Conventions & invocation

* Blender 5.3 (build host). Pure procedural scene. Deterministic `random.Random(seed=0x0C1)`. **No external assets.** No `.blend` is committed; `.blend` is git-ignored and regenerated.
* **Location:** `tools/blender/phase0c1/` holds `generate_scene.py`, `scene_constants.json` (every number in this document), and `validate_layout.py`.
* **CLI:**

  ```
  blender -b --factory-startup -P tools/blender/phase0c1/generate_scene.py -- \
    --out build/phase0c1 --variant base|december|casementOpen \
    --standin none|neutral|jetGloss|piebald|lookdev --owl on|off --probes --preview-phase dusk
  ```

* Units are metres with Z-up. Every object is named `LG_<Group>_<Name>` and placed in collections `LG_Room`, `LG_Hearth`, `LG_Window`, `LG_Furniture`, `LG_Shelves`, `LG_Seasonal_Dec`, `LG_Exterior` (camera-invisible), `LG_Lights_<group>`, `LG_StandIn`, and `LG_Probes`.

### 5.2 Camera & render

* **Camera:** as in §1.1. `lens = 32`, `sensor_width = 36`, `sensor_fit = 'HORIZONTAL'`, `shift_y = -0.09229`, `clip_start = 0.1`, `clip_end = 30`.
* **Resolution:** 2048 × 1536 at 100 %, pixel aspect 1.
* **Cycles:**
  * device GPU (Metal) on the Mac, CPU elsewhere
  * 1024 samples (night groups) / 512 (sun, sky), adaptive threshold 0.005
  * `film_transparent = True` (glass alpha = 0), filter width 1.2
  * light paths: max 8, diffuse 4, glossy 3, transmission 4, transparent 8
  * `sample_clamp_indirect = 3.0`, caustics off
  * denoise with OpenImageDenoise, input `RGB_ALBEDO_NORMAL`
* **Colour management:** view `Standard`, look `None`, exposure 0, gamma 1. Data passes are unaffected.
* **Render loop:** one render **per light group**, rather than compositor light-group denoising, so it stays robust to compositor API churn. For each group:
  1. Set `hide_render` on every other group's lights.
  2. Zero the other groups' emission strengths.
  3. Set the world strength to 0 except for `exteriorSky`.
  4. Render to `room_<variant>_<group>.exr` (OpenEXR half, ZIP, RGBA).
* **Data passes:** one extra render writes `room_<variant>_data.exr` with Depth (Z), Normal, DiffCol, and Cryptomatte Object and Material.

### 5.3 Geometry (all metres; build with bmesh / primitive ops plus modifiers)

| Object | Construction |
| --- | --- |
| Room shell | Floor X −1.85…1.85, Y −0.30…4.40 at Z 0 (plus a niche floor and embrasure floor). Ceiling Z 2.60 with two oak beams 0.18 × 0.22 at Y 3.0 and 3.9. Walls: left X −1.85, right X 1.85 (thickness 0.30 to X 2.15), back Y 4.40 (window wall thickness 0.45 to Y 4.85), front Y −0.30. Fully enclosed except the window and the passage. |
| Chimney breast | Triangular prism with vertices (−1.85, 3.30), (−0.70, 4.40), (−1.85, 4.40), Z 0 → 2.60. Face normal (0.6912, −0.7226), face yaw 43.73°. |
| Firebox | A boolean cut in the face, centred at t = 0.5 (−1.275, 3.85). Opening 0.86 W × 0.82 H, depth 0.42, back narrowed to 0.56 W. Contains an iron fire-back plate, two andirons, three logs (cylinders r 0.05–0.07, L 0.45), and the ember-bed mesh (Z 0.06–0.14, emissive, group `hearthFire`). |
| Surround | Two jamb pilasters 0.18 W × 0.06 proud. Lintel band Z 0.82–1.06 with a leaf-and-acorn incised normal-map pattern (procedural voronoi + wave). Mantel shelf Z 1.30–1.40, 0.24 deep, spanning t −0.03…1.03, with corbels at t 0.12 and 0.88 (0.12 × 0.14 × 0.30). Apron slab 0.40 deep, Z 0–0.08, t 0.04…0.96. |
| Candles | Tapers A (t 0.22) and B (t 0.33) on brass sticks (base Z 1.40, stick 0.06), heights 0.30 / 0.27, r 0.011. Pillars C (t 0.66, h 0.20), D (t 0.74, h 0.14), E (t 0.83, h 0.24), r 0.035–0.045. All offset 0.12 along the face normal. World bases: A (−1.514, 3.455, 1.46), B (−1.388, 3.576, 1.46), C (−1.008, 3.939, 1.40), D (−0.916, 4.027, 1.40), E (−0.813, 4.126, 1.40). |
| Bookshelf niche | Recess X −0.62…0.30, Y 4.40…4.72, Z 0…2.25. Walnut boards 0.03 thick at Z 0.86 (writing ledge, projecting to Y 4.30), 1.16, 1.46, 1.74, 2.02. Two walnut panel doors below the ledge. Books: about 140 boxes, H 0.18–0.30, D 0.16–0.22, T 0.025–0.06, 6 % leaning, colours from §5.4, seeded. Top shelf: 5 jars (r 0.045–0.07, h 0.12–0.22) and an ivy pot at X −0.50 trailing to Z ≈ 1.0. |
| Reading lamp | Brass base at (−0.40, 4.50, 0.86): column 0.30, shade a truncated cone (r 0.09 → 0.14, h 0.16) centred at Z 1.18. |
| Wingback | Centre (−0.15, 3.55), rot Z −33.4°, W 0.72 × D 0.74. Seat cushion top 0.48. Rolled arms (r 0.07) at Z 0.62. Wings up to 1.00, back top 1.05. Four turned walnut legs, 0.12 tall. Bevel 0.02 plus subdivision 2. Optional throw (cloth-free, sculpted plane) over the right arm. |
| Window embrasure | Splayed cut from the wall-face opening X 0.47…1.71 to the glass plane X 0.55…1.63. Head: pointed hood arch, apex 2.32. Inside it: two lancets with springline 1.72 and apex 2.14, mullion X 1.04…1.14, iron transom Z 1.19…1.25, iron casement frames (0.025) on the lower panes, quatrefoil. **No glass geometry** (glass is applied at runtime). Lead came lattice: curves with a 0.014 × 0.010 bevel, diamond 0.1225 × 0.18, clipped to the lancet shapes. |
| Window bench | Box X 0.47…1.71, Y 4.05…4.85, Z 0…0.46. Oak lid 0.04, walnut linen-fold front. Sage cushion X 0.52…1.66, Y 4.10…4.82, Z 0.46…0.52, bevel 0.03. |
| Exterior ledge | X 0.47…1.71, Y 4.85…5.05, top Z 0.53 sloping to 0.50 outward. |
| Doorway | Opening in the right wall, Y 3.28…4.12, round head (springline 1.63, apex 2.05), reveal 0.30. Oak plank leaf 0.82 × 2.03 × 0.05 with iron strap hinges, hinged at Y 4.12 and rotated 75° outward. Passage X 2.15…3.60, Y 3.00…4.40, flagstone floor, end wall with a small window (exterior-sky lit) and a wall sconce (candlelight). |
| Floor | Oak planks 0.16 wide along Y, random lengths 1.2–2.4, 0.004 seams. |
| Rug | X −1.20…0.40, Y 2.10…3.30, 0.012 thick. Procedural pattern: indigo border 0.18 with ivory guard stripes 0.03, madder medallion ellipse 0.90 × 0.60 on a crimson field, corner spandrels. Fringe 0.06 at the X ends. |
| Log basket | Wicker cylinder r 0.20, h 0.35 at (−1.30, 2.25), with 5 logs. Fire tools stand at apron t = 0.06. |
| Exterior (camera-invisible) | Sky card 10 × 6 m at Y 9.0 (emissive, group `exteriorSky`). Ground plane Y 5.05…20, albedo 0.35. Yew-hedge block at Y 5.6, h 0.9 (albedo 0.03, 0.05, 0.03). All with `visible_camera = False`. |
| December variant | §4.6 geometry: tree centre (0.22, 4.08), pot, tiers, 120 emissive micro-light spheres r 0.008, ornaments, topper, mantel garland. |
| Owl (`--owl on`) | Primitive stand-in: body ellipsoid 0.20 × 0.18 × 0.34, head sphere r 0.10 at Z+0.46, facial-disc flattening, eye discs r 0.012 (amber), beak cone. Feet at (0.80, 4.97, 0.53), facing −Y with a 20° turn toward the window seat. |

### 5.4 Materials (Principled BSDF; Base Color in **linear Rec.709**)

| Material | Base / settings |
| --- | --- |
| `M_HearthStone` | 0.300, 0.235, 0.165, rough 0.85. Noise texture (scale 3/m) ±15 % value. Brick texture for courses (row 0.22, brick 0.38–0.55, mortar 0.012, mortar colour 0.18, 0.16, 0.14). Bump 0.3. |
| `M_WallStone` | 0.220, 0.170, 0.120, rough 0.9, same procedural, larger rubble |
| `M_Oak` | 0.155, 0.085, 0.040, rough 0.45, wave grain, seams 0.02 |
| `M_Walnut` | 0.0775, 0.0267, 0.0115, rough 0.40, coat 0.3 |
| `M_RugWool` | field 0.250, 0.022, 0.025; madder 0.400, 0.050, 0.025; indigo 0.017, 0.030, 0.073; ivory 0.55, 0.48, 0.36. Rough 1.0, sheen 0.3. |
| `M_Velvet` | 0.200, 0.010, 0.030, rough 0.75, sheen weight 1.0, sheen tint 0.95, 0.55, 0.60, sheen roughness 0.35 |
| `M_Brass` | metallic 1, 0.72, 0.55, 0.28, rough 0.32 |
| `M_Lead` / `M_Iron` | 0.035, 0.036, 0.040, metallic 0.3, rough 0.35 / 0.03, rough 0.5 |
| `M_Books` | spines picked from oxblood 0.15, 0.02, 0.02 · forest 0.03, 0.07, 0.035 · ink 0.025, 0.035, 0.09 · ochre 0.35, 0.20, 0.06 · parchment 0.62, 0.52, 0.36 · umber 0.09, 0.05, 0.025. Rough 0.7. |
| `M_JarGlass` | non-transmissive "painted glass": 0.10, 0.14, 0.12, rough 0.15, specular 0.6 (avoids caustic noise) |
| `M_Ivy` | 0.040, 0.075, 0.025, subsurface 0.1, rough 0.5 |
| `M_SageCushion` | 0.20, 0.24, 0.15, rough 0.9, sheen 0.4 |
| `M_Wax` | 0.70, 0.62, 0.47, subsurface 0.3, rough 0.4 |
| `M_Shade` | 0.75, 0.55, 0.30, translucent 0.4. Emission white × 2.5 (group `candlelight`). |
| `M_Embers` | emission white × 8 (group `hearthFire`); colour is applied at runtime |
| `M_Needles` | 0.018, 0.045, 0.025, translucent 0.15 |
| `M_Owl` | 0.78, 0.77, 0.72 with fleck mask 0.12, 0.11, 0.10 |
| `M_Clay18` | 0.18, 0.18, 0.18, rough 0.8 (calibration cards) |
| Coat `M_Coat_Neutral` | 0.36, 0.22, 0.12, rough 0.55, sheen 0.6 |
| Coat `M_Coat_JetGloss` | 0.020, 0.0175, 0.016, rough 0.35, specular 0.55, anisotropic 0.5 (tangent = body axis), sheen 0.5 |
| Coat `M_Coat_Piebald` | white 0.68, 0.65, 0.59 / black 0.020, 0.018, 0.017. Mask = voronoi blobs (scale 2.2, threshold 0.62) ∪ ticking noise (scale 60, threshold 0.82) on the legs and muzzle. Generic, not a likeness. |

### 5.5 Lights & groups (white for bake; powers are approximate, `passGain` normalises them)

| Group | Lights |
| --- | --- |
| `windowSunHigh` | SUN, angle 2.0°, strength 6. Travel direction **(−0.2048, −0.7609, −0.6157)** (elevation 38°). Rotation = `Vector(d).to_track_quat('-Z','Y').to_euler()`. |
| `windowSunLow` | SUN, angle 2.0°, strength 6. Direction **(−0.2522, −0.9370, −0.2419)** (elevation 14°). |
| `exteriorSky` | AREA rectangle 1.08 × 1.62 at (1.09, 4.86, 1.35) facing −Y, 400 W, spread 180°. Sky card emission, world colour white × 1.0. Passage end-window AREA 0.4 × 0.6, 60 W. |
| `moonlight` | SUN, angle 1.0°, strength 1. Direction **(0.2966, −0.8484, −0.4384)** (elevation 26°, from back-left). |
| `hearthFireL` / `hearthFireR` | POINT r 0.10, 150 W each, at **(−1.572, 3.871, 0.30)** / **(−1.283, 4.147, 0.30)**. Ember-bed emission goes to both, split 50 / 50. |
| `candlelight` | POINT r 0.012, 4 W each, at the flame tips: A (−1.514, 3.455, 1.785), B (−1.388, 3.576, 1.755), C (−1.008, 3.939, 1.625), D (−0.916, 4.027, 1.565), E (−0.813, 4.126, 1.665). Lamp POINT r 0.05, 30 W at (−0.40, 4.50, 1.16) plus shade emission. Passage sconce POINT r 0.03, 12 W at (3.0, 3.75, 1.7). |
| `holidayTree` (Dec only) | 120 emissive spheres × 40 plus one POINT r 0.25, 25 W at (0.22, 4.08, 0.90) |

The flames themselves are runtime sprites. Blender renders no flame geometry.

### 5.6 Variants

| Variant | Contents |
| --- | --- |
| `base` | all non-seasonal content |
| `december` | base + `LG_Seasonal_Dec` |
| `casementOpen` | base, owl-pane casement rotated 35° outward about its left hinge |

Each variant produces a full pass set, depth, and masks. Prop overlays (`hearthBlanketRumpled`, summer flower jug, autumn apples) render as **cropped prop layers**: object isolated (holdout others), all groups, plus a multiply-shadow layer onto the room.

### 5.7 Outputs & manifest

`build/phase0c1/<variant>/`:

* `room_<group>.exr` for each of the 8 groups
* `room_data.exr` (Z, Normal, DiffCol, Crypto)
* `mask_windowGlass.png`, `mask_came.png`, `mask_owlPane.png`, `mask_upperQuarry.png`, `mask_sillSnow.png`, `mask_cameSnowWedge.png` (all 8-bit, **no PNG text/EXIF chunks**, per repo hygiene)
* `room_depth_r16f.exr`
* `scene_manifest.json`: camera intrinsics, horizon, `Y_ref`, spot table (world and screen), passGain/peak per group, generator git SHA, seed
* `spot_light_probes.json`
* `preview_<phase>.png`: Python composite with §2.5 and §2.8, for review only

### 5.8 Spot light probes (feeds the dog shader, §2.9)

For every on-screen spot, a UV-sphere probe (r 0.15, 64 × 32 UV) sits at `spot.world + (0, 0, 0.30)`. For each group:

1. Mute the other groups as in §5.2.
2. Run `bpy.ops.object.bake(type='DIFFUSE', pass_filter={'DIRECT','INDIRECT'})` into a float image. The probe is `visible_camera = False`.
3. Convert to irradiance per texel normal and least-squares fit **SH L2 (9 coefficients)**.
4. Multiply by `passGain`.

Output: `{"version":1,"spots":[{"id":…,"world":[…],"sh":{"hearthFire":[9],"candlelight":[9],…}}]}`. The runtime interpolates between spots along paths by inverse screen distance.

### 5.9 Demo stand-in dog (public, generic: **not** a likeness)

* **Proportions** from `LikenessSheet.demoStandIn` via `CanineSkeletonMetrics`:

  | Quantity | Value |
  | --- | --- |
  | H (shoulder height) | 0.46 |
  | legTotal | 0.2576 |
  | pelvisHeight | 0.2318 |
  | bodyLength | 0.5704 |
  | shoulderWidth | 0.1564 |
  | upper limb | 0.1340 |
  | lower limb | 0.1236 |
  | chest depth | 0.42 H = 0.193 |
  | head length | 0.40 H = 0.184 |
  | muzzle | `0.55 · muzzleLengthRatio · H` = 0.089 |
  | ears | semi-drop for `earCarriage −0.25` (base 0.07, length 0.09, fold at 55 %) |
  | tail | 0.42 H, carriage +0.30 |

  The muzzle formula is a Phase 0C-1 interpretation. Confirm it with the PortraitMotion owner.
* **Armature:** the 40 `CanineBone` names, exactly. Rest positions come from the metrics (PM → world mapping in §1.6). Rigid primitive parts (capsules and ellipsoids, voxel-remeshed at 0.006 and smoothed) are bone-parented. No Rigify.
* **Poses** (bone rotations in the generator's `POSES` table):

  | Pose | Spot | Facing | Coat |
  | --- | --- | --- | --- |
  | `sit` | `foreground_welcome` | towardViewer | Jet Gloss |
  | `sphinx` | `hearth_rug_center` | towardViewer, 20° to hearth | Piebald |
  | `curl` | `armchair_cushion` | — | Neutral |
  | `sit_watch` | `window_seat` | toward the owl pane | Jet Gloss |

* **Lookdev:** the stand-ins live in `LG_StandIn` and are **excluded from the room passes**. Only `--standin lookdev` renders a separate `lookdev_<phase>.exr` (all groups, combined, at a §2.6 preset). It is the **ground truth the Metal fur shader must match** within ΔE2000 ≤ 6 on the dog mask, after stylization is disabled on both.

### 5.10 Generator self-checks (`validate_layout.py`; fail the build on violation)

1. Re-project every RoomSpot world position. The result must match the §1.6 table within ±0.002.
2. Footprint clearances: no two of chair, tree, apron, bench, rug-spot circles (r 0.17), or basket intersect.
3. The owl bbox lies entirely inside the `owlPaneMask` and is never covered by the tree or cames.
4. Glass mask pixels all lie inside the scissor rect (1224–1642 × 126–731).
5. The candle flame and flame core project inside x ≥ 0.10.
6. Hero-zone check: every spot's head-end point lies within x 0.15–0.90 (the doorway exits excepted).
7. No PNG metadata chunks. No absolute paths are written into manifests.

---

## 6. Open decisions for the owner

1. Approve the **diagonal corner hearth** and the RoomGraph coordinate update (§1.6). Neither hearth, window, nor dog scale fits under the old depth values.
2. Owl visits: exterior ledge with the window closed (default), or the later enchanted **open-casement** variant.
3. Holiday decor default window (Dec 1 – Jan 6) and the **cold summer hearth** (§2.10).
4. Bench cushion colour: sage (recommended, ties to the ivy) or burgundy (matches the chair).

---

## 7. Canonical Living Gothic Hall Master Specification (Council Sign-Off)

*Signed off by the 3-member Design Council (Fable 5.2, Astra 6.2 High, Neon) and owner. Supersedes the earlier cottage nook as the primary heirloom room; all other rooms pause until this hall is museum-grade.*

### 7.1 Permanent 3D Hall Shell & Carved Gothic Stone Fireplace
- **True Architectural Logic Law ("Zero Movie-Set Cheating"):** Every stone pier, ribbed vault, archway, corridor bay, window reveal, fireplace, and piece of furniture MUST be built as a **complete, real-life, 360° structurally logical 3D object** — never skewed forced-perspective cutouts or front-only facades. If you zoom out, orbit the camera, move a chair, or remove a rug/tree, the room remains 100% structurally sound and physically coherent.
- **One Canonical Meter-Scale 3D Room (`Permanent Shell`):** Four complete rough-ashlar Gothic stone walls with symmetric stone piers supporting true pointed transverse, diagonal, and ridge vault ribs meeting at carved stone bosses; two-light Gothic leaded window bay on the left wall (true splayed stone reveal, structural tracery, `≥ 0.55 m`-deep stone bench, and a real 3D exterior courtyard & trees behind the glass); logical 360° Victorian carved-oak tufted daybed chaise (`1.85 m × 0.90 m × 0.48 m`, 4 turned baluster legs on `z = 0`, graceful scroll-arm head end); complete carved walnut buffet, crimson velvet armchair, refectory dining table & 4 chairs, Persian rug resting over continuous oak floorboards, and a true metric-depth vaulted stone corridor with consistent bay rhythm ending at a recessed far lancet window.
- **Right Wall Behind the Seasonal Tree:** Permanently houses a **grand carved Gothic stone fireplace** (structural stone jambs, Tudor/segmental stone firebox arch, deep firebrick firebox + iron grate, recessed hearthstone flush with the oak floorboards, stone chimney breast rising cleanly into the right vault rib springer, flanking wrought-iron sconces, and open walkable hearthside oak floorboards).
- **Mandatory 4-Camera Architectural Logic Gate:** Before baking any iPad runtime pack, the Blender 5.3 master build must render and pass visual inspection from **4 views**: (1) Hero Portrait, (2) Pulled-Back Wide Zoom, (3) High 3/4 Isometric Floorplan, and (4) Reverse Corridor View looking back toward the daybed & window.
- **Orientation Parity:** Portrait (`1536×2048`) is the canonical cathedral master framing. Landscape (`2048×1536`) derives from the exact same 3D hall (same two-light Gothic window + ribbon of starry vault across the top) so rotating never changes the room.

### 7.2 Year-Round Seasonal Redecoration Modules
- Four swappable modules attach at named 3D anchors (`season_<name>_<orient>.pack`, `~6 MiB` each, strictly one resident in RAM):
  - **`winter_yule` (Dec – early Jan):** Candlelit evergreen pine with golden stars & tapers standing in the right corner (warm hearth glow peeking behind lower boughs), holly berries in brass vases, snowy winter courtyard outside the window.
  - **`spring_blossom` (Mar – May):** Yule tree removed revealing the carved Gothic stone fireplace + open hearthside walkable floor; gentle spring embers or blossom boughs in a stoneware crock; fresh blooms outside.
  - **`summer_green` (Jun – Aug):** Swept unlit Gothic firebox dressed with lush potted ferns, wildflowers, and pillar candles; sunlit meadow courtyard outside; rare dusk fireflies.
  - **`autumn_harvest` (Sep – Nov):** Crackling Mantaflow wood fire and chimney smoke in the carved stone hearth, golden maple boughs, heirloom gourds/apples, autumn foliage outside.
- **Dynamic NavMesh Expansion:** Removing the Yule tree automatically clears its NavMesh obstacle footprint so dogs can walk onto the exposed hearthside oak floorboards with continuous shadows and reflections.

### 7.3 Five-State Physical Relighting (Zero Brushwork Drift)
- Author lighting via a **de-lit neutral-proxy Cycles scene** exported as **8 half-resolution (`768×1024`) light groups** (4 candle/hearth groups: `hearth_or_tree`, `table_candelabra`, `buffet_pair`, `corridor_sconces`; 4 window groups: `skylight`, `sun_shaft_am`, `sun_shaft_pm`, `moon_tracery_lattice`) + cropped exterior courtyard plates behind a **4×-supersampled lossless `RG8` mask (`mask_glass_oak.R` = open diamond glass, `G` = visible varnished oak sheen)**.
- **Five Daily States:** Dawn (lavender/pink snow, low floor shaft) → Pearl Daylight (bright cool stone, moving mullion shadows) → Golden Sunset (shaft climbs the back wall until sun meets the painted Sun fresco) → Candlelit Dusk (reconstructs the approved hero portrait within `< 1/255`; candles ignite sequentially over ~8 min) → Deep Midnight (moon throws tracery lattice across oak; candles gutter top-down around 23:30).
- **Phase-Locked Candle Registry:** Every visible flame core (`candle_emitters.json`, calibrated `≤ 1 px` against the painted flame core) drives its flame flicker (`0.7–2.3 Hz`, `≤ 1.5 px` lean), nearby dog rim light, and varnished oak reflection intensity from one deterministic signal.

### 7.4 Real-Life Fluid Dynamics (Offline Mantaflow → Lightweight A12 Runtime, `≤ 0.4 ms` GPU)
| Effect | Physical Mechanism & Runtime Budget | Restraint Cap |
| :--- | :--- | :--- |
| **Hearth Fire & Chimney Smoke** | Offline Mantaflow buoyant fire/smoke plume rising cleanly up the stone flue + rising sparks | Active Autumn–Spring when hearth is revealed |
| **Candle Snuff Smoke** | Mantaflow 2 mm voxel sim → `RG` flow+density ASTC 6×6 flipbook (`0.68 MiB`) | Appears *only* at dusk lighting & 23:30/dawn snuffing (`≤ 6%` opacity, 8–12 s) |
| **Winter Dog Breath** | Blooms an 8–12 cm **condensation fog oval on the cold leaded pane** per exhale (evaporates edge-inward over 20–30 s) + Mantaflow in-air wisp (`0.23 MiB`) | Only when sitting near frosty window (`≤ 4%` in-air wisp) |
| **Exterior Rain & Snow** | 3-plane wind-eddy snow behind `mask_glass_oak.R` + slow sill drift & cold-edge frost ferns; diamond-pane rain beading, coalescing at lead cames & refracting sky | Flakes `≤ 2 px`; `≤ 60` beads/pane; 1 rivulet per 5–8 s |
| **Sunbeam Convection & Swept Dust** | 40–80 thermal motes rising `1–3 cm/s` strictly inside real sun shafts + Mantaflow broom-swept floor dust (`0.23 MiB`) | Beam `≤ 5%` lift; motes `≤ 10%` opacity |

*Global restraint rule: never more than two fluid events legible at once; every paused frame must read like an Old Master oil painting.*

### 7.5 Enchanted Living-World Touches & Dogs (1 → 3 Family Dogs)
- **Once-a-Day Antique Housekeeping (~45 s, mid-morning sunbeam):** Real birch besom broom (`20 s`), cotton string mop (`15 s`, writing an evaporating `512×256 R8` damp-oak sheen that dries over 30–90 s), and turned-ash ostrich feather duster (`10 s`, brushing the walnut buffet/frame). Visibly **lean quietly by the corridor arch the rest of the day**. Fully depth-occluded (`effectiveDepth16`), reflected on oak, and curving `0.6 m` around dogs. Dogs lift head, perk ears, track for ~6 s, thump tail once, and settle.
- **Rare Summer-Dusk Fireflies:** 1–2 warm amber-gold (`2400K`, 2–3 px core, `≤ 14 px` halo, zero neon green) fireflies drifting `5–8 cm/s` at most 1 evening in 3 for 4–6 minutes with faint oak reflection.
- **Rare Exterior Visitors:** Painted snowy owl on exterior fir at blue hour, robin on snowy sill, and heirloom-date descending vault star.
- **Dogs (Zero-Sticker Law):** Resting stations (`daybed_cushion`, `persian_rug`, `red_chair_seat`, `window_floor/bench`, `hearth_rug`, `corridor_arch`) use region-cropped in-situ painted patches (`512×512` ASTC 4×4, with cushion dent, 4 s painted inhale breath, real sleep, and 3–5 min empty cushion-dent memory). Transit uses **un-mirrored multi-view mipmapped sprites** (left, right, toward, away, threshold-glance — `flipX` strictly forbidden!) with 2-layer paw contact shadows, planar oak reflections, and 2-tap alpha-gradient warm-candle / cool-window rim light.

### 7.6 Hard Apple A12 Runtime Ceilings (iPad mini 5, 3 GB RAM, Metal 2.4)
- **GPU Frame Budget:** `~2.65 ms` typical (`2.85 ms` peak; ceiling `< 3.5 ms`), 12 FPS idle / 24 FPS walk burst → `Nominal` 24/7 thermals.
- **Resident RAM Budget:** `~143 MiB` steady state with 3 dogs + active season + fluids (ceiling `< 180 MiB`).
- **Cold Boot:** `< 0.35 s` via `mmap` + two-stage `MTLBlitCommandEncoder` streaming and `maximumDrawableCount = 2`.
- **Release Gate:** Blind side-by-side comparison (native stills and motion) against full Cycles playback on the physical iPad mini 5.

