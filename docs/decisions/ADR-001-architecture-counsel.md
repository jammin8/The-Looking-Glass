# ADR-001: Architecture & Art Pipeline Strategy (3-Way Counsel)

- **Status:** Accepted
- **Date:** 2026-12-09
- **Context:** Pre-implementation architecture review for *The Looking Glass* targeting Apple iPad mini (5th generation, A2133, Apple A12 Bionic, 3 GB LPDDR4X, Metal Apple GPU Family 5, iPadOS 26.0+ / 26.7.3).

## Key Architectural Decisions

### 1. Thin Metal Compositor over SpriteKit
- **Evidence:** Direct inspection of `SKTexture.h` in `iPhoneOS27.2.sdk` (lines 1–164) confirmed `SKTexture` exposes no public initializer for GPU-compressed ASTC data or existing `MTLTexture` objects. Loading imported runtime packages through SpriteKit would force uncompressed RGBA8 textures (~1.2+ GB for multi-character clips).
- **Decision:** Build a thin Metal 2D/2.5D compositor using `MTKTextureLoader` and KTX v1 ASTC textures from store-only `.lppkg` ZIP packages, adopting the `UIScene` lifecycle from commit 1 (required by iOS/iPadOS 27 SDKs).

### 2. Unified Painterly Metal Renderer ("Live Dogs, Baked Room")
- **Problem:** Baking all dog animations to sprites explodes across asymmetric coats (no mirroring), multiple facings, room relighting passes, viewer look-at, and transition pairs (~15–17k frames ≈ 1.5 GB) while sacrificing dynamic reactions.
- **Decision:**
  - **Dogs rendered live in Metal** on a single fixed-topology quadruped template (~5–10k tris + 1–2.5k opaque gouache silhouette cards using 4× MSAA alpha-to-coverage; interior brushwork baked into a ~2 MiB UV coat texture) posed "on twos" (12 Hz).
  - **Per-dog pose cache + live fire flicker:** Cache each dog as albedo + fire-response light mask + depth, re-rendering only on pose change or once-a-minute slow-light updates; apply hearth fire flicker in the final composite pass.
  - **Room baked as linear per-light passes** sharing a single deterministic stroke layout, recomposed once per minute into `RGBA16F` for slow lights, layered with live fire/candle flicker and a mandatory final static paper-grain/dither pass (A12 ASTC is LDR-only).
  - **Fallback built in:** The same Metal renderer can run in offline Bake Mode on macOS if live rendering looks overly synthetic in Spike C1.

### 3. Fixed-Topology Template + Plain ~40-Bone Skeleton + `PortraitMotion`
- **Problem:** Procedural metaballs alter mesh topology when proportions change (breaking UVs, weights, and barycentric stroke anchors), and Blender's generated Rigify control rig fights code-driven posing.
- **Decision:** Use one fixed-topology quadruped template with a linear shape space and a plain ~40-bone deform skeleton driven by a pure-Swift `PortraitMotion` package (IK walk, data-driven pose cards, additive breathing/ear/tail/look-at) with automated foot-slide and ground-contact tests in CI.

### 4. Stateless Almanac + Opportunity-Window Ledger + Discrete-Event Dogs
- **Decision:** Replace tick polling and stateful RNG chains with:
  - Integer-second time + custom civil calendar math + SplitMix64/counter hashing (zero `Swift.Hasher` or `Foundation.Calendar` drift between Linux and Darwin).
  - Continuous-time multi-octave 1D noise for coherent multi-day weather fronts, with optional Wi-Fi live weather override and offline fallback.
  - Stateless jittered-block 3-night opportunity windows for rare luminous events paired with a minimal persisted `EventConsumptionLedger` storing consumed window IDs only (never timestamps or visit logs), presence-gated with a final-night aftermath fallback.
  - Interruptible discrete-event dog scheduling, social proposals, bounded `PropsState`, and `ClockSanityGuard`.

### 5. Sensor Privacy Ladder & 24/7 Longevity
- **Decision:** Order sensing by zero-intrusion first (Tier 0 touch -> Tier 1 ambient light & accelerometer frame knock -> Tier 2 opt-in mic -> Tier 3 opt-in continuous low-FPS camera using EXIF `BrightnessValue`). Enable a near-off overnight dim window to preserve LCD backlight longevity over 8,760 hours/year, trigger soft pipeline rebuilds only on measured memory/frame-time watermarks, and disable automatic OS/app updates on the framed appliance.

### 6. Public Repo Security & Private Content Isolation
- **Decision:** Keep all private family assets, photos, dog configs, coarse coordinates, and signing artifacts strictly outside this public repository. Harden GitHub with `main` branch and `v*` tag rulesets, `collaborators_only` PR creation, disabled Wiki/Projects/Issues, Private Vulnerability Reporting, SHA-pinned read-only Actions, free GitHub-hosted macOS CI (no self-hosted runners), and local pre-commit/pre-push leak hooks.
