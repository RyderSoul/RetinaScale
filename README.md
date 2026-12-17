<div align="center">

<img src="Resources/AppIcon.png" width="112" alt="RetinaScale" />

# RetinaScale

面向外接 2K、4K、带鱼屏等非苹果原生 HiDPI 显示器的 macOS 菜单栏显示控制工具

![macOS 14.0+](https://img.shields.io/badge/macOS-14.0%2B-1f2328?style=flat-square&logo=apple&logoColor=white)
![Swift 5.10+](https://img.shields.io/badge/Swift-5.10%2B-d94f30?style=flat-square&logo=swift&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Arch-Apple%20Silicon-0969da?style=flat-square)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-1f883d?style=flat-square)
[![License: MIT](https://img.shields.io/badge/License-MIT-6e7781?style=flat-square)](LICENSE)

**简体中文** · [English](README.en.md)

</div>

---

## 概览

`RetinaScale` 是一款基于 Swift 5.10 与纯苹果系统框架（AppKit / SwiftUI / CoreGraphics / ColorSync / QuartzCore / IOKit / ServiceManagement）构建的原生 macOS 菜单栏应用，无任何第三方依赖。

它将**等比例双引擎 HiDPI 缩放**与**控制中心风格的显示器控制**收拢于单一菜单栏面板中：支持原生系统覆写与免重启虚拟屏镜像切换，并提供亮度、DDC/CI 音量与输入源、链路色彩模式、ICC 描述文件、屏幕旋转及配置自动保护。

| 项目 | 规格 |
| :--- | :--- |
| 运行环境 | macOS 14.0+（`platforms: [.macOS(.v14)]`） |
| 应用形态 | 菜单栏常驻应用（`LSUIElement = true`，不占 Dock 图标；左键打开面板，右键快捷菜单） |
| Bundle ID | `app.retinascaler.RetinaScale` |
| 当前版本 | `1.0.0`（Release `.app` 约 4.4 MB，`.dmg` 安装包约 2.4 MB） |

---

## 界面预览

<div align="center">

| <img src="Resources/screenshots/panel-main.png" width="260" alt="主控制面板" /> | <img src="Resources/screenshots/panel-hidpi.png" width="260" alt="等比例 HiDPI 缩放" /> | <img src="Resources/screenshots/panel-colormode.png" width="260" alt="色彩模式与 HDR" /> |
| :---: | :---: | :---: |
| 主控制面板 | 等比例 HiDPI 缩放 | 色彩模式与 HDR |

</div>

---

## 核心功能

### 控制中心风格菜单栏面板

- **顶部三枚胶囊滑块**：
  - **亮度**：按显示器类型自动路由至 Apple 原生亮度、外接 DDC 硬件亮度或软件 Gamma 调光。
  - **音量**：直接调节外接显示器 DDC/CI 音量并支持静音切换。
  - **分辨率缩放**：等比例 HiDPI 逻辑分辨率滑块，拖动时实时预览目标尺寸，松手后再执行切换以减少闪屏。
- **二级控制菜单**：内置显示模式、刷新率、色彩模式、屏幕旋转、图像调整、输入源、颜色描述文件、配置保护与双引擎管理页面。
- **底部快捷开关**：一键切换**高分辨率（HiDPI）**与**启用 HDR 模式**。
- **安全与日常体验**：切换分辨率或虚拟屏时触发 **15 秒安全回退倒计时**，未确认自动还原以防黑屏；支持在菜单栏开关分辨率数值显示，以及通过 `SMAppService` 配置开机自启。

### 双引擎 HiDPI 缩放

针对不同使用场景提供两套 HiDPI 实现方案，可在面板内按需切换：

| 特性 | 原生系统覆写（Native Override） | 即时虚拟屏镜像（Instant Virtual Display） |
| :--- | :--- | :--- |
| 实现原理 | 按 `DisplayVendorID` / `DisplayProductID` 生成含 `scale-resolutions` 等安全字段的 XML Plist，写入系统覆写目录 | 通过 Objective-C 动态桥接模块 `CGVirtualDisplayBridge` 调用 `CGVirtualDisplay` 创建 HiDPI 虚拟屏并镜像至物理屏 |
| 权限与生效方式 | 需管理员授权写入系统目录，重插拔显示器或重启后生效 | 免密码、免重启即时体验；退出应用自动停止虚拟屏并恢复拓扑 |
| 安全性与备份 | 明确排除 `IODisplayEDID` 与 `edid-patches`；写入或移除前自动备份原文件 | 不修改系统磁盘文件 |
| 链路特性 | 完整保留物理屏高刷新率、VRR 与 HDR | 虚拟镜像期间高刷新率与 HDR 可能受限 |

**等比例预设与显卡上限保护**：通过 IOKit / EDID 读取物理面板真实像素与宽高比，依据主机显卡的 2x 渲染宽度上限（Base M1 / M2 / M3 为 **6144 px**；Pro / Max / Ultra / M4+ 与 Intel 为 **7680 px**）自动生成偶数等比例 HiDPI 档位，同时支持自定义缩放百分比及自定义逻辑分辨率（自动按比例补齐偶数高度）。

### DDC/CI 硬件控制与软件调光

- **精准多屏匹配**：在 Apple Silicon 上通过 `IOAVService`（`DCPAVServiceProxy`）读取 IORegistry 路径中的 `dispextN` 总线令牌，与每台外接显示器建立一对一映射，多屏环境下不会串屏；通信经由串行 I2C 队列调度并带拖动防抖。
- **标准 MCCS VCP 指令**：

| VCP 代码 | 控制项 | 说明 |
| :---: | :--- | :--- |
| `0x10` | 亮度 | 硬件背光亮度调节 |
| `0x12` | 对比度 | 面板硬件对比度调节 |
| `0x60` | 输入源 | 常用 DisplayPort / HDMI / USB-C 快捷切换，支持自定义十六进制值 |
| `0x62` | 音量 | 外接显示器音频输出音量 |
| `0x8D` | 静音 | 不支持 `0x8D` 的显示器自动回退为将音量置零并在取消静音时恢复原值 |

- **分级调光回退**：不支持 DDC 的外接屏自动降级为 CoreGraphics Gamma LUT 软件调光，并在「图像调整」中提供软件亮度、对比度与 Gamma 系数微调（退出应用自动恢复线性默认）；内建屏与 Apple 原生亮度显示器则通过 `DisplayServices` 调节。

### 色彩模式、颜色描述文件与参考模式

- **物理链路色彩模式**：基于 `QuartzCore` `CADisplay` 与 `CoreDisplay` / `MonitorPanel` 枚举并切换像素编码（`RGB` / `YCbCr 4:4:4` / `4:2:2` / `4:2:0`）、位深（`8` / `10` / `12-bit`）、动态范围（`Full` / `Limited`）、`SDR` / `HDR10` 及 `VRR` 组合（物理输出模式下可用，虚拟镜像期间不可用）。
- **外接显示器 ICC 描述文件**：调用公开 `ColorSync` 接口（`ColorSyncDeviceSetCustomProfiles`）免密码即时切换系统或用户 ICC 描述文件，支持一键恢复出厂默认及导入本地 `.icc` / `.icm` 文件。
- **Apple 内建 XDR 参考模式**：通过 `MonitorPanel`（`MPDisplayPreset`）过滤并切换可用的 Apple 参考模式。

### 屏幕旋转与配置保护

- **屏幕旋转**：通过 `MonitorPanel` 支持 `0°` / `90°` / `180°` / `270°` 旋转。
- **配置保护**：支持按显示器独立开启保护项（可分别勾选分辨率/HiDPI、刷新率、色彩模式、颜色描述文件），在显示器重连或系统休眠唤醒后自动核对并恢复已保存的偏好。

---

## 下载与安装

1. 前往 [Releases](https://github.com/RyderSoul/RetinaScale/releases) 下载适用于 Apple Silicon（M1–M4，macOS 14.0+）的 `RetinaScale-1.0.0-arm64.dmg`。
2. 打开 `.dmg` 镜像，将 `RetinaScale.app` 拖入 `Applications` 文件夹。

> [!NOTE]
> 当前发布的 `.app` 采用本地 ad-hoc 签名，未经过 Apple Developer ID 公证。首次打开若被 macOS Gatekeeper 拦截（提示“无法验证开发者”或“已损坏，无法打开”），可通过以下任一方式放行：
> - 在终端执行：`xattr -dr com.apple.quarantine /Applications/RetinaScale.app`
> - 或前往「系统设置 → 隐私与安全性」底部点击「仍要打开」。

---

## 构建、测试与命令行诊断

### 从源码构建与打包

```bash
git clone https://github.com/RyderSoul/RetinaScale.git
cd RetinaScale

# 运行 24 项核心单元测试
swift test

# Release 构建、打包并执行 ad-hoc 签名（输出至 build/RetinaScale.app）
./scripts/build_app.sh

# 生成可分发压缩镜像（build/RetinaScale-<version>-<arch>.dmg）
./scripts/package_dmg.sh

# 如需重新生成 AppIcon.icns 与 AppIcon.png
swift scripts/generate_icon.swift
```

### 只读 CLI 诊断命令

以下命令仅做只读探测与输出，不会修改磁盘或系统显示配置：

```bash
# 查看命令行帮助
./build/RetinaScale.app/Contents/MacOS/RetinaScale --help

# 列出当前连接的显示器与基础属性
./build/RetinaScale.app/Contents/MacOS/RetinaScale --list

# 全面诊断：硬件渲染上限、虚拟屏环境、色彩模式、ICC/参考模式、DDC/CI 各 VCP 探测及等比例预设检查
./build/RetinaScale.app/Contents/MacOS/RetinaScale --diagnose

# 预览生成的系统覆写 Plist 内容
./build/RetinaScale.app/Contents/MacOS/RetinaScale --preview-plist
```

---

## 项目结构与文件位置

### 关键路径

| 用途 | 路径 |
| :--- | :--- |
| 用户配置 | `~/Library/Application Support/RetinaScale/profiles.json` |
| 覆写备份目录 | `~/Library/Application Support/RetinaScale/backups/` |
| 系统覆写目标 | `/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-<hex>/DisplayProductID-<hex>` |

<details>
<summary>查看完整源码目录结构</summary>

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

## 兼容性与已知限制

- **M1 / M1 Pro 机身自带 HDMI 接口**：该接口经由内部协议转换芯片输出，标准 `IOAVService` I2C 通信通常不通。如需使用 DDC/CI 硬件控制，建议优先通过 USB-C / Thunderbolt 转 DisplayPort 连接显示器。
- **Intel Mac 支持范围**：Intel 平台目前未实现硬件 DDC/CI 控制；软件 Gamma 调光、HiDPI 缩放、色彩描述文件与屏幕旋转等功能仍可正常使用。
- **私有框架策略差异**：链路色彩模式切换与 Apple 内建参考模式依赖 macOS 私有接口，不同 macOS 大版本的实际可用性可能受 WindowServer 策略调整影响。

---

## 开源协议

本项目采用 [MIT License](LICENSE) 开源。
