import AppKit
import CoreGraphics
import Foundation
import RetinaScaleCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct StatusBanner: Identifiable, Equatable {
    enum Kind {
        case info
        case success
        case warning
        case error
    }

    let id = UUID()
    let kind: Kind
    let message: String
}

struct PendingRevertState: Equatable {
    let displayID: CGDirectDisplayID
    let displayName: String
    let snapshot: DisplayRevertSnapshot
    var remainingSeconds: Int
    let totalSeconds: Int
}

struct PlistPreviewPayload: Identifiable, Equatable {
    let id = UUID()
    let displayName: String
    let targetPath: String
    let xmlContent: String
    let installedXML: String?
}

@MainActor
final class RetinaScaleViewModel: ObservableObject {
    @Published private(set) var capabilities: HardwareGraphicsCapabilities
    @Published private(set) var allDisplays: [DisplayInfo] = []
    @Published var selectedDisplayID: CGDirectDisplayID?
    @Published var config: RetinaScaleConfig
    @Published var statusBanner: StatusBanner?
    @Published var pendingRevert: PendingRevertState?
    @Published var plistPreviewPayload: PlistPreviewPayload?
    @Published var showCustomEditorSheet: Bool = false
    @Published var showDiagnosticsSheet: Bool = false
    @Published private(set) var launchAtLoginEnabled: Bool = false
    @Published private(set) var isOperating: Bool = false

    // BetterDisplay-inspired live display control state
    @Published private(set) var colorModeSnapshots: [CGDirectDisplayID: ColorModeSnapshot] = [:]
    @Published private(set) var colorProfileStates: [CGDirectDisplayID: ColorProfileState] = [:]
    @Published private(set) var displayRotations: [CGDirectDisplayID: DisplayRotation] = [:]
    @Published private(set) var ddcStates: [CGDirectDisplayID: DDCDisplayState] = [:]
    @Published private(set) var ddcProbingDisplayIDs: Set<CGDirectDisplayID> = []
    @Published private(set) var nativeBrightnessValues: [CGDirectDisplayID: Double] = [:]
    @Published private(set) var softwareAdjustments: [CGDirectDisplayID: SoftwareImageAdjustment] = [:]
    @Published private(set) var accessibilityGranted: Bool = false
    @Published private(set) var mediaKeyTapActive: Bool = false
    @Published private(set) var defaultAudioOutput: DefaultAudioOutputInfo?

    private var revertTimer: Timer?
    private var pendingConfirmationAction: (() -> Void)?
    private var autoAppliedDisplayIDs: Set<CGDirectDisplayID> = []
    private var probedDDCDisplayIDs: Set<CGDirectDisplayID> = []
    private var lastProtectionApplyAt: [CGDirectDisplayID: Date] = [:]
    private var preMuteDDCVolume: [CGDirectDisplayID: Int] = [:]
    private var ddcDebounceTasks: [String: Task<Void, Never>] = [:]
    private var softwareSaveTask: Task<Void, Never>?

    init() {
        self.capabilities = HardwareInfoService.detectCapabilities()
        self.config = ProfileStore.shared.load()
        self.launchAtLoginEnabled = Self.readLaunchAtLoginStatus()

        DisplayManager.shared.onDisplaysChanged = { [weak self] in
            Task { @MainActor in
                self?.handleDisplaysChanged()
            }
        }
        DisplayManager.shared.startMonitoring()
        setupMediaKeyHandling()
        refreshDisplays(triggerAutoApply: true)
    }

    // MARK: - Derived Collections

    var externalDisplays: [DisplayInfo] {
        allDisplays.filter { !$0.isVirtual && !$0.isBuiltin }
    }

    var visibleDisplays: [DisplayInfo] {
        allDisplays.filter { display in
            guard !display.isVirtual else { return false }
            return config.showBuiltinDisplay || !display.isBuiltin
        }
    }

    var selectedDisplay: DisplayInfo? {
        if let selectedDisplayID,
           let match = visibleDisplays.first(where: { $0.displayID == selectedDisplayID }) {
            return match
        }
        return externalDisplays.first ?? visibleDisplays.first
    }

    var menuBarSummaryText: String {
        guard config.showResolutionInMenuBar else { return "" }
        guard let target = selectedDisplay ?? externalDisplays.first else { return "" }

        if let session = activeVirtualSession(for: target.displayID) {
            return "\(session.activePreset.logicalWidth)×\(session.activePreset.logicalHeight) HiDPI"
        }

        let mode = target.currentMode
        let tag = mode.isHiDPI ? "HiDPI" : "LoDPI"
        return "\(mode.logicalWidth)×\(mode.logicalHeight) \(tag)"
    }

    var menuBarTooltipText: String {
        guard let target = selectedDisplay ?? externalDisplays.first else {
            return "RetinaScale"
        }

        if let session = activeVirtualSession(for: target.displayID) {
            return "RetinaScale · \(session.activePreset.logicalWidth)×\(session.activePreset.logicalHeight) HiDPI (虚拟镜像)"
        }

        let mode = target.currentMode
        let tag = mode.isHiDPI ? "HiDPI" : "LoDPI"
        let hz = mode.refreshRate > 0 ? " @ \(Int(mode.refreshRate.rounded())) Hz" : ""
        return "RetinaScale · \(target.name) · \(mode.logicalWidth)×\(mode.logicalHeight) \(tag)\(hz)"
    }

    // MARK: - Display Discovery, Extended State & Config Protection

    func refreshDisplays(triggerAutoApply: Bool = false, forceReprobeDDC: Bool = false) {
        let virtualIDs = VirtualHiDPIService.shared.activeVirtualDisplayIDs
        let freshDisplays = DisplayManager.shared.listDisplays(virtualDisplayIDs: virtualIDs)
        self.allDisplays = freshDisplays

        let onlinePhysicalIDs = Set(freshDisplays.filter { !$0.isVirtual }.map(\.displayID))
        autoAppliedDisplayIDs = autoAppliedDisplayIDs.intersection(onlinePhysicalIDs)
        probedDDCDisplayIDs = probedDDCDisplayIDs.intersection(onlinePhysicalIDs)

        // Refresh fast synchronous display metadata (Color Mode, Color Profile, Rotation, Native Brightness, Software LUT)
        var newColorModes: [CGDirectDisplayID: ColorModeSnapshot] = [:]
        var newColorProfiles: [CGDirectDisplayID: ColorProfileState] = [:]
        var newRotations: [CGDirectDisplayID: DisplayRotation] = [:]
        var newNativeBright: [CGDirectDisplayID: Double] = [:]
        var newSoftwareAdj: [CGDirectDisplayID: SoftwareImageAdjustment] = [:]

        for display in freshDisplays where !display.isVirtual {
            let id = display.displayID
            newColorModes[id] = ColorModeService.shared.snapshot(for: id)
            newColorProfiles[id] = ColorProfileService.shared.profileState(for: id)
            newRotations[id] = DisplayRotationService.shared.currentRotation(for: id)

            if let nativeB = BrightnessControlService.shared.nativeBrightness(for: id) {
                newNativeBright[id] = nativeB
            }

            let liveAdj = BrightnessControlService.shared.currentSoftwareAdjustment(for: id)
            if !liveAdj.isDefault {
                newSoftwareAdj[id] = liveAdj
            } else if let saved = ProfileStore.shared.profile(for: display.key, in: config)?.softwareAdjustment,
                      !saved.isDefault {
                _ = BrightnessControlService.shared.applySoftwareAdjustment(saved, to: id)
                newSoftwareAdj[id] = saved
            } else {
                newSoftwareAdj[id] = SoftwareImageAdjustment()
            }

            if !display.isBuiltin && (forceReprobeDDC || !probedDDCDisplayIDs.contains(id)) {
                probeDDC(for: display, force: forceReprobeDDC)
            }
        }

        self.colorModeSnapshots = newColorModes
        self.colorProfileStates = newColorProfiles
        self.displayRotations = newRotations
        self.nativeBrightnessValues = newNativeBright
        self.softwareAdjustments = newSoftwareAdj

        if let currentID = selectedDisplayID,
           visibleDisplays.contains(where: { $0.displayID == currentID }) {
            // Keep current selection
        } else {
            selectedDisplayID = (externalDisplays.first ?? visibleDisplays.first)?.displayID
        }

        if triggerAutoApply {
            applyProtectedSettingsIfNeeded(forceReapply: false)
        }
        refreshMediaKeyStatus()
    }

    func handleSystemWake() {
        autoAppliedDisplayIDs.removeAll()
        refreshDisplays(triggerAutoApply: true, forceReprobeDDC: true)
    }

    private func handleDisplaysChanged() {
        refreshDisplays(triggerAutoApply: true, forceReprobeDDC: false)
    }

    func applyProtectedSettingsIfNeeded(forceReapply: Bool) {
        guard pendingRevert == nil else { return }
        let now = Date()

        for display in allDisplays where !display.isVirtual {
            let displayID = display.displayID
            if activeVirtualSession(for: displayID) != nil { continue }

            guard let profile = ProfileStore.shared.profile(for: display.key, in: config) else {
                continue
            }
            let protection = profile.configProtection
            guard protection.enabled || profile.autoApplyOnReconnect else { continue }

            // Cooldown guard to prevent reconfiguration feedback loops
            if !forceReapply,
               let last = lastProtectionApplyAt[displayID],
               now.timeIntervalSince(last) < 3.0 {
                continue
            }

            var appliedItems: [String] = []

            // 1. Resolution / Refresh Rate protection (external displays)
            if !display.isBuiltin && (protection.protectResolution || protection.protectRefreshRate) {
                let targetW = protection.protectResolution ? (profile.preferredLogicalWidth ?? display.currentMode.logicalWidth) : display.currentMode.logicalWidth
                let targetH = protection.protectResolution ? (profile.preferredLogicalHeight ?? display.currentMode.logicalHeight) : display.currentMode.logicalHeight
                let targetHiDPI = protection.protectResolution ? profile.preferredHiDPI : display.currentMode.isHiDPI
                let targetHz = protection.protectRefreshRate ? profile.preferredRefreshRate : display.currentMode.refreshRate

                let resDrifted = protection.protectResolution && (
                    display.currentMode.logicalWidth != targetW ||
                    display.currentMode.logicalHeight != targetH ||
                    display.currentMode.isHiDPI != targetHiDPI
                )
                let hzDrifted: Bool = {
                    guard protection.protectRefreshRate, let hz = targetHz, hz > 1.0 else { return false }
                    return abs(display.currentMode.refreshRate - hz) > 0.5
                }()

                if (resDrifted || hzDrifted),
                   let matchedMode = ScalingCalculator.bestMatchingMode(
                    logicalWidth: targetW,
                    logicalHeight: targetH,
                    preferHiDPI: targetHiDPI,
                    preferredRefreshRate: targetHz,
                    in: display.allModes
                   ) {
                    if (try? DisplayManager.shared.applyMode(matchedMode, to: displayID)) != nil {
                        appliedItems.append("\(matchedMode.resolutionLabel) @ \(matchedMode.refreshRateLabel)")
                    }
                }
            }

            // 2. Color Mode protection
            if protection.protectColorMode,
               (profile.preferredColorModeID != nil || profile.preferredColorSignature != nil),
               let snap = colorModeSnapshots[displayID],
               let targetColorMode = ColorModeService.shared.matchSavedColorMode(
                preferredID: profile.preferredColorModeID,
                preferredSignature: profile.preferredColorSignature,
                nativeWidth: display.nativePixelWidth,
                nativeHeight: display.nativePixelHeight,
                preferredRefreshRate: profile.preferredRefreshRate,
                in: snap
               ) {
                let current = snap.currentMode
                if current?.id != targetColorMode.id && current?.colorSignature != targetColorMode.colorSignature {
                    if (try? ColorModeService.shared.applyColorMode(targetColorMode, to: displayID)) != nil {
                        appliedItems.append(targetColorMode.shortSummary)
                    }
                }
            }

            // 3. Color Profile / Reference Mode protection
            if protection.protectColorProfile,
               let state = colorProfileStates[displayID] {
                if state.usesReferenceModes,
                   let idx = profile.preferredReferencePresetIndex,
                   state.referencePresets.first(where: \.isActive)?.id != idx {
                    if (try? ColorProfileService.shared.applyReferencePreset(index: idx, to: displayID)) != nil {
                        appliedItems.append("参考模式")
                    }
                } else if !state.usesReferenceModes,
                          let preferredPath = profile.preferredColorProfilePath,
                          FileManager.default.fileExists(atPath: preferredPath),
                          state.activeProfilePath?.lowercased() != preferredPath.lowercased() {
                    if (try? ColorProfileService.shared.applyICCProfile(atPath: preferredPath, to: displayID)) != nil {
                        appliedItems.append("颜色描述文件")
                    }
                }
            }

            autoAppliedDisplayIDs.insert(displayID)
            if !appliedItems.isEmpty {
                lastProtectionApplyAt[displayID] = now
                refreshDisplays(triggerAutoApply: false)
                showBanner(.info, "配置保护已为「\(display.name)」恢复：\(appliedItems.joined(separator: " · "))")
            }
        }
    }

    // MARK: - Brightness, Volume & Image Adjustments (DDC/CI + Native + Software)

    func brightnessControlMode(for display: DisplayInfo) -> BrightnessControlMode {
        if BrightnessControlService.shared.supportsNativeBrightness(for: display.displayID) {
            return .nativeApple
        }
        if ddcStates[display.displayID]?.supportsBrightness == true {
            return .hardwareDDC
        }
        return .softwareGamma
    }

    func effectiveBrightnessPercent(for display: DisplayInfo) -> Int {
        switch brightnessControlMode(for: display) {
        case .nativeApple:
            let val = nativeBrightnessValues[display.displayID] ?? 1.0
            return Int((val * 100.0).rounded())
        case .hardwareDDC:
            return ddcStates[display.displayID]?.brightness?.percent ?? 100
        case .softwareGamma:
            let val = softwareAdjustments[display.displayID]?.brightness ?? 1.0
            return Int((val * 100.0).rounded())
        }
    }

    func ddcState(for display: DisplayInfo) -> DDCDisplayState {
        ddcStates[display.displayID] ?? DDCDisplayState()
    }

    func isProbingDDC(for display: DisplayInfo) -> Bool {
        ddcProbingDisplayIDs.contains(display.displayID)
    }

    func softwareAdjustment(for display: DisplayInfo) -> SoftwareImageAdjustment {
        softwareAdjustments[display.displayID] ?? SoftwareImageAdjustment()
    }

    func probeDDC(for display: DisplayInfo, force: Bool = false) {
        guard !display.isBuiltin && !display.isVirtual else { return }
        let id = display.displayID
        if ddcProbingDisplayIDs.contains(id) { return }
        if !force && probedDDCDisplayIDs.contains(id) { return }

        probedDDCDisplayIDs.insert(id)
        ddcProbingDisplayIDs.insert(id)

        Task { [weak self] in
            let state = await DDCControlService.shared.probeDisplayAsync(display)
            await MainActor.run {
                guard let self else { return }
                self.ddcProbingDisplayIDs.remove(id)
                self.ddcStates[id] = state
                if force {
                    if state.supportsAnyHardwareControl {
                        self.showBanner(.success, "已连接「\(display.name)」DDC/CI 硬件控制（总线 \(state.busIdentifier ?? "-")）。")
                    } else {
                        self.showBanner(.info, "「\(display.name)」未响应 DDC/CI（\(state.lastError ?? "不支持")），已自动使用软件调光。")
                    }
                }
            }
        }
    }

    func setBrightnessPercent(_ percent: Int, for display: DisplayInfo) {
        let clamped = max(0, min(100, percent))
        let id = display.displayID

        switch brightnessControlMode(for: display) {
        case .nativeApple:
            let norm = Double(clamped) / 100.0
            nativeBrightnessValues[id] = norm
            _ = BrightnessControlService.shared.setNativeBrightness(norm, for: id)

        case .hardwareDDC:
            let maxVal = ddcStates[id]?.brightness?.max ?? 100
            let raw = DDCValue.rawValue(forPercent: clamped, max: maxVal)
            updateCachedDDC(for: id) { cur in
                DDCDisplayState(
                    isBusAvailable: cur.isBusAvailable,
                    busIdentifier: cur.busIdentifier,
                    supportsBrightness: true,
                    brightness: DDCValue(current: raw, max: maxVal),
                    supportsContrast: cur.supportsContrast,
                    contrast: cur.contrast,
                    supportsVolume: cur.supportsVolume,
                    volume: cur.volume,
                    supportsMute: cur.supportsMute,
                    isMuted: cur.isMuted,
                    supportsInputSource: cur.supportsInputSource,
                    currentInputSource: cur.currentInputSource,
                    lastError: nil
                )
            }
            scheduleDebouncedDDCWrite(key: "bright-\(id)", code: .brightness, value: UInt16(clamping: raw), display: display)

        case .softwareGamma:
            let norm = max(0.15, Double(clamped) / 100.0)
            var adj = softwareAdjustment(for: display)
            adj.brightness = norm
            setSoftwareAdjustment(adj, for: display)
        }
    }

    func setDDCVolumePercent(_ percent: Int, for display: DisplayInfo) {
        let id = display.displayID
        guard let cur = ddcStates[id], cur.supportsVolume else {
            showBanner(.info, "当前显示器不支持 DDC 硬件音量控制。")
            return
        }
        let clamped = max(0, min(100, percent))
        let maxVal = cur.volume?.max ?? 100
        let raw = DDCValue.rawValue(forPercent: clamped, max: maxVal)
        let unmuted = clamped > 0 ? false : cur.isMuted

        updateCachedDDC(for: id) { state in
            DDCDisplayState(
                isBusAvailable: state.isBusAvailable,
                busIdentifier: state.busIdentifier,
                supportsBrightness: state.supportsBrightness,
                brightness: state.brightness,
                supportsContrast: state.supportsContrast,
                contrast: state.contrast,
                supportsVolume: true,
                volume: DDCValue(current: raw, max: maxVal),
                supportsMute: state.supportsMute,
                isMuted: unmuted,
                supportsInputSource: state.supportsInputSource,
                currentInputSource: state.currentInputSource,
                lastError: nil
            )
        }

        scheduleDebouncedDDCWrite(key: "vol-\(id)", code: .audioVolume, value: UInt16(clamping: raw), display: display)
        if clamped > 0 && cur.isMuted && cur.supportsMute {
            scheduleDebouncedDDCWrite(key: "mute-\(id)", code: .audioMute, value: 2, display: display)
        }
    }

    func toggleDDCMute(for display: DisplayInfo) {
        let id = display.displayID
        guard let cur = ddcStates[id], (cur.supportsMute || cur.supportsVolume) else {
            showBanner(.info, "当前显示器不支持 DDC 硬件静音/音量。")
            return
        }

        let targetMuted = !cur.isMuted
        if cur.supportsMute {
            updateCachedDDC(for: id) { state in
                DDCDisplayState(
                    isBusAvailable: state.isBusAvailable,
                    busIdentifier: state.busIdentifier,
                    supportsBrightness: state.supportsBrightness,
                    brightness: state.brightness,
                    supportsContrast: state.supportsContrast,
                    contrast: state.contrast,
                    supportsVolume: state.supportsVolume,
                    volume: state.volume,
                    supportsMute: state.supportsMute,
                    isMuted: targetMuted,
                    supportsInputSource: state.supportsInputSource,
                    currentInputSource: state.currentInputSource,
                    lastError: nil
                )
            }
            // MCCS 0x8D: 1 = Mute, 2 = Unmute
            scheduleDebouncedDDCWrite(key: "mute-\(id)", code: .audioMute, value: targetMuted ? 1 : 2, display: display)
        } else if cur.supportsVolume {
            // Software fallback for monitors lacking 0x8D: drop volume to 0 and restore previous volume.
            if targetMuted {
                let currentPct = cur.volume?.percent ?? 50
                if currentPct > 0 {
                    preMuteDDCVolume[id] = currentPct
                }
                setDDCVolumePercent(0, for: display)
                updateCachedDDC(for: id) { state in
                    DDCDisplayState(
                        isBusAvailable: state.isBusAvailable,
                        busIdentifier: state.busIdentifier,
                        supportsBrightness: state.supportsBrightness,
                        brightness: state.brightness,
                        supportsContrast: state.supportsContrast,
                        contrast: state.contrast,
                        supportsVolume: state.supportsVolume,
                        volume: state.volume,
                        supportsMute: state.supportsMute,
                        isMuted: true,
                        supportsInputSource: state.supportsInputSource,
                        currentInputSource: state.currentInputSource,
                        lastError: nil
                    )
                }
            } else {
                let restore = preMuteDDCVolume[id] ?? 50
                setDDCVolumePercent(restore, for: display)
            }
        }
    }

    func setDDCContrastPercent(_ percent: Int, for display: DisplayInfo) {
        let id = display.displayID
        guard let cur = ddcStates[id], cur.supportsContrast else { return }
        let clamped = max(0, min(100, percent))
        let maxVal = cur.contrast?.max ?? 100
        let raw = DDCValue.rawValue(forPercent: clamped, max: maxVal)

        updateCachedDDC(for: id) { state in
            DDCDisplayState(
                isBusAvailable: state.isBusAvailable,
                busIdentifier: state.busIdentifier,
                supportsBrightness: state.supportsBrightness,
                brightness: state.brightness,
                supportsContrast: true,
                contrast: DDCValue(current: raw, max: maxVal),
                supportsVolume: state.supportsVolume,
                volume: state.volume,
                supportsMute: state.supportsMute,
                isMuted: state.isMuted,
                supportsInputSource: state.supportsInputSource,
                currentInputSource: state.currentInputSource,
                lastError: nil
            )
        }

        scheduleDebouncedDDCWrite(key: "contrast-\(id)", code: .contrast, value: UInt16(clamping: raw), display: display)
    }

    func setDDCInputSource(_ code: UInt16, for display: DisplayInfo) {
        let id = display.displayID
        Task { [weak self] in
            do {
                try await DDCControlService.shared.writeVCPAsync(.inputSource, value: code, for: display.key)
                await MainActor.run {
                    guard let self else { return }
                    self.updateCachedDDC(for: id) { state in
                        DDCDisplayState(
                            isBusAvailable: state.isBusAvailable,
                            busIdentifier: state.busIdentifier,
                            supportsBrightness: state.supportsBrightness,
                            brightness: state.brightness,
                            supportsContrast: state.supportsContrast,
                            contrast: state.contrast,
                            supportsVolume: state.supportsVolume,
                            volume: state.volume,
                            supportsMute: state.supportsMute,
                            isMuted: state.isMuted,
                            supportsInputSource: true,
                            currentInputSource: Int(code),
                            lastError: nil
                        )
                    }
                    self.showBanner(.success, "已向「\(display.name)」发送输入源切换指令：\(DDCInputSource.label(for: Int(code)))")
                }
            } catch {
                await MainActor.run {
                    self?.showBanner(.error, "切换输入源失败：\(error.localizedDescription)")
                }
            }
        }
    }

    func setSoftwareAdjustment(_ adjustment: SoftwareImageAdjustment, for display: DisplayInfo) {
        let id = display.displayID
        softwareAdjustments[id] = adjustment
        _ = BrightnessControlService.shared.applySoftwareAdjustment(adjustment, to: id)

        softwareSaveTask?.cancel()
        softwareSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self else { return }
            var profile = self.currentProfile(for: display)
            profile.softwareAdjustment = adjustment
            self.saveProfile(profile)
        }
    }

    func resetImageAdjustments(for display: DisplayInfo) {
        let identity = SoftwareImageAdjustment()
        softwareAdjustments[display.displayID] = identity
        BrightnessControlService.shared.resetSoftwareAdjustment(for: display.displayID)
        var profile = currentProfile(for: display)
        profile.softwareAdjustment = identity
        saveProfile(profile)
        showBanner(.info, "已恢复「\(display.name)」的软件图像调整为默认值。")
    }

    private func updateCachedDDC(for displayID: CGDirectDisplayID, transform: (DDCDisplayState) -> DDCDisplayState) {
        let current = ddcStates[displayID] ?? DDCDisplayState()
        ddcStates[displayID] = transform(current)
    }

    private func scheduleDebouncedDDCWrite(key: String, code: DDCVCPCode, value: UInt16, display: DisplayInfo) {
        ddcDebounceTasks[key]?.cancel()
        ddcDebounceTasks[key] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 75_000_000)
            guard !Task.isCancelled else { return }
            do {
                try await DDCControlService.shared.writeVCPAsync(code, value: value, for: display.key)
            } catch {
                await MainActor.run {
                    self?.showBanner(.warning, "DDC 写入失败：\(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Color Mode & HDR

    func colorModeSnapshot(for display: DisplayInfo) -> ColorModeSnapshot {
        colorModeSnapshots[display.displayID] ?? ColorModeSnapshot()
    }

    func applyColorMode(_ mode: DisplayColorMode, for display: DisplayInfo) {
        if activeVirtualSession(for: display.displayID) != nil {
            showBanner(.warning, "虚拟屏镜像模式下无法切换物理链路色彩模式，请先停止虚拟 HiDPI。")
            return
        }

        do {
            try ColorModeService.shared.applyColorMode(mode, to: display.displayID)
            var profile = currentProfile(for: display)
            profile.preferredColorModeID = mode.id
            profile.preferredColorSignature = mode.colorSignature
            profile.preferredHDREnabled = mode.dynamicRange.isHDR
            saveProfile(profile)

            colorModeSnapshots[display.displayID] = ColorModeService.shared.snapshot(for: display.displayID)
            showBanner(.success, "已将「\(display.name)」色彩模式切换为 \(mode.title)")
        } catch {
            colorModeSnapshots[display.displayID] = ColorModeService.shared.snapshot(for: display.displayID)
            showBanner(.error, error.localizedDescription)
        }
    }

    func toggleHDR(for display: DisplayInfo) {
        if activeVirtualSession(for: display.displayID) != nil {
            showBanner(.warning, "虚拟屏镜像模式下不支持直接切换 HDR，请先停止虚拟 HiDPI。")
            return
        }
        let snap = colorModeSnapshot(for: display)
        let targetHDR = !snap.isHDREnabled

        do {
            try ColorModeService.shared.setHDREnabled(
                targetHDR,
                for: display.displayID,
                nativeWidth: display.nativePixelWidth,
                nativeHeight: display.nativePixelHeight
            )
            let updated = ColorModeService.shared.snapshot(for: display.displayID)
            colorModeSnapshots[display.displayID] = updated

            var profile = currentProfile(for: display)
            profile.preferredHDREnabled = targetHDR
            if let cur = updated.currentMode {
                profile.preferredColorModeID = cur.id
                profile.preferredColorSignature = cur.colorSignature
            }
            saveProfile(profile)

            showBanner(.success, targetHDR ? "已为「\(display.name)」开启 HDR 模式" : "已关闭「\(display.name)」的 HDR 模式")
        } catch {
            colorModeSnapshots[display.displayID] = ColorModeService.shared.snapshot(for: display.displayID)
            showBanner(.error, error.localizedDescription)
        }
    }

    // MARK: - Color Profile (ICC & Built-in XDR Reference Modes)

    func colorProfileState(for display: DisplayInfo) -> ColorProfileState {
        colorProfileStates[display.displayID] ?? ColorProfileState()
    }

    func applyICCProfile(_ profileInfo: DisplayColorProfileInfo, for display: DisplayInfo) {
        do {
            if profileInfo.isFactory {
                try ColorProfileService.shared.resetToFactoryProfile(for: display.displayID)
            } else {
                try ColorProfileService.shared.applyICCProfile(atPath: profileInfo.path, to: display.displayID)
            }
            var saved = currentProfile(for: display)
            saved.preferredColorProfilePath = profileInfo.isFactory ? nil : profileInfo.path
            saveProfile(saved)

            colorProfileStates[display.displayID] = ColorProfileService.shared.profileState(for: display.displayID)
            showBanner(.success, "已将「\(display.name)」颜色描述文件切换为 \(profileInfo.name)")
        } catch {
            showBanner(.error, error.localizedDescription)
        }
    }

    func resetToFactoryColorProfile(for display: DisplayInfo) {
        do {
            try ColorProfileService.shared.resetToFactoryProfile(for: display.displayID)
            var saved = currentProfile(for: display)
            saved.preferredColorProfilePath = nil
            saveProfile(saved)

            colorProfileStates[display.displayID] = ColorProfileService.shared.profileState(for: display.displayID)
            showBanner(.info, "已将「\(display.name)」恢复为出厂颜色描述文件。")
        } catch {
            showBanner(.error, error.localizedDescription)
        }
    }

    func importCustomICCProfile(for display: DisplayInfo) {
        let panel = NSOpenPanel()
        panel.title = "选择 ICC / ICM 颜色描述文件"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "icc") ?? .data,
            UTType(filenameExtension: "icm") ?? .data
        ]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try ColorProfileService.shared.applyICCProfile(atPath: url.path, to: display.displayID)
            var saved = currentProfile(for: display)
            saved.preferredColorProfilePath = url.path
            saveProfile(saved)

            colorProfileStates[display.displayID] = ColorProfileService.shared.profileState(for: display.displayID)
            showBanner(.success, "已应用自定义描述文件：\(url.lastPathComponent)")
        } catch {
            showBanner(.error, error.localizedDescription)
        }
    }

    func applyReferencePreset(_ preset: DisplayReferencePreset, for display: DisplayInfo) {
        do {
            try ColorProfileService.shared.applyReferencePreset(index: preset.id, to: display.displayID)
            var saved = currentProfile(for: display)
            saved.preferredReferencePresetIndex = preset.id
            saveProfile(saved)

            colorProfileStates[display.displayID] = ColorProfileService.shared.profileState(for: display.displayID)
            showBanner(.success, "已将「\(display.name)」切换至参考模式：\(preset.name)")
        } catch {
            showBanner(.error, error.localizedDescription)
        }
    }

    // MARK: - Display Rotation

    func currentRotation(for display: DisplayInfo) -> DisplayRotation {
        displayRotations[display.displayID] ?? .standard
    }

    func canRotate(_ display: DisplayInfo) -> Bool {
        !display.isVirtual && DisplayRotationService.shared.canRotate(displayID: display.displayID)
    }

    func applyRotation(_ rotation: DisplayRotation, for display: DisplayInfo) {
        do {
            try DisplayRotationService.shared.setRotation(rotation, for: display.displayID)
            displayRotations[display.displayID] = DisplayRotationService.shared.currentRotation(for: display.displayID)
            refreshDisplays(triggerAutoApply: false)
            showBanner(.success, "已将「\(display.name)」旋转为 \(rotation.displayName)")
        } catch {
            showBanner(.error, error.localizedDescription)
        }
    }

    // MARK: - Config Protection Settings

    func updateConfigProtection(_ update: (inout ConfigProtectionSettings) -> Void, for display: DisplayInfo) {
        var profile = currentProfile(for: display)
        update(&profile.configProtection)
        profile.autoApplyOnReconnect = profile.configProtection.enabled
        saveProfile(profile)
    }

    // MARK: - Presets & Profiles

    func presets(for display: DisplayInfo) -> [ProportionalPreset] {
        let profile = ProfileStore.shared.profile(for: display.key, in: config)
        let generated = ScalingCalculator.generateProportionalPresets(
            nativeWidth: display.nativePixelWidth,
            nativeHeight: display.nativePixelHeight,
            maxBackingWidth: capabilities.maxBackingPixelWidth,
            maxBackingHeight: capabilities.maxBackingPixelHeight,
            customScalePercents: profile?.customScalePercents ?? [],
            customResolutions: profile?.customResolutions ?? []
        )
        return ScalingCalculator.mergeNativeHiDPIModes(
            generated,
            nativeWidth: display.nativePixelWidth,
            nativeHeight: display.nativePixelHeight,
            availableModes: display.allModes
        )
    }

    func activeVirtualSession(for displayID: CGDirectDisplayID) -> VirtualHiDPISessionInfo? {
        VirtualHiDPIService.shared.activeSessions[displayID]
    }

    func isPresetActive(_ preset: ProportionalPreset, for display: DisplayInfo) -> Bool {
        if let session = activeVirtualSession(for: display.displayID) {
            return session.activePreset.logicalWidth == preset.logicalWidth &&
                session.activePreset.logicalHeight == preset.logicalHeight
        }
        return display.currentMode.isHiDPI &&
            display.currentMode.logicalWidth == preset.logicalWidth &&
            display.currentMode.logicalHeight == preset.logicalHeight
    }

    func currentProfile(for display: DisplayInfo) -> MonitorProfile {
        if let existing = ProfileStore.shared.profile(for: display.key, in: config) {
            return existing
        }
        return MonitorProfile(
            profileKey: display.key.profileKey,
            displayName: display.name,
            nativePixelWidth: display.nativePixelWidth,
            nativePixelHeight: display.nativePixelHeight
        )
    }

    /// Quick HiDPI toggle inspired by BetterDisplay's circular HiDPI switch.
    func toggleHiDPIQuick(for display: DisplayInfo) {
        if activeVirtualSession(for: display.displayID) != nil {
            stopVirtualHiDPI(for: display.displayID)
            return
        }

        let current = display.currentMode
        let preferredHz = current.refreshRate > 1.0 ? current.refreshRate : nil

        if current.isHiDPI {
            // Switch to native LoDPI at same logical size or panel native size
            if let loMode = ScalingCalculator.bestMatchingMode(
                logicalWidth: current.logicalWidth,
                logicalHeight: current.logicalHeight,
                preferHiDPI: false,
                preferredRefreshRate: preferredHz,
                in: display.allModes
            ), !loMode.isHiDPI {
                applyNativeMode(loMode, on: display, reasonLabel: "\(loMode.resolutionLabel) LoDPI")
            } else if let nativeLo = ScalingCalculator.bestMatchingMode(
                logicalWidth: display.nativePixelWidth,
                logicalHeight: display.nativePixelHeight,
                preferHiDPI: false,
                preferredRefreshRate: preferredHz,
                in: display.allModes
            ), !nativeLo.isHiDPI {
                applyNativeMode(nativeLo, on: display, reasonLabel: "\(nativeLo.resolutionLabel) LoDPI")
            } else {
                showBanner(.info, "该显示器当前未暴露对应的 LoDPI 模式。")
            }
        } else {
            // Switch to matching HiDPI mode if available, otherwise pick best native HiDPI preset
            if let hiMode = ScalingCalculator.bestMatchingMode(
                logicalWidth: current.logicalWidth,
                logicalHeight: current.logicalHeight,
                preferHiDPI: true,
                preferredRefreshRate: preferredHz,
                in: display.allModes
            ), hiMode.isHiDPI {
                applyNativeMode(hiMode, on: display, reasonLabel: "\(hiMode.resolutionLabel) HiDPI")
            } else if let firstNativePreset = presets(for: display).first(where: {
                ScalingCalculator.isPresetAvailableNatively($0, in: display.allModes)
            }) {
                applyPreset(firstNativePreset)
            } else {
                showBanner(.warning, "当前显示器尚无可用的原生 HiDPI 档位，请在「管理显示器」中写入原生覆写或开启虚拟 HiDPI。")
            }
        }
    }

    // MARK: - Display Mode Actions

    func applyPreset(_ preset: ProportionalPreset) {
        guard let display = selectedDisplay else { return }

        if activeVirtualSession(for: display.displayID) != nil {
            do {
                _ = try VirtualHiDPIService.shared.switchVirtualPreset(preset, for: display.displayID)
                savePreferredMode(
                    for: display,
                    logicalWidth: preset.logicalWidth,
                    logicalHeight: preset.logicalHeight,
                    isHiDPI: true,
                    refreshRate: nil
                )
                refreshDisplays(triggerAutoApply: false)
                showBanner(.success, "已将虚拟 HiDPI 切换至 \(preset.resolutionText)（\(preset.uiScalePercent)%）")
            } catch {
                showBanner(.error, "切换虚拟 HiDPI 档位失败：\(error.localizedDescription)")
            }
            return
        }

        let profile = ProfileStore.shared.profile(for: display.key, in: config)
        let preferredHz = profile?.preferredRefreshRate ?? display.currentMode.refreshRate

        guard let matchedMode = ScalingCalculator.bestMatchingMode(
            logicalWidth: preset.logicalWidth,
            logicalHeight: preset.logicalHeight,
            preferHiDPI: true,
            preferredRefreshRate: preferredHz,
            in: display.allModes
        ), matchedMode.isHiDPI else {
            showBanner(.warning, "该档位尚未在系统原生开放，可前往「管理显示器」一键写入原生 HiDPI 或开启即时虚拟 HiDPI。")
            return
        }

        applyNativeMode(matchedMode, on: display, reasonLabel: "\(preset.resolutionText) HiDPI")
    }

    func applyRefreshRate(_ hz: Double) {
        guard let display = selectedDisplay else { return }

        if activeVirtualSession(for: display.displayID) != nil {
            showBanner(.warning, "当前处于虚拟屏镜像模式，刷新率受镜像同步限制；请使用原生 HiDPI 覆写以保留满血高刷。")
            return
        }

        let current = display.currentMode
        guard let matchedMode = ScalingCalculator.bestMatchingMode(
            logicalWidth: current.logicalWidth,
            logicalHeight: current.logicalHeight,
            preferHiDPI: current.isHiDPI,
            preferredRefreshRate: hz,
            in: display.allModes
        ) else {
            showBanner(.warning, "当前分辨率下未找到 \(Int(hz.rounded())) Hz 对应的原生显示模式。")
            return
        }

        applyNativeMode(matchedMode, on: display, reasonLabel: "\(matchedMode.resolutionLabel) @ \(matchedMode.refreshRateLabel)")
    }

    func applyRawMode(_ mode: DisplayModeInfo) {
        guard let display = selectedDisplay else { return }

        if activeVirtualSession(for: display.displayID) != nil {
            VirtualHiDPIService.shared.stopVirtualHiDPI(for: display.displayID, restoreSnapshot: nil)
        }

        let tag = mode.isHiDPI ? "HiDPI" : "LoDPI"
        applyNativeMode(mode, on: display, reasonLabel: "\(mode.resolutionLabel) \(tag)")
    }

    private func applyNativeMode(_ mode: DisplayModeInfo, on display: DisplayInfo, reasonLabel: String) {
        do {
            let previousPending = pendingRevert
            if let previousPending, previousPending.displayID != display.displayID {
                revertPendingChange()
            }

            let snapshot = try DisplayManager.shared.applyMode(mode, to: display.displayID)
            autoAppliedDisplayIDs.insert(display.displayID)
            refreshDisplays(triggerAutoApply: false)

            let confirmSave: () -> Void = { [weak self] in
                self?.savePreferredMode(
                    for: display,
                    logicalWidth: mode.logicalWidth,
                    logicalHeight: mode.logicalHeight,
                    isHiDPI: mode.isHiDPI,
                    refreshRate: mode.refreshRate
                )
            }

            if config.enableSafetyRevertCountdown {
                let effectiveSnapshot: DisplayRevertSnapshot
                if let previousPending, previousPending.displayID == display.displayID {
                    effectiveSnapshot = previousPending.snapshot
                } else {
                    effectiveSnapshot = snapshot
                }
                startSafetyCountdown(
                    for: display,
                    snapshot: effectiveSnapshot,
                    seconds: max(5, config.safetyRevertSeconds),
                    onConfirm: confirmSave
                )
            } else {
                confirmSave()
                showBanner(.success, "已切换「\(display.name)」至 \(reasonLabel)")
            }
        } catch {
            showBanner(.error, "切换显示模式失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Native Override & Virtual HiDPI

    func installNativeOverride() {
        guard let display = selectedDisplay else { return }
        guard !isOperating else { return }
        isOperating = true
        defer { isOperating = false }

        let targetPresets = presets(for: display)
        do {
            let writtenPath = try OverridePlistService.installOverride(
                for: display,
                presets: targetPresets,
                maxBackingWidth: capabilities.maxBackingPixelWidth
            )
            refreshDisplays(triggerAutoApply: false)
            showBanner(.success, "已写入 \(writtenPath)，请重新插拔显示器线缆或重启电脑使新 HiDPI 档位生效。")
        } catch {
            showBanner(.error, error.localizedDescription)
        }
    }

    func removeNativeOverride() {
        guard let display = selectedDisplay else { return }
        guard !isOperating else { return }
        isOperating = true
        defer { isOperating = false }

        do {
            try OverridePlistService.removeOverride(for: display.key)
            refreshDisplays(triggerAutoApply: false)
            showBanner(.info, "已移除该型号的系统覆写配置，重新插拔显示器或重启后将恢复系统默认。")
        } catch {
            showBanner(.error, error.localizedDescription)
        }
    }

    func previewNativeOverridePlist() {
        guard let display = selectedDisplay else { return }
        let targetPresets = presets(for: display)
        let targetPath = OverridePlistService.overrideFilePath(for: display.key)
        let dict = OverridePlistService.buildOverrideDictionary(
            for: display.key,
            displayName: display.name,
            presets: targetPresets,
            maxBackingWidth: capabilities.maxBackingPixelWidth
        )
        do {
            let xmlData = try OverridePlistService.serializeOverrideXML(dictionary: dict)
            let xml = String(data: xmlData, encoding: .utf8) ?? ""
            plistPreviewPayload = PlistPreviewPayload(
                displayName: display.name,
                targetPath: targetPath,
                xmlContent: xml,
                installedXML: OverridePlistService.readInstalledOverrideXML(for: display.key)
            )
        } catch {
            showBanner(.error, "生成 Plist 预览失败：\(error.localizedDescription)")
        }
    }

    func toggleVirtualHiDPI(initialPreset: ProportionalPreset? = nil) {
        guard let display = selectedDisplay else { return }

        if activeVirtualSession(for: display.displayID) != nil {
            stopVirtualHiDPI(for: display.displayID)
            return
        }

        guard VirtualHiDPIService.isSupported else {
            showBanner(.error, RetinaScaleError.virtualDisplayUnsupported.localizedDescription)
            return
        }

        let allPresets = presets(for: display)
        let eligiblePresets = allPresets.filter {
            $0.backingWidth <= capabilities.maxBackingPixelWidth &&
            $0.backingHeight <= capabilities.maxBackingPixelHeight
        }

        guard let chosenPreset = initialPreset
            ?? eligiblePresets.first(where: { $0.uiScalePercent == 125 })
            ?? eligiblePresets.first else {
            showBanner(.warning, "未找到符合当前硬件渲染上限的等比例 HiDPI 预设。")
            return
        }

        do {
            if pendingRevert != nil {
                revertPendingChange()
            }
            let (session, snapshot) = try VirtualHiDPIService.shared.startVirtualHiDPI(
                for: display,
                initialPreset: chosenPreset,
                presets: eligiblePresets,
                maxBackingWidth: capabilities.maxBackingPixelWidth
            )
            refreshDisplays(triggerAutoApply: false)

            let confirmSave: () -> Void = { [weak self] in
                self?.savePreferredMode(
                    for: display,
                    logicalWidth: session.activePreset.logicalWidth,
                    logicalHeight: session.activePreset.logicalHeight,
                    isHiDPI: true,
                    refreshRate: nil
                )
            }
            startSafetyCountdown(
                for: display,
                snapshot: snapshot,
                seconds: 15,
                onConfirm: confirmSave
            )
            showBanner(.info, "已启用即时虚拟 HiDPI（\(session.activePreset.resolutionText)），请在 15 秒内确认画面正常。")
        } catch {
            showBanner(.error, "启动虚拟 HiDPI 失败：\(error.localizedDescription)")
        }
    }

    func stopVirtualHiDPI(for displayID: CGDirectDisplayID? = nil) {
        guard let targetID = displayID ?? selectedDisplay?.displayID else { return }

        if let pending = pendingRevert,
           pending.displayID == targetID,
           pending.snapshot.wasVirtualMirror {
            revertPendingChange()
            return
        }

        VirtualHiDPIService.shared.stopVirtualHiDPI(for: targetID, restoreSnapshot: nil)
        refreshDisplays(triggerAutoApply: false)
        showBanner(.info, "已停止虚拟 HiDPI 镜像并恢复物理显示器原生输出。")
    }

    func stopAllVirtualSessions() {
        if pendingRevert?.snapshot.wasVirtualMirror == true {
            invalidateSafetyTimer()
            pendingRevert = nil
            pendingConfirmationAction = nil
        }
        VirtualHiDPIService.shared.stopAllSessions()
        refreshDisplays(triggerAutoApply: false)
        showBanner(.info, "已停止全部虚拟 HiDPI 会话。")
    }

    // MARK: - Safety Revert Countdown

    private func startSafetyCountdown(
        for display: DisplayInfo,
        snapshot: DisplayRevertSnapshot,
        seconds: Int,
        onConfirm: @escaping () -> Void
    ) {
        invalidateSafetyTimer()
        pendingConfirmationAction = onConfirm
        pendingRevert = PendingRevertState(
            displayID: display.displayID,
            displayName: display.name,
            snapshot: snapshot,
            remainingSeconds: seconds,
            totalSeconds: seconds
        )

        revertTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tickSafetyCountdown()
            }
        }
    }

    private func tickSafetyCountdown() {
        guard var current = pendingRevert else {
            invalidateSafetyTimer()
            return
        }
        if current.remainingSeconds <= 1 {
            revertPendingChange()
            return
        }
        current.remainingSeconds -= 1
        pendingRevert = current
    }

    func confirmPendingChange() {
        invalidateSafetyTimer()
        let action = pendingConfirmationAction
        pendingConfirmationAction = nil
        pendingRevert = nil
        action?()
        showBanner(.success, "已确认并保留当前分辨率设置。")
    }

    func revertPendingChange() {
        invalidateSafetyTimer()
        guard let pending = pendingRevert else { return }
        pendingRevert = nil
        pendingConfirmationAction = nil

        if pending.snapshot.wasVirtualMirror || activeVirtualSession(for: pending.displayID) != nil {
            VirtualHiDPIService.shared.stopVirtualHiDPI(
                for: pending.displayID,
                restoreSnapshot: pending.snapshot
            )
        } else {
            do {
                try DisplayManager.shared.restoreSnapshot(pending.snapshot)
            } catch {
                showBanner(.error, "自动恢复原分辨率失败：\(error.localizedDescription)")
                refreshDisplays(triggerAutoApply: false)
                return
            }
        }

        refreshDisplays(triggerAutoApply: false)
        showBanner(.info, "已恢复「\(pending.displayName)」的原有显示模式。")
    }

    func invalidateSafetyTimer() {
        revertTimer?.invalidate()
        revertTimer = nil
    }

    // MARK: - Custom Presets & Settings Persistence

    func addCustomZoomPercent(_ percent: Int) {
        guard let display = selectedDisplay else { return }
        guard let preset = ScalingCalculator.presetForZoomPercent(
            percent,
            nativeWidth: display.nativePixelWidth,
            nativeHeight: display.nativePixelHeight,
            maxBackingWidth: capabilities.maxBackingPixelWidth,
            maxBackingHeight: capabilities.maxBackingPixelHeight
        ) else {
            showBanner(.warning, "缩放比例 \(percent)% 计算出的渲染分辨率超出本机硬件上限。")
            return
        }

        var profile = currentProfile(for: display)
        if !profile.customScalePercents.contains(percent) {
            profile.customScalePercents.append(percent)
            profile.customScalePercents.sort()
        }
        saveProfile(profile)
        showBanner(.success, "已添加自定义比例 \(percent)%（\(preset.resolutionText)）。")
    }

    func removeCustomPreset(_ preset: ProportionalPreset) {
        guard let display = selectedDisplay else { return }
        var profile = currentProfile(for: display)
        profile.customScalePercents.removeAll { pct in
            if pct == preset.uiScalePercent { return true }
            if let resolved = ScalingCalculator.presetForZoomPercent(
                pct,
                nativeWidth: display.nativePixelWidth,
                nativeHeight: display.nativePixelHeight,
                maxBackingWidth: capabilities.maxBackingPixelWidth,
                maxBackingHeight: capabilities.maxBackingPixelHeight
            ) {
                return resolved.logicalWidth == preset.logicalWidth && resolved.logicalHeight == preset.logicalHeight
            }
            return false
        }
        profile.customResolutions.removeAll {
            $0.width == preset.logicalWidth && $0.height == preset.logicalHeight
        }
        saveProfile(profile)
    }

    func removeCustomZoomPercent(_ percent: Int) {
        guard let display = selectedDisplay else { return }
        var profile = currentProfile(for: display)
        profile.customScalePercents.removeAll { $0 == percent }
        saveProfile(profile)
    }

    func addCustomResolution(width: Int, height: Int) -> Result<ProportionalPreset, RetinaScaleError> {
        guard let display = selectedDisplay else {
            return .failure(.invalidResolution("当前没有选中的显示器。"))
        }

        let result = ScalingCalculator.validateCustomResolution(
            logicalWidth: width,
            logicalHeight: height,
            nativeWidth: display.nativePixelWidth,
            nativeHeight: display.nativePixelHeight,
            maxBackingWidth: capabilities.maxBackingPixelWidth,
            maxBackingHeight: capabilities.maxBackingPixelHeight
        )

        if case .success(let preset) = result {
            var profile = currentProfile(for: display)
            let customRes = CustomLogicalResolution(width: preset.logicalWidth, height: preset.logicalHeight)
            if !profile.customResolutions.contains(customRes) {
                profile.customResolutions.append(customRes)
            }
            saveProfile(profile)
            showBanner(.success, "已添加自定义分辨率 \(preset.resolutionText)（\(preset.uiScalePercent)%）。")
        }
        return result
    }

    func removeCustomResolution(width: Int, height: Int) {
        guard let display = selectedDisplay else { return }
        var profile = currentProfile(for: display)
        profile.customResolutions.removeAll { $0.width == width && $0.height == height }
        saveProfile(profile)
    }

    func setShowBuiltinDisplay(_ show: Bool) {
        config.showBuiltinDisplay = show
        persistConfig()
        refreshDisplays(triggerAutoApply: false)
    }

    func setShowResolutionInMenuBar(_ show: Bool) {
        config.showResolutionInMenuBar = show
        persistConfig()
    }

    func setAutoApplyOnReconnect(_ enabled: Bool, for display: DisplayInfo) {
        updateConfigProtection({ $0.enabled = enabled }, for: display)
    }

    // MARK: - Keyboard Media Keys (Volume / Mute / Brightness) & OSD

    func refreshMediaKeyStatus() {
        defaultAudioOutput = AudioOutputHelper.defaultOutputDevice()
        let trusted = MediaKeyController.isAccessibilityGranted
        accessibilityGranted = trusted

        let wantsTap = config.enableVolumeKeysForDDC || config.enableBrightnessKeysForExternal
        if trusted && wantsTap {
            mediaKeyTapActive = MediaKeyController.shared.startIfAuthorized()
        } else {
            MediaKeyController.shared.stop()
            mediaKeyTapActive = false
        }
    }

    func requestAccessibilityForMediaKeys() {
        MediaKeyController.requestAccessibilityPermission()
        showBanner(.info, "请在「系统设置 → 隐私与安全性 → 辅助功能」中勾选 RetinaScale（若覆盖安装过新版，请先取消勾选再重新打开一次）。")
    }

    func setEnableVolumeKeysForDDC(_ enabled: Bool) {
        config.enableVolumeKeysForDDC = enabled
        persistConfig()
        refreshMediaKeyStatus()
    }

    func setEnableBrightnessKeysForExternal(_ enabled: Bool) {
        config.enableBrightnessKeysForExternal = enabled
        persistConfig()
        refreshMediaKeyStatus()
    }

    func setShowMediaKeyOSD(_ enabled: Bool) {
        config.showMediaKeyOSD = enabled
        persistConfig()
    }

    private func setupMediaKeyHandling() {
        MediaKeyController.shared.onMediaKeyEvent = { [weak self] action in
            self?.handleMediaKeyAction(action, execute: true) ?? false
        }
        MediaKeyController.shared.shouldConsumeMediaKey = { [weak self] action in
            self?.handleMediaKeyAction(action, execute: false) ?? false
        }
        refreshMediaKeyStatus()
    }

    private func handleMediaKeyAction(_ action: MediaKeyAction, execute: Bool) -> Bool {
        switch action {
        case .volumeUp, .volumeDown, .volumeMute:
            guard config.enableVolumeKeysForDDC else { return false }
            let audioInfo = AudioOutputHelper.defaultOutputDevice()
            defaultAudioOutput = audioInfo
            // Only intercept when current macOS audio output is HDMI/DP/locked (don't hijack AirPods or Mac speakers)
            if let audioInfo, !audioInfo.shouldRouteVolumeKeysToDDC {
                return false
            }

            let ddcVolumeDisplays = externalDisplays.filter { ddcStates[$0.displayID]?.supportsVolume == true }
            let candidates = ddcVolumeDisplays.map { (displayID: $0.displayID, name: $0.name) }
            let cursorID = displayIDUnderMouseCursor()

            guard let targetID = AudioOutputHelper.bestMatchingDDCDisplayID(
                audioDeviceName: audioInfo?.name ?? "",
                candidates: candidates,
                cursorDisplayID: cursorID,
                selectedDisplayID: selectedDisplayID
            ),
            let targetDisplay = ddcVolumeDisplays.first(where: { $0.displayID == targetID }) else {
                return false
            }

            guard execute else { return true }

            let currentDDC = ddcState(for: targetDisplay)
            let currentPct = currentDDC.volume?.percent ?? 50

            switch action {
            case .volumeUp(let fine):
                let step = fine ? 2 : 6
                let nextPct = min(100, currentPct + step)
                setDDCVolumePercent(nextPct, for: targetDisplay)
                if config.showMediaKeyOSD {
                    OSDHudController.shared.show(
                        kind: .volume(percent: nextPct, isMuted: false),
                        displayName: targetDisplay.name,
                        on: targetDisplay.displayID
                    )
                }
            case .volumeDown(let fine):
                let step = fine ? 2 : 6
                let nextPct = max(0, currentPct - step)
                setDDCVolumePercent(nextPct, for: targetDisplay)
                if config.showMediaKeyOSD {
                    OSDHudController.shared.show(
                        kind: .volume(percent: nextPct, isMuted: nextPct == 0),
                        displayName: targetDisplay.name,
                        on: targetDisplay.displayID
                    )
                }
            case .volumeMute:
                toggleDDCMute(for: targetDisplay)
                let updated = ddcState(for: targetDisplay)
                if config.showMediaKeyOSD {
                    OSDHudController.shared.show(
                        kind: .volume(percent: updated.volume?.percent ?? currentPct, isMuted: updated.isMuted),
                        displayName: targetDisplay.name,
                        on: targetDisplay.displayID
                    )
                }
            default:
                break
            }
            return true

        case .brightnessUp(let fine), .brightnessDown(let fine):
            guard config.enableBrightnessKeysForExternal else { return false }
            let cursorID = displayIDUnderMouseCursor()
            let targetDisplay: DisplayInfo?
            if let cursorID, let match = allDisplays.first(where: { $0.displayID == cursorID && !$0.isVirtual }) {
                // If cursor is on the built-in display, pass through to macOS native brightness keys.
                guard !match.isBuiltin else { return false }
                targetDisplay = match
            } else {
                // Headless / Mac mini fallback when cursor screen lookup misses
                targetDisplay = selectedDisplay.flatMap { $0.isBuiltin ? nil : $0 } ?? externalDisplays.first
            }

            guard let targetDisplay else { return false }
            // Native Apple external displays (Studio Display / XDR) already respond to macOS native brightness keys.
            if brightnessControlMode(for: targetDisplay) == .nativeApple {
                return false
            }

            guard execute else { return true }

            let step = fine ? 2 : 6
            let currentPct = effectiveBrightnessPercent(for: targetDisplay)
            let mode = brightnessControlMode(for: targetDisplay)
            let minPct = (mode == .softwareGamma) ? 15 : 0
            let nextPct: Int
            if case .brightnessUp = action {
                nextPct = min(100, currentPct + step)
            } else {
                nextPct = max(minPct, currentPct - step)
            }

            setBrightnessPercent(nextPct, for: targetDisplay)
            if config.showMediaKeyOSD {
                OSDHudController.shared.show(
                    kind: .brightness(percent: nextPct, badge: mode.badgeLabel),
                    displayName: targetDisplay.name,
                    on: targetDisplay.displayID
                )
            }
            return true
        }
    }

    private func displayIDUnderMouseCursor() -> CGDirectDisplayID? {
        let mouseLocation = NSEvent.mouseLocation
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        for screen in NSScreen.screens where NSMouseInRect(mouseLocation, screen.frame, false) {
            if let num = screen.deviceDescription[key] as? NSNumber {
                return num.uint32Value
            }
        }
        return nil
    }

    func toggleLaunchAtLogin() {
        let isPackagedApp = Bundle.main.bundleURL.pathExtension == "app"
        guard isPackagedApp else {
            showBanner(.warning, "当前以命令行二进制运行，请先执行 scripts/build_app.sh 打包成 RetinaScale.app 后再启用开机自启。")
            return
        }

        let service = SMAppService.mainApp
        do {
            if launchAtLoginEnabled {
                try service.unregister()
                launchAtLoginEnabled = false
                showBanner(.info, "已关闭开机自启。")
            } else {
                try service.register()
                launchAtLoginEnabled = true
                showBanner(.success, "已开启开机自启。")
            }
        } catch {
            launchAtLoginEnabled = Self.readLaunchAtLoginStatus()
            showBanner(.error, "设置开机自启失败：\(error.localizedDescription)")
        }
    }

    private static func readLaunchAtLoginStatus() -> Bool {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    private func savePreferredMode(
        for display: DisplayInfo,
        logicalWidth: Int,
        logicalHeight: Int,
        isHiDPI: Bool,
        refreshRate: Double?
    ) {
        var profile = currentProfile(for: display)
        profile.displayName = display.name
        profile.nativePixelWidth = display.nativePixelWidth
        profile.nativePixelHeight = display.nativePixelHeight
        profile.preferredLogicalWidth = logicalWidth
        profile.preferredLogicalHeight = logicalHeight
        profile.preferredHiDPI = isHiDPI
        if let refreshRate, refreshRate > 1 {
            profile.preferredRefreshRate = refreshRate
        }
        profile.updatedAt = Date()
        saveProfile(profile)
    }

    private func saveProfile(_ profile: MonitorProfile) {
        var updatedProfile = profile
        updatedProfile.updatedAt = Date()
        ProfileStore.shared.upsertProfile(updatedProfile, into: &config)
        persistConfig()
    }

    private func persistConfig() {
        do {
            try ProfileStore.shared.save(config)
        } catch {
            showBanner(.warning, "保存本地配置失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Diagnostics & Banner

    func buildDiagnosticReport() -> String {
        let virtualIDs = VirtualHiDPIService.shared.activeVirtualDisplayIDs
        var lines: [String] = []
        lines.append(DisplayManager.shared.diagnosticReport(capabilities: capabilities, virtualDisplayIDs: virtualIDs))
        lines.append("")
        lines.append("=== 虚拟屏接口诊断 ===")
        lines.append("CGVirtualDisplay 支持: \(VirtualHiDPIService.isSupported ? "可用" : "不可用")")
        for key in VirtualHiDPIService.runtimeDiagnostics.keys.sorted() {
            let ok = VirtualHiDPIService.runtimeDiagnostics[key] ?? false
            lines.append("  \(key): \(ok ? "OK" : "MISSING")")
        }
        lines.append("")
        lines.append("配置文件路径: \(ProfileStore.shared.configFileURL.path)")

        for display in externalDisplays {
            lines.append("")
            lines.append("=== \(display.name) 等比例 HiDPI 预设 ===")
            for preset in presets(for: display) {
                let nativeOK = ScalingCalculator.isPresetAvailableNatively(preset, in: display.allModes)
                let overLimit = preset.backingWidth > capabilities.maxBackingPixelWidth
                let tag = overLimit ? "超渲染上限" : (nativeOK ? "原生可用" : "需覆写/虚拟屏")
                lines.append("  \(preset.uiScalePercent)% · \(preset.resolutionText) (2x \(preset.backingText)) [\(preset.label)] -> \(tag)")
            }
        }
        return lines.joined(separator: "\n")
    }

    func showBanner(_ kind: StatusBanner.Kind, _ message: String) {
        statusBanner = StatusBanner(kind: kind, message: message)
    }

    func dismissBanner() {
        statusBanner = nil
    }
}
