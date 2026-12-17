import Foundation
import CoreGraphics
import ObjectiveC

/// Manages display rotation (0° / 90° / 180° / 270°) via MonitorPanel `MPDisplay` with CoreGraphics fallback for reads.
public final class DisplayRotationService {
    public static let shared = DisplayRotationService()

    private init() {}

    public func currentRotation(for displayID: CGDirectDisplayID) -> DisplayRotation {
        if let mpDisplay = MonitorPanelBridge.makeMPDisplay(for: displayID) {
            let sel = NSSelectorFromString("orientation")
            if let cls = object_getClass(mpDisplay),
               let method = class_getInstanceMethod(cls, sel) {
                typealias FnGetInt = @convention(c) (AnyObject, Selector) -> Int32
                let imp = unsafeBitCast(method_getImplementation(method), to: FnGetInt.self)
                let deg = Int(imp(mpDisplay, sel))
                if let rot = DisplayRotation(rawValue: ((deg % 360) + 360) % 360) {
                    return rot
                }
            }
        }

        let cgDeg = Int(CGDisplayRotation(displayID).rounded())
        let normalized = ((cgDeg % 360) + 360) % 360
        return DisplayRotation(rawValue: normalized) ?? .standard
    }

    public func canRotate(displayID: CGDirectDisplayID) -> Bool {
        guard let mpDisplay = MonitorPanelBridge.makeMPDisplay(for: displayID) else {
            return false
        }
        return (mpDisplay.value(forKey: "canChangeOrientation") as? NSNumber)?.boolValue ?? false
    }

    public func setRotation(_ rotation: DisplayRotation, for displayID: CGDirectDisplayID) throws {
        guard CGDisplayIsOnline(displayID) != 0 else {
            throw RetinaScaleError.displayNotFound(displayID)
        }
        guard let mpDisplay = MonitorPanelBridge.makeMPDisplay(for: displayID) else {
            throw RetinaScaleError.rotationFailed("当前系统未暴露 MonitorPanel 旋转接口。")
        }

        let sel = NSSelectorFromString("setOrientation:")
        guard let cls = object_getClass(mpDisplay),
              let method = class_getInstanceMethod(cls, sel) else {
            throw RetinaScaleError.rotationFailed("MPDisplay 未暴露 setOrientation: 接口。")
        }

        typealias FnSetInt = @convention(c) (AnyObject, Selector, Int32) -> Void
        let imp = unsafeBitCast(method_getImplementation(method), to: FnSetInt.self)
        imp(mpDisplay, sel, Int32(rotation.rawValue))
    }
}
