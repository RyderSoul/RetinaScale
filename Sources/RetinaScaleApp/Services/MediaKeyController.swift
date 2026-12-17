import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

enum MediaKeyAction: Equatable {
    case volumeUp(fine: Bool)
    case volumeDown(fine: Bool)
    case volumeMute
    case brightnessUp(fine: Bool)
    case brightnessDown(fine: Bool)
}

/// Global macOS media key interceptor (`CGEventTap` on `NX_SYSDEFINED` auxiliary control events).
/// Routes keyboard Volume Up / Volume Down / Mute & Brightness keys to external monitors when appropriate,
/// while passing through events untouched for native Apple speakers, AirPods, or built-in displays.
@MainActor
final class MediaKeyController {
    static let shared = MediaKeyController()

    private static let nxSysDefinedEventType = CGEventType(rawValue: 14)!
    private static let nxSubtypeAuxControlButtons: Int16 = 8
    private static let nxKeyTypeSoundUp: Int32 = 0
    private static let nxKeyTypeSoundDown: Int32 = 1
    private static let nxKeyTypeBrightnessUp: Int32 = 2
    private static let nxKeyTypeBrightnessDown: Int32 = 3
    private static let nxKeyTypeMute: Int32 = 7

    /// Called on the main thread when a media key is pressed. Return `true` to consume (swallow) the key event.
    var onMediaKeyEvent: ((MediaKeyAction) -> Bool)?
    /// Called to check whether a key-up event for a given media key should also be swallowed (no action fired).
    var shouldConsumeMediaKey: ((MediaKeyAction) -> Bool)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private(set) var isRunning: Bool = false

    private init() {}

    static var isAccessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    /// Prompts macOS Accessibility permission dialog and opens System Settings → Privacy & Security → Accessibility.
    static func requestAccessibilityPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)

        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @discardableResult
    func startIfAuthorized() -> Bool {
        if isRunning {
            return true
        }
        guard Self.isAccessibilityGranted else {
            return false
        }

        let mask: CGEventMask = (1 << 14) // NX_SYSDEFINED
        let userInfo = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: Self.eventTapCallback,
            userInfo: userInfo
        ) else {
            isRunning = false
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        self.isRunning = true
        return true
    }

    func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        isRunning = false
    }

    // MARK: - CGEventTap Callback

    private static let eventTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else {
            return Unmanaged.passUnretained(event)
        }
        let controller = Unmanaged<MediaKeyController>.fromOpaque(userInfo).takeUnretainedValue()

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            MainActor.assumeIsolated {
                if let tap = controller.eventTap {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
            }
            return Unmanaged.passUnretained(event)
        }

        guard type.rawValue == 14 else {
            return Unmanaged.passUnretained(event)
        }

        let consumed = MainActor.assumeIsolated {
            controller.handleSystemDefinedEvent(event)
        }
        return consumed ? nil : Unmanaged.passUnretained(event)
    }

    private func handleSystemDefinedEvent(_ cgEvent: CGEvent) -> Bool {
        guard let nsEvent = NSEvent(cgEvent: cgEvent),
              nsEvent.subtype.rawValue == Self.nxSubtypeAuxControlButtons else {
            return false
        }

        let data1 = nsEvent.data1
        let keyCode = Int32((data1 & 0xFFFF_0000) >> 16)
        let keyFlags = data1 & 0x0000_FFFF
        let keyState = (keyFlags & 0xFF00) >> 8
        let isKeyDown = (keyState == 0x0A)
        let isKeyUp = (keyState == 0x0B)
        guard isKeyDown || isKeyUp else { return false }

        let fineStep = cgEvent.flags.contains(.maskAlternate) && cgEvent.flags.contains(.maskShift)

        let action: MediaKeyAction
        switch keyCode {
        case Self.nxKeyTypeSoundUp:
            action = .volumeUp(fine: fineStep)
        case Self.nxKeyTypeSoundDown:
            action = .volumeDown(fine: fineStep)
        case Self.nxKeyTypeMute:
            action = .volumeMute
        case Self.nxKeyTypeBrightnessUp:
            action = .brightnessUp(fine: fineStep)
        case Self.nxKeyTypeBrightnessDown:
            action = .brightnessDown(fine: fineStep)
        default:
            return false
        }

        if isKeyDown {
            return onMediaKeyEvent?(action) ?? false
        } else {
            // Swallow matching key-up without firing a duplicate action so macOS doesn't display the forbidden HUD.
            return shouldConsumeMediaKey?(action) ?? false
        }
    }
}
