import AppKit
import Foundation
import RetinaScaleCore

private func printHelp() {
    let help = """
    RetinaScale — 外接显示器等比例 HiDPI 菜单栏工具

    用法:
      RetinaScale                  启动菜单栏图形界面应用
      RetinaScale --list           只读列出所有在线显示器与当前缩放/覆写状态
      RetinaScale --diagnose       打印硬件渲染上限、虚拟屏诊断与等比例预设详情
      RetinaScale --preview-plist  预览外接显示器的 Override Plist XML（不写入磁盘）
      RetinaScale --help, -h       显示本帮助信息
    """
    print(help)
}

private func formatOverrideStatus(_ status: NativeOverrideStatus) -> String {
    switch status {
    case .notInstalled:
        return "未配置"
    case .installedPendingReload(let path, let injectedCount):
        return "已写入（\(injectedCount) 项，待重插拔或重启生效）[\(path)]"
    case .active(let path, let availableHiDPICount):
        return "原生 HiDPI 已生效（\(availableHiDPICount) 项）[\(path)]"
    }
}

private func runListCommand() {
    let caps = HardwareInfoService.detectCapabilities()
    let displays = DisplayManager.shared.listDisplays(
        virtualDisplayIDs: VirtualHiDPIService.shared.activeVirtualDisplayIDs
    )

    print("硬件能力: \(caps.chipBrand) (\(caps.architecture)) | macOS \(caps.macOSVersion) | 最大渲染宽度 \(caps.maxBackingPixelWidth) px")
    print("在线显示器数量: \(displays.count)")
    print(String(repeating: "-", count: 60))

    if displays.isEmpty {
        print("未检测到在线显示器。")
        return
    }

    for display in displays {
        let kind: String
        if display.isVirtual {
            kind = "虚拟屏"
        } else if display.isBuiltin {
            kind = "内建屏"
        } else {
            kind = "外接屏"
        }
        let mainTag = display.isMain ? " [主显示器]" : ""
        let hiDPITag = display.currentMode.isHiDPI ? "HiDPI" : "LoDPI"
        let diagText = display.diagonalInches.map { String(format: " · 约 %.1f\"", $0) } ?? ""

        print("[\(kind)] \(display.name)\(mainTag) (DisplayID: \(display.displayID), 型号: \(display.key.modelKey))")
        print("  原生面板: \(display.nativePixelWidth)×\(display.nativePixelHeight) (\(display.aspectRatioLabel)\(diagText)) [\(display.resolutionClassLabel)]")
        print("  当前模式: \(display.currentMode.logicalWidth)×\(display.currentMode.logicalHeight) \(hiDPITag) -> 渲染 \(display.currentMode.pixelWidth)×\(display.currentMode.pixelHeight) @ \(display.currentMode.refreshRateLabel)")
        let colorSnap = ColorModeService.shared.snapshot(for: display.displayID)
        if let cm = colorSnap.currentMode {
            print("  色彩模式: \(cm.title)\(colorSnap.isHDREnabled ? " [HDR]" : "")")
        }
        let colorProfile = ColorProfileService.shared.profileState(for: display.displayID)
        print("  颜色配置: \(colorProfile.activeProfileName)")
        print("  覆写状态: \(formatOverrideStatus(display.overrideStatus))")
    }
}

private func runDiagnoseCommand() {
    let caps = HardwareInfoService.detectCapabilities()
    let virtualIDs = VirtualHiDPIService.shared.activeVirtualDisplayIDs
    let config = ProfileStore.shared.load()
    let displays = DisplayManager.shared.listDisplays(virtualDisplayIDs: virtualIDs)

    print(DisplayManager.shared.diagnosticReport(capabilities: caps, virtualDisplayIDs: virtualIDs))
    print("")
    print("=== 虚拟屏运行环境诊断 ===")
    print("CGVirtualDisplay 可用: \(VirtualHiDPIService.isSupported ? "是" : "否")")
    for key in VirtualHiDPIService.runtimeDiagnostics.keys.sorted() {
        let value = VirtualHiDPIService.runtimeDiagnostics[key] ?? false
        print("  \(key): \(value ? "OK" : "MISSING")")
    }

    let externals = displays.filter { !$0.isBuiltin && !$0.isVirtual }
    print("")
    print("=== 外接显示器等比例 HiDPI 预设检查 ===")
    if externals.isEmpty {
        print("当前未接入外接显示器。")
        return
    }

    for display in externals {
        let profile = ProfileStore.shared.profile(for: display.key, in: config)
        let generatedPresets = ScalingCalculator.generateProportionalPresets(
            nativeWidth: display.nativePixelWidth,
            nativeHeight: display.nativePixelHeight,
            maxBackingWidth: caps.maxBackingPixelWidth,
            maxBackingHeight: caps.maxBackingPixelHeight,
            customScalePercents: profile?.customScalePercents ?? [],
            customResolutions: profile?.customResolutions ?? []
        )
        let presets = ScalingCalculator.mergeNativeHiDPIModes(
            generatedPresets,
            nativeWidth: display.nativePixelWidth,
            nativeHeight: display.nativePixelHeight,
            availableModes: display.allModes
        )
        print("")
        print("[\(display.name)] 型号 \(display.key.modelKey) (原生 \(display.nativePixelWidth)×\(display.nativePixelHeight)):")
        for preset in presets {
            let nativeReady = ScalingCalculator.isPresetAvailableNatively(preset, in: display.allModes)
            let withinLimit = preset.backingWidth <= caps.maxBackingPixelWidth && preset.backingHeight <= caps.maxBackingPixelHeight
            let status: String
            if !withinLimit {
                status = "超出渲染上限"
            } else if nativeReady {
                status = "原生已开放"
            } else {
                status = "待覆写/虚拟屏可用"
            }
            print("  - \(preset.uiScalePercent)% | \(preset.resolutionText) (2x: \(preset.backingText)) | \(preset.label) | \(status)")
        }
    }
}

private func runPreviewPlistCommand() {
    let caps = HardwareInfoService.detectCapabilities()
    let config = ProfileStore.shared.load()
    let displays = DisplayManager.shared.listDisplays(
        virtualDisplayIDs: VirtualHiDPIService.shared.activeVirtualDisplayIDs
    )
    let externals = displays.filter { !$0.isBuiltin && !$0.isVirtual }

    if externals.isEmpty {
        print("当前未接入外接显示器，无可预览的 Override Plist。")
        return
    }

    for display in externals {
        let profile = ProfileStore.shared.profile(for: display.key, in: config)
        let generatedPresets = ScalingCalculator.generateProportionalPresets(
            nativeWidth: display.nativePixelWidth,
            nativeHeight: display.nativePixelHeight,
            maxBackingWidth: caps.maxBackingPixelWidth,
            maxBackingHeight: caps.maxBackingPixelHeight,
            customScalePercents: profile?.customScalePercents ?? [],
            customResolutions: profile?.customResolutions ?? []
        )
        let presets = ScalingCalculator.mergeNativeHiDPIModes(
            generatedPresets,
            nativeWidth: display.nativePixelWidth,
            nativeHeight: display.nativePixelHeight,
            availableModes: display.allModes
        )
        let targetPath = OverridePlistService.overrideFilePath(for: display.key)
        let dict = OverridePlistService.buildOverrideDictionary(
            for: display.key,
            displayName: display.name,
            presets: presets,
            maxBackingWidth: caps.maxBackingPixelWidth
        )
        do {
            let data = try OverridePlistService.serializeOverrideXML(dictionary: dict)
            let xml = String(data: data, encoding: .utf8) ?? ""
            print("=== \(display.name) (\(display.key.modelKey)) ===")
            print("目标路径: \(targetPath)")
            print(xml)
        } catch {
            fputs("生成 Plist 预览失败（\(display.name)）: \(error.localizedDescription)\n", stderr)
        }
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.contains("--help") || arguments.contains("-h") {
    printHelp()
    exit(0)
} else if arguments.contains("--list") {
    runListCommand()
    exit(0)
} else if arguments.contains("--diagnose") {
    runDiagnoseCommand()
    exit(0)
} else if arguments.contains("--preview-plist") {
    runPreviewPlistCommand()
    exit(0)
} else {
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
