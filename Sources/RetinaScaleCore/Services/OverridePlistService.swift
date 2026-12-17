import Foundation

public enum OverridePlistService {
    public static let systemOverridesRoot = "/System/Library/Displays/Contents/Resources/Overrides"
    public static let libraryOverridesRoot = "/Library/Displays/Contents/Resources/Overrides"

    public static func overrideDirectoryPath(for key: DisplayKey) -> String {
        "\(libraryOverridesRoot)/DisplayVendorID-\(key.vendorHex)"
    }

    public static func overrideFilePath(for key: DisplayKey) -> String {
        "\(overrideDirectoryPath(for: key))/DisplayProductID-\(key.productHex)"
    }

    public static func systemOverrideFilePath(for key: DisplayKey) -> String {
        "\(systemOverridesRoot)/DisplayVendorID-\(key.vendorHex)/DisplayProductID-\(key.productHex)"
    }

    public static func encodeScaleEntry12(width: Int, height: Int, flags: UInt32 = 0x00000001) -> Data {
        var data = Data(capacity: 12)
        appendBigEndianUInt32(UInt32(clamping: max(0, width)), to: &data)
        appendBigEndianUInt32(UInt32(clamping: max(0, height)), to: &data)
        appendBigEndianUInt32(flags, to: &data)
        return data
    }

    public static func encodeScaleEntry16(
        width: Int,
        height: Int,
        flags1: UInt32 = 0x00000009,
        flags2: UInt32 = 0x00a00000
    ) -> Data {
        var data = Data(capacity: 16)
        appendBigEndianUInt32(UInt32(clamping: max(0, width)), to: &data)
        appendBigEndianUInt32(UInt32(clamping: max(0, height)), to: &data)
        appendBigEndianUInt32(flags1, to: &data)
        appendBigEndianUInt32(flags2, to: &data)
        return data
    }

    public static func encodeScaleResolutions(for presets: [ProportionalPreset], maxBackingWidth: Int) -> [Data] {
        var entries: [Data] = []
        var seen = Set<Data>()

        for preset in presets {
            guard preset.logicalWidth > 0,
                  preset.logicalHeight > 0,
                  preset.backingWidth <= maxBackingWidth else {
                continue
            }

            let triplet = [
                encodeScaleEntry12(width: preset.logicalWidth, height: preset.logicalHeight, flags: 0x00000001),
                encodeScaleEntry12(width: preset.backingWidth, height: preset.backingHeight, flags: 0x00000001),
                encodeScaleEntry16(width: preset.backingWidth, height: preset.backingHeight, flags1: 0x00000009, flags2: 0x00a00000)
            ]

            for item in triplet where seen.insert(item).inserted {
                entries.append(item)
            }
        }

        return entries
    }

    public static func buildOverrideDictionary(
        for key: DisplayKey,
        displayName: String?,
        presets: [ProportionalPreset],
        maxBackingWidth: Int,
        baseSystemPlist: [String: Any]? = nil
    ) -> [String: Any] {
        var dict: [String: Any] = [:]

        let excludedKeys: Set<String> = ["scale-resolutions", "IODisplayEDID", "edid-patches"]

        if let baseSystemPlist {
            for (k, v) in baseSystemPlist where !excludedKeys.contains(k) {
                dict[k] = v
            }
        } else {
            let sysPath = systemOverrideFilePath(for: key)
            if let data = FileManager.default.contents(atPath: sysPath),
               let parsed = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                for (k, v) in parsed where !excludedKeys.contains(k) {
                    dict[k] = v
                }
            }
        }

        dict["DisplayVendorID"] = Int(key.vendorID)
        dict["DisplayProductID"] = Int(key.productID)
        if dict["DisplayProductName"] == nil,
           let name = displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty {
            dict["DisplayProductName"] = name
        }
        dict["scale-resolutions"] = encodeScaleResolutions(for: presets, maxBackingWidth: maxBackingWidth)

        return dict
    }

    public static func serializeOverrideXML(dictionary: [String: Any]) throws -> Data {
        do {
            return try PropertyListSerialization.data(
                fromPropertyList: dictionary,
                format: .xml,
                options: 0
            )
        } catch {
            throw RetinaScaleError.overrideGenerationFailed("无法序列化显示覆写 XML Plist：\(error.localizedDescription)")
        }
    }

    public static func inspectStatus(
        for key: DisplayKey,
        nativeWidth: Int,
        nativeHeight: Int,
        currentModes: [DisplayModeInfo]
    ) -> NativeOverrideStatus {
        let path = overrideFilePath(for: key)
        guard FileManager.default.fileExists(atPath: path) else {
            return .notInstalled
        }

        var declaredHiDPILogicalSizes: Set<String> = []
        var injectedCount = 0

        if let data = FileManager.default.contents(atPath: path),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
           let rawEntries = plist["scale-resolutions"] as? [Data] {
            var backing16Sizes: Set<String> = []
            var logical12Sizes: [(Int, Int)] = []

            for entry in rawEntries {
                if entry.count == 16 {
                    let w = Int(readBigEndianUInt32(entry, offset: 0))
                    let h = Int(readBigEndianUInt32(entry, offset: 4))
                    if w > 0 && h > 0 {
                        backing16Sizes.insert("\(w)x\(h)")
                    }
                } else if entry.count == 12 {
                    let w = Int(readBigEndianUInt32(entry, offset: 0))
                    let h = Int(readBigEndianUInt32(entry, offset: 4))
                    if w > 0 && h > 0 {
                        logical12Sizes.append((w, h))
                    }
                }
            }

            for (w, h) in logical12Sizes {
                if backing16Sizes.contains("\(w * 2)x\(h * 2)") {
                    declaredHiDPILogicalSizes.insert("\(w)x\(h)")
                }
            }

            injectedCount = backing16Sizes.isEmpty ? logical12Sizes.count : declaredHiDPILogicalSizes.count
            if injectedCount == 0 {
                injectedCount = rawEntries.count
            }
        }

        let usableHiDPIModes = currentModes.filter { $0.isUsableForDesktopGUI && $0.isHiDPI }
        let uniqueHiDPISizes = Set(usableHiDPIModes.map { "\($0.logicalWidth)x\($0.logicalHeight)" })

        let hasScaledBeyondHalfNative = usableHiDPIModes.contains { $0.logicalWidth > nativeWidth / 2 }
        let hitCount = declaredHiDPILogicalSizes.isEmpty
            ? 0
            : uniqueHiDPISizes.intersection(declaredHiDPILogicalSizes).count

        let isActive: Bool
        if declaredHiDPILogicalSizes.isEmpty {
            isActive = hasScaledBeyondHalfNative
        } else if nativeWidth >= 3600 {
            let requiredHits = min(declaredHiDPILogicalSizes.count, max(3, (declaredHiDPILogicalSizes.count * 2) / 3))
            isActive = hitCount >= requiredHits
        } else {
            isActive = hasScaledBeyondHalfNative && hitCount >= 1
        }

        if isActive {
            return .active(path: path, availableHiDPICount: uniqueHiDPISizes.count)
        }

        return .installedPendingReload(path: path, injectedCount: injectedCount)
    }

    public static func readInstalledOverrideXML(for key: DisplayKey) -> String? {
        let path = overrideFilePath(for: key)
        guard let data = FileManager.default.contents(atPath: path) else {
            return nil
        }
        if let str = String(data: data, encoding: .utf8), str.contains("<plist") {
            return str
        }
        if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let xmlData = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            return String(data: xmlData, encoding: .utf8)
        }
        return String(data: data, encoding: .utf8)
    }

    public static func installOverride(
        for display: DisplayInfo,
        presets: [ProportionalPreset],
        maxBackingWidth: Int
    ) throws -> String {
        let validEntries = encodeScaleResolutions(for: presets, maxBackingWidth: maxBackingWidth)
        guard !validEntries.isEmpty else {
            throw RetinaScaleError.overrideGenerationFailed("没有符合当前显卡像素上限的可用 HiDPI 档位。")
        }

        let dict = buildOverrideDictionary(
            for: display.key,
            displayName: display.name,
            presets: presets,
            maxBackingWidth: maxBackingWidth
        )
        let xmlData = try serializeOverrideXML(dictionary: dict)

        let tempFileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("RetinaScale-\(display.key.modelKey)-\(UUID().uuidString).plist")
        do {
            try xmlData.write(to: tempFileURL, options: [.atomic])
        } catch {
            throw RetinaScaleError.overrideGenerationFailed("无法写出临时覆写文件：\(error.localizedDescription)")
        }
        defer {
            try? FileManager.default.removeItem(at: tempFileURL)
        }

        let targetDir = overrideDirectoryPath(for: display.key)
        let targetFile = overrideFilePath(for: display.key)

        try backupExistingOverrideIfPresent(at: targetFile, key: display.key)

        let shellCommand = [
            "mkdir -p \(shellSingleQuoted(targetDir))",
            "cp \(shellSingleQuoted(tempFileURL.path)) \(shellSingleQuoted(targetFile))",
            "chown root:wheel \(shellSingleQuoted(targetFile))",
            "chmod 644 \(shellSingleQuoted(targetFile))"
        ].joined(separator: " && ")

        try runPrivilegedShellScript(shellCommand)
        return targetFile
    }

    public static func removeOverride(for key: DisplayKey) throws {
        let targetDir = overrideDirectoryPath(for: key)
        let targetFile = overrideFilePath(for: key)

        guard FileManager.default.fileExists(atPath: targetFile) else {
            return
        }

        try backupExistingOverrideIfPresent(at: targetFile, key: key)

        let shellCommand = "rm -f \(shellSingleQuoted(targetFile)) && (rmdir \(shellSingleQuoted(targetDir)) 2>/dev/null || true)"
        try runPrivilegedShellScript(shellCommand)
    }

    // MARK: - Helpers

    private static func backupExistingOverrideIfPresent(at targetPath: String, key: DisplayKey) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: targetPath) else { return }

        guard let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return
        }
        let backupsDir = appSupport
            .appendingPathComponent("RetinaScale", isDirectory: true)
            .appendingPathComponent("backups", isDirectory: true)
        try fm.createDirectory(at: backupsDir, withIntermediateDirectories: true)

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let backupName = "DisplayVendorID-\(key.vendorHex)_DisplayProductID-\(key.productHex)_\(stamp).plist"
        let backupURL = backupsDir.appendingPathComponent(backupName, isDirectory: false)

        if let existingData = fm.contents(atPath: targetPath) {
            try existingData.write(to: backupURL, options: [.atomic])
        }
    }

    private static func runPrivilegedShellScript(_ shellCommand: String) throws {
        let escapedForAppleScript = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escapedForAppleScript)\" with administrator privileges"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            throw RetinaScaleError.adminCommandFailed("无法启动授权进程：\(error.localizedDescription)")
        }

        process.waitUntilExit()
        if process.terminationStatus == 0 {
            return
        }

        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        let errText = String(data: errData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "未知错误"

        if errText.contains("-128") || errText.localizedCaseInsensitiveContains("User canceled") || errText.contains("用户已取消") {
            throw RetinaScaleError.adminAuthorizationCancelled
        }

        throw RetinaScaleError.adminCommandFailed(errText)
    }

    private static func shellSingleQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appendBigEndianUInt32(_ value: UInt32, to data: inout Data) {
        var big = value.bigEndian
        withUnsafeBytes(of: &big) { bytes in
            data.append(contentsOf: bytes)
        }
    }

    private static func readBigEndianUInt32(_ data: Data, offset: Int) -> UInt32 {
        guard offset + 4 <= data.count else { return 0 }
        let b0 = UInt32(data[data.startIndex + offset]) << 24
        let b1 = UInt32(data[data.startIndex + offset + 1]) << 16
        let b2 = UInt32(data[data.startIndex + offset + 2]) << 8
        let b3 = UInt32(data[data.startIndex + offset + 3])
        return b0 | b1 | b2 | b3
    }
}
