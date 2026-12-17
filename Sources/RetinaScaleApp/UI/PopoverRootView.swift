import AppKit
import RetinaScaleCore
import SwiftUI

enum PopoverSubpage: String, Hashable {
    case displayModes
    case refreshRate
    case colorMode
    case rotation
    case imageAdjustments
    case inputSource
    case colorProfile
    case configProtection
    case keyboardControl
    case manageDisplay

    var title: String {
        switch self {
        case .displayModes: return "显示模式"
        case .refreshRate: return "刷新率"
        case .colorMode: return "色彩模式"
        case .rotation: return "屏幕旋转"
        case .imageAdjustments: return "图像调整"
        case .inputSource: return "输入源"
        case .colorProfile: return "颜色描述文件"
        case .configProtection: return "配置保护"
        case .keyboardControl: return "键盘媒体键"
        case .manageDisplay: return "管理显示器"
        }
    }
}

struct PopoverRootView: View {
    @ObservedObject var viewModel: RetinaScaleViewModel
    let onQuitRequested: () -> Void

    @State private var activeSubpage: PopoverSubpage? = nil
    @State private var resolutionSliderIndex: Double = 0
    @State private var isScrubbingResolution: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            if let subpage = activeSubpage, let display = viewModel.selectedDisplay {
                SubpageHeaderBar(
                    title: subpage.title,
                    subtitle: display.name,
                    onBack: { activeSubpage = nil }
                ) {
                    if subpage == .displayModes {
                        Button {
                            viewModel.showCustomEditorSheet = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                        .help("添加自定义 HiDPI 档位")
                    }
                }
            } else {
                headerBar
            }

            Divider()

            if let pending = viewModel.pendingRevert {
                safetyRevertBanner(pending)
                Divider()
            }

            if let banner = viewModel.statusBanner {
                statusBannerView(banner)
                Divider()
            }

            if viewModel.visibleDisplays.isEmpty {
                emptyStateView
            } else if let display = viewModel.selectedDisplay {
                if let subpage = activeSubpage {
                    ScrollView {
                        subpageContent(subpage, for: display)
                            .padding(12)
                    }
                } else {
                    mainControlCenterBody(for: display)
                }
            }

            Divider()
            footerBar
        }
        .frame(width: 368, height: 680)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: viewModel.selectedDisplayID) { _, _ in
            isScrubbingResolution = false
            syncResolutionSliderToCurrentDisplay()
        }
        .onChange(of: viewModel.allDisplays) { _, _ in
            if !isScrubbingResolution {
                syncResolutionSliderToCurrentDisplay()
            }
        }
        .onAppear {
            syncResolutionSliderToCurrentDisplay()
        }
        .sheet(isPresented: $viewModel.showCustomEditorSheet) {
            if let display = viewModel.selectedDisplay {
                CustomPresetEditorView(viewModel: viewModel, display: display)
            }
        }
        .sheet(isPresented: $viewModel.showDiagnosticsSheet) {
            DiagnosticsSheetView(viewModel: viewModel)
        }
        .sheet(item: $viewModel.plistPreviewPayload) { payload in
            PlistPreviewSheetView(payload: payload)
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if let display = viewModel.selectedDisplay {
                    let isVirtual = viewModel.activeVirtualSession(for: display.displayID) != nil
                    let isHiDPI = isVirtual || display.currentMode.isHiDPI

                    Circle()
                        .fill(isHiDPI ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(display.name)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                            Text(display.resolutionClassLabel)
                                .font(.system(size: 9.5, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                .foregroundStyle(Color.accentColor)
                        }
                        Text(verbatim: "\(display.nativePixelWidth)×\(display.nativePixelHeight) · \(display.aspectRatioLabel) · \(display.currentMode.refreshRateLabel)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                } else {
                    Image(systemName: "display")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.tint)
                    Text("RetinaScale")
                        .font(.system(size: 13.5, weight: .semibold))
                }

                Spacer(minLength: 4)

                Button {
                    viewModel.setShowBuiltinDisplay(!viewModel.config.showBuiltinDisplay)
                } label: {
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(viewModel.config.showBuiltinDisplay ? Color.accentColor : Color.secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(viewModel.config.showBuiltinDisplay ? Color.accentColor.opacity(0.14) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .help(viewModel.config.showBuiltinDisplay ? "隐藏内建显示器" : "显示内建显示器")

                Button {
                    viewModel.refreshDisplays(triggerAutoApply: false, forceReprobeDDC: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("刷新显示器状态并重新探测 DDC/CI")
            }

            if viewModel.visibleDisplays.count > 1 {
                displaySwitcherBar
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var displaySwitcherBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(viewModel.visibleDisplays) { display in
                    let isSelected = viewModel.selectedDisplay?.displayID == display.displayID
                    let isVirtual = viewModel.activeVirtualSession(for: display.displayID) != nil
                    let isClear = isVirtual || display.currentMode.isHiDPI

                    Button {
                        viewModel.selectedDisplayID = display.displayID
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(isClear ? Color.green : Color.orange)
                                .frame(width: 6, height: 6)
                            Image(systemName: display.isBuiltin ? "laptopcomputer" : "display")
                                .font(.system(size: 10.5))
                            Text(display.name)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(
                            Capsule()
                                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color(nsColor: .controlBackgroundColor))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - BetterDisplay-Fused Main Control Center View

    private func mainControlCenterBody(for display: DisplayInfo) -> some View {
        let brightnessMode = viewModel.brightnessControlMode(for: display)
        let brightnessPct = viewModel.effectiveBrightnessPercent(for: display)
        let ddc = viewModel.ddcState(for: display)
        let colorSnap = viewModel.colorModeSnapshot(for: display)
        let profileState = viewModel.colorProfileState(for: display)
        let rotation = viewModel.currentRotation(for: display)
        let softwareAdj = viewModel.softwareAdjustment(for: display)
        let protection = viewModel.currentProfile(for: display).configProtection
        let isVirtual = viewModel.activeVirtualSession(for: display.displayID) != nil
        let isHiDPI = isVirtual || display.currentMode.isHiDPI

        let orderedPresets = sliderOrderedPresets(for: display)
        let clampedIdx = orderedPresets.isEmpty
            ? 0
            : max(0, min(orderedPresets.count - 1, Int(resolutionSliderIndex.rounded())))
        let previewPreset = orderedPresets.isEmpty ? nil : orderedPresets[clampedIdx]

        let resolutionReadout: String = {
            if isScrubbingResolution, let p = previewPreset {
                return "\(p.logicalWidth) × \(p.logicalHeight) · \(p.uiScalePercent)%"
            }
            if let session = viewModel.activeVirtualSession(for: display.displayID) {
                return "\(session.activePreset.logicalWidth) × \(session.activePreset.logicalHeight) · \(session.activePreset.uiScalePercent)%"
            }
            let cur = display.currentMode
            let pct = cur.logicalWidth > 0 ? Int((Double(display.nativePixelWidth) / Double(cur.logicalWidth) * 100.0).rounded()) : 100
            return "\(cur.logicalWidth) × \(cur.logicalHeight) · \(pct)%"
        }()

        return ScrollView {
            VStack(spacing: 10) {
                // Top 3 Control Center sliders (Brightness, Volume, Resolution)
                VStack(spacing: 12) {
                    // 1. Combined Brightness Slider
                    ControlCenterSliderRow(
                        title: brightnessTitle(for: brightnessMode),
                        badgeText: brightnessMode.badgeLabel,
                        valueText: "\(brightnessPct)%",
                        systemImage: brightnessPct <= 15 ? "sun.min.fill" : "sun.max.fill",
                        isIconActive: true,
                        isEnabled: true,
                        range: (brightnessMode == .softwareGamma ? 15.0 : 0.0)...100.0,
                        step: 1,
                        value: Binding(
                            get: { Double(brightnessPct) },
                            set: { viewModel.setBrightnessPercent(Int($0.rounded()), for: display) }
                        )
                    )

                    // 2. DDC Audio Volume & Mute Slider (for external displays)
                    if !display.isBuiltin {
                        let volEnabled = ddc.supportsVolume
                        let volPct = ddc.volume?.percent ?? 0
                        let isMuted = ddc.isMuted || volPct == 0
                        let volIcon = !volEnabled ? "speaker.slash" : (isMuted ? "speaker.slash.fill" : (volPct < 50 ? "speaker.wave.1.fill" : "speaker.wave.2.fill"))
                        let volBadge: String? = viewModel.isProbingDDC(for: display)
                            ? "探测中"
                            : (volEnabled ? "DDC" : "重测 DDC")

                        ControlCenterSliderRow(
                            title: "音量",
                            badgeText: volBadge,
                            valueText: volEnabled ? (ddc.isMuted ? "静音" : "\(volPct)%") : "不支持 DDC",
                            systemImage: volIcon,
                            isIconActive: volEnabled && !isMuted,
                            isEnabled: volEnabled,
                            range: 0...100,
                            step: 1,
                            value: Binding(
                                get: { Double(volPct) },
                                set: { viewModel.setDDCVolumePercent(Int($0.rounded()), for: display) }
                            ),
                            onIconTap: {
                                viewModel.toggleDDCMute(for: display)
                            },
                            onRightBadgeTap: {
                                viewModel.probeDDC(for: display, force: true)
                            }
                        )
                    }

                    // 3. Resolution Proportional HiDPI Slider
                    ControlCenterSliderRow(
                        title: "分辨率",
                        badgeText: isVirtual ? "虚拟屏" : (isHiDPI ? "HiDPI" : "LoDPI"),
                        valueText: resolutionReadout,
                        systemImage: "arrow.up.left.and.arrow.down.right",
                        isIconActive: true,
                        isEnabled: orderedPresets.count > 1,
                        range: 0...Double(max(1, orderedPresets.count - 1)),
                        step: 1,
                        value: $resolutionSliderIndex,
                        onEditingChanged: { dragging in
                            isScrubbingResolution = dragging
                            if !dragging, !orderedPresets.isEmpty {
                                let idx = max(0, min(orderedPresets.count - 1, Int(resolutionSliderIndex.rounded())))
                                let target = orderedPresets[idx]
                                if !viewModel.isPresetActive(target, for: display) {
                                    viewModel.applyPreset(target)
                                }
                            }
                        }
                    )
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 4)

                Divider()
                    .padding(.horizontal, 12)

                // BetterDisplay-style Drill-down Menu List
                VStack(spacing: 2) {
                    ControlCenterMenuRow(
                        title: "显示模式",
                        systemImage: "display",
                        trailingText: "\(display.currentMode.logicalWidth)×\(display.currentMode.logicalHeight)"
                    ) {
                        activeSubpage = .displayModes
                    }

                    ControlCenterMenuRow(
                        title: "刷新率",
                        systemImage: "dial.medium",
                        trailingText: display.currentMode.refreshRateLabel
                    ) {
                        activeSubpage = .refreshRate
                    }

                    ControlCenterMenuRow(
                        title: "色彩模式",
                        systemImage: "circle.hexagongrid.fill",
                        trailingText: colorSnap.currentMode?.shortSummary ?? "默认"
                    ) {
                        activeSubpage = .colorMode
                    }

                    ControlCenterMenuRow(
                        title: "屏幕旋转",
                        systemImage: "rotate.right",
                        trailingText: rotation.shortLabel
                    ) {
                        activeSubpage = .rotation
                    }

                    ControlCenterMenuRow(
                        title: "图像调整",
                        systemImage: "slider.horizontal.below.square.filled.and.square",
                        trailingText: softwareAdj.isDefault
                            ? (ddc.supportsContrast ? "对比度 \(ddc.contrast?.percent ?? 50)%" : "默认")
                            : "已微调"
                    ) {
                        activeSubpage = .imageAdjustments
                    }

                    if !display.isBuiltin {
                        ControlCenterMenuRow(
                            title: "输入源",
                            systemImage: "cable.connector",
                            trailingText: ddc.currentInputSource.map { DDCInputSource.label(for: $0) }
                                ?? (ddc.supportsAnyHardwareControl ? "DDC" : "无 DDC")
                        ) {
                            activeSubpage = .inputSource
                        }
                    }

                    ControlCenterMenuRow(
                        title: "颜色描述文件",
                        systemImage: "eyedropper.halffull",
                        trailingText: profileState.activeProfileName
                    ) {
                        activeSubpage = .colorProfile
                    }

                    ControlCenterMenuRow(
                        title: "配置保护",
                        systemImage: "shield.lefthalf.filled",
                        trailingText: protection.enabled ? "已开启 (\(protection.activeRuleCount))" : "已关闭",
                        trailingAccent: protection.enabled ? .accentColor : .secondary
                    ) {
                        activeSubpage = .configProtection
                    }

                    ControlCenterMenuRow(
                        title: "键盘媒体键",
                        systemImage: "keyboard",
                        trailingText: keyboardStatusText,
                        trailingAccent: viewModel.mediaKeyTapActive ? .accentColor : (viewModel.accessibilityGranted ? .secondary : .orange)
                    ) {
                        activeSubpage = .keyboardControl
                    }

                    ControlCenterMenuRow(
                        title: "管理显示器",
                        systemImage: "wrench.and.screwdriver",
                        trailingText: engineStatusBadge(for: display, isVirtual: isVirtual),
                        trailingAccent: isVirtual ? .purple : (display.overrideStatus.isInstalled ? .green : .secondary)
                    ) {
                        activeSubpage = .manageDisplay
                    }
                }
                .padding(.horizontal, 6)

                Divider()
                    .padding(.horizontal, 12)

                // BetterDisplay-style Circular Quick Toggles (HiDPI & HDR)
                VStack(spacing: 3) {
                    ControlCenterCircularToggleRow(
                        title: "高分辨率 (HiDPI)",
                        subtitle: isVirtual ? "虚拟镜像" : (isHiDPI ? "已开启" : "LoDPI"),
                        systemImage: "sparkles",
                        isOn: isHiDPI,
                        isEnabled: true,
                        activeColor: .accentColor
                    ) {
                        viewModel.toggleHiDPIQuick(for: display)
                    }

                    ControlCenterCircularToggleRow(
                        title: "启用 HDR 模式",
                        subtitle: colorSnap.supportsHDR ? (colorSnap.isHDREnabled ? "HDR10" : "SDR") : "不支持",
                        systemImage: "sun.max.trianglebadge.exclamationmark",
                        isOn: colorSnap.isHDREnabled,
                        isEnabled: colorSnap.supportsHDR && !isVirtual,
                        activeColor: .indigo
                    ) {
                        viewModel.toggleHDR(for: display)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
            }
        }
    }

    // MARK: - Subpage Router

    @ViewBuilder
    private func subpageContent(_ subpage: PopoverSubpage, for display: DisplayInfo) -> some View {
        switch subpage {
        case .displayModes:
            ScalingPresetsView(viewModel: viewModel, display: display)
        case .refreshRate:
            RefreshRateSubpageView(viewModel: viewModel, display: display)
        case .colorMode:
            ColorModeSubpageView(viewModel: viewModel, display: display)
        case .rotation:
            RotationSubpageView(viewModel: viewModel, display: display)
        case .imageAdjustments:
            ImageAdjustmentSubpageView(viewModel: viewModel, display: display)
        case .inputSource:
            InputSourceSubpageView(viewModel: viewModel, display: display)
        case .colorProfile:
            ColorProfileSubpageView(viewModel: viewModel, display: display)
        case .configProtection:
            ConfigProtectionSubpageView(viewModel: viewModel, display: display)
        case .keyboardControl:
            KeyboardControlSubpageView(viewModel: viewModel)
        case .manageDisplay:
            EngineControlView(viewModel: viewModel, display: display)
        }
    }

    // MARK: - Banners & Empty State

    private func safetyRevertBanner(_ pending: PendingRevertState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "timer")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.orange)
                Text("已切换「\(pending.displayName)」，\(pending.remainingSeconds) 秒后自动恢复")
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                Spacer()
            }

            ProgressView(
                value: Double(pending.remainingSeconds),
                total: Double(max(1, pending.totalSeconds))
            )
            .tint(.orange)

            HStack {
                Spacer()
                Button("立即恢复") {
                    viewModel.revertPendingChange()
                }
                .controlSize(.small)
                .buttonStyle(.bordered)

                Button("保留设置") {
                    viewModel.confirmPendingChange()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.12))
    }

    private func statusBannerView(_ banner: StatusBanner) -> some View {
        let accent: Color
        let icon: String
        switch banner.kind {
        case .info:
            accent = .blue
            icon = "info.circle.fill"
        case .success:
            accent = .green
            icon = "checkmark.circle.fill"
        case .warning:
            accent = .orange
            icon = "exclamationmark.triangle.fill"
        case .error:
            accent = .red
            icon = "xmark.octagon.fill"
        }

        return HStack(alignment: .top, spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(accent)
                .padding(.top, 1)

            Text(banner.message)
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            Button {
                viewModel.dismissBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(accent.opacity(0.1))
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "display.trianglebadge.exclamationmark")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)

            Text("未检测到外接显示器")
                .font(.system(size: 14, weight: .semibold))

            Text("接入外接显示器后，可在此控制等比例 HiDPI、色彩模式、颜色描述文件与 DDC/CI 亮度音量。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            HStack(spacing: 10) {
                Button("查看内建屏") {
                    viewModel.setShowBuiltinDisplay(true)
                }
                .buttonStyle(.bordered)

                Button("刷新检测") {
                    viewModel.refreshDisplays(triggerAutoApply: false, forceReprobeDDC: true)
                }
                .buttonStyle(.borderedProminent)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Compact BetterDisplay-Style Footer

    private var footerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text("RetinaScale · \(viewModel.capabilities.chipBrand)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(0.06))
            )

            Spacer()

            Button {
                viewModel.showDiagnosticsSheet = true
            } label: {
                Image(systemName: "stethoscope")
                    .font(.system(size: 12))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("查看系统、色彩模式与 DDC 诊断信息")

            Menu {
                Toggle("开机自启", isOn: Binding(
                    get: { viewModel.launchAtLoginEnabled },
                    set: { _ in viewModel.toggleLaunchAtLogin() }
                ))
                Toggle("菜单栏显示分辨率", isOn: Binding(
                    get: { viewModel.config.showResolutionInMenuBar },
                    set: { viewModel.setShowResolutionInMenuBar($0) }
                ))
                Toggle("显示内建显示器", isOn: Binding(
                    get: { viewModel.config.showBuiltinDisplay },
                    set: { viewModel.setShowBuiltinDisplay($0) }
                ))
                Divider()
                Button("重新探测所有显示器 DDC") {
                    viewModel.refreshDisplays(triggerAutoApply: false, forceReprobeDDC: true)
                }
                Button("诊断信息…") {
                    viewModel.showDiagnosticsSheet = true
                }
                if !VirtualHiDPIService.shared.activeSessions.isEmpty {
                    Button("停止全部虚拟 HiDPI") {
                        viewModel.stopAllVirtualSessions()
                    }
                }
                Divider()
                Button("退出 RetinaScale") {
                    onQuitRequested()
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 13))
                    .frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 24, height: 24)
            .help("更多设置与退出")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    // MARK: - Helpers

    private func brightnessTitle(for mode: BrightnessControlMode) -> String {
        switch mode {
        case .nativeApple: return "亮度 (原生)"
        case .hardwareDDC: return "亮度 (组合)"
        case .softwareGamma: return "亮度 (软件)"
        }
    }

    private var keyboardStatusText: String {
        if !viewModel.config.enableVolumeKeysForDDC && !viewModel.config.enableBrightnessKeysForExternal {
            return "已关闭"
        }
        return viewModel.mediaKeyTapActive ? "已激活" : "待授权"
    }

    private func engineStatusBadge(for display: DisplayInfo, isVirtual: Bool) -> String {
        if isVirtual { return "虚拟镜像中" }
        switch display.overrideStatus {
        case .active: return "原生已生效"
        case .installedPendingReload: return "待重插拔"
        case .notInstalled: return display.isBuiltin ? "原生管理" : "未覆写"
        }
    }

    /// Returns selectable proportional presets ordered left-to-right from Larger Text (smaller logical width) to More Space (larger logical width).
    private func sliderOrderedPresets(for display: DisplayInfo) -> [ProportionalPreset] {
        let all = viewModel.presets(for: display)
        let isVirtual = viewModel.activeVirtualSession(for: display.displayID) != nil
        let ready = all.filter { isVirtual || ScalingCalculator.isPresetAvailableNatively($0, in: display.allModes) }
        let pool = ready.count >= 2 ? ready : all
        return pool.sorted { lhs, rhs in
            if lhs.logicalWidth != rhs.logicalWidth {
                return lhs.logicalWidth < rhs.logicalWidth
            }
            return lhs.logicalHeight < rhs.logicalHeight
        }
    }

    private func syncResolutionSliderToCurrentDisplay() {
        guard let display = viewModel.selectedDisplay else { return }
        let ordered = sliderOrderedPresets(for: display)
        guard !ordered.isEmpty else {
            resolutionSliderIndex = 0
            return
        }

        if let exactIdx = ordered.firstIndex(where: { viewModel.isPresetActive($0, for: display) }) {
            resolutionSliderIndex = Double(exactIdx)
            return
        }

        let currentW = viewModel.activeVirtualSession(for: display.displayID)?.activePreset.logicalWidth
            ?? display.currentMode.logicalWidth
        if let nearest = ordered.enumerated().min(by: {
            abs($0.element.logicalWidth - currentW) < abs($1.element.logicalWidth - currentW)
        }) {
            resolutionSliderIndex = Double(nearest.offset)
        }
    }
}
