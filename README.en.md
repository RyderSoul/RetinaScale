<div align="center">

<img src="Resources/AppIcon.png" width="112" alt="RetinaScale" />

# RetinaScale

A native macOS menu bar display controller for external 2K, 4K, and ultrawide monitors

![macOS 14.0+](https://img.shields.io/badge/macOS-14.0%2B-1f2328?style=flat-square&logo=apple&logoColor=white)
![Swift 5.10+](https://img.shields.io/badge/Swift-5.10%2B-d94f30?style=flat-square&logo=swift&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Arch-Apple%20Silicon-0969da?style=flat-square)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-1f883d?style=flat-square)
[![License: MIT](https://img.shields.io/badge/License-MIT-6e7781?style=flat-square)](LICENSE)

[简体中文](README.md) · **English**

</div>

---

## Overview

`RetinaScale` is a native macOS menu bar utility built with Swift 5.10 and pure Apple system frameworks (AppKit, SwiftUI, CoreGraphics, ColorSync, QuartzCore, IOKit, and ServiceManagement), with zero third-party dependencies.

It combines **proportional dual-engine HiDPI scaling** with a **Control Center-style panel** for brightness, DDC/CI audio and input switching, link color modes, ICC color profiles, display rotation, and automatic profile protection.

| Attribute | Details |
| :--- | :--- |
| Requirements | macOS 14.0+ (`platforms: [.macOS(.v14)]`) |
| App Mode | Menu bar agent (`LSUIElement = true`, no Dock icon; left-click for panel, right-click for quick menu) |
| Bundle ID | `app.retinascaler.RetinaScale` |
| Version | `1.0.0` (Release `.app` ~4.4 MB, `.dmg` ~2.4 MB) |

---

## Screenshots

<div align="center">

| <img src="Resources/screenshots/panel-main.png" width="260" alt="Control Center Panel" /> | <img src="Resources/screenshots/panel-hidpi.png" width="260" alt="Proportional HiDPI Scaling" /> | <img src="Resources/screenshots/panel-colormode.png" width="260" alt="Color Modes & HDR" /> |
| :---: | :---: | :---: |
| Control Center Panel | Proportional HiDPI Scaling | Color Modes & HDR |

</div>

---

## Features

### Control Center Menu Bar Panel

- **Three Top Pill Sliders**:
  - **Brightness**: Automatically routes to native Apple brightness, external DDC hardware backlight, or software Gamma dimming depending on display capabilities.
  - **Volume**: Adjusts external monitor audio output and mute state over DDC/CI.
  - **Resolution Scaling**: Proportional HiDPI logical resolution slider with live size preview while dragging and commit-on-release to minimize flicker.
- **Detail Submenus**: Display mode, refresh rate, color mode, screen rotation, image adjustments, input source, color profile, profile protection, and dual-engine management.
- **Bottom Quick Toggles**: One-click switches for **HiDPI (High Resolution)** and **HDR Mode**.
- **Safety & Preferences**: Includes a **15-second safety rollback countdown** when changing resolutions or virtual displays to prevent unrecoverable black screens, an optional menu bar resolution readout toggle, and launch-at-login via `SMAppService`.

### Dual-Engine HiDPI Scaling

Choose between two HiDPI backends directly from the menu bar panel:

| Capability | Native System Override | Instant Virtual Display |
| :--- | :--- | :--- |
| Mechanism | Generates an XML Plist keyed by `DisplayVendorID` / `DisplayProductID` with safe keys such as `scale-resolutions` and installs it to the system Overrides directory | Invokes `CGVirtualDisplay` via the Objective-C runtime bridge `CGVirtualDisplayBridge` to mirror a HiDPI virtual display onto the physical monitor |
| Authorization & Activation | Requires administrator authorization; takes effect after reconnecting the display or rebooting | Password-free and instant; stops automatically and restores topology when the app quits |
| Safety & Backups | Explicitly excludes `IODisplayEDID` and `edid-patches`; backs up existing overrides before writing or removing | Makes no modifications to system files on disk |
| Link Features | Preserves native high refresh rate, VRR, and HDR | High refresh rate and HDR may be restricted while virtual mirroring is active |

**Proportional Presets & GPU Render Cap Protection**: Reads the panel's true physical pixel dimensions and aspect ratio via IOKit / EDID, then computes even-numbered proportional HiDPI steps within the GPU's 2x rendering width limit (**6144 px** on base M1 / M2 / M3; **7680 px** on Pro / Max / Ultra / M4+ and Intel). Supports custom scaling percentages and custom logical resolutions (with automatic proportional even-height alignment).

### DDC/CI Hardware Control & Software Dimming

- **1-to-1 Multi-Display Matching**: On Apple Silicon, `IOAVService` (`DCPAVServiceProxy`) matches each external monitor via the `dispextN` bus token in its IORegistry path so commands never cross between monitors, using a serialized I2C queue with drag debouncing.
- **Supported MCCS VCP Codes**:

| VCP Code | Control | Notes |
| :---: | :--- | :--- |
| `0x10` | Brightness | Hardware panel backlight control |
| `0x12` | Contrast | Hardware panel contrast control |
| `0x60` | Input Source | Quick presets for DisplayPort / HDMI / USB-C plus custom hex input |
| `0x62` | Volume | External monitor speaker/line-out volume |
| `0x8D` | Mute | Automatically falls back to zeroing volume and restoring it on unmute if `0x8D` is unsupported |

- **Tiered Dimming Fallback**: External monitors without DDC support fall back to CoreGraphics Gamma LUT dimming, offering software brightness, contrast, and gamma sliders under *Image Adjustments* (linear defaults are restored automatically on quit). Built-in screens and native Apple displays use `DisplayServices`.

### Color Modes, Color Profiles & Reference Modes

- **Physical Link Color Modes**: Uses `QuartzCore` `CADisplay` and `CoreDisplay` / `MonitorPanel` to enumerate and switch pixel encoding (`RGB` / `YCbCr 4:4:4` / `4:2:2` / `4:2:0`), bit depth (`8` / `10` / `12-bit`), dynamic range (`Full` / `Limited`), `SDR` / `HDR10`, and `VRR` combinations (available in physical output mode; unavailable during virtual mirroring).
- **External Monitor ICC Profiles**: Uses the public `ColorSync` API (`ColorSyncDeviceSetCustomProfiles`) for password-free switching of system and user ICC profiles, one-click factory reset, and importing local `.icc` / `.icm` files.
- **Apple Built-in XDR Reference Modes**: Filters and switches valid Apple Reference Modes via `MonitorPanel` (`MPDisplayPreset`).

### Rotation & Profile Protection

- **Screen Rotation**: Supports `0°`, `90°`, `180°`, and `270°` rotation via `MonitorPanel`.
- **Profile Protection**: Per-display guards let you selectively lock resolution/HiDPI, refresh rate, color mode, and color profile, automatically verifying and restoring saved preferences after reconnect or sleep/wake.

---

## Installation

1. Download `RetinaScale-1.0.0-arm64.dmg` (for Apple Silicon M1–M4, macOS 14.0+) from [Releases](https://github.com/RyderSoul/RetinaScale/releases).
2. Open the `.dmg` image and drag `RetinaScale.app` into `Applications`.

> [!NOTE]
> Release builds are currently ad-hoc signed without Apple Developer ID notarization. If macOS Gatekeeper blocks the first launch ("cannot be verified" or "damaged and can't be opened"), use either option below:
> - Run in Terminal: `xattr -dr com.apple.quarantine /Applications/RetinaScale.app`
> - Or click **Open Anyway** at the bottom of **System Settings → Privacy & Security**.

---

## Building, Testing & CLI Diagnostics

### Build & Package from Source

```bash
git clone https://github.com/RyderSoul/RetinaScale.git
cd RetinaScale

# Run the 24 core unit tests
swift test

# Build Release binary, bundle, and ad-hoc sign (outputs build/RetinaScale.app)
./scripts/build_app.sh

# Create a distributable compressed image (build/RetinaScale-<version>-<arch>.dmg)
./scripts/package_dmg.sh

# Regenerate AppIcon.icns and AppIcon.png
swift scripts/generate_icon.swift
```

### Read-Only CLI Diagnostics

These commands inspect state and print diagnostics without writing to disk or altering display settings:

```bash
# Show CLI help
./build/RetinaScale.app/Contents/MacOS/RetinaScale --help

# List connected displays and basic attributes
./build/RetinaScale.app/Contents/MacOS/RetinaScale --list

# Run full diagnostics: render cap, virtual display support, color modes, ICC/reference modes, DDC/CI VCP probing, and preset checks
./build/RetinaScale.app/Contents/MacOS/RetinaScale --diagnose

# Preview the generated system override Plist
./build/RetinaScale.app/Contents/MacOS/RetinaScale --preview-plist
```

---

## Architecture & Paths

### Configuration & System Paths

| Purpose | Path |
| :--- | :--- |
| User profiles | `~/Library/Application Support/RetinaScale/profiles.json` |
| Override backups | `~/Library/Application Support/RetinaScale/backups/` |
| System override target | `/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-<hex>/DisplayProductID-<hex>` |

<details>
<summary>View repository structure</summary>

```text
RetinaScale/
├── LICENSE
├── Package.swift
├── README.en.md
├── README.md
├── Resources/
│   ├── AppIcon.icns
│   ├── AppIcon.png
│   └── screenshots/
│       ├── panel-colormode.png
│       ├── panel-hidpi.png
│       └── panel-main.png
├── scripts/
│   ├── build_app.sh
│   ├── generate_icon.swift
│   └── package_dmg.sh
├── Sources/
│   ├── CGVirtualDisplayBridge/
│   │   ├── CGVirtualDisplayBridge.m
│   │   └── include/
│   │       └── CGVirtualDisplayBridge.h
│   ├── RetinaScaleCore/
│   │   ├── Models/
│   │   │   ├── DisplayControlModels.swift
│   │   │   ├── DisplayModels.swift
│   │   │   └── ProfileModels.swift
│   │   └── Services/
│   │       ├── BrightnessControlService.swift
│   │       ├── ColorModeService.swift
│   │       ├── ColorProfileService.swift
│   │       ├── DDCControlService.swift
│   │       ├── DisplayManager.swift
│   │       ├── DisplayRotationService.swift
│   │       ├── EDIDParser.swift
│   │       ├── HardwareInfoService.swift
│   │       ├── OverridePlistService.swift
│   │       ├── ProfileStore.swift
│   │       ├── ScalingCalculator.swift
│   │       └── VirtualHiDPIService.swift
│   └── RetinaScaleApp/
│       ├── AppDelegate.swift
│       ├── main.swift
│       ├── UI/
│       │   ├── ControlCenterComponents.swift
│       │   ├── CustomPresetEditorView.swift
│       │   ├── DisplayControlSubpages.swift
│       │   ├── EngineControlView.swift
│       │   ├── PopoverRootView.swift
│       │   └── ScalingPresetsView.swift
│       └── ViewModels/
│           └── RetinaScaleViewModel.swift
└── Tests/
    └── RetinaScaleCoreTests/
        ├── DisplayControlTests.swift
        ├── EDIDParserTests.swift
        ├── OverridePlistTests.swift
        └── ScalingCalculatorTests.swift
```

</details>

---

## Compatibility & Known Limitations

- **Built-in HDMI on M1 / M1 Pro**: The internal HDMI port on M1 and M1 Pro Macs routes through an internal protocol converter where standard `IOAVService` I2C transactions often fail. Use a USB-C / Thunderbolt to DisplayPort connection when DDC/CI hardware control is needed.
- **Intel Macs**: Hardware DDC/CI is not currently implemented on Intel Macs; software Gamma dimming, HiDPI scaling, color profiles, and display rotation remain available.
- **Private API Behavior**: Physical link color mode switching and Apple built-in reference modes rely on private macOS interfaces, whose behavior may change across major macOS releases due to WindowServer policy updates.

---

## License

Released under the [MIT License](LICENSE).
