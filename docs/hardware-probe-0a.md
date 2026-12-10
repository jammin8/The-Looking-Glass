# Phase 0A — Read-Only Hardware & Toolchain Probe Report

**Date:** 2026-12-09  
**Scope:** Initial read-only inspection of the linked macOS build host, installed Apple SDKs, and USB-connected target iPad. No device modifications, resets, or installations were performed.

## 1. Target Device (USB-Connected)

| Check | Status | Verified Result |
| --- | --- | --- |
| USB enumeration (`SPUSBHostDataType`, `ioreg`) | Verified | Apple iPad physically connected over USB (`480 Mb/s`, Vendor `0x05ac`, Product `0x12ab`). |
| `xcrun xctrace list devices` | Verified | 1 online iPad running **iPadOS 26.7.3** with Chip ID prefix `0x8020` (Apple A12 Bionic, consistent with iPad mini 5 / A2133). |
| `xcrun devicectl list devices` | Verified (after `CoreDeviceService` restart) | Paired wired iPad mini (5th gen), model `iPad11,1`, iPadOS `26.7.3` (Build `23H131`), 64 GB storage, Developer Mode enabled (`1`). |
| Signed ARM64 install & live launch (`b4bccbd`) | Verified | Signed with paid Apple Development team (`365d` TTL, `codesign --verify --deep --strict` passed), installed & launched live via `xcrun devicectl`. |

## 2. macOS Build Host & SDK Toolchain

- **Host OS:** macOS `27.2.1` (Build `26B131`)
- **Hardware:** Apple M1 Pro, 16-core GPU
- **Xcode:** `27.2` (Build `27B52`)
- **Apple Swift (macOS):** `6.4.2` (`arm64-apple-macosx27.2.0`)
- **Swift (Linux dev host):** `6.4.3` (`x86_64-unknown-linux-gnu`)
- **Installed SDKs:** `iphoneos27.2`, `iphonesimulator27.2`, `macosx27.2` (plus watchOS/tvOS/visionOS/DriverKit 27.2)

### Empirical `SKTexture.h` Audit (`iPhoneOS27.2.sdk`, lines 1–164)
- Public ASTC / compressed texture data initializer: **None.**
- Public `MTLTexture` initializer: **None.**
- Public raw-data initializers are limited to uncompressed premultiplied RGBA8 `NSData`, `CGImage`, `UIImage`, bundle asset names, and procedural noise.
- **Architectural consequence:** Confirms ADR-001 decision to use a thin Metal compositor with `MTKTextureLoader` + KTX v1 ASTC textures instead of SpriteKit.

## 3. Signing, Kiosk & Asset Tooling on Build Host

- **Code signing identities:** Valid `Apple Development` (1), `Apple Distribution` (2), and `Developer ID Application` (1) identities are present on the macOS host.
- **Build & art tools present:** `xcodegen 2.49.0`, `blender 5.3.0`, `python3 3.15.2`, `brew 7.0.19`, `git 2.54.0`, `gh 2.106.1`.
- **Not yet installed on macOS host:** `astcenc`, `toktx`/`ktx` (needed for KTX v1 ASTC packing), and Apple Configurator / `cfgutil` (needed later for Supervised Single App Mode).

## 4. Measured Bare-Metal A2133 Telemetry (`b4bccbd`, Live App on iPadOS 26.7.3)

Captured directly from the physical iPad mini (5th gen) (`iPad11,1`) running `LivingPortrait.app` (41 MB signed ARM64 Debug build with 4 Cycles-rendered painted-realism room suites — Landscape 2048×1536 & Portrait 1536×2048 for both room styles — plus 4 live 1024×1024 RGBA hero companion sprites) over an `8.88 s` steady-state `xcrun xctrace` Activity Monitor trace:

| Metric | Measured on A2133 (`iPad11,1`) | Target Budget | Status |
| --- | --- | --- | --- |
| CPU usage (steady state) | **`6.0%` mean** (`5.7%–6.2%`) | `< 20%` | Pass |
| Physical memory footprint | **`153.1–155.4 MiB`** (flat steady state) | `< 250 MiB` (`360 MiB` watermark) | Pass |
| Threads / Mach ports | `7` threads / `176` ports (flat) | Bounded / leak-free | Pass |
| Steady-state disk I/O | **`0 B/s`** read/write (`30.8 MiB` launch read) | Zero steady-state writes | Pass |
| Thermal state | **`Nominal`** | `Nominal` / `Fair` | Pass |
| Compiler warnings (`xcodebuild`, Swift 6 + Metal 2.4) | **0 warnings, 0 errors** | 0 warnings | Pass |

## 5. Remaining Phase 0A / Phase 5 Hardware Checks

The following measurements remain queued for dedicated interactive / soak passes:
- `MTKTextureLoader` KTX v1 ASTC 6×6 & 4×4 load latency once `astcenc` / `toktx` are installed on the build host.
- Interactive `UIScreen.brightness` vs auto-brightness and overnight `00:00–06:00` dim transition check.
- Interactive front camera minimum hardware FPS, EXIF `BrightnessValue` stability, and CoreMotion 25 Hz frame-knock sensitivity in the physical wood frame.
- `UIDocumentPicker` / Finder `.lppkg` import + 72-hour framed soak test + optional Supervised Single App Mode crash/reboot recovery.
