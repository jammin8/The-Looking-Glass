# The Looking Glass

An enchanted, self-contained **living portrait** engine for iPadOS—designed to turn a framed Apple iPad mini (5th generation, A12 Bionic, iPadOS 26+) into a quiet, autonomous, painterly storybook window that runs 24/7 for years without subscriptions, accounts, or technical maintenance.

[Owner controls, private companion import and unattended operation](docs/owner-guide.md)

## Design Pillars

- **Living artwork, not an app:** Fixed 4:3 composition with zero HUD, menus, or camera parallax—enjoyable by multiple viewers simultaneously as a framed painting.
- **Code-generated art & motion pipeline:** Parametric fixed-topology quadruped template + pure-Swift procedural gait, IK, and pose-card motion (`PortraitMotion`), rendered via a unified painterly Metal renderer supporting both live skinned dogs and offline ASTC baking.
- **Autonomous, non-repetitive world (`PortraitCore`):** Pure Swift 6 deterministic simulation with a stateless integer-time Almanac, continuous-time multi-octave weather fronts, offline solar/lunar astronomy, presence-gated rare luminous events with a privacy-safe window ledger, social dog-to-dog proposals, and persisted environmental aftermath traces.
- **24/7 appliance engineering on A12 / 3 GB RAM:** Thin Metal compositor with linear per-light-source room passes, once-a-minute `RGBA16F` slow-light caching, dynamic hearth fire flicker, mandatory paper-grain dithering, demand-driven frame pacing, and a near-off overnight dim window.
- **Local-first privacy & clean content separation:** All personal portrait assets, names, and coarse location live outside this public repository in portable store-only `.lppkg` content packages. Sensors are strictly opt-in, processed transiently on-device, and never leave the iPad.

## Repository Layout

```text
.
├── docs/
│   ├── PROJECT_SPEC.md                 # Sanitized technical specification
│   ├── hardware-probe-0a.md            # Verified A12 / Xcode / SDK findings
│   └── decisions/
│       └── ADR-001-architecture-counsel.md
├── Packages/
│   ├── PortraitCore/                   # Pure Swift 6 simulation, almanac, persistence, CLI
│   └── PortraitMotion/                 # Pure Swift 6 ~40-bone skeleton, IK, gait & pose cards
├── tools/
│   ├── hygiene/check_repo.py           # Privacy, binary & repo safety checks (hooks + CI)
│   └── hooks/                          # Local pre-commit & pre-push hook installer
└── .github/workflows/ci.yml            # SHA-pinned Linux + macOS Swift tests & hygiene checks
```

## Quick Start (Linux or macOS)

Install the local pre-commit and pre-push hygiene hooks first:

```bash
./tools/hooks/install.sh
```

Run the pure Swift test suites and the 365-day multi-seed simulation gate:

```bash
swift test --package-path Packages/PortraitCore
swift run --package-path Packages/PortraitCore PortraitSimCLI --days 365 --seeds 5 --verify
swift test --package-path Packages/PortraitMotion
```

## Target Hardware Baseline

- **Device:** Apple iPad mini (5th generation, 2019), Model A2133 (`iPad11,1`)
- **SoC / GPU / RAM:** Apple A12 Bionic (ARM64), Metal Apple GPU Family 5, 3 GB LPDDR4X
- **Display:** 2048 × 1536 (7.9", 326 ppi, 4:3, 60 Hz, Display P3)
- **OS:** Minimum deployment target `iPadOS 26.0` (verified reference `iPadOS 26.7.3`)
- **Constraints:** No iPadOS 27-only APIs, no Apple Intelligence, no Metal 3/4-exclusive features, no LiDAR/TrueDepth.

## License

MIT — see [LICENSE](LICENSE).
