import Foundation
import CoreGraphics
import ColorSync
import ObjectiveC

/// Manages display Color Profiles (ICC profiles via public ColorSync API)
/// and Apple Built-in XDR Reference Modes (via MonitorPanel `MPDisplayPreset`).
public final class ColorProfileService {
    public static let shared = ColorProfileService()

    private init() {}

    /// Inspects current active color profile / reference mode and all selectable options for a display.
    public func profileState(for displayID: CGDirectDisplayID) -> ColorProfileState {
        if let presets = loadReferencePresets(for: displayID), !presets.isEmpty {
            let active = presets.first(where: \.isActive)
            return ColorProfileState(
                usesReferenceModes: true,
                activeProfilePath: nil,
                activeProfileName: active?.name ?? "Apple 参考模式",
                factoryProfilePath: nil,
                factoryProfileName: nil,
                availableProfiles: [],
                referencePresets: presets
            )
        }

        let (factoryPath, factoryName, customPath) = readColorSyncDeviceProfiles(for: displayID)
        let activePath = customPath ?? factoryPath

        var profiles: [DisplayColorProfileInfo] = []
        var seenPaths = Set<String>()

        if let factoryPath {
            let displayName = factoryName ?? friendlyProfileName(fromPath: factoryPath)
            profiles.append(
                DisplayColorProfileInfo(
                    name: "\(displayName)（出厂默认）",
                    path: factoryPath,
                    isFactory: true,
                    isSystem: false,
                    isActive: pathsEqual(activePath, factoryPath)
                )
            )
            seenPaths.insert(normalizedPath(factoryPath))
        }

        // If the currently active custom profile is outside standard enumerated dirs, include it explicitly.
        if let customPath, seenPaths.insert(normalizedPath(customPath)).inserted {
            profiles.append(
                DisplayColorProfileInfo(
                    name: friendlyProfileName(fromPath: customPath),
                    path: customPath,
                    isFactory: false,
                    isSystem: customPath.hasPrefix("/System/"),
                    isActive: true
                )
            )
        }

        let installed = enumerateInstalledDisplayProfiles()
        for item in installed {
            let norm = normalizedPath(item.path)
            // Skip other monitors' auto-generated EDID profiles in /Library/ColorSync/Profiles/Displays/
            if norm.hasPrefix("/library/colorsync/profiles/displays/") && !seenPaths.contains(norm) {
                continue
            }
            guard seenPaths.insert(norm).inserted else { continue }
            profiles.append(
                DisplayColorProfileInfo(
                    name: item.name,
                    path: item.path,
                    isFactory: false,
                    isSystem: item.path.hasPrefix("/System/"),
                    isActive: pathsEqual(activePath, item.path)
                )
            )
        }

        // Sort: factory first, then user/custom profiles, then system profiles alphabetically.
        let sorted = profiles.sorted { lhs, rhs in
            if lhs.isFactory != rhs.isFactory { return lhs.isFactory }
            if lhs.isSystem != rhs.isSystem { return !lhs.isSystem && rhs.isSystem }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        let activeName: String
        if let active = sorted.first(where: \.isActive) {
            activeName = active.name.replacingOccurrences(of: "（出厂默认）", with: "")
        } else if let activePath {
            activeName = friendlyProfileName(fromPath: activePath)
        } else if let csName = CGDisplayCopyColorSpace(displayID).name as String? {
            activeName = csName.replacingOccurrences(of: "kCGColorSpace", with: "")
        } else {
            activeName = "默认"
        }

        return ColorProfileState(
            usesReferenceModes: false,
            activeProfilePath: activePath,
            activeProfileName: activeName,
            factoryProfilePath: factoryPath,
            factoryProfileName: factoryName,
            availableProfiles: sorted,
            referencePresets: []
        )
    }

    /// Applies an ICC color profile file to a display via ColorSync (instant, no admin password required).
    public func applyICCProfile(atPath path: String, to displayID: CGDirectDisplayID) throws {
        guard CGDisplayIsOnline(displayID) != 0 else {
            throw RetinaScaleError.displayNotFound(displayID)
        }
        guard FileManager.default.fileExists(atPath: path) else {
            throw RetinaScaleError.colorProfileFailed("颜色描述文件不存在：\(path)")
        }

        let currentState = profileState(for: displayID)
        if let factoryPath = currentState.factoryProfilePath, pathsEqual(factoryPath, path) {
            try resetToFactoryProfile(for: displayID)
            return
        }

        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else {
            throw RetinaScaleError.colorProfileFailed("无法获取显示器的 ColorSync UUID。")
        }

        let deviceClass = kColorSyncDisplayDeviceClass.takeUnretainedValue()
        let defaultProfileID = kColorSyncDeviceDefaultProfileID.takeUnretainedValue()
        let url = URL(fileURLWithPath: path)
        let dict = [defaultProfileID: url] as CFDictionary

        let ok = ColorSyncDeviceSetCustomProfiles(deviceClass, uuid, dict)
        guard ok else {
            throw RetinaScaleError.colorProfileFailed("ColorSyncDeviceSetCustomProfiles 返回失败。")
        }
    }

    /// Clears custom ICC profile override so macOS restores the monitor's factory EDID/ColorSync profile.
    public func resetToFactoryProfile(for displayID: CGDirectDisplayID) throws {
        guard CGDisplayIsOnline(displayID) != 0 else {
            throw RetinaScaleError.displayNotFound(displayID)
        }
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else {
            throw RetinaScaleError.colorProfileFailed("无法获取显示器的 ColorSync UUID。")
        }

        let deviceClass = kColorSyncDisplayDeviceClass.takeUnretainedValue()
        let defaultProfileID = kColorSyncDeviceDefaultProfileID.takeUnretainedValue()
        let dict = [defaultProfileID: NSNull()] as CFDictionary

        let ok = ColorSyncDeviceSetCustomProfiles(deviceClass, uuid, dict)
        guard ok else {
            throw RetinaScaleError.colorProfileFailed("恢复出厂颜色描述文件失败。")
        }
    }

    /// Switches Apple Built-in XDR Reference Mode via `MonitorPanel.framework`.
    public func applyReferencePreset(index: Int, to displayID: CGDirectDisplayID) throws {
        guard CGDisplayIsOnline(displayID) != 0 else {
            throw RetinaScaleError.displayNotFound(displayID)
        }
        guard let mpDisplay = MonitorPanelBridge.makeMPDisplay(for: displayID) else {
            throw RetinaScaleError.colorProfileFailed("当前系统未暴露 MonitorPanel 参考模式接口。")
        }

        let rawPresets = mpDisplay.value(forKey: "presets") as? [AnyObject] ?? []
        guard let targetObj = rawPresets.first(where: {
            ($0.value(forKey: "presetIndex") as? NSNumber)?.intValue == index
        }) else {
            throw RetinaScaleError.colorProfileFailed("未找到编号为 \(index) 的参考模式。")
        }

        let sel = NSSelectorFromString("setActivePreset:")
        guard let cls = object_getClass(mpDisplay),
              let method = class_getInstanceMethod(cls, sel) else {
            throw RetinaScaleError.colorProfileFailed("MPDisplay 不支持 setActivePreset:。")
        }
        typealias FnSetPreset = @convention(c) (AnyObject, Selector, AnyObject) -> ObjCBool
        let imp = unsafeBitCast(method_getImplementation(method), to: FnSetPreset.self)
        let ok = imp(mpDisplay, sel, targetObj).boolValue
        guard ok else {
            throw RetinaScaleError.colorProfileFailed("切换参考模式失败。")
        }
    }

    // MARK: - Private Helpers

    private func loadReferencePresets(for displayID: CGDirectDisplayID) -> [DisplayReferencePreset]? {
        guard let mpDisplay = MonitorPanelBridge.makeMPDisplay(for: displayID) else {
            return nil
        }
        let hasPresets = (mpDisplay.value(forKey: "hasPresets") as? NSNumber)?.boolValue ?? false
        guard hasPresets else { return nil }

        let rawPresets = mpDisplay.value(forKey: "presets") as? [AnyObject] ?? []
        guard !rawPresets.isEmpty else { return nil }

        let activeObj = mpDisplay.value(forKey: "activePreset") as AnyObject?
        let activeIndex = (activeObj?.value(forKey: "presetIndex") as? NSNumber)?.intValue

        var results: [DisplayReferencePreset] = []
        for preset in rawPresets {
            let idx = (preset.value(forKey: "presetIndex") as? NSNumber)?.intValue ?? -1
            guard idx >= 0 else { continue }
            let isValid = (preset.value(forKey: "isValid") as? NSNumber)?.boolValue ?? true
            let name = (preset.value(forKey: "presetName") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let desc = (preset.value(forKey: "presetDescription") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let isActive = (activeIndex == idx)

            if !isActive && (!isValid || isPlaceholderPresetName(name)) {
                continue
            }
            guard !name.isEmpty else { continue }

            results.append(
                DisplayReferencePreset(
                    id: idx,
                    name: name,
                    descriptionText: desc,
                    isActive: isActive
                )
            )
        }
        return results
    }

    private func isPlaceholderPresetName(_ name: String) -> Bool {
        guard name.hasPrefix("Preset #") else { return false }
        let suffix = name.dropFirst("Preset #".count)
        return !suffix.isEmpty && suffix.allSatisfy(\.isNumber)
    }

    private func readColorSyncDeviceProfiles(for displayID: CGDirectDisplayID) -> (factoryPath: String?, factoryName: String?, customPath: String?) {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
              let info = ColorSyncDeviceCopyDeviceInfo(
                kColorSyncDisplayDeviceClass.takeUnretainedValue(),
                uuid
              )?.takeRetainedValue() as? [String: Any] else {
            return (nil, nil, nil)
        }

        let factoryProfiles = info["FactoryProfiles"] as? [String: Any]
        let defaultIDKey = (factoryProfiles?["DeviceDefaultProfileID"] as? String)
            ?? (factoryProfiles?["DeviceDefaultProfileID"] as? NSNumber)?.stringValue
            ?? "1"

        var factoryPath: String?
        var factoryName: String?
        if let entry = factoryProfiles?[defaultIDKey] as? [String: Any] {
            factoryPath = extractFilePath(entry["DeviceProfileURL"])
            factoryName = entry["DeviceModeDescription"] as? String
        }

        var customPath: String?
        if let customProfiles = info["CustomProfiles"] as? [String: Any] {
            customPath = extractFilePath(customProfiles[defaultIDKey])
        }

        return (factoryPath, factoryName, customPath)
    }

    private func enumerateInstalledDisplayProfiles() -> [(name: String, path: String)] {
        final class Collector {
            var items: [(name: String, path: String)] = []
        }

        let collector = Collector()
        let displayClass = kColorSyncDisplayDeviceClass.takeUnretainedValue() as String
        let classKey = kColorSyncProfileClass.takeUnretainedValue() as String
        let descKey = kColorSyncProfileDescription.takeUnretainedValue() as String
        let urlKey = kColorSyncProfileURL.takeUnretainedValue() as String

        let userInfo = Unmanaged.passUnretained(collector).toOpaque()
        var err: Unmanaged<CFError>?

        ColorSyncIterateInstalledProfiles({ dict, ctx in
            guard let ctx, let info = dict as? [String: Any] else { return true }
            let box = Unmanaged<Collector>.fromOpaque(ctx).takeUnretainedValue()
            let cls = info[kColorSyncProfileClass.takeUnretainedValue() as String] as? String
            if cls == (kColorSyncDisplayDeviceClass.takeUnretainedValue() as String),
               let url = info[kColorSyncProfileURL.takeUnretainedValue() as String] as? URL {
                let name = (info[kColorSyncProfileDescription.takeUnretainedValue() as String] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedName = (name?.isEmpty == false) ? name! : url.deletingPathExtension().lastPathComponent
                box.items.append((name: resolvedName, path: url.path))
            }
            return true
        }, nil, userInfo, &err)

        // Silence unused local constants if Swift warns.
        _ = (displayClass, classKey, descKey, urlKey)

        return collector.items
    }

    private func extractFilePath(_ raw: Any?) -> String? {
        if let url = raw as? URL {
            return url.path
        }
        if let str = raw as? String {
            if let url = URL(string: str), url.isFileURL {
                return url.path
            }
            return str
        }
        return nil
    }

    private func friendlyProfileName(fromPath path: String) -> String {
        URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    private func normalizedPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path.lowercased()
    }

    private func pathsEqual(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs else { return false }
        return normalizedPath(lhs) == normalizedPath(rhs)
    }
}
