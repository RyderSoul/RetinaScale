import Foundation
import CoreGraphics
import CGVirtualDisplayBridge

public final class VirtualHiDPIService {
    public static let shared = VirtualHiDPIService()

    private struct SessionEntry {
        let handle: RSVirtualDisplayHandle
        var info: VirtualHiDPISessionInfo
        let snapshot: DisplayRevertSnapshot
    }

    public static var isSupported: Bool {
        RSVirtualDisplayHandle.isSupported()
    }

    public static var runtimeDiagnostics: [String: Bool] {
        RSVirtualDisplayHandle.runtimeDiagnostics().mapValues { $0.boolValue }
    }

    private let lock = NSLock()
    private var sessions: [CGDirectDisplayID: SessionEntry] = [:]
    private var isObservingReconfig = false

    public var activeSessions: [CGDirectDisplayID: VirtualHiDPISessionInfo] {
        lock.lock()
        defer { lock.unlock() }
        return sessions.mapValues(\.info)
    }

    public var activeVirtualDisplayIDs: Set<CGDirectDisplayID> {
        lock.lock()
        defer { lock.unlock() }
        return Set(sessions.values.map { $0.info.virtualDisplayID })
    }

    private init() {
        registerReconfigurationObserver()
    }

    deinit {
        if isObservingReconfig {
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            CGDisplayRemoveReconfigurationCallback(Self.reconfigurationCallback, userInfo)
        }
    }

    public func startVirtualHiDPI(
        for display: DisplayInfo,
        initialPreset: ProportionalPreset,
        presets: [ProportionalPreset],
        maxBackingWidth: Int
    ) throws -> (session: VirtualHiDPISessionInfo, snapshot: DisplayRevertSnapshot) {
        guard Self.isSupported else {
            throw RetinaScaleError.virtualDisplayUnsupported
        }
        guard initialPreset.backingWidth <= maxBackingWidth else {
            throw RetinaScaleError.invalidResolution("目标虚拟 HiDPI 分辨率 \(initialPreset.resolutionText) 的 2x 缓冲超出显卡上限 \(maxBackingWidth)。")
        }

        lock.lock()
        let hasExistingSession = sessions[display.displayID] != nil
        lock.unlock()
        if hasExistingSession {
            stopVirtualHiDPI(for: display.displayID, restoreSnapshot: nil)
        }

        let snapshot = DisplayRevertSnapshot(
            physicalDisplayID: display.displayID,
            previousModeID: display.currentMode.ioDisplayModeID,
            previousOrigin: CGDisplayBounds(display.displayID).origin,
            wasVirtualMirror: true,
            reason: "启用虚拟 HiDPI（\(initialPreset.resolutionText)）"
        )

        var mergedPresets = presets.filter { $0.backingWidth <= maxBackingWidth && $0.logicalWidth > 0 && $0.logicalHeight > 0 }
        if !mergedPresets.contains(where: { $0.id == initialPreset.id }) {
            mergedPresets.insert(initialPreset, at: 0)
        }

        let maxPixelsWide = UInt32(min(maxBackingWidth, mergedPresets.map(\.backingWidth).max() ?? initialPreset.backingWidth))
        let maxPixelsHigh = UInt32(mergedPresets.map(\.backingHeight).max() ?? initialPreset.backingHeight)
        let targetRefreshRate = display.supportedRefreshRates.first
            ?? (display.currentMode.refreshRate > 1.0 ? display.currentMode.refreshRate : 60.0)

        let modeSpecs = buildModeSpecs(from: mergedPresets, targetRefreshRate: targetRefreshRate)
        let sizeMM = (display.physicalSizeMM.width > 10 && display.physicalSizeMM.height > 10)
            ? display.physicalSizeMM
            : CGSize(width: 597, height: 336)

        let physicalID = display.displayID
        let handle: RSVirtualDisplayHandle
        do {
            handle = try RSVirtualDisplayHandle(
                name: "\(display.name) HiDPI",
                vendorID: 0x5253,
                productID: display.key.productID == 0 ? 1 : display.key.productID,
                serialNumber: physicalID,
                maxPixelsWide: maxPixelsWide,
                maxPixelsHigh: maxPixelsHigh,
                sizeInMillimeters: sizeMM,
                hiDPI: true,
                modes: modeSpecs,
                terminationHandler: { [weak self] in
                    self?.handleVirtualDisplayTerminated(for: physicalID)
                }
            )
        } catch {
            throw RetinaScaleError.virtualDisplayCreationFailed(error.localizedDescription)
        }

        let virtualID = handle.displayID
        guard let virtualModes = waitForVirtualDisplayModes(virtualID: virtualID) else {
            handle.invalidate()
            throw RetinaScaleError.virtualDisplayCreationFailed("虚拟显示器（ID: \(virtualID)）未能按时上线或暴露可用模式。")
        }

        if let initialMode = ScalingCalculator.bestMatchingMode(
            logicalWidth: initialPreset.logicalWidth,
            logicalHeight: initialPreset.logicalHeight,
            preferHiDPI: true,
            preferredRefreshRate: targetRefreshRate,
            in: virtualModes
        ) {
            do {
                try DisplayManager.shared.applyModeByID(initialMode.ioDisplayModeID, to: virtualID)
            } catch {
                handle.invalidate()
                throw error
            }
        }

        do {
            try bindMirror(physicalID: physicalID, virtualID: virtualID, origin: snapshot.previousOrigin)
        } catch {
            handle.invalidate()
            throw error
        }

        let sessionInfo = VirtualHiDPISessionInfo(
            physicalDisplayID: physicalID,
            virtualDisplayID: virtualID,
            physicalDisplayKey: display.key,
            activePreset: initialPreset,
            availablePresets: mergedPresets,
            targetRefreshRate: targetRefreshRate
        )

        lock.lock()
        sessions[physicalID] = SessionEntry(handle: handle, info: sessionInfo, snapshot: snapshot)
        lock.unlock()

        return (sessionInfo, snapshot)
    }

    public func switchVirtualPreset(
        _ preset: ProportionalPreset,
        for physicalDisplayID: CGDirectDisplayID
    ) throws -> VirtualHiDPISessionInfo {
        lock.lock()
        guard var entry = sessions[physicalDisplayID] else {
            lock.unlock()
            throw RetinaScaleError.displayNotFound(physicalDisplayID)
        }
        lock.unlock()

        let virtualID = entry.info.virtualDisplayID
        var virtualModes = queryDisplayModes(for: virtualID)

        if ScalingCalculator.bestMatchingMode(
            logicalWidth: preset.logicalWidth,
            logicalHeight: preset.logicalHeight,
            preferHiDPI: true,
            preferredRefreshRate: entry.info.targetRefreshRate,
            in: virtualModes
        ) == nil {
            var updatedPresets = entry.info.availablePresets
            if !updatedPresets.contains(where: { $0.id == preset.id }) {
                updatedPresets.append(preset)
            }
            let modeSpecs = buildModeSpecs(from: updatedPresets, targetRefreshRate: entry.info.targetRefreshRate)
            try entry.handle.applyHiDPI(true, modes: modeSpecs)
            virtualModes = waitForVirtualDisplayModes(virtualID: virtualID) ?? queryDisplayModes(for: virtualID)
            entry.info = VirtualHiDPISessionInfo(
                physicalDisplayID: entry.info.physicalDisplayID,
                virtualDisplayID: entry.info.virtualDisplayID,
                physicalDisplayKey: entry.info.physicalDisplayKey,
                activePreset: entry.info.activePreset,
                availablePresets: updatedPresets,
                targetRefreshRate: entry.info.targetRefreshRate
            )
        }

        guard let targetMode = ScalingCalculator.bestMatchingMode(
            logicalWidth: preset.logicalWidth,
            logicalHeight: preset.logicalHeight,
            preferHiDPI: true,
            preferredRefreshRate: entry.info.targetRefreshRate,
            in: virtualModes
        ) else {
            throw RetinaScaleError.modeNotFound("虚拟屏未暴露模式 \(preset.resolutionText)")
        }

        try DisplayManager.shared.applyModeByID(targetMode.ioDisplayModeID, to: virtualID)

        let updatedInfo = VirtualHiDPISessionInfo(
            physicalDisplayID: entry.info.physicalDisplayID,
            virtualDisplayID: entry.info.virtualDisplayID,
            physicalDisplayKey: entry.info.physicalDisplayKey,
            activePreset: preset,
            availablePresets: entry.info.availablePresets,
            targetRefreshRate: entry.info.targetRefreshRate
        )

        lock.lock()
        if var latest = sessions[physicalDisplayID] {
            latest.info = updatedInfo
            sessions[physicalDisplayID] = latest
        }
        lock.unlock()

        return updatedInfo
    }

    public func stopVirtualHiDPI(
        for physicalDisplayID: CGDirectDisplayID,
        restoreSnapshot: DisplayRevertSnapshot? = nil
    ) {
        lock.lock()
        let entry = sessions.removeValue(forKey: physicalDisplayID)
        lock.unlock()

        if CGDisplayIsOnline(physicalDisplayID) != 0 {
            unmirror(physicalID: physicalDisplayID)
            if let snapshot = restoreSnapshot ?? entry?.snapshot {
                try? DisplayManager.shared.restoreSnapshot(snapshot)
            }
        }

        entry?.handle.invalidate()
    }

    public func stopAllSessions() {
        lock.lock()
        let keys = Array(sessions.keys)
        lock.unlock()

        for physicalID in keys {
            stopVirtualHiDPI(for: physicalID, restoreSnapshot: nil)
        }
    }

    // MARK: - Private

    private func registerReconfigurationObserver() {
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        if CGDisplayRegisterReconfigurationCallback(Self.reconfigurationCallback, userInfo) == .success {
            isObservingReconfig = true
        }
    }

    private static let reconfigurationCallback: CGDisplayReconfigurationCallBack = { displayID, flags, userInfo in
        guard let userInfo else { return }
        if flags.contains(.removeFlag) {
            let service = Unmanaged<VirtualHiDPIService>.fromOpaque(userInfo).takeUnretainedValue()
            service.handleDisplayRemoved(displayID)
        }
    }

    private func handleDisplayRemoved(_ displayID: CGDirectDisplayID) {
        lock.lock()
        let isTrackedPhysical = sessions[displayID] != nil
        let matchingPhysicalForVirtual = sessions.first(where: { $0.value.info.virtualDisplayID == displayID })?.key
        lock.unlock()

        if isTrackedPhysical {
            stopVirtualHiDPI(for: displayID, restoreSnapshot: nil)
        } else if let physicalID = matchingPhysicalForVirtual {
            stopVirtualHiDPI(for: physicalID, restoreSnapshot: nil)
        }
    }

    private func handleVirtualDisplayTerminated(for physicalID: CGDirectDisplayID) {
        lock.lock()
        let entry = sessions.removeValue(forKey: physicalID)
        lock.unlock()

        if let entry, CGDisplayIsOnline(physicalID) != 0 {
            unmirror(physicalID: physicalID)
            try? DisplayManager.shared.restoreSnapshot(entry.snapshot)
        }
    }

    private func buildModeSpecs(from presets: [ProportionalPreset], targetRefreshRate: Double) -> [RSVirtualDisplayModeSpec] {
        var specs: [RSVirtualDisplayModeSpec] = []
        let primaryHz = targetRefreshRate > 1.0 ? targetRefreshRate : 60.0

        for preset in presets {
            specs.append(
                RSVirtualDisplayModeSpec(
                    logicalWidth: UInt32(preset.logicalWidth),
                    logicalHeight: UInt32(preset.logicalHeight),
                    refreshRate: primaryHz
                )
            )
            if abs(primaryHz - 60.0) > 1.0 {
                specs.append(
                    RSVirtualDisplayModeSpec(
                        logicalWidth: UInt32(preset.logicalWidth),
                        logicalHeight: UInt32(preset.logicalHeight),
                        refreshRate: 60.0
                    )
                )
            }
        }
        return specs
    }

    private func waitForVirtualDisplayModes(virtualID: CGDirectDisplayID) -> [DisplayModeInfo]? {
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            if CGDisplayIsOnline(virtualID) != 0 {
                let modes = queryDisplayModes(for: virtualID)
                if !modes.isEmpty {
                    return modes
                }
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return nil
    }

    private func queryDisplayModes(for displayID: CGDirectDisplayID) -> [DisplayModeInfo] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        guard let cgModes = CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode] else {
            return []
        }
        return cgModes.map { mode in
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

    private func bindMirror(physicalID: CGDirectDisplayID, virtualID: CGDirectDisplayID, origin: CGPoint) throws {
        var config: CGDisplayConfigRef?
        let beginErr = CGBeginDisplayConfiguration(&config)
        guard beginErr == .success, let config else {
            throw RetinaScaleError.coreGraphicsFailed("CGBeginDisplayConfiguration", beginErr.rawValue)
        }

        let mirrorErr = CGConfigureDisplayMirrorOfDisplay(config, physicalID, virtualID)
        guard mirrorErr == .success else {
            CGCancelDisplayConfiguration(config)
            throw RetinaScaleError.coreGraphicsFailed("CGConfigureDisplayMirrorOfDisplay", mirrorErr.rawValue)
        }

        let originErr = CGConfigureDisplayOrigin(
            config,
            virtualID,
            Int32(origin.x.rounded()),
            Int32(origin.y.rounded())
        )
        guard originErr == .success else {
            CGCancelDisplayConfiguration(config)
            throw RetinaScaleError.coreGraphicsFailed("CGConfigureDisplayOrigin", originErr.rawValue)
        }

        let completeErr = CGCompleteDisplayConfiguration(config, .forSession)
        guard completeErr == .success else {
            throw RetinaScaleError.coreGraphicsFailed("CGCompleteDisplayConfiguration", completeErr.rawValue)
        }
    }

    private func unmirror(physicalID: CGDirectDisplayID) {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return }
        let err = CGConfigureDisplayMirrorOfDisplay(config, physicalID, kCGNullDirectDisplay)
        if err == .success {
            CGCompleteDisplayConfiguration(config, .forSession)
        } else {
            CGCancelDisplayConfiguration(config)
        }
    }
}
