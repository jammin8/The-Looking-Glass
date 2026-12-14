# The Looking Glass

A quiet, autonomous painting for a framed iPad mini 5. The winter hall is under development on the physical A12 device. Long-term framed operation and unattended deployment still need verification.

[Owner controls, private companion import and unattended operation](docs/owner-guide.md)

## What runs today

- **Winter hall.** A fixed Metal canvas combines painted lighting layers with the sky, fire, seasonal effects and a drying window. Frame pacing adapts to movement and thermal conditions.
- **Companions.** The hall uses baked sprites and a separate portrait chaise painting. A seeded scheduler drives rest and movement. The optional offline package supports up to three companions with two in view at once. The skeleton, IK and gait in PortraitMotion are tested independently. The hall does not yet render live skinned meshes.
- **World.** PortraitCore simulates three dogs, weather, the almanac and rare events. Its annual simulation checks world rules. Visual motion and contact with furniture require separate iPad tests.
- **Privacy.** The public checkout omits personal photos, art packs, location settings and signing credentials. Camera and microphone sensing are optional. Live weather can send rounded coordinates to the weather provider. The offline almanac works without that service.

## Building the iPad app

The public checkout can build without the private art. To reproduce the furnished hall, stage the private room and dog folders with [the asset sync tool](tools/art/sync_private_assets.sh) before generating the project. Keep signing overrides in the ignored local configuration. On a Mac with Xcode and XcodeGen, run the following from the repository root.

```bash
bash tools/art/sync_private_assets.sh "$PRIVATE_ART_ROOT" thunder
cd App
xcodegen generate
open LivingPortrait.xcodeproj
```

Select the LivingPortrait scheme and the physical iPad. The [hall decisions](docs/decisions/ADR-002-hall-behavior-and-recovery.md) describe what to verify before permanent installation.

## Repository Layout

```text
.
├── App/                               # iPad app and Metal shaders
├── docs/
│   ├── PROJECT_SPEC.md                 # Sanitized technical specification
│   ├── hardware-probe-0a.md            # Verified A12 / Xcode / SDK findings
│   └── decisions/
│       ├── ADR-001-architecture-counsel.md
│       └── ADR-002-hall-behavior-and-recovery.md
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
