import Foundation
import CoreGraphics

/// Unified brightness & image-adjustment engine:
/// - Native Apple displays (built-in Liquid Retina / Studio Display / Pro Display XDR): `DisplayServices` / `CoreDisplay`.
/// - Software dimming & contrast/gamma tuning (for non-DDC external displays or extra dimming): per-display CoreGraphics Gamma LUT.
public final class BrightnessControlService {
    public static let shared = BrightnessControlService()

    private typealias FnCanChangeBrightness = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias FnGetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias FnSetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias FnCoreDisplayGet = @convention(c) (CGDirectDisplayID) -> Double
    private typealias FnCoreDisplaySet = @convention(c) (CGDirectDisplayID, Double) -> Void

    private let dsHandle: UnsafeMutableRawPointer?
    private let cdHandle: UnsafeMutableRawPointer?
    private let fnCanChange: FnCanChangeBrightness?
    private let fnGetBrightness: FnGetBrightness?
    private let fnSetBrightness: FnSetBrightness?
    private let fnCoreGet: FnCoreDisplayGet?
    private let fnCoreSet: FnCoreDisplaySet?

    private let lock = NSLock()
    private var activeSoftwareAdjustments: [CGDirectDisplayID: SoftwareImageAdjustment] = [:]

    private init() {
        let ds = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        self.dsHandle = ds
        if let ds {
            self.fnCanChange = dlsym(ds, "DisplayServicesCanChangeBrightness")
                .map { unsafeBitCast($0, to: FnCanChangeBrightness.self) }
            self.fnGetBrightness = dlsym(ds, "DisplayServicesGetBrightness")
                .map { unsafeBitCast($0, to: FnGetBrightness.self) }
            self.fnSetBrightness = dlsym(ds, "DisplayServicesSetBrightness")
                .map { unsafeBitCast($0, to: FnSetBrightness.self) }
        } else {
            self.fnCanChange = nil
            self.fnGetBrightness = nil
            self.fnSetBrightness = nil
        }

        let cd = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY)
        self.cdHandle = cd
        if let cd {
            self.fnCoreGet = dlsym(cd, "CoreDisplay_Display_GetUserBrightness")
                .map { unsafeBitCast($0, to: FnCoreDisplayGet.self) }
            self.fnCoreSet = dlsym(cd, "CoreDisplay_Display_SetUserBrightness")
                .map { unsafeBitCast($0, to: FnCoreDisplaySet.self) }
        } else {
            self.fnCoreGet = nil
            self.fnCoreSet = nil
        }
    }

    // MARK: - Native Apple Display Brightness

    public func supportsNativeBrightness(for displayID: CGDirectDisplayID) -> Bool {
        if let fnCanChange {
            return fnCanChange(displayID)
        }
        return CGDisplayIsBuiltin(displayID) != 0 && fnCoreGet != nil && fnCoreSet != nil
    }

    public func nativeBrightness(for displayID: CGDirectDisplayID) -> Double? {
        guard supportsNativeBrightness(for: displayID) else { return nil }
        if let fnGetBrightness {
            var value: Float = 0
            if fnGetBrightness(displayID, &value) == 0 {
                return Double(max(0, min(1, value)))
            }
        }
        if let fnCoreGet {
            let value = fnCoreGet(displayID)
            if value >= 0 && value <= 1.0 {
                return value
            }
        }
        return nil
    }

    @discardableResult
    public func setNativeBrightness(_ value: Double, for displayID: CGDirectDisplayID) -> Bool {
        guard supportsNativeBrightness(for: displayID) else { return false }
        let clamped = max(0.0, min(1.0, value))
        if let fnSetBrightness, fnSetBrightness(displayID, Float(clamped)) == 0 {
            return true
        }
        if let fnCoreSet {
            fnCoreSet(displayID, clamped)
            return true
        }
        return false
    }

    // MARK: - Software Gamma LUT Dimming & Image Adjustment

    public static func computeGammaLUT(
        adjustment: SoftwareImageAdjustment,
        tableSize: Int = 256
    ) -> [CGGammaValue] {
        let count = max(2, tableSize)
        var table = [CGGammaValue](repeating: 0, count: count)
        let brightness = SoftwareImageAdjustment.clamp(adjustment.brightness, min: 0.15, max: 1.0)
        let contrast = SoftwareImageAdjustment.clamp(adjustment.contrast, min: 0.70, max: 1.30)
        let gamma = SoftwareImageAdjustment.clamp(adjustment.gamma, min: 0.70, max: 1.30)
        let invGamma = 1.0 / gamma

        for i in 0..<count {
            let x = Double(i) / Double(count - 1)
            let gammaCorrected = pow(x, invGamma)
            let contrasted = max(0.0, min(1.0, (gammaCorrected - 0.5) * contrast + 0.5))
            let finalVal = max(0.0, min(1.0, contrasted * brightness))
            table[i] = CGGammaValue(finalVal)
        }
        return table
    }

    public func currentSoftwareAdjustment(for displayID: CGDirectDisplayID) -> SoftwareImageAdjustment {
        lock.lock()
        defer { lock.unlock() }
        return activeSoftwareAdjustments[displayID] ?? SoftwareImageAdjustment()
    }

    @discardableResult
    public func applySoftwareAdjustment(_ adjustment: SoftwareImageAdjustment, to displayID: CGDirectDisplayID) -> Bool {
        guard CGDisplayIsOnline(displayID) != 0 else { return false }
        var table = Self.computeGammaLUT(adjustment: adjustment, tableSize: 256)
        let err = CGSetDisplayTransferByTable(displayID, UInt32(table.count), &table, &table, &table)
        if err == .success {
            lock.lock()
            if adjustment.isDefault {
                activeSoftwareAdjustments.removeValue(forKey: displayID)
            } else {
                activeSoftwareAdjustments[displayID] = adjustment
            }
            lock.unlock()
            return true
        }
        return false
    }

    public func resetSoftwareAdjustment(for displayID: CGDirectDisplayID) {
        let identity = SoftwareImageAdjustment()
        _ = applySoftwareAdjustment(identity, to: displayID)
    }

    /// Restores every display that received software LUT dimming back to linear identity (called on app quit).
    public func resetAllSoftwareAdjustments() {
        lock.lock()
        let ids = Array(activeSoftwareAdjustments.keys)
        activeSoftwareAdjustments.removeAll()
        lock.unlock()

        guard !ids.isEmpty else { return }
        var identity = Self.computeGammaLUT(adjustment: SoftwareImageAdjustment(), tableSize: 256)
        for id in ids where CGDisplayIsOnline(id) != 0 {
            _ = CGSetDisplayTransferByTable(id, UInt32(identity.count), &identity, &identity, &identity)
        }
    }
}
