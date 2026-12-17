import Foundation
import CoreGraphics
import QuartzCore
import ObjectiveC

/// Manages hardware display link color modes (RGB / YCbCr, bit depth, Full / Limited range, SDR / HDR10, VRR)
/// using QuartzCore `CADisplay` and CoreDisplay / SkyLight runtime hooks.
public final class ColorModeService {
    public static let shared = ColorModeService()

    private typealias FnBoolDisplay = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias FnSetHDR = @convention(c) (CGDirectDisplayID, Bool) -> Void
    private typealias ObjCSetObjectIMP = @convention(c) (AnyObject, Selector, AnyObject) -> Void

    private let coreDisplayHandle: UnsafeMutableRawPointer?
    private let fnSupportsHDR: FnBoolDisplay?
    private let fnIsHDREnabled: FnBoolDisplay?
    private let fnSetHDREnabled: FnSetHDR?

    private init() {
        let handle = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY)
        self.coreDisplayHandle = handle
        if let handle {
            self.fnSupportsHDR = dlsym(handle, "CoreDisplay_Display_SupportsHDRMode")
                .map { unsafeBitCast($0, to: FnBoolDisplay.self) }
            self.fnIsHDREnabled = dlsym(handle, "CoreDisplay_Display_IsHDRModeEnabled")
                .map { unsafeBitCast($0, to: FnBoolDisplay.self) }
            self.fnSetHDREnabled = dlsym(handle, "CoreDisplay_Display_SetHDRModeEnabled")
                .map { unsafeBitCast($0, to: FnSetHDR.self) }
        } else {
            self.fnSupportsHDR = nil
            self.fnIsHDREnabled = nil
            self.fnSetHDREnabled = nil
        }
    }

    public static var isSupported: Bool {
        NSClassFromString("CADisplay") != nil
    }

    /// Reads the live Color Mode snapshot (current format, all available link formats, HDR capability/state).
    public func snapshot(for displayID: CGDirectDisplayID) -> ColorModeSnapshot {
        let coreSupportsHDR = fnSupportsHDR?(displayID) ?? false
        let coreIsHDR = fnIsHDREnabled?(displayID) ?? false

        guard let caDisplay = findCADisplay(for: displayID) else {
            return ColorModeSnapshot(
                currentMode: nil,
                availableModes: [],
                supportsHDR: coreSupportsHDR,
                isHDREnabled: coreIsHDR,
                isSupported: false
            )
        }

        let currentObj = caDisplay.value(forKey: "currentMode") as AnyObject?
        let currentMode = currentObj.map(parseCADisplayMode)

        let rawAvail = caDisplay.value(forKey: "availableModes") as? [AnyObject] ?? []
        let availableModes = rawAvail.map(parseCADisplayMode).filter { $0.width > 0 && $0.height > 0 }

        let hasAnyHDRMode = availableModes.contains { $0.dynamicRange.isHDR }
        let supportsHDR = coreSupportsHDR || hasAnyHDRMode || (currentMode?.dynamicRange.isHDR ?? false)
        let isHDREnabled = coreIsHDR || (currentMode?.dynamicRange.isHDR ?? false)

        return ColorModeSnapshot(
            currentMode: currentMode,
            availableModes: availableModes,
            supportsHDR: supportsHDR,
            isHDREnabled: isHDREnabled,
            isSupported: !availableModes.isEmpty || currentMode != nil
        )
    }

    /// Switches the physical output color mode (encoding, bit depth, range, SDR/HDR, VRR) for a display.
    public func applyColorMode(_ target: DisplayColorMode, to displayID: CGDirectDisplayID) throws {
        guard CGDisplayIsOnline(displayID) != 0 else {
            throw RetinaScaleError.displayNotFound(displayID)
        }
        guard let caDisplay = findCADisplay(for: displayID) else {
            throw RetinaScaleError.colorModeUnsupported("未能获取该显示器的 CADisplay 实例。")
        }

        let rawAvail = caDisplay.value(forKey: "availableModes") as? [AnyObject] ?? []
        let parsedPairs: [(AnyObject, DisplayColorMode)] = rawAvail.map { ($0, parseCADisplayMode($0)) }

        guard let matchedObj = bestMatchingCADisplayMode(target: target, in: parsedPairs) else {
            throw RetinaScaleError.colorModeApplyFailed("未找到匹配的底层色彩模式：\(target.title)")
        }

        let setSel = NSSelectorFromString("setCurrentMode:")
        guard let cls = object_getClass(caDisplay),
              let method = class_getInstanceMethod(cls, setSel) else {
            throw RetinaScaleError.colorModeUnsupported("当前 macOS 版本的 CADisplay 未暴露 setCurrentMode: 接口。")
        }

        let imp = unsafeBitCast(method_getImplementation(method), to: ObjCSetObjectIMP.self)
        imp(caDisplay, setSel, matchedObj)

        // Synchronize CoreDisplay HDR state when toggling HDR/SDR and CoreDisplay exposes HDR support.
        if let fnSupportsHDR, fnSupportsHDR(displayID), let fnSetHDREnabled {
            fnSetHDREnabled(displayID, target.dynamicRange.isHDR)
        }

        // Verify brief settle and read back active mode.
        usleep(120_000)
        let after = snapshot(for: displayID)
        if let active = after.currentMode,
           active.encoding != target.encoding
            || active.bitDepth != target.bitDepth
            || active.range != target.range
            || active.dynamicRange.isHDR != target.dynamicRange.isHDR {
            // Try MonitorPanel HDR toggle as secondary fallback if only HDR differed.
            if active.dynamicRange.isHDR != target.dynamicRange.isHDR {
                if trySetMonitorPanelHDR(target.dynamicRange.isHDR, for: displayID) {
                    usleep(120_000)
                    let retrySnap = snapshot(for: displayID)
                    if retrySnap.currentMode?.dynamicRange.isHDR == target.dynamicRange.isHDR {
                        return
                    }
                }
            }
            throw RetinaScaleError.colorModeApplyFailed(
                "系统未接受该色彩模式（当前仍为 \(active.title)）。可能受接口带宽或当前 macOS WindowServer 限制。"
            )
        }
    }

    /// Toggles HDR on/off for the display while preserving current resolution, refresh rate, and RGB preference.
    public func setHDREnabled(
        _ enabled: Bool,
        for displayID: CGDirectDisplayID,
        nativeWidth: Int,
        nativeHeight: Int
    ) throws {
        guard CGDisplayIsOnline(displayID) != 0 else {
            throw RetinaScaleError.displayNotFound(displayID)
        }

        let snap = snapshot(for: displayID)
        guard snap.supportsHDR else {
            throw RetinaScaleError.colorModeUnsupported("该显示器未报告 HDR10 / PQ 模式支持。")
        }

        // First try CoreDisplay native HDR toggle if directly supported.
        if let fnSupportsHDR, fnSupportsHDR(displayID), let fnSetHDREnabled {
            fnSetHDREnabled(displayID, enabled)
            usleep(120_000)
            if snapshot(for: displayID).isHDREnabled == enabled {
                return
            }
        }

        let nativePool = snap.modesForNativeResolution(nativeWidth: nativeWidth, nativeHeight: nativeHeight)
        let matchingHDR = nativePool.filter { $0.dynamicRange.isHDR == enabled }
        guard !matchingHDR.isEmpty else {
            if trySetMonitorPanelHDR(enabled, for: displayID) {
                return
            }
            throw RetinaScaleError.colorModeApplyFailed(enabled ? "未找到当前分辨率下的 HDR 模式。" : "未找到当前分辨率下的 SDR 模式。")
        }

        let currentHz = snap.currentMode?.refreshRate ?? 60.0
        let currentVRR = snap.currentMode?.isVRR ?? false
        let best = matchingHDR.min { lhs, rhs in
            let scoreL = hdrMatchScore(lhs, targetHz: currentHz, preferVRR: currentVRR)
            let scoreR = hdrMatchScore(rhs, targetHz: currentHz, preferVRR: currentVRR)
            return scoreL < scoreR
        }!

        try applyColorMode(best, to: displayID)
    }

    /// Finds the best matching mode from a snapshot for a saved color mode ID or color signature.
    public func matchSavedColorMode(
        preferredID: String?,
        preferredSignature: String?,
        nativeWidth: Int,
        nativeHeight: Int,
        preferredRefreshRate: Double?,
        in snapshot: ColorModeSnapshot
    ) -> DisplayColorMode? {
        let modes = snapshot.modesForNativeResolution(nativeWidth: nativeWidth, nativeHeight: nativeHeight)
        if let preferredID, let exact = modes.first(where: { $0.id == preferredID }) {
            return exact
        }
        if let preferredSignature {
            let sigMatches = modes.filter { $0.colorSignature == preferredSignature }
            if !sigMatches.isEmpty {
                if let targetHz = preferredRefreshRate, targetHz > 1.0 {
                    return sigMatches.min { abs($0.refreshRate - targetHz) < abs($1.refreshRate - targetHz) }
                }
                return sigMatches.max { $0.refreshRate < $1.refreshRate }
            }
        }
        return nil
    }

    // MARK: - Private

    private func findCADisplay(for displayID: CGDirectDisplayID) -> AnyObject? {
        guard let cls: AnyClass = NSClassFromString("CADisplay") else { return nil }
        let displaysSel = NSSelectorFromString("displays")
        guard let displays = (cls as AnyObject).perform(displaysSel)?.takeUnretainedValue() as? [AnyObject] else {
            return nil
        }
        for display in displays {
            if let num = display.value(forKey: "displayId") as? NSNumber,
               num.uint32Value == displayID {
                return display
            }
        }
        return nil
    }

    private func parseCADisplayMode(_ modeObj: AnyObject) -> DisplayColorMode {
        let width = (modeObj.value(forKey: "width") as? NSNumber)?.intValue ?? 0
        let height = (modeObj.value(forKey: "height") as? NSNumber)?.intValue ?? 0
        let refreshRate = (modeObj.value(forKey: "refreshRate") as? NSNumber)?.doubleValue ?? 0.0
        let colorModeStr = modeObj.value(forKey: "colorMode") as? String
        let isYCbCr = (modeObj.value(forKey: "colorModeIsYCbCr") as? NSNumber)?.boolValue ?? false
        let hdrStr = modeObj.value(forKey: "hdrMode") as? String
        let gamut = modeObj.value(forKey: "colorGamut") as? String
        let bitDepth = (modeObj.value(forKey: "bitDepth") as? NSNumber)?.intValue ?? 0
        let isVRR = (modeObj.value(forKey: "isVRR") as? NSNumber)?.boolValue ?? false
        let isVirtual = (modeObj.value(forKey: "isVirtual") as? NSNumber)?.boolValue ?? false
        let description = "\(modeObj)"

        return DisplayColorMode.parse(
            width: width,
            height: height,
            refreshRate: refreshRate,
            colorModeString: colorModeStr,
            colorModeIsYCbCr: isYCbCr,
            hdrModeString: hdrStr,
            colorGamut: gamut,
            bitDepth: bitDepth,
            isVRR: isVRR,
            isVirtual: isVirtual,
            description: description
        )
    }

    private func bestMatchingCADisplayMode(
        target: DisplayColorMode,
        in pairs: [(AnyObject, DisplayColorMode)]
    ) -> AnyObject? {
        if let exact = pairs.first(where: { $0.1.id == target.id }) {
            return exact.0
        }
        return pairs.first(where: {
            $0.1.width == target.width
                && $0.1.height == target.height
                && abs($0.1.refreshRate - target.refreshRate) < 0.5
                && $0.1.colorSignature == target.colorSignature
        })?.0
    }

    private func hdrMatchScore(_ mode: DisplayColorMode, targetHz: Double, preferVRR: Bool) -> Double {
        var score = abs(mode.refreshRate - targetHz) * 10.0
        score += Double(mode.encoding.sortRank) * 100.0
        if mode.range != .full { score += 40.0 }
        if mode.bitDepth < 10 { score += 15.0 }
        if mode.isVRR != preferVRR { score += 5.0 }
        return score
    }

    private func trySetMonitorPanelHDR(_ enabled: Bool, for displayID: CGDirectDisplayID) -> Bool {
        guard let mpDisplay = MonitorPanelBridge.makeMPDisplay(for: displayID) else { return false }
        let sel = NSSelectorFromString("setPreferHDRModes:")
        guard let cls = object_getClass(mpDisplay),
              let method = class_getInstanceMethod(cls, sel) else {
            return false
        }
        typealias FnSetBool = @convention(c) (AnyObject, Selector, ObjCBool) -> Void
        let imp = unsafeBitCast(method_getImplementation(method), to: FnSetBool.self)
        imp(mpDisplay, sel, ObjCBool(enabled))
        return true
    }
}

/// Shared dynamic bridge for `/System/Library/PrivateFrameworks/MonitorPanel.framework`.
enum MonitorPanelBridge {
    private static let loaded: Bool = {
        dlopen("/System/Library/PrivateFrameworks/MonitorPanel.framework/MonitorPanel", RTLD_LAZY) != nil
    }()

    static func makeMPDisplay(for displayID: CGDirectDisplayID) -> AnyObject? {
        guard loaded, let cls: AnyClass = NSClassFromString("MPDisplay") else { return nil }
        let allocSel = NSSelectorFromString("alloc")
        guard let allocated = (cls as AnyObject).perform(allocSel)?.takeUnretainedValue() else {
            return nil
        }
        let initSel = NSSelectorFromString("initWithCGSDisplayID:")
        guard let method = class_getInstanceMethod(cls, initSel) else { return nil }
        typealias FnInit = @convention(c) (AnyObject, Selector, UInt32) -> AnyObject?
        let imp = unsafeBitCast(method_getImplementation(method), to: FnInit.self)
        return imp(allocated, initSel, displayID)
    }
}
