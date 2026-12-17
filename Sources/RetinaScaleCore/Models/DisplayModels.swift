import Foundation
import CoreGraphics

/// Hardware graphics pipeline capabilities of the host Mac.
public struct HardwareGraphicsCapabilities: Codable, Equatable, Sendable {
    public let architecture: String
    public let chipBrand: String
    public let modelIdentifier: String
    public let macOSVersion: String
    public let isAppleSilicon: Bool
    /// Maximum horizontal backing store width in pixels supported by the Display Coprocessor.
    /// Base M1/M2/M3: 6144; Pro/Max/Ultra/M4+: 7680; Intel: 7680.
    public let maxBackingPixelWidth: Int
    public let maxBackingPixelHeight: Int

    public init(
        architecture: String,
        chipBrand: String,
        modelIdentifier: String,
        macOSVersion: String,
        isAppleSilicon: Bool,
        maxBackingPixelWidth: Int,
        maxBackingPixelHeight: Int
    ) {
        self.architecture = architecture
        self.chipBrand = chipBrand
        self.modelIdentifier = modelIdentifier
        self.macOSVersion = macOSVersion
        self.isAppleSilicon = isAppleSilicon
        self.maxBackingPixelWidth = maxBackingPixelWidth
        self.maxBackingPixelHeight = maxBackingPixelHeight
    }

    public var maxHiDPILogicalWidth: Int {
        maxBackingPixelWidth / 2
    }
}

/// Stable identifier for a physical monitor model (and optional unit/serial).
public struct DisplayKey: Hashable, Codable, Sendable {
    public let vendorID: UInt32
    public let productID: UInt32
    public let serialNumber: UInt32

    public init(vendorID: UInt32, productID: UInt32, serialNumber: UInt32 = 0) {
        self.vendorID = vendorID
        self.productID = productID
        self.serialNumber = serialNumber
    }

    /// Lowercase hex without leading zeros, matching macOS CoreDisplay path format.
    public var vendorHex: String {
        String(vendorID, radix: 16, uppercase: false)
    }

    /// Lowercase hex without leading zeros, matching macOS CoreDisplay path format.
    public var productHex: String {
        String(productID, radix: 16, uppercase: false)
    }

    /// Model-level identifier used for macOS Override paths (`e6f-1606`).
    public var modelKey: String {
        "\(vendorHex)-\(productHex)"
    }

    /// Profile storage key (distinguishes identical models if serial is non-zero).
    public var profileKey: String {
        if serialNumber != 0 {
            return "\(vendorHex)-\(productHex)-\(String(serialNumber, radix: 16, uppercase: false))"
        }
        return modelKey
    }
}

/// One CoreGraphics display mode exposed by macOS for a display.
public struct DisplayModeInfo: Identifiable, Hashable, Codable, Sendable {
    public let ioDisplayModeID: Int32
    public let logicalWidth: Int
    public let logicalHeight: Int
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let refreshRate: Double
    public let isUsableForDesktopGUI: Bool
    public let ioFlags: UInt32

    public var id: String {
        "\(ioDisplayModeID)-\(logicalWidth)x\(logicalHeight)-\(pixelWidth)x\(pixelHeight)-\(Int((refreshRate * 100).rounded()))"
    }

    public var isHiDPI: Bool {
        pixelWidth > logicalWidth || pixelHeight > logicalHeight
    }

    public var scaleFactor: Double {
        guard logicalWidth > 0 else { return 1.0 }
        return Double(pixelWidth) / Double(logicalWidth)
    }

    public var resolutionLabel: String {
        "\(logicalWidth) × \(logicalHeight)"
    }

    public var backingLabel: String {
        "\(pixelWidth) × \(pixelHeight)"
    }

    public var refreshRateLabel: String {
        if refreshRate <= 0 { return "默认" }
        let rounded = (refreshRate * 10).rounded() / 10
        if abs(rounded - rounded.rounded()) < 0.05 {
            return "\(Int(rounded.rounded())) Hz"
        }
        return String(format: "%.1f Hz", rounded)
    }

    public init(
        ioDisplayModeID: Int32,
        logicalWidth: Int,
        logicalHeight: Int,
        pixelWidth: Int,
        pixelHeight: Int,
        refreshRate: Double,
        isUsableForDesktopGUI: Bool,
        ioFlags: UInt32
    ) {
        self.ioDisplayModeID = ioDisplayModeID
        self.logicalWidth = logicalWidth
        self.logicalHeight = logicalHeight
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.refreshRate = refreshRate
        self.isUsableForDesktopGUI = isUsableForDesktopGUI
        self.ioFlags = ioFlags
    }
}

/// Aspect-ratio-preserving HiDPI target preset calculated from a monitor's native physical panel.
public struct ProportionalPreset: Identifiable, Hashable, Codable, Sendable {
    public let logicalWidth: Int
    public let logicalHeight: Int
    /// Target UI scale relative to native 1x pixels (e.g. 1.25 = 125% larger UI, 2.0 = 200% Retina 2x).
    public let uiScalePercent: Int
    public let label: String
    public let isCustom: Bool

    public var id: String {
        "\(logicalWidth)x\(logicalHeight)"
    }

    public var backingWidth: Int { logicalWidth * 2 }
    public var backingHeight: Int { logicalHeight * 2 }

    public var resolutionText: String {
        "\(logicalWidth) × \(logicalHeight)"
    }

    public var backingText: String {
        "\(backingWidth) × \(backingHeight)"
    }

    public init(
        logicalWidth: Int,
        logicalHeight: Int,
        uiScalePercent: Int,
        label: String,
        isCustom: Bool = false
    ) {
        self.logicalWidth = logicalWidth
        self.logicalHeight = logicalHeight
        self.uiScalePercent = uiScalePercent
        self.label = label
        self.isCustom = isCustom
    }
}

/// Status of `/Library/Displays/Contents/Resources/Overrides/` for a specific display model.
public enum NativeOverrideStatus: Equatable, Codable, Sendable {
    case notInstalled
    case installedPendingReload(path: String, injectedCount: Int)
    case active(path: String, availableHiDPICount: Int)

    public var isInstalled: Bool {
        switch self {
        case .notInstalled: return false
        case .installedPendingReload, .active: return true
        }
    }

    public var path: String? {
        switch self {
        case .notInstalled: return nil
        case .installedPendingReload(let path, _), .active(let path, _): return path
        }
    }
}

/// Additional metadata extracted from IOKit / EDID when available.
public struct EDIDMetadata: Equatable, Codable, Sendable {
    public let edidProductName: String?
    public let manufacturerCode: String?
    public let nativePixelWidth: Int?
    public let nativePixelHeight: Int?
    public let supportsHDR: Bool
    public let supportsVRR: Bool
    public let minRefreshRate: Double?
    public let maxRefreshRate: Double?
    public let panelDescriptorStrings: [String]

    public init(
        edidProductName: String? = nil,
        manufacturerCode: String? = nil,
        nativePixelWidth: Int? = nil,
        nativePixelHeight: Int? = nil,
        supportsHDR: Bool = false,
        supportsVRR: Bool = false,
        minRefreshRate: Double? = nil,
        maxRefreshRate: Double? = nil,
        panelDescriptorStrings: [String] = []
    ) {
        self.edidProductName = edidProductName
        self.manufacturerCode = manufacturerCode
        self.nativePixelWidth = nativePixelWidth
        self.nativePixelHeight = nativePixelHeight
        self.supportsHDR = supportsHDR
        self.supportsVRR = supportsVRR
        self.minRefreshRate = minRefreshRate
        self.maxRefreshRate = maxRefreshRate
        self.panelDescriptorStrings = panelDescriptorStrings
    }
}

/// Complete live snapshot of an online display.
public struct DisplayInfo: Identifiable, Equatable, Sendable {
    public let displayID: CGDirectDisplayID
    public let key: DisplayKey
    public let unitNumber: UInt32
    public let name: String
    public let isBuiltin: Bool
    public let isMain: Bool
    public let isVirtual: Bool
    public let isMirrored: Bool
    public let mirrorPrimaryID: CGDirectDisplayID?
    public let physicalSizeMM: CGSize
    public let nativePixelWidth: Int
    public let nativePixelHeight: Int
    public let currentMode: DisplayModeInfo
    public let allModes: [DisplayModeInfo]
    public let edid: EDIDMetadata
    public let overrideStatus: NativeOverrideStatus

    public var id: CGDirectDisplayID { displayID }

    public var diagonalInches: Double? {
        guard physicalSizeMM.width > 10, physicalSizeMM.height > 10 else { return nil }
        let mm = hypot(Double(physicalSizeMM.width), Double(physicalSizeMM.height))
        return mm / 25.4
    }

    public var aspectRatio: Double {
        guard nativePixelHeight > 0 else { return 16.0 / 9.0 }
        return Double(nativePixelWidth) / Double(nativePixelHeight)
    }

    public var aspectRatioLabel: String {
        let r = aspectRatio
        let known: [(Double, String)] = [
            (16.0 / 9.0, "16:9"),
            (16.0 / 10.0, "16:10"),
            (21.0 / 9.0, "21:9"),
            (32.0 / 9.0, "32:9"),
            (3.0 / 2.0, "3:2"),
            (4.0 / 3.0, "4:3"),
            (24.0 / 10.0, "24:10"),
            (64.0 / 27.0, "21:9")
        ]
        for (val, text) in known {
            if abs(r - val) <= 0.035 {
                return text
            }
        }
        return String(format: "%.2f:1", r)
    }

    public var resolutionClassLabel: String {
        let w = nativePixelWidth
        let h = nativePixelHeight
        if w >= 5120 { return "5K+" }
        if w >= 3840 && h >= 2100 { return "4K" }
        if w >= 3440 && h <= 1600 { return "带鱼屏" }
        if w >= 2560 && h >= 1400 { return "2K" }
        if w >= 1920 && h >= 1080 { return "1080P" }
        return "\(w)×\(h)"
    }

    public var supportedRefreshRates: [Double] {
        var unique: [Double] = []
        for m in allModes where m.isUsableForDesktopGUI && m.refreshRate > 1 {
            if !unique.contains(where: { abs($0 - m.refreshRate) < 0.25 }) {
                unique.append(m.refreshRate)
            }
        }
        return unique.sorted(by: >)
    }

    public var usableHiDPIModes: [DisplayModeInfo] {
        allModes.filter { $0.isUsableForDesktopGUI && $0.isHiDPI }
    }

    public var usableLoDPIModes: [DisplayModeInfo] {
        allModes.filter { $0.isUsableForDesktopGUI && !$0.isHiDPI }
    }

    public init(
        displayID: CGDirectDisplayID,
        key: DisplayKey,
        unitNumber: UInt32,
        name: String,
        isBuiltin: Bool,
        isMain: Bool,
        isVirtual: Bool,
        isMirrored: Bool,
        mirrorPrimaryID: CGDirectDisplayID?,
        physicalSizeMM: CGSize,
        nativePixelWidth: Int,
        nativePixelHeight: Int,
        currentMode: DisplayModeInfo,
        allModes: [DisplayModeInfo],
        edid: EDIDMetadata,
        overrideStatus: NativeOverrideStatus
    ) {
        self.displayID = displayID
        self.key = key
        self.unitNumber = unitNumber
        self.name = name
        self.isBuiltin = isBuiltin
        self.isMain = isMain
        self.isVirtual = isVirtual
        self.isMirrored = isMirrored
        self.mirrorPrimaryID = mirrorPrimaryID
        self.physicalSizeMM = physicalSizeMM
        self.nativePixelWidth = nativePixelWidth
        self.nativePixelHeight = nativePixelHeight
        self.currentMode = currentMode
        self.allModes = allModes
        self.edid = edid
        self.overrideStatus = overrideStatus
    }
}

/// Snapshot captured before switching display mode or activating Virtual HiDPI so auto-revert is guaranteed.
public struct DisplayRevertSnapshot: Equatable, Sendable {
    public let physicalDisplayID: CGDirectDisplayID
    public let previousModeID: Int32
    public let previousOrigin: CGPoint
    public let wasVirtualMirror: Bool
    public let reason: String

    public init(
        physicalDisplayID: CGDirectDisplayID,
        previousModeID: Int32,
        previousOrigin: CGPoint,
        wasVirtualMirror: Bool,
        reason: String
    ) {
        self.physicalDisplayID = physicalDisplayID
        self.previousModeID = previousModeID
        self.previousOrigin = previousOrigin
        self.wasVirtualMirror = wasVirtualMirror
        self.reason = reason
    }
}

/// Active virtual HiDPI mirror session state for one physical display.
public struct VirtualHiDPISessionInfo: Equatable, Sendable {
    public let physicalDisplayID: CGDirectDisplayID
    public let virtualDisplayID: CGDirectDisplayID
    public let physicalDisplayKey: DisplayKey
    public let activePreset: ProportionalPreset
    public let availablePresets: [ProportionalPreset]
    public let targetRefreshRate: Double

    public init(
        physicalDisplayID: CGDirectDisplayID,
        virtualDisplayID: CGDirectDisplayID,
        physicalDisplayKey: DisplayKey,
        activePreset: ProportionalPreset,
        availablePresets: [ProportionalPreset],
        targetRefreshRate: Double
    ) {
        self.physicalDisplayID = physicalDisplayID
        self.virtualDisplayID = virtualDisplayID
        self.physicalDisplayKey = physicalDisplayKey
        self.activePreset = activePreset
        self.availablePresets = availablePresets
        self.targetRefreshRate = targetRefreshRate
    }
}

/// Structured error type shared across RetinaScaleCore services.
public enum RetinaScaleError: LocalizedError, Equatable {
    case displayNotFound(CGDirectDisplayID)
    case modeNotFound(String)
    case coreGraphicsFailed(String, Int32)
    case virtualDisplayUnsupported
    case virtualDisplayCreationFailed(String)
    case overrideGenerationFailed(String)
    case adminAuthorizationCancelled
    case adminCommandFailed(String)
    case invalidResolution(String)
    case colorModeUnsupported(String)
    case colorModeApplyFailed(String)
    case colorProfileFailed(String)
    case rotationFailed(String)
    case ddcUnsupported(String)
    case ddcOperationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .displayNotFound(let id):
            return "未找到目标显示器（ID: \(id)），可能已断开连接。"
        case .modeNotFound(let desc):
            return "未找到匹配的显示模式：\(desc)"
        case .coreGraphicsFailed(let op, let code):
            return "\(op) 失败（CoreGraphics 错误码 \(code)）。"
        case .virtualDisplayUnsupported:
            return "当前 macOS 版本未暴露 CGVirtualDisplay 接口，无法启用虚拟屏模式。"
        case .virtualDisplayCreationFailed(let reason):
            return "创建虚拟 HiDPI 显示器失败：\(reason)"
        case .overrideGenerationFailed(let reason):
            return "生成系统显示覆写文件失败：\(reason)"
        case .adminAuthorizationCancelled:
            return "已取消管理员授权，未对系统文件做任何改动。"
        case .adminCommandFailed(let msg):
            return "执行系统配置操作失败：\(msg)"
        case .invalidResolution(let reason):
            return "无效的分辨率参数：\(reason)"
        case .colorModeUnsupported(let reason):
            return "色彩模式不可用：\(reason)"
        case .colorModeApplyFailed(let reason):
            return "切换色彩模式失败：\(reason)"
        case .colorProfileFailed(let reason):
            return "设置颜色描述文件失败：\(reason)"
        case .rotationFailed(let reason):
            return "旋转屏幕失败：\(reason)"
        case .ddcUnsupported(let reason):
            return "该显示器暂不支持 DDC/CI：\(reason)"
        case .ddcOperationFailed(let reason):
            return "DDC/CI 指令执行失败：\(reason)"
        }
    }
}
