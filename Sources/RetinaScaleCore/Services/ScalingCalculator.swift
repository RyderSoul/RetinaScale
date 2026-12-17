import Foundation

public enum ScalingCalculator {
    private static let minLogicalWidth = 800
    private static let minLogicalHeight = 500
    private static let maxAspectErrorPercentForPresets = 0.35
    private static let maxAspectErrorPercentForCustom = 2.0

    public static func generateProportionalPresets(
        nativeWidth: Int,
        nativeHeight: Int,
        maxBackingWidth: Int,
        maxBackingHeight: Int = 8192,
        customScalePercents: [Int] = [],
        customResolutions: [CustomLogicalResolution] = []
    ) -> [ProportionalPreset] {
        guard nativeWidth >= minLogicalWidth, nativeHeight >= minLogicalHeight else {
            return []
        }

        let defaultPercents: [Int]
        if nativeWidth >= 3600 {
            defaultPercents = [100, 114, 120, 125, 128, 133, 140, 150, 167, 175, 188, 200, 225, 240, 250]
        } else if nativeWidth >= 2400 {
            defaultPercents = [100, 111, 115, 125, 133, 145, 152, 160, 178, 200]
        } else {
            defaultPercents = [100, 115, 125, 133, 150, 160, 175, 200]
        }

        var byID: [String: ProportionalPreset] = [:]

        for pct in defaultPercents {
            if let preset = presetForZoomPercent(
                pct,
                nativeWidth: nativeWidth,
                nativeHeight: nativeHeight,
                maxBackingWidth: maxBackingWidth,
                maxBackingHeight: maxBackingHeight
            ) {
                byID[preset.id] = preset
            }
        }

        for pct in customScalePercents {
            if let preset = presetForZoomPercent(
                pct,
                nativeWidth: nativeWidth,
                nativeHeight: nativeHeight,
                maxBackingWidth: maxBackingWidth,
                maxBackingHeight: maxBackingHeight
            ), byID[preset.id] == nil {
                byID[preset.id] = ProportionalPreset(
                    logicalWidth: preset.logicalWidth,
                    logicalHeight: preset.logicalHeight,
                    uiScalePercent: preset.uiScalePercent,
                    label: preset.label,
                    isCustom: true
                )
            }
        }

        for custom in customResolutions {
            if case .success(let preset) = validateCustomResolution(
                logicalWidth: custom.width,
                logicalHeight: custom.height,
                nativeWidth: nativeWidth,
                nativeHeight: nativeHeight,
                maxBackingWidth: maxBackingWidth,
                maxBackingHeight: maxBackingHeight
            ) {
                if byID[preset.id] == nil {
                    byID[preset.id] = preset
                }
            }
        }

        return byID.values.sorted { lhs, rhs in
            if lhs.logicalWidth != rhs.logicalWidth {
                return lhs.logicalWidth > rhs.logicalWidth
            }
            return lhs.logicalHeight > rhs.logicalHeight
        }
    }

    /// Merges any aspect-ratio-matching native HiDPI modes already exposed by macOS
    /// so built-in system HiDPI options are never hidden from the preset grid or slider.
    public static func mergeNativeHiDPIModes(
        _ presets: [ProportionalPreset],
        nativeWidth: Int,
        nativeHeight: Int,
        availableModes: [DisplayModeInfo]
    ) -> [ProportionalPreset] {
        guard nativeWidth >= minLogicalWidth, nativeHeight >= minLogicalHeight else {
            return presets
        }

        var byID: [String: ProportionalPreset] = [:]
        for preset in presets {
            byID[preset.id] = preset
        }

        for mode in availableModes where mode.isUsableForDesktopGUI && mode.isHiDPI {
            guard mode.logicalWidth >= 960,
                  mode.logicalHeight >= 540,
                  mode.logicalWidth <= nativeWidth,
                  mode.logicalHeight <= nativeHeight else {
                continue
            }
            let key = "\(mode.logicalWidth)x\(mode.logicalHeight)"
            guard byID[key] == nil else { continue }

            let err = aspectRatioErrorPercent(
                logicalWidth: mode.logicalWidth,
                logicalHeight: mode.logicalHeight,
                nativeWidth: nativeWidth,
                nativeHeight: nativeHeight
            )
            guard err <= 0.6 else { continue }

            let pct = Int((Double(nativeWidth) / Double(mode.logicalWidth) * 100.0).rounded())
            byID[key] = ProportionalPreset(
                logicalWidth: mode.logicalWidth,
                logicalHeight: mode.logicalHeight,
                uiScalePercent: pct,
                label: scaleLabel(forPercent: pct),
                isCustom: false
            )
        }

        return byID.values.sorted { lhs, rhs in
            if lhs.logicalWidth != rhs.logicalWidth {
                return lhs.logicalWidth > rhs.logicalWidth
            }
            return lhs.logicalHeight > rhs.logicalHeight
        }
    }

    public static func presetForZoomPercent(
        _ zoomPercent: Int,
        nativeWidth: Int,
        nativeHeight: Int,
        maxBackingWidth: Int,
        maxBackingHeight: Int = 8192
    ) -> ProportionalPreset? {
        guard zoomPercent >= 50, zoomPercent <= 400,
              nativeWidth >= minLogicalWidth, nativeHeight >= minLogicalHeight else {
            return nil
        }

        if zoomPercent == 100,
           nativeWidth % 2 == 0,
           nativeHeight % 2 == 0,
           nativeWidth * 2 <= maxBackingWidth,
           nativeHeight * 2 <= maxBackingHeight {
            return ProportionalPreset(
                logicalWidth: nativeWidth,
                logicalHeight: nativeHeight,
                uiScalePercent: 100,
                label: scaleLabel(forPercent: 100),
                isCustom: false
            )
        }

        let targetW = Double(nativeWidth) / (Double(zoomPercent) / 100.0)
        let ratio = Double(nativeWidth) / Double(nativeHeight)
        let centerW = Int(targetW.rounded())
        let lowerW = max(minLogicalWidth, ((centerW - 32) / 2) * 2)
        let upperW = min(maxBackingWidth / 2, ((centerW + 32) / 2) * 2)
        guard lowerW <= upperW else { return nil }

        struct Candidate {
            let w: Int
            let h: Int
            let error: Double
            let score: Double
        }

        var exactishCandidates: [Candidate] = []
        var fallbackCandidates: [Candidate] = []

        var w = lowerW
        while w <= upperW {
            defer { w += 2 }
            let idealH = Double(w) / ratio
            let baseEvenH = Int((idealH / 2.0).rounded()) * 2
            let hOptions = [baseEvenH - 2, baseEvenH, baseEvenH + 2]

            for h in hOptions {
                guard h >= minLogicalHeight,
                      w * 2 <= maxBackingWidth,
                      h * 2 <= maxBackingHeight else {
                    continue
                }

                let err = aspectRatioErrorPercent(
                    logicalWidth: w,
                    logicalHeight: h,
                    nativeWidth: nativeWidth,
                    nativeHeight: nativeHeight
                )
                let alignPenalty: Double
                if w % 32 == 0 {
                    alignPenalty = 0.0
                } else if w % 16 == 0 {
                    alignPenalty = 6.0
                } else if w % 8 == 0 {
                    alignPenalty = 14.0
                } else {
                    alignPenalty = 26.0
                }

                let distance = abs(Double(w) - targetW)
                let score = distance + err * 200.0 + alignPenalty
                let candidate = Candidate(w: w, h: h, error: err, score: score)

                if err <= maxAspectErrorPercentForPresets {
                    exactishCandidates.append(candidate)
                } else {
                    fallbackCandidates.append(candidate)
                }
            }
        }

        let chosen: Candidate?
        if !exactishCandidates.isEmpty {
            chosen = exactishCandidates.min { $0.score < $1.score }
        } else {
            chosen = fallbackCandidates.min { lhs, rhs in
                if abs(lhs.error - rhs.error) > 0.05 {
                    return lhs.error < rhs.error
                }
                return lhs.score < rhs.score
            }
        }

        guard let best = chosen else { return nil }
        let actualPercent = Int((Double(nativeWidth) / Double(best.w) * 100.0).rounded())
        return ProportionalPreset(
            logicalWidth: best.w,
            logicalHeight: best.h,
            uiScalePercent: actualPercent,
            label: scaleLabel(forPercent: actualPercent),
            isCustom: false
        )
    }

    public static func validateCustomResolution(
        logicalWidth: Int,
        logicalHeight: Int,
        nativeWidth: Int,
        nativeHeight: Int,
        maxBackingWidth: Int,
        maxBackingHeight: Int = 8192
    ) -> Result<ProportionalPreset, RetinaScaleError> {
        guard logicalWidth >= minLogicalWidth, logicalHeight >= minLogicalHeight else {
            return .failure(.invalidResolution("逻辑分辨率不能小于 \(minLogicalWidth)×\(minLogicalHeight)。"))
        }
        guard logicalWidth % 2 == 0, logicalHeight % 2 == 0 else {
            return .failure(.invalidResolution("HiDPI 逻辑分辨率宽高必须均为偶数，以便生成精确 2x 像素缓冲。"))
        }
        let backingW = logicalWidth * 2
        let backingH = logicalHeight * 2
        guard backingW <= maxBackingWidth, backingH <= maxBackingHeight else {
            return .failure(.invalidResolution("2x 渲染缓冲 \(backingW)×\(backingH) 超出本机显卡上限 \(maxBackingWidth)×\(maxBackingHeight)。"))
        }
        guard nativeWidth > 0, nativeHeight > 0 else {
            return .failure(.invalidResolution("显示器物理分辨率无效。"))
        }

        let err = aspectRatioErrorPercent(
            logicalWidth: logicalWidth,
            logicalHeight: logicalHeight,
            nativeWidth: nativeWidth,
            nativeHeight: nativeHeight
        )
        guard err <= maxAspectErrorPercentForCustom else {
            return .failure(.invalidResolution(String(format: "分辨率宽高比误差过大（%.2f%%），将导致画面拉伸或黑边。", err)))
        }

        let pct = Int((Double(nativeWidth) / Double(logicalWidth) * 100.0).rounded())
        return .success(
            ProportionalPreset(
                logicalWidth: logicalWidth,
                logicalHeight: logicalHeight,
                uiScalePercent: pct,
                label: "\(pct)% 自定义",
                isCustom: true
            )
        )
    }

    public static func aspectRatioErrorPercent(
        logicalWidth: Int,
        logicalHeight: Int,
        nativeWidth: Int,
        nativeHeight: Int
    ) -> Double {
        guard logicalWidth > 0, logicalHeight > 0, nativeWidth > 0, nativeHeight > 0 else {
            return 100.0
        }
        let nativeRatio = Double(nativeWidth) / Double(nativeHeight)
        let targetRatio = Double(logicalWidth) / Double(logicalHeight)
        return abs(targetRatio - nativeRatio) / nativeRatio * 100.0
    }

    public static func isPresetAvailableNatively(_ preset: ProportionalPreset, in modes: [DisplayModeInfo]) -> Bool {
        modes.contains {
            $0.isUsableForDesktopGUI
                && $0.isHiDPI
                && $0.logicalWidth == preset.logicalWidth
                && $0.logicalHeight == preset.logicalHeight
        }
    }

    public static func bestMatchingMode(
        logicalWidth: Int,
        logicalHeight: Int,
        preferHiDPI: Bool,
        preferredRefreshRate: Double?,
        in modes: [DisplayModeInfo]
    ) -> DisplayModeInfo? {
        let sizeMatches = modes.filter {
            $0.logicalWidth == logicalWidth && $0.logicalHeight == logicalHeight
        }
        guard !sizeMatches.isEmpty else { return nil }

        let desktopPool = sizeMatches.filter(\.isUsableForDesktopGUI)
        let usablePool = desktopPool.isEmpty ? sizeMatches : desktopPool

        let hidpiPool = usablePool.filter { $0.isHiDPI == preferHiDPI }
        let candidates = hidpiPool.isEmpty ? usablePool : hidpiPool

        if let targetHz = preferredRefreshRate, targetHz > 1.0 {
            return candidates.min { lhs, rhs in
                let dl = abs(lhs.refreshRate - targetHz)
                let dr = abs(rhs.refreshRate - targetHz)
                if abs(dl - dr) > 0.1 {
                    return dl < dr
                }
                return lhs.refreshRate > rhs.refreshRate
            }
        }

        return candidates.max { lhs, rhs in
            lhs.refreshRate < rhs.refreshRate
        }
    }

    private static func scaleLabel(forPercent percent: Int) -> String {
        switch percent {
        case ...103:
            return "\(percent)% 原生清晰"
        case 104...118:
            return "\(percent)% 超精细"
        case 119...130:
            return "\(percent)% 精细"
        case 131...144:
            return "\(percent)% 均衡"
        case 145...165:
            return "\(percent)% 舒适放大"
        case 166...190:
            return "\(percent)% 较大字体"
        case 191...215:
            return "\(percent)% 标准 2x"
        default:
            return "\(percent)% 超大缩放"
        }
    }
}
