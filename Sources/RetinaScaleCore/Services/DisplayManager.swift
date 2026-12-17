import Foundation
import AppKit
import CoreGraphics

public final class DisplayManager {
    public static let shared = DisplayManager()

    private static let kDisplayModeNativeFlag: UInt32 = 0x02000000

    public var onDisplaysChanged: (() -> Void)?

    private let lock = NSLock()
    private var isMonitoring = false
    private var debounceWorkItem: DispatchWorkItem?

    private init() {}

    deinit {
        stopMonitoring()
    }

    public func startMonitoring() {
        lock.lock()
        defer { lock.unlock() }
        guard !isMonitoring else { return }

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        let result = CGDisplayRegisterReconfigurationCallback(Self.reconfigurationCallback, userInfo)
        if result == .success {
            isMonitoring = true
        }
    }

    public func stopMonitoring() {
        lock.lock()
        let wasMonitoring = isMonitoring
        isMonitoring = false
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        lock.unlock()

        if wasMonitoring {
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            CGDisplayRemoveReconfigurationCallback(Self.reconfigurationCallback, userInfo)
        }
    }

    public func listDisplays(virtualDisplayIDs: Set<CGDirectDisplayID> = []) -> [DisplayInfo] {
        var displayCount: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return []
        }

        var ids = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        var actualCount: UInt32 = 0
        guard CGGetOnlineDisplayList(displayCount, &ids, &actualCount) == .success else {
            return []
        }

        let localizedNames = localizedScreenNamesByDisplayID()
        var results: [DisplayInfo] = []
        results.reserveCapacity(Int(actualCount))

        for index in 0..<Int(actualCount) {
            let id = ids[index]
            if let info = buildDisplayInfo(
                for: id,
                virtualDisplayIDs: virtualDisplayIDs,
                localizedNames: localizedNames
            ) {
                results.append(info)
            }
        }

        return results.sorted { lhs, rhs in
            if lhs.isMain != rhs.isMain { return lhs.isMain }
            if lhs.isBuiltin != rhs.isBuiltin { return !lhs.isBuiltin }
            return lhs.displayID < rhs.displayID
        }
    }

    public func displayInfo(
        for displayID: CGDirectDisplayID,
        virtualDisplayIDs: Set<CGDirectDisplayID> = []
    ) -> DisplayInfo? {
        guard CGDisplayIsOnline(displayID) != 0 else { return nil }
        let localizedNames = localizedScreenNamesByDisplayID()
        return buildDisplayInfo(
            for: displayID,
            virtualDisplayIDs: virtualDisplayIDs,
            localizedNames: localizedNames
        )
    }

    public func applyMode(_ mode: DisplayModeInfo, to displayID: CGDirectDisplayID) throws -> DisplayRevertSnapshot {
        guard CGDisplayIsOnline(displayID) != 0 else {
            throw RetinaScaleError.displayNotFound(displayID)
        }

        let previousModeID = CGDisplayCopyDisplayMode(displayID)?.ioDisplayModeID ?? 0
        let previousOrigin = CGDisplayBounds(displayID).origin
        let wasMirrored = CGDisplayMirrorsDisplay(displayID) != kCGNullDirectDisplay

        try applyModeByID(mode.ioDisplayModeID, to: displayID)

        return DisplayRevertSnapshot(
            physicalDisplayID: displayID,
            previousModeID: previousModeID,
            previousOrigin: previousOrigin,
            wasVirtualMirror: wasMirrored,
            reason: "切换到 \(mode.resolutionLabel) (\(mode.refreshRateLabel))"
        )
    }

    public func applyModeByID(_ modeID: Int32, to displayID: CGDirectDisplayID) throws {
        guard CGDisplayIsOnline(displayID) != 0 else {
            throw RetinaScaleError.displayNotFound(displayID)
        }

        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        guard let cgModes = CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode] else {
            throw RetinaScaleError.modeNotFound("无法枚举显示器 \(displayID) 的显示模式列表")
        }

        guard let targetMode = cgModes.first(where: { $0.ioDisplayModeID == modeID }) else {
            throw RetinaScaleError.modeNotFound("modeID=\(modeID)")
        }

        var config: CGDisplayConfigRef?
        let beginErr = CGBeginDisplayConfiguration(&config)
        guard beginErr == .success, let config else {
            throw RetinaScaleError.coreGraphicsFailed("CGBeginDisplayConfiguration", beginErr.rawValue)
        }

        let modeErr = CGConfigureDisplayWithDisplayMode(config, displayID, targetMode, nil)
        guard modeErr == .success else {
            CGCancelDisplayConfiguration(config)
            throw RetinaScaleError.coreGraphicsFailed("CGConfigureDisplayWithDisplayMode", modeErr.rawValue)
        }

        let completeErr = CGCompleteDisplayConfiguration(config, .permanently)
        guard completeErr == .success else {
            throw RetinaScaleError.coreGraphicsFailed("CGCompleteDisplayConfiguration", completeErr.rawValue)
        }
    }

    public func restoreSnapshot(_ snapshot: DisplayRevertSnapshot) throws {
        let displayID = snapshot.physicalDisplayID
        guard CGDisplayIsOnline(displayID) != 0 else {
            throw RetinaScaleError.displayNotFound(displayID)
        }

        if snapshot.previousModeID != 0 {
            try applyModeByID(snapshot.previousModeID, to: displayID)
        }
        try setOrigin(snapshot.previousOrigin, for: displayID)
    }

    public func setOrigin(_ origin: CGPoint, for displayID: CGDirectDisplayID) throws {
        guard CGDisplayIsOnline(displayID) != 0 else {
            throw RetinaScaleError.displayNotFound(displayID)
        }

        var config: CGDisplayConfigRef?
        let beginErr = CGBeginDisplayConfiguration(&config)
        guard beginErr == .success, let config else {
            throw RetinaScaleError.coreGraphicsFailed("CGBeginDisplayConfiguration", beginErr.rawValue)
        }

        let originErr = CGConfigureDisplayOrigin(
            config,
            displayID,
            Int32(origin.x.rounded()),
            Int32(origin.y.rounded())
        )
        guard originErr == .success else {
            CGCancelDisplayConfiguration(config)
            throw RetinaScaleError.coreGraphicsFailed("CGConfigureDisplayOrigin", originErr.rawValue)
        }

        let completeErr = CGCompleteDisplayConfiguration(config, .permanently)
        guard completeErr == .success else {
            throw RetinaScaleError.coreGraphicsFailed("CGCompleteDisplayConfiguration", completeErr.rawValue)
        }
    }

    public func diagnosticReport(
        capabilities: HardwareGraphicsCapabilities,
        virtualDisplayIDs: Set<CGDirectDisplayID> = []
    ) -> String {
        let displays = listDisplays(virtualDisplayIDs: virtualDisplayIDs)
        var lines: [String] = []
        lines.append("=== RetinaScale 诊断报告 ===")
        lines.append("主机架构: \(capabilities.architecture) (\(capabilities.isAppleSilicon ? "Apple Silicon" : "Intel"))")
        lines.append("芯片型号: \(capabilities.chipBrand)")
        lines.append("机器标识: \(capabilities.modelIdentifier)")
        lines.append("macOS 版本: \(capabilities.macOSVersion)")
        lines.append("显卡 2x 管线上限: \(capabilities.maxBackingPixelWidth)×\(capabilities.maxBackingPixelHeight) (最高 HiDPI 逻辑宽 \(capabilities.maxHiDPILogicalWidth))")
        lines.append("在线显示器数量: \(displays.count)")
        lines.append("")

        for d in displays {
            lines.append("--- Display #\(d.displayID): \(d.name) ---")
            lines.append("Key: \(d.key.modelKey) (Vendor 0x\(d.key.vendorHex), Product 0x\(d.key.productHex), Serial \(d.key.serialNumber), Unit \(d.unitNumber))")
            lines.append("属性: Builtin=\(d.isBuiltin), Main=\(d.isMain), Virtual=\(d.isVirtual), Mirrored=\(d.isMirrored)")
            lines.append("物理面板: \(d.nativePixelWidth)×\(d.nativePixelHeight) (\(d.aspectRatioLabel), \(d.resolutionClassLabel))")
            lines.append("当前模式: \(d.currentMode.resolutionLabel) (Backing \(d.currentMode.backingLabel), \(d.currentMode.refreshRateLabel), HiDPI=\(d.currentMode.isHiDPI))")
            lines.append("模式总数: \(d.allModes.count) (可用 HiDPI: \(d.usableHiDPIModes.count), 可用 LoDPI: \(d.usableLoDPIModes.count))")
            lines.append("刷新率支持: \(d.supportedRefreshRates.map { String(format: "%.1fHz", $0) }.joined(separator: ", "))")
            let rotation = DisplayRotationService.shared.currentRotation(for: d.displayID)
            lines.append("屏幕旋转: \(rotation.displayName)")

            let colorSnap = ColorModeService.shared.snapshot(for: d.displayID)
            if let cm = colorSnap.currentMode {
                lines.append("当前色彩模式: \(cm.title) [\(cm.subtitle)] (HDR支持=\(colorSnap.supportsHDR), HDR开启=\(colorSnap.isHDREnabled))")
            } else {
                lines.append("当前色彩模式: 不可用 (HDR支持=\(colorSnap.supportsHDR), HDR开启=\(colorSnap.isHDREnabled))")
            }
            let nativeColorModes = colorSnap.modesForNativeResolution(nativeWidth: d.nativePixelWidth, nativeHeight: d.nativePixelHeight)
            if !nativeColorModes.isEmpty {
                lines.append("可用色彩模式 (\(nativeColorModes.count)): " + nativeColorModes.map { "\($0.title) @\($0.refreshRateLabel)" }.joined(separator: " | "))
            }

            let profileState = ColorProfileService.shared.profileState(for: d.displayID)
            if profileState.usesReferenceModes {
                lines.append("颜色模式(参考模式): \(profileState.activeProfileName) (共 \(profileState.referencePresets.count) 项)")
            } else {
                lines.append("颜色描述文件: \(profileState.activeProfileName) (共 \(profileState.availableProfiles.count) 项, 出厂=\(profileState.factoryProfileName ?? "-"))")
            }

            if BrightnessControlService.shared.supportsNativeBrightness(for: d.displayID) {
                let b = BrightnessControlService.shared.nativeBrightness(for: d.displayID) ?? 1.0
                lines.append("亮度控制: 原生 Apple (\(Int((b * 100).rounded()))%)")
            } else if !d.isVirtual {
                let ddc = DDCControlService.shared.probeDisplay(d)
                let busDesc = ddc.busIdentifier ?? "-"
                if ddc.supportsAnyHardwareControl {
                    let bStr = ddc.brightness.map { "\($0.percent)%(\($0.current)/\($0.max))" } ?? "不支持"
                    let cStr = ddc.contrast.map { "\($0.percent)%(\($0.current)/\($0.max))" } ?? "不支持"
                    let vStr = ddc.volume.map { "\($0.percent)%(\($0.current)/\($0.max))" } ?? "不支持"
                    let mStr = ddc.supportsMute ? (ddc.isMuted ? "静音" : "未静音") : "不支持"
                    let iStr = ddc.currentInputSource.map { DDCInputSource.label(for: $0) } ?? "不支持"
                    lines.append("DDC/CI [总线 \(busDesc)]: 亮度=\(bStr), 对比度=\(cStr), 音量=\(vStr), 静音=\(mStr), 输入源=\(iStr)")
                } else {
                    lines.append("DDC/CI [总线 \(busDesc)]: 不支持 (\(ddc.lastError ?? "无响应")) -> 自动使用软件调光")
                }
            }

            lines.append("覆写状态: \(d.overrideStatus)")
            if let manu = d.edid.manufacturerCode {
                lines.append("EDID 厂商: \(manu), 产品名: \(d.edid.edidProductName ?? "-"), 描述符: \(d.edid.panelDescriptorStrings)")
            }
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Private

    private static let reconfigurationCallback: CGDisplayReconfigurationCallBack = { _, flags, userInfo in
        guard let userInfo else { return }
        if flags.contains(.beginConfigurationFlag) {
            return
        }
        let manager = Unmanaged<DisplayManager>.fromOpaque(userInfo).takeUnretainedValue()
        manager.scheduleDisplaysChangedNotification()
    }

    private func scheduleDisplaysChangedNotification() {
        lock.lock()
        guard isMonitoring else {
            lock.unlock()
            return
        }
        debounceWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.onDisplaysChanged?()
        }
        debounceWorkItem = workItem
        lock.unlock()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: workItem)
    }

    private func buildDisplayInfo(
        for id: CGDirectDisplayID,
        virtualDisplayIDs: Set<CGDirectDisplayID>,
        localizedNames: [CGDirectDisplayID: String]
    ) -> DisplayInfo? {
        let vendorID = CGDisplayVendorNumber(id)
        let productID = CGDisplayModelNumber(id)
        let serialNumber = CGDisplaySerialNumber(id)
        let unitNumber = CGDisplayUnitNumber(id)
        let key = DisplayKey(vendorID: vendorID, productID: productID, serialNumber: serialNumber)

        let isBuiltin = CGDisplayIsBuiltin(id) != 0
        let isMain = CGDisplayIsMain(id) != 0
        let isVirtual = virtualDisplayIDs.contains(id)
        let mirrorPrimary = CGDisplayMirrorsDisplay(id)
        let isMirrored = mirrorPrimary != kCGNullDirectDisplay
        let mirrorPrimaryID: CGDirectDisplayID? = isMirrored ? mirrorPrimary : nil
        let physicalSizeMM = CGDisplayScreenSize(id)

        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let rawModes = (CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode]) ?? []
        let allModes = rawModes.map(Self.convertMode)

        let currentMode: DisplayModeInfo
        if let cgCurrent = CGDisplayCopyDisplayMode(id) {
            currentMode = Self.convertMode(cgCurrent)
        } else if let first = allModes.first {
            currentMode = first
        } else {
            let w = CGDisplayPixelsWide(id)
            let h = CGDisplayPixelsHigh(id)
            currentMode = DisplayModeInfo(
                ioDisplayModeID: 0,
                logicalWidth: w,
                logicalHeight: h,
                pixelWidth: w,
                pixelHeight: h,
                refreshRate: 60.0,
                isUsableForDesktopGUI: true,
                ioFlags: 0
            )
        }

        let edid = isVirtual
            ? EDIDMetadata()
            : EDIDParser.readDisplayMetadata(vendorID: vendorID, productID: productID, serialNumber: serialNumber)

        let caSnapshot = isVirtual ? nil : ColorModeService.shared.snapshot(for: id)
        let (nativeWidth, nativeHeight) = Self.resolveNativeDimensions(
            displayID: id,
            edid: edid,
            allModes: allModes,
            currentMode: currentMode,
            colorModeSnapshot: caSnapshot
        )

        let name = EDIDParser.bestDisplayName(
            localizedName: localizedNames[id],
            edid: edid,
            key: key,
            isBuiltin: isBuiltin
        )

        let overrideStatus: NativeOverrideStatus = isVirtual
            ? .notInstalled
            : OverridePlistService.inspectStatus(
                for: key,
                nativeWidth: nativeWidth,
                nativeHeight: nativeHeight,
                currentModes: allModes
            )

        return DisplayInfo(
            displayID: id,
            key: key,
            unitNumber: unitNumber,
            name: name,
            isBuiltin: isBuiltin,
            isMain: isMain,
            isVirtual: isVirtual,
            isMirrored: isMirrored,
            mirrorPrimaryID: mirrorPrimaryID,
            physicalSizeMM: physicalSizeMM,
            nativePixelWidth: nativeWidth,
            nativePixelHeight: nativeHeight,
            currentMode: currentMode,
            allModes: allModes,
            edid: edid,
            overrideStatus: overrideStatus
        )
    }

    public static func resolveNativeDimensions(
        displayID: CGDirectDisplayID,
        edid: EDIDMetadata,
        allModes: [DisplayModeInfo],
        currentMode: DisplayModeInfo,
        colorModeSnapshot: ColorModeSnapshot? = nil
    ) -> (Int, Int) {
        // Collect trustworthy physical panel dimension candidates (all immune to Override Plist virtual modes):
        // 1. Modes tagged with macOS kDisplayModeNativeFlag (0x02000000) — macOS has already parsed CTA-861/DisplayID.
        // 2. Non-virtual physical link timings from QuartzCore CADisplay.
        // 3. Parsed EDID / IOKit DisplayAttributes / non-virtual TimingElements.
        var trustedCandidates: [(Int, Int)] = []

        if let nativeLo = allModes
            .filter({ ($0.ioFlags & Self.kDisplayModeNativeFlag) != 0 && !$0.isHiDPI && $0.pixelWidth > 0 && $0.pixelHeight > 0 })
            .max(by: { ($0.pixelWidth * $0.pixelHeight) < ($1.pixelWidth * $1.pixelHeight) }) {
            trustedCandidates.append((nativeLo.pixelWidth, nativeLo.pixelHeight))
        }

        if let nativeAny = allModes
            .filter({ ($0.ioFlags & Self.kDisplayModeNativeFlag) != 0 && $0.pixelWidth > 0 && $0.pixelHeight > 0 })
            .max(by: { ($0.pixelWidth * $0.pixelHeight) < ($1.pixelWidth * $1.pixelHeight) }) {
            trustedCandidates.append((nativeAny.pixelWidth, nativeAny.pixelHeight))
        }

        if let caSnap = colorModeSnapshot {
            let physicalModes = caSnap.availableModes.filter { !$0.isVirtual && $0.width > 0 && $0.height > 0 }
            if let maxCA = physicalModes.max(by: { ($0.width * $0.height) < ($1.width * $1.height) }) {
                trustedCandidates.append((maxCA.width, maxCA.height))
            }
            if let curCA = caSnap.currentMode, !curCA.isVirtual, curCA.width > 0, curCA.height > 0 {
                trustedCandidates.append((curCA.width, curCA.height))
            }
        }

        if let nw = edid.nativePixelWidth, let nh = edid.nativePixelHeight, nw > 0, nh > 0 {
            trustedCandidates.append((nw, nh))
        }

        if let bestTrusted = trustedCandidates.max(by: { ($0.0 * $0.1) < ($1.0 * $1.1) }) {
            return bestTrusted
        }

        let maxLoDPI = allModes
            .filter { !$0.isHiDPI && $0.pixelWidth > 0 && $0.pixelHeight > 0 }
            .max { ($0.pixelWidth * $0.pixelHeight) < ($1.pixelWidth * $1.pixelHeight) }
        if let mode = maxLoDPI {
            return (mode.pixelWidth, mode.pixelHeight)
        }

        if currentMode.pixelWidth > 0, currentMode.pixelHeight > 0 {
            return (currentMode.pixelWidth, currentMode.pixelHeight)
        }

        return (max(1, CGDisplayPixelsWide(displayID)), max(1, CGDisplayPixelsHigh(displayID)))
    }

    private func localizedScreenNamesByDisplayID() -> [CGDirectDisplayID: String] {
        var map: [CGDirectDisplayID: String] = [:]
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        for screen in NSScreen.screens {
            if let num = screen.deviceDescription[key] as? NSNumber {
                map[num.uint32Value] = screen.localizedName
            }
        }
        return map
    }

    private static func convertMode(_ mode: CGDisplayMode) -> DisplayModeInfo {
        DisplayModeInfo(
            ioDisplayModeID: mode.ioDisplayModeID,
            logicalWidth: mode.width,
            logicalHeight: mode.height,
            pixelWidth: mode.pixelWidth,
            pixelHeight: mode.pixelHeight,
            refreshRate: mode.refreshRate,
            isUsableForDesktopGUI: mode.isUsableForDesktopGUI(),
            ioFlags: mode.ioFlags
        )
    }
}
