import Foundation

public final class ProfileStore {
    public static let shared = ProfileStore()

    public let configFileURL: URL

    public init(configFileURL: URL? = nil) {
        if let configFileURL {
            self.configFileURL = configFileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.configFileURL = appSupport
                .appendingPathComponent("RetinaScale", isDirectory: true)
                .appendingPathComponent("profiles.json", isDirectory: false)
        }
    }

    public func load() -> RetinaScaleConfig {
        guard FileManager.default.fileExists(atPath: configFileURL.path),
              let data = try? Data(contentsOf: configFileURL) else {
            return RetinaScaleConfig()
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(RetinaScaleConfig.self, from: data) {
            return decoded
        }
        return RetinaScaleConfig()
    }

    public func save(_ config: RetinaScaleConfig) throws {
        let directory = configFileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        let data = try encoder.encode(config)
        try data.write(to: configFileURL, options: [.atomic])
    }

    public func profile(for key: DisplayKey, in config: RetinaScaleConfig) -> MonitorProfile? {
        if let exact = config.profiles[key.profileKey] {
            return exact
        }
        if key.serialNumber != 0, let modelLevel = config.profiles[key.modelKey] {
            return modelLevel
        }
        return nil
    }

    public func upsertProfile(_ profile: MonitorProfile, into config: inout RetinaScaleConfig) {
        var updated = profile
        updated.updatedAt = Date()
        config.profiles[updated.profileKey] = updated
    }
}
