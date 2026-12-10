# Phase 0A — Read-Only Hardware & Toolchain Probe Report

**Date:** 2026-12-09  
**Scope:** Initial read-only inspection of the linked macOS build host, installed Apple SDKs, and USB-connected target iPad. No device modifications, resets, or installations were performed.

## 1. Target Device (USB-Connected)

| Check | Status | Verified Result |
| --- | --- | --- |
| USB enumeration (`SPUSBHostDataType`, `ioreg`) | Verified | Apple iPad physically connected over USB (`480 Mb/s`, Vendor `0x05ac`, Product `0x12ab`). |
| `xcrun xctrace list devices` | Verified | 1 online iPad running **iPadOS 26.7.3** with Chip ID prefix `0x8020` (Apple A12 Bionic, consistent with iPad mini 5 / A2133). |
| `xcrun devicectl list devices` | **Blocked / Unverified** | Timed out twice (`--timeout 25`): `CoreDeviceService` initialization timeout (`error 1 (0x01)`). |
| Detailed device info (free storage, battery health, Developer Mode, supervision) | **Unverified** | Blocked until `CoreDeviceService` is responsive / device trust & Developer Mode are confirmed. |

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

## 4. Remaining Phase 0A On-Device Measurements (Pending Probe App)

The following measurements have **not yet been executed** and remain gated on deploying the throwaway Phase 0A `UIScene` probe app to the A2133:
- Live Metal frame time & thermal headroom for 3 skinned dogs (5–10k tris + 1–2.5k 4× MSAA alpha-to-coverage silhouette stroke cards) + once-a-minute `RGBA16F` room cache.
- `MTKTextureLoader` KTX v1 ASTC 6×6 load latency and memory footprint.
- `UIScreen.brightness` behavior vs auto-brightness and True Tone visual evaluation.
- Front camera minimum hardware FPS, EXIF `BrightnessValue` stability, and landscape green-dot placement.
- CoreMotion 25 Hz frame-knock detection and mic transient baseline.
- `UIFileSharingEnabled` / Apple Configurator document import, `UIDocumentPicker`, and Single App Mode crash + passcode-free reboot recovery.
