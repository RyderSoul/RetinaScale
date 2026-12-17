import Foundation
import CoreAudio
import CoreGraphics

public struct DefaultAudioOutputInfo: Equatable, Sendable {
    public let deviceID: UInt32
    public let name: String
    public let transportType: UInt32
    public let hasSystemVolumeControl: Bool

    public init(
        deviceID: UInt32,
        name: String,
        transportType: UInt32,
        hasSystemVolumeControl: Bool
    ) {
        self.deviceID = deviceID
        self.name = name
        self.transportType = transportType
        self.hasSystemVolumeControl = hasSystemVolumeControl
    }

    /// True when the active macOS audio output is a display link (HDMI / DisplayPort / Thunderbolt)
    /// or lacks native macOS volume control — meaning keyboard volume keys should route to DDC/CI.
    public var shouldRouteVolumeKeysToDDC: Bool {
        if !hasSystemVolumeControl {
            return true
        }
        return transportType == kAudioDeviceTransportTypeHDMI
            || transportType == kAudioDeviceTransportTypeDisplayPort
            || transportType == kAudioDeviceTransportTypeThunderbolt
    }

    public var transportLabel: String {
        switch transportType {
        case kAudioDeviceTransportTypeHDMI: return "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: return "DisplayPort"
        case kAudioDeviceTransportTypeThunderbolt: return "Thunderbolt"
        case kAudioDeviceTransportTypeBuiltIn: return "内建"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "蓝牙"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        default: return "其他"
        }
    }
}

/// Inspects macOS default CoreAudio output device so keyboard volume keys only hijack external
/// display audio (HDMI / DisplayPort / locked output) without affecting AirPods or Mac speakers.
public enum AudioOutputHelper {
    public static func defaultOutputDevice() -> DefaultAudioOutputInfo? {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else {
            return nil
        }

        let name = readDeviceName(deviceID) ?? ""
        let transport = readTransportType(deviceID)
        let hasVol = deviceHasSettableVolume(deviceID)

        return DefaultAudioOutputInfo(
            deviceID: deviceID,
            name: name,
            transportType: transport,
            hasSystemVolumeControl: hasVol
        )
    }

    /// Selects the best DDC-volume-capable display matching the active CoreAudio output device name,
    /// falling back to cursor display, selected display, or the first DDC-volume display.
    public static func bestMatchingDDCDisplayID(
        audioDeviceName: String,
        candidates: [(displayID: CGDirectDisplayID, name: String)],
        cursorDisplayID: CGDirectDisplayID?,
        selectedDisplayID: CGDirectDisplayID?
    ) -> CGDirectDisplayID? {
        guard !candidates.isEmpty else { return nil }
        if candidates.count == 1 {
            return candidates[0].displayID
        }

        let normAudio = normalize(audioDeviceName)
        if !normAudio.isEmpty {
            if let exact = candidates.first(where: {
                let n = normalize($0.name)
                return !n.isEmpty && (n == normAudio || n.contains(normAudio) || normAudio.contains(n))
            }) {
                return exact.displayID
            }
            // Token overlap fallback (e.g. "LG ULTRAGEAR" vs "LG HDR 4K" / model tokens)
            let audioTokens = Set(normAudio.split(separator: " ").map(String.init).filter { $0.count >= 2 })
            if !audioTokens.isEmpty {
                let scored = candidates.map { item -> (CGDirectDisplayID, Int) in
                    let dispTokens = Set(normalize(item.name).split(separator: " ").map(String.init).filter { $0.count >= 2 })
                    return (item.displayID, audioTokens.intersection(dispTokens).count)
                }
                if let best = scored.max(by: { $0.1 < $1.1 }), best.1 > 0 {
                    return best.0
                }
            }
        }

        if let cursorDisplayID, candidates.contains(where: { $0.displayID == cursorDisplayID }) {
            return cursorDisplayID
        }
        if let selectedDisplayID, candidates.contains(where: { $0.displayID == selectedDisplayID }) {
            return selectedDisplayID
        }
        return candidates[0].displayID
    }

    // MARK: - Private CoreAudio Queries

    private static func readDeviceName(_ deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &cfName)
        guard status == noErr, let str = cfName?.takeRetainedValue() else {
            return nil
        }
        return str as String
    }

    private static func readTransportType(_ deviceID: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &transport)
        return status == noErr ? transport : 0
    }

    private static func deviceHasSettableVolume(_ deviceID: AudioDeviceID) -> Bool {
        // Check master channel (0) and stereo channels (1, 2)
        for element: UInt32 in [0, 1, 2] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            guard AudioObjectHasProperty(deviceID, &address) else { continue }
            var isSettable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(deviceID, &address, &isSettable) == noErr, isSettable.boolValue {
                return true
            }
        }
        return false
    }

    private static func normalize(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
