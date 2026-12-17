import Foundation

public enum HardwareInfoService {
    public static func detectCapabilities() -> HardwareGraphicsCapabilities {
        let architecture = sysctlString("hw.machine") ?? "arm64"
        let chipBrand = sysctlString("machdep.cpu.brand_string") ?? "Unknown"
        let modelIdentifier = sysctlString("hw.model") ?? "Mac"
        let macOSVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let isAppleSilicon = architecture.lowercased().contains("arm64")
        let maxWidth = maxBackingWidth(forChipBrand: chipBrand, architecture: architecture)

        return HardwareGraphicsCapabilities(
            architecture: architecture,
            chipBrand: chipBrand,
            modelIdentifier: modelIdentifier,
            macOSVersion: macOSVersion,
            isAppleSilicon: isAppleSilicon,
            maxBackingPixelWidth: maxWidth,
            maxBackingPixelHeight: 4320
        )
    }

    public static func maxBackingWidth(forChipBrand brand: String, architecture: String) -> Int {
        let lowerArch = architecture.lowercased()
        if !lowerArch.contains("arm64") {
            return 7680
        }

        let lowerBrand = brand.lowercased()
        if lowerBrand.contains("pro") || lowerBrand.contains("max") || lowerBrand.contains("ultra") {
            return 7680
        }

        // M4 / M5 / M6 and newer base Apple Silicon chips support 7680px backing width.
        if let generation = appleSiliconGeneration(from: lowerBrand), generation >= 4 {
            return 7680
        }

        // Base M1 / M2 / M3 or unknown arm64 conservatively caps at 6144px.
        return 6144
    }

    private static func appleSiliconGeneration(from lowerBrand: String) -> Int? {
        let pattern = #"\bm([0-9]+)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return nil
        }
        let range = NSRange(lowerBrand.startIndex..<lowerBrand.endIndex, in: lowerBrand)
        guard let match = regex.firstMatch(in: lowerBrand, options: [], range: range),
              match.numberOfRanges >= 2,
              let numRange = Range(match.range(at: 1), in: lowerBrand) else {
            return nil
        }
        return Int(lowerBrand[numRange])
    }

    private static func sysctlString(_ key: String) -> String? {
        var size: Int = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else {
            return nil
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &buffer, &size, nil, 0) == 0 else {
            return nil
        }
        let value = String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
