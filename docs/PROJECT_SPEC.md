# Living Portrait — Public Technical Specification

This document captures the sanitized engineering requirements and acceptance criteria for **The Looking Glass**, a 24/7 autonomous living portrait application targeting the Apple iPad mini (5th generation, A2133, iPadOS 26.0+). Personal photographs, personal names, geographic coordinates, and signing credentials are strictly excluded from this repository and live exclusively in private local content packages.

## 1. Product Vision & Visual Direction

- Transform a framed 4:3 iPad into a permanently displayed, enchanted storybook painting featuring three autonomous canine companions living inside a cozy cottage corner nook with a view into a woodland exterior.
- **Aesthetic:** Timeless Victorian/Edwardian painterly storybook illustration (gouache, watercolor, warm candlelight, hearth light, antique wood and brass, muted sage, parchment, walnut, midnight blue). Original artwork only; public-domain 19th/early-20th-century book illustrations serve purely as palette and brushwork references.
- **Fixed viewpoint (MUST):** Static 4:3 composition with zero camera tracking, head tracking, or viewer-dependent parallax, allowing multiple people to enjoy the painting together.
- **Physical-scale framing:** Because a 7.9" display at 326 ppi measures 6.3 × 4.7 inches physically, the scene uses an intimate corner nook (hearth, arched window seat, doorway exit edge, 10–15% frame-mat safe zone) so foreground companions read at roughly 1.5–2.2 inches tall.
- **Still-painting quality:** The scene must look cohesive and charming even when almost nothing is moving.

## 2. Target Hardware & Runtime Budget

| Property | Requirement |
| --- | --- |
| Device | Apple iPad mini (5th gen, 2019), Model A2133 (`iPad11,1`) |
| SoC / GPU / RAM | Apple A12 Bionic, Metal Apple GPU Family 5, 3 GB LPDDR4X |
| Display | 2048 × 1536, 4:3, 60 Hz, Display P3, no front glass over frame |
| Deployment target | iPadOS 26.0 minimum (reference OS: iPadOS 26.7.3); `UIScene` lifecycle mandatory |
| Storage | Assume 64 GB device; keep installed content compact (< 1–2 GB) |
| Active frame pacing | Up to 30 FPS active, 12 Hz pose updates ("on twos"), 10–12 FPS idle/overnight |
| Night longevity | Near-off dim window overnight (e.g., 00:00–06:00) while remaining subtly readable |
| Network | Wi-Fi permitted for optional local weather; full autonomous offline fallback required |
| Reliability | 72-hour minimum (7-day preferred) continuous soak with bounded memory and safe thermals |

## 3. Core Architecture

### 3.1 `PortraitCore` (Pure Swift 6 SPM)
Zero UIKit/Metal/Foundation-Calendar coupling. Testable deterministically on Linux and macOS:
- **Deterministic primitives:** Integer-second timestamps, Howard Hinnant civil calendar math, SplitMix64 / counter-based hashing (no `Swift.Hasher`), and a `ClockSanityGuard` protecting against dead-battery 1970/2001 clock resets.
- **Almanac & Weather:** Offline solar/lunar astronomy from coarse coordinates (fictional defaults in public repo), continuous-time multi-octave 1D noise for coherent multi-day weather fronts, plus optional live weather override with automatic TTL fallback.
- **Presence-gated rare luminous events:** Stateless jittered-block 3-night opportunity windows (~60-day blocks) combined with a privacy-safe `EventConsumptionLedger` storing consumed window IDs only (never timestamps or visit logs). Fires on presence when sensors are active, or on the final night of the window leaving a morning aftermath trace in `PropsState`.
- **Interruptible discrete-event simulation:** Three independent dogs with configurable temperaments, preferred spots, navigation graph routing, strict spot reservations, legal pose transitions (no teleporting or impossible cuts), social proposals (play / rest together), and bounded `PropsState`.
- **Atomic persistence & package validation:** Versioned state JSON with atomic writes + last-good fallback; store-only ZIP (`.lppkg`) manifest and path-safety validator (no decompression code, no executable scripts or runtime shaders).

### 3.2 `PortraitMotion` (Pure Swift 6 SPM)
- Fixed-topology ~40-bone quadruped skeleton and parametric `LikenessSheet`.
- Two-bone IK paw planting and procedural walk/trot gait generator with automated CI foot-slide and ground-contact tests.
- Data-driven pose cards (sleep, lie awake, sit, stand, stretch, yawn, watch window) blended smoothly with additive breathing, ear perk, spring-damped tail wag, and anatomically clamped viewer `lookAt`.

### 3.3 Thin Metal 2D/2.5D Compositor (iPadOS App)
- Built directly on Metal (`MTKTextureLoader` + KTX v1 ASTC textures) after verifying `SKTexture` lacks public ASTC/`MTLTexture` runtime initializers.
- **Room:** Linear per-light-source painted passes with shared stroke layout; slow lights (sun/sky/moon) cached once per minute in `RGBA16F`; hearth fire & candle flicker layered per frame.
- **Dogs:** Live skinned fixed-topology meshes (~5–10k tris + 1–2.5k opaque gouache silhouette cards with 4× MSAA alpha-to-coverage) cached per dog as albedo + fire-response mask + depth whenever pose changes. The identical renderer supports offline Mac Bake Mode as a measured fallback.
- **Cohesion:** Single static paper-grain & dither pass applied last to unify dogs into the canvas and eliminate dark-gradient banding.

## 4. Environmental Sensing & Privacy Ladder

Ordered from zero-intrusion upward; all camera/mic sensing is independently opt-in with zero raw media retention:
- **Tier 0:** Autonomous world + direct touch (no glass over frame). Zero permissions, zero OS indicators.
- **Tier 1:** Ambient illumination + CoreMotion frame-knock accelerometer (~25 Hz). Zero permissions, zero OS indicators.
- **Tier 2:** Opt-in microphone transient detector (short-window RMS/crest-factor gating local classification). Orange OS indicator.
- **Tier 3:** Opt-in continuous front camera at minimum hardware FPS + EXIF `BrightnessValue` for room-light detection (never duty-cycled to avoid a blinking OS green indicator).

## 5. Acceptance Gates Summary

- **A01–A03:** Approved likenesses at physical size, fixed composition, 30-minute natural autonomous behavior without teleporting, clipping, or foot sliding.
- **A04–A05, A08:** Automated 365-day × multi-seed simulation passes with zero illegal transitions, overlapping reservations, starvation, or clock-jump/reboot replay storms; rare-event preview never mutates history.
- **A06–A07, A09–A11:** Controlled sensor validation, full offline / airplane-mode resilience, and crash/corrupt-state/invalid-package recovery.
- **A12–A16:** Measured A2133 thermal/memory/FPS profile, 7-day framed soak test, durable App Store signing + Supervised Single App Mode recovery, and straightforward owner maintenance via Apple Configurator document import.
