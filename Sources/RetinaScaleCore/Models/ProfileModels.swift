import Foundation

/// Per-monitor saved user preferences (persisted by DisplayKey.profileKey).
public struct MonitorProfile: Codable, Equatable, Sendable {
    public let profileKey: String
    public var displayName: String
    public var nativePixelWidth: Int
    public var nativePixelHeight: Int
    public var preferredLogicalWidth: Int?
    public var preferredLogicalHeight: Int?
    public var preferredHiDPI: Bool
    public var preferredRefreshRate: Double?
    public var customScalePercents: [Int]
    public var customResolutions: [CustomLogicalResolution]
    public var autoApplyOnReconnect: Bool
    public var preferredColorModeID: String?
    public var preferredColorSignature: String?
    public var preferredColorProfilePath: String?
    public var preferredReferencePresetIndex: Int?
    public var preferredHDREnabled: Bool?
    public var softwareAdjustment: SoftwareImageAdjustment
    public var configProtection: ConfigProtectionSettings
    public var updatedAt: Date

    public init(
        profileKey: String,
        displayName: String,
        nativePixelWidth: Int,
        nativePixelHeight: Int,
        preferredLogicalWidth: Int? = nil,
        preferredLogicalHeight: Int? = nil,
        preferredHiDPI: Bool = true,
        preferredRefreshRate: Double? = nil,
        customScalePercents: [Int] = [],
        customResolutions: [CustomLogicalResolution] = [],
        autoApplyOnReconnect: Bool = true,
        preferredColorModeID: String? = nil,
        preferredColorSignature: String? = nil,
        preferredColorProfilePath: String? = nil,
        preferredReferencePresetIndex: Int? = nil,
        preferredHDREnabled: Bool? = nil,
        softwareAdjustment: SoftwareImageAdjustment = SoftwareImageAdjustment(),
        configProtection: ConfigProtectionSettings? = nil,
        updatedAt: Date = Date()
    ) {
        self.profileKey = profileKey
        self.displayName = displayName
        self.nativePixelWidth = nativePixelWidth
        self.nativePixelHeight = nativePixelHeight
        self.preferredLogicalWidth = preferredLogicalWidth
        self.preferredLogicalHeight = preferredLogicalHeight
        self.preferredHiDPI = preferredHiDPI
        self.preferredRefreshRate = preferredRefreshRate
        self.customScalePercents = customScalePercents
        self.customResolutions = customResolutions
        self.autoApplyOnReconnect = autoApplyOnReconnect
        self.preferredColorModeID = preferredColorModeID
        self.preferredColorSignature = preferredColorSignature
        self.preferredColorProfilePath = preferredColorProfilePath
        self.preferredReferencePresetIndex = preferredReferencePresetIndex
        self.preferredHDREnabled = preferredHDREnabled
        self.softwareAdjustment = softwareAdjustment
        self.configProtection = configProtection ?? ConfigProtectionSettings(enabled: autoApplyOnReconnect)
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case profileKey
        case displayName
        case nativePixelWidth
        case nativePixelHeight
        case preferredLogicalWidth
        case preferredLogicalHeight
        case preferredHiDPI
        case preferredRefreshRate
        case customScalePercents
        case customResolutions
        case autoApplyOnReconnect
        case preferredColorModeID
        case preferredColorSignature
        case preferredColorProfilePath
        case preferredReferencePresetIndex
        case preferredHDREnabled
        case softwareAdjustment
        case configProtection
        case updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.profileKey = try c.decode(String.self, forKey: .profileKey)
        self.displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        self.nativePixelWidth = try c.decodeIfPresent(Int.self, forKey: .nativePixelWidth) ?? 0
        self.nativePixelHeight = try c.decodeIfPresent(Int.self, forKey: .nativePixelHeight) ?? 0
        self.preferredLogicalWidth = try c.decodeIfPresent(Int.self, forKey: .preferredLogicalWidth)
        self.preferredLogicalHeight = try c.decodeIfPresent(Int.self, forKey: .preferredLogicalHeight)
        self.preferredHiDPI = try c.decodeIfPresent(Bool.self, forKey: .preferredHiDPI) ?? true
        self.preferredRefreshRate = try c.decodeIfPresent(Double.self, forKey: .preferredRefreshRate)
        self.customScalePercents = try c.decodeIfPresent([Int].self, forKey: .customScalePercents) ?? []
        self.customResolutions = try c.decodeIfPresent([CustomLogicalResolution].self, forKey: .customResolutions) ?? []
        let legacyAutoApply = try c.decodeIfPresent(Bool.self, forKey: .autoApplyOnReconnect) ?? true
        self.autoApplyOnReconnect = legacyAutoApply
        self.preferredColorModeID = try c.decodeIfPresent(String.self, forKey: .preferredColorModeID)
        self.preferredColorSignature = try c.decodeIfPresent(String.self, forKey: .preferredColorSignature)
        self.preferredColorProfilePath = try c.decodeIfPresent(String.self, forKey: .preferredColorProfilePath)
        self.preferredReferencePresetIndex = try c.decodeIfPresent(Int.self, forKey: .preferredReferencePresetIndex)
        self.preferredHDREnabled = try c.decodeIfPresent(Bool.self, forKey: .preferredHDREnabled)
        self.softwareAdjustment = try c.decodeIfPresent(SoftwareImageAdjustment.self, forKey: .softwareAdjustment) ?? SoftwareImageAdjustment()
        self.configProtection = try c.decodeIfPresent(ConfigProtectionSettings.self, forKey: .configProtection)
            ?? ConfigProtectionSettings(enabled: legacyAutoApply)
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}

public struct CustomLogicalResolution: Codable, Hashable, Sendable, Identifiable {
    public let width: Int
    public let height: Int

    public var id: String { "\(width)x\(height)" }

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// Top-level application configuration file stored in ~/Library/Application Support/RetinaScale/profiles.json.
public struct RetinaScaleConfig: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var showResolutionInMenuBar: Bool
    public var showBuiltinDisplay: Bool
    public var enableSafetyRevertCountdown: Bool
    public var safetyRevertSeconds: Int
    public var enableVolumeKeysForDDC: Bool
    public var enableBrightnessKeysForExternal: Bool
    public var showMediaKeyOSD: Bool
    public var profiles: [String: MonitorProfile]

    public init(
        schemaVersion: Int = 2,
        showResolutionInMenuBar: Bool = false,
        showBuiltinDisplay: Bool = false,
        enableSafetyRevertCountdown: Bool = true,
        safetyRevertSeconds: Int = 15,
        enableVolumeKeysForDDC: Bool = true,
        enableBrightnessKeysForExternal: Bool = true,
        showMediaKeyOSD: Bool = true,
        profiles: [String: MonitorProfile] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.showResolutionInMenuBar = showResolutionInMenuBar
        self.showBuiltinDisplay = showBuiltinDisplay
        self.enableSafetyRevertCountdown = enableSafetyRevertCountdown
        self.safetyRevertSeconds = safetyRevertSeconds
        self.enableVolumeKeysForDDC = enableVolumeKeysForDDC
        self.enableBrightnessKeysForExternal = enableBrightnessKeysForExternal
        self.showMediaKeyOSD = showMediaKeyOSD
        self.profiles = profiles
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case showResolutionInMenuBar
        case showBuiltinDisplay
        case enableSafetyRevertCountdown
        case safetyRevertSeconds
        case enableVolumeKeysForDDC
        case enableBrightnessKeysForExternal
        case showMediaKeyOSD
        case profiles
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.showResolutionInMenuBar = try c.decodeIfPresent(Bool.self, forKey: .showResolutionInMenuBar) ?? false
        self.showBuiltinDisplay = try c.decodeIfPresent(Bool.self, forKey: .showBuiltinDisplay) ?? false
        self.enableSafetyRevertCountdown = try c.decodeIfPresent(Bool.self, forKey: .enableSafetyRevertCountdown) ?? true
        self.safetyRevertSeconds = try c.decodeIfPresent(Int.self, forKey: .safetyRevertSeconds) ?? 15
        self.enableVolumeKeysForDDC = try c.decodeIfPresent(Bool.self, forKey: .enableVolumeKeysForDDC) ?? true
        self.enableBrightnessKeysForExternal = try c.decodeIfPresent(Bool.self, forKey: .enableBrightnessKeysForExternal) ?? true
        self.showMediaKeyOSD = try c.decodeIfPresent(Bool.self, forKey: .showMediaKeyOSD) ?? true
        self.profiles = try c.decodeIfPresent([String: MonitorProfile].self, forKey: .profiles) ?? [:]
    }
}
