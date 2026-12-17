import Foundation

// MARK: - Color Mode (RGB / YCbCr, Bit Depth, Range, SDR / HDR)

public enum ColorEncoding: String, Codable, Hashable, Sendable, CaseIterable {
    case rgb
    case ycbcr444
    case ycbcr422
    case ycbcr420
    case unknown

    public var displayName: String {
        switch self {
        case .rgb: return "RGB"
        case .ycbcr444: return "YCbCr 4:4:4"
        case .ycbcr422: return "YCbCr 4:2:2"
        case .ycbcr420: return "YCbCr 4:2:0"
        case .unknown: return "默认编码"
        }
    }

    public var sortRank: Int {
        switch self {
        case .rgb: return 0
        case .ycbcr444: return 1
        case .ycbcr422: return 2
        case .ycbcr420: return 3
        case .unknown: return 4
        }
    }
}

public enum ColorRange: String, Codable, Hashable, Sendable, CaseIterable {
    case full
    case limited
    case unknown

    public var displayName: String {
        switch self {
        case .full: return "全范围 (Full)"
        case .limited: return "受限 (Limited)"
        case .unknown: return "默认范围"
        }
    }

    public var shortLabel: String {
        switch self {
        case .full: return "Full"
        case .limited: return "Limited"
        case .unknown: return ""
        }
    }
}

public enum DynamicRangeMode: String, Codable, Hashable, Sendable, CaseIterable {
    case sdr
    case hdr10
    case dolbyVision
    case hlg
    case unknown

    public var isHDR: Bool {
        switch self {
        case .hdr10, .dolbyVision, .hlg:
            return true
        case .sdr, .unknown:
            return false
        }
    }

    public var displayName: String {
        switch self {
        case .sdr: return "SDR"
        case .hdr10: return "HDR10"
        case .dolbyVision: return "Dolby Vision"
        case .hlg: return "HLG"
        case .unknown: return "SDR"
        }
    }
}

public struct DisplayColorMode: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let width: Int
    public let height: Int
    public let refreshRate: Double
    public let encoding: ColorEncoding
    public let bitDepth: Int
    public let range: ColorRange
    public let dynamicRange: DynamicRangeMode
    public let colorGamut: String
    public let isVRR: Bool
    public let isVirtual: Bool
    public let rawFormat: String
    public let rawDescription: String

    public init(
        id: String? = nil,
        width: Int,
        height: Int,
        refreshRate: Double,
        encoding: ColorEncoding,
        bitDepth: Int,
        range: ColorRange,
        dynamicRange: DynamicRangeMode,
        colorGamut: String = "",
        isVRR: Bool = false,
        isVirtual: Bool = false,
        rawFormat: String = "",
        rawDescription: String = ""
    ) {
        let hzKey = Int((refreshRate * 10.0).rounded())
        self.id = id ?? "\(width)x\(height)-\(hzKey)-\(encoding.rawValue)-\(bitDepth)-\(range.rawValue)-\(dynamicRange.rawValue)-\(isVRR ? 1 : 0)-\(rawFormat)"
        self.width = width
        self.height = height
        self.refreshRate = refreshRate
        self.encoding = encoding
        self.bitDepth = bitDepth
        self.range = range
        self.dynamicRange = dynamicRange
        self.colorGamut = colorGamut
        self.isVRR = isVRR
        self.isVirtual = isVirtual
        self.rawFormat = rawFormat
        self.rawDescription = rawDescription
    }

    public var refreshRateLabel: String {
        guard refreshRate > 0 else { return "默认" }
        let rounded = (refreshRate * 10.0).rounded() / 10.0
        if abs(rounded - rounded.rounded()) < 0.05 {
            return "\(Int(rounded.rounded())) Hz"
        }
        return String(format: "%.1f Hz", rounded)
    }

    public var bitDepthLabel: String {
        bitDepth > 0 ? "\(bitDepth)-bit" : ""
    }

    /// Compact summary shown in menu row, e.g. "RGB 10-bit SDR" or "YCbCr 4:4:4 8-bit"
    public var shortSummary: String {
        var parts: [String] = [encoding.displayName]
        if bitDepth > 0 {
            parts.append("\(bitDepth)-bit")
        }
        parts.append(dynamicRange.displayName)
        return parts.joined(separator: " ")
    }

    /// Rich title shown in color mode picker rows, e.g. "RGB 10-bit · Full · SDR"
    public var title: String {
        var parts: [String] = [encoding.displayName]
        if bitDepth > 0 {
            parts.append("\(bitDepth)-bit")
        }
        if !range.shortLabel.isEmpty {
            parts.append(range.shortLabel)
        }
        parts.append(dynamicRange.displayName)
        if isVRR {
            parts.append("VRR")
        }
        return parts.joined(separator: " · ")
    }

    public var subtitle: String {
        "\(width)×\(height) @ \(refreshRateLabel)"
    }

    /// Fingerprint that ignores width/height/Hz for matching a preferred color format across refresh rates.
    public var colorSignature: String {
        "\(encoding.rawValue)-\(bitDepth)-\(range.rawValue)-\(dynamicRange.rawValue)-\(isVRR ? 1 : 0)"
    }

    /// Parse a QuartzCore `CADisplayMode` snapshot into a structured `DisplayColorMode`.
    public static func parse(
        width: Int,
        height: Int,
        refreshRate: Double,
        colorModeString: String?,
        colorModeIsYCbCr: Bool,
        hdrModeString: String?,
        colorGamut: String?,
        bitDepth: Int,
        isVRR: Bool,
        isVirtual: Bool,
        description: String
    ) -> DisplayColorMode {
        let fmt = extractToken(prefix: "fmt:", from: description) ?? ""
        let rangeToken = extractToken(prefix: "range:", from: description)?.lowercased() ?? ""
        let lowerFmt = fmt.lowercased()
        let lowerColorMode = (colorModeString ?? "").lowercased()
        let lowerHDR = (hdrModeString ?? "").lowercased()

        let encoding: ColorEncoding
        if lowerFmt.contains("ycbcr420") || lowerFmt.contains("420") {
            encoding = .ycbcr420
        } else if lowerFmt.contains("ycbcr422") || lowerFmt.contains("422") {
            encoding = .ycbcr422
        } else if lowerFmt.contains("ycbcr444") || lowerFmt.contains("444") {
            encoding = .ycbcr444
        } else if lowerFmt.contains("ycbcr") || colorModeIsYCbCr || lowerColorMode.contains("ycbcr") {
            encoding = .ycbcr444
        } else if lowerFmt.contains("rgb") || lowerColorMode.contains("rgb") || description.contains("internal_panel") {
            encoding = .rgb
        } else {
            encoding = .unknown
        }

        let range: ColorRange
        if rangeToken == "full" || lowerColorMode.contains("full") {
            range = .full
        } else if rangeToken == "limited" || lowerColorMode.contains("limited") {
            range = .limited
        } else {
            range = .unknown
        }

        let dynamicRange: DynamicRangeMode
        if lowerHDR.contains("dolby") || lowerFmt.contains("dv") {
            dynamicRange = .dolbyVision
        } else if lowerHDR.contains("hlg") || lowerFmt.contains("hlg") {
            dynamicRange = .hlg
        } else if lowerHDR.contains("hdr") || lowerFmt.contains("_pq") || lowerFmt.contains("pq_") {
            dynamicRange = .hdr10
        } else if lowerHDR.contains("sdr") || !fmt.isEmpty {
            dynamicRange = .sdr
        } else {
            dynamicRange = .unknown
        }

        let resolvedBitDepth: Int
        if bitDepth > 0 {
            resolvedBitDepth = bitDepth
        } else if lowerFmt.contains("12bit") {
            resolvedBitDepth = 12
        } else if lowerFmt.contains("10bit") {
            resolvedBitDepth = 10
        } else if lowerFmt.contains("8bit") {
            resolvedBitDepth = 8
        } else {
            resolvedBitDepth = 0
        }

        return DisplayColorMode(
            width: width,
            height: height,
            refreshRate: refreshRate,
            encoding: encoding,
            bitDepth: resolvedBitDepth,
            range: range,
            dynamicRange: dynamicRange,
            colorGamut: colorGamut ?? "",
            isVRR: isVRR,
            isVirtual: isVirtual,
            rawFormat: fmt,
            rawDescription: description
        )
    }

    private static func extractToken(prefix: String, from text: String) -> String? {
        guard let range = text.range(of: prefix) else { return nil }
        let rest = text[range.upperBound...]
        let token = rest.prefix { ch in
            ch != " " && ch != ">" && ch != "," && ch != ")"
        }
        return token.isEmpty ? nil : String(token)
    }
}

public struct ColorModeSnapshot: Equatable, Sendable {
    public let currentMode: DisplayColorMode?
    public let availableModes: [DisplayColorMode]
    public let supportsHDR: Bool
    public let isHDREnabled: Bool
    public let isSupported: Bool

    public init(
        currentMode: DisplayColorMode? = nil,
        availableModes: [DisplayColorMode] = [],
        supportsHDR: Bool = false,
        isHDREnabled: Bool = false,
        isSupported: Bool = false
    ) {
        self.currentMode = currentMode
        self.availableModes = availableModes
        self.supportsHDR = supportsHDR
        self.isHDREnabled = isHDREnabled
        self.isSupported = isSupported
    }

    /// Unique color modes filtered to the current physical panel resolution (or all if none match).
    public func modesForNativeResolution(nativeWidth: Int, nativeHeight: Int) -> [DisplayColorMode] {
        let exact = availableModes.filter { $0.width == nativeWidth && $0.height == nativeHeight }
        let pool = exact.isEmpty ? availableModes : exact
        var seen = Set<String>()
        var result: [DisplayColorMode] = []
        for mode in pool {
            if seen.insert(mode.id).inserted {
                result.append(mode)
            }
        }
        return result.sorted { lhs, rhs in
            if lhs.dynamicRange.isHDR != rhs.dynamicRange.isHDR {
                return !lhs.dynamicRange.isHDR && rhs.dynamicRange.isHDR
            }
            if lhs.encoding.sortRank != rhs.encoding.sortRank {
                return lhs.encoding.sortRank < rhs.encoding.sortRank
            }
            if lhs.bitDepth != rhs.bitDepth {
                return lhs.bitDepth > rhs.bitDepth
            }
            if abs(lhs.refreshRate - rhs.refreshRate) > 0.5 {
                return lhs.refreshRate > rhs.refreshRate
            }
            if lhs.isVRR != rhs.isVRR {
                return !lhs.isVRR && rhs.isVRR
            }
            return lhs.range == .full && rhs.range != .full
        }
    }
}

// MARK: - Color Profile (ICC & Built-in XDR Reference Modes)

public struct DisplayColorProfileInfo: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let path: String
    public let isFactory: Bool
    public let isSystem: Bool
    public let isActive: Bool

    public init(
        name: String,
        path: String,
        isFactory: Bool = false,
        isSystem: Bool = false,
        isActive: Bool = false
    ) {
        self.id = path
        self.name = name
        self.path = path
        self.isFactory = isFactory
        self.isSystem = isSystem
        self.isActive = isActive
    }
}

public struct DisplayReferencePreset: Identifiable, Hashable, Codable, Sendable {
    public let id: Int
    public let name: String
    public let descriptionText: String
    public let isActive: Bool

    public init(
        id: Int,
        name: String,
        descriptionText: String = "",
        isActive: Bool = false
    ) {
        self.id = id
        self.name = name
        self.descriptionText = descriptionText
        self.isActive = isActive
    }
}

public struct ColorProfileState: Equatable, Sendable {
    public let usesReferenceModes: Bool
    public let activeProfilePath: String?
    public let activeProfileName: String
    public let factoryProfilePath: String?
    public let factoryProfileName: String?
    public let availableProfiles: [DisplayColorProfileInfo]
    public let referencePresets: [DisplayReferencePreset]

    public init(
        usesReferenceModes: Bool = false,
        activeProfilePath: String? = nil,
        activeProfileName: String = "默认",
        factoryProfilePath: String? = nil,
        factoryProfileName: String? = nil,
        availableProfiles: [DisplayColorProfileInfo] = [],
        referencePresets: [DisplayReferencePreset] = []
    ) {
        self.usesReferenceModes = usesReferenceModes
        self.activeProfilePath = activeProfilePath
        self.activeProfileName = activeProfileName
        self.factoryProfilePath = factoryProfilePath
        self.factoryProfileName = factoryProfileName
        self.availableProfiles = availableProfiles
        self.referencePresets = referencePresets
    }
}

// MARK: - Display Rotation

public enum DisplayRotation: Int, CaseIterable, Identifiable, Codable, Sendable {
    case standard = 0
    case rotated90 = 90
    case rotated180 = 180
    case rotated270 = 270

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .standard: return "标准 (0°)"
        case .rotated90: return "90°"
        case .rotated180: return "180°"
        case .rotated270: return "270°"
        }
    }

    public var shortLabel: String {
        switch self {
        case .standard: return "标准"
        case .rotated90: return "90°"
        case .rotated180: return "180°"
        case .rotated270: return "270°"
        }
    }
}

// MARK: - DDC/CI & Brightness / Image Adjustment

public enum DDCVCPCode: UInt8, CaseIterable, Sendable {
    case brightness = 0x10
    case contrast = 0x12
    case inputSource = 0x60
    case audioVolume = 0x62
    case audioMute = 0x8D
    case powerMode = 0xD6

    public var displayName: String {
        switch self {
        case .brightness: return "亮度 (0x10)"
        case .contrast: return "对比度 (0x12)"
        case .inputSource: return "输入源 (0x60)"
        case .audioVolume: return "音量 (0x62)"
        case .audioMute: return "静音 (0x8D)"
        case .powerMode: return "电源 (0xD6)"
        }
    }
}

public struct DDCInputSource: Identifiable, Hashable, Codable, Sendable {
    public let code: UInt16
    public let name: String

    public var id: UInt16 { code }

    public init(code: UInt16, name: String) {
        self.code = code
        self.name = name
    }

    public static let standardSources: [DDCInputSource] = [
        DDCInputSource(code: 0x0F, name: "DisplayPort 1"),
        DDCInputSource(code: 0x10, name: "DisplayPort 2"),
        DDCInputSource(code: 0x11, name: "HDMI 1"),
        DDCInputSource(code: 0x12, name: "HDMI 2"),
        DDCInputSource(code: 0x1B, name: "USB-C / DP Alt"),
        DDCInputSource(code: 0x1A, name: "USB-C 2"),
        DDCInputSource(code: 0x03, name: "DVI 1"),
        DDCInputSource(code: 0x01, name: "VGA 1")
    ]

    public static func label(for code: Int) -> String {
        if let known = standardSources.first(where: { Int($0.code) == code }) {
            return known.name
        }
        return String(format: "输入源 0x%02X", code)
    }
}

public struct DDCValue: Equatable, Codable, Sendable {
    public let current: Int
    public let max: Int

    public init(current: Int, max: Int) {
        self.current = current
        self.max = max
    }

    public var percent: Int {
        guard max > 0 else { return 0 }
        let clamped = Swift.max(0, Swift.min(current, max))
        return Int((Double(clamped) / Double(max) * 100.0).rounded())
    }

    public static func rawValue(forPercent percent: Int, max: Int) -> Int {
        let clamped = Swift.max(0, Swift.min(100, percent))
        let effectiveMax = max > 0 ? max : 100
        return Int((Double(clamped) / 100.0 * Double(effectiveMax)).rounded())
    }
}

public struct DDCDisplayState: Equatable, Sendable {
    public let isBusAvailable: Bool
    public let busIdentifier: String?
    public let supportsBrightness: Bool
    public let brightness: DDCValue?
    public let supportsContrast: Bool
    public let contrast: DDCValue?
    public let supportsVolume: Bool
    public let volume: DDCValue?
    public let supportsMute: Bool
    public let isMuted: Bool
    public let supportsInputSource: Bool
    public let currentInputSource: Int?
    public let lastError: String?

    public init(
        isBusAvailable: Bool = false,
        busIdentifier: String? = nil,
        supportsBrightness: Bool = false,
        brightness: DDCValue? = nil,
        supportsContrast: Bool = false,
        contrast: DDCValue? = nil,
        supportsVolume: Bool = false,
        volume: DDCValue? = nil,
        supportsMute: Bool = false,
        isMuted: Bool = false,
        supportsInputSource: Bool = false,
        currentInputSource: Int? = nil,
        lastError: String? = nil
    ) {
        self.isBusAvailable = isBusAvailable
        self.busIdentifier = busIdentifier
        self.supportsBrightness = supportsBrightness
        self.brightness = brightness
        self.supportsContrast = supportsContrast
        self.contrast = contrast
        self.supportsVolume = supportsVolume
        self.volume = volume
        self.supportsMute = supportsMute
        self.isMuted = isMuted
        self.supportsInputSource = supportsInputSource
        self.currentInputSource = currentInputSource
        self.lastError = lastError
    }

    public var supportsAnyHardwareControl: Bool {
        supportsBrightness || supportsContrast || supportsVolume || supportsMute || supportsInputSource
    }
}

public enum BrightnessControlMode: String, Codable, Equatable, Sendable {
    case nativeApple
    case hardwareDDC
    case softwareGamma

    public var badgeLabel: String {
        switch self {
        case .nativeApple: return "原生"
        case .hardwareDDC: return "DDC"
        case .softwareGamma: return "软件"
        }
    }
}

public struct SoftwareImageAdjustment: Equatable, Codable, Sendable {
    public var brightness: Double
    public var contrast: Double
    public var gamma: Double

    public init(brightness: Double = 1.0, contrast: Double = 1.0, gamma: Double = 1.0) {
        self.brightness = SoftwareImageAdjustment.clamp(brightness, min: 0.15, max: 1.0)
        self.contrast = SoftwareImageAdjustment.clamp(contrast, min: 0.70, max: 1.30)
        self.gamma = SoftwareImageAdjustment.clamp(gamma, min: 0.70, max: 1.30)
    }

    public var isDefault: Bool {
        abs(brightness - 1.0) < 0.005 && abs(contrast - 1.0) < 0.005 && abs(gamma - 1.0) < 0.005
    }

    public static func clamp(_ value: Double, min lower: Double, max upper: Double) -> Double {
        Swift.max(lower, Swift.min(upper, value))
    }
}

public struct ConfigProtectionSettings: Equatable, Codable, Sendable {
    public var enabled: Bool
    public var protectResolution: Bool
    public var protectRefreshRate: Bool
    public var protectColorMode: Bool
    public var protectColorProfile: Bool

    public init(
        enabled: Bool = true,
        protectResolution: Bool = true,
        protectRefreshRate: Bool = true,
        protectColorMode: Bool = false,
        protectColorProfile: Bool = false
    ) {
        self.enabled = enabled
        self.protectResolution = protectResolution
        self.protectRefreshRate = protectRefreshRate
        self.protectColorMode = protectColorMode
        self.protectColorProfile = protectColorProfile
    }

    public var activeRuleCount: Int {
        guard enabled else { return 0 }
        return [protectResolution, protectRefreshRate, protectColorMode, protectColorProfile].filter { $0 }.count
    }
}
