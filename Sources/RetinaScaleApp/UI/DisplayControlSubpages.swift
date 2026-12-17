import AppKit
import RetinaScaleCore
import SwiftUI

// MARK: - Refresh Rate Subpage

struct RefreshRateSubpageView: View {
    @ObservedObject var viewModel: RetinaScaleViewModel
    let display: DisplayInfo

    private var isVirtualActive: Bool {
        viewModel.activeVirtualSession(for: display.displayID) != nil
    }

    var body: some View {
        VStack(spacing: 10) {
            ControlSectionCard {
                HStack {
                    Text("当前刷新率")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(display.currentMode.refreshRateLabel)
                        .font(.system(size: 12.5, weight: .semibold))
                        .monospacedDigit()
                }
                if isVirtualActive {
                    Text("当前处于虚拟屏镜像模式，刷新率受镜像链路限制；请使用原生 HiDPI 覆写以保留完整高刷。")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
            }

            ControlSectionCard {
                Text("可用刷新率")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                if display.supportedRefreshRates.isEmpty {
                    Text("系统未报告额外可选刷新率。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 4) {
                        ForEach(display.supportedRefreshRates, id: \.self) { hz in
                            let isSelected = abs(display.currentMode.refreshRate - hz) < 0.25 && !isVirtualActive
                            let label = abs(hz - hz.rounded()) < 0.05 ? "\(Int(hz.rounded())) Hz" : String(format: "%.1f Hz", hz)
                            SelectableListItemRow(
                                title: label,
                                subtitle: hz >= 120 ? "高刷流畅" : (abs(hz - 60) < 1 ? "标准刷新率" : nil),
                                isSelected: isSelected
                            ) {
                                viewModel.applyRefreshRate(hz)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Color Mode Subpage

struct ColorModeSubpageView: View {
    @ObservedObject var viewModel: RetinaScaleViewModel
    let display: DisplayInfo

    @State private var showAllResolutions: Bool = false

    private var snapshot: ColorModeSnapshot {
        viewModel.colorModeSnapshot(for: display)
    }

    private var isVirtualActive: Bool {
        viewModel.activeVirtualSession(for: display.displayID) != nil
    }

    private var displayedModes: [DisplayColorMode] {
        if showAllResolutions {
            var seen = Set<String>()
            return snapshot.availableModes.filter { seen.insert($0.id).inserted }
        }
        return snapshot.modesForNativeResolution(
            nativeWidth: display.nativePixelWidth,
            nativeHeight: display.nativePixelHeight
        )
    }

    var body: some View {
        VStack(spacing: 10) {
            ControlSectionCard {
                HStack {
                    Text("当前链路色彩模式")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if snapshot.isHDREnabled {
                        Text("HDR 已开启")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.indigo.opacity(0.16)))
                            .foregroundStyle(.indigo)
                    }
                }

                if let cur = snapshot.currentMode {
                    Text(cur.title)
                        .font(.system(size: 13, weight: .semibold))
                    Text("\(cur.subtitle)\(cur.rawFormat.isEmpty ? "" : " · \(cur.rawFormat)")")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else {
                    Text("当前显示器未暴露可读取的硬件链路色彩模式。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                if isVirtualActive {
                    Text("虚拟屏镜像期间无法修改物理色彩模式，请先停止虚拟 HiDPI。")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
            }

            if snapshot.supportsHDR {
                ControlSectionCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("启用 HDR 模式")
                                .font(.system(size: 12.5, weight: .medium))
                            Text("在当前分辨率下切换 SDR 与 HDR10 输出")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { snapshot.isHDREnabled },
                            set: { _ in viewModel.toggleHDR(for: display) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .disabled(isVirtualActive)
                    }
                }
            }

            ControlSectionCard {
                HStack {
                    Text("可选色彩模式（\(displayedModes.count) 项）")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if snapshot.availableModes.count > displayedModes.count || showAllResolutions {
                        Toggle("显示全部时序", isOn: $showAllResolutions)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 10.5))
                    }
                }

                if displayedModes.isEmpty {
                    Text("未枚举到额外可选色彩模式（内建固定面板通常由参考模式管理）。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 4) {
                        ForEach(displayedModes) { mode in
                            let isCurrent = snapshot.currentMode?.id == mode.id
                            SelectableListItemRow(
                                title: mode.title,
                                subtitle: "\(mode.subtitle)\(mode.rawFormat.isEmpty ? "" : " · \(mode.rawFormat)")",
                                badge: mode.dynamicRange.isHDR ? "HDR" : nil,
                                badgeColor: .indigo,
                                isSelected: isCurrent
                            ) {
                                viewModel.applyColorMode(mode, for: display)
                            }
                            .disabled(isVirtualActive)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Color Profile Subpage (External ICC + Built-in XDR Reference Modes)

struct ColorProfileSubpageView: View {
    @ObservedObject var viewModel: RetinaScaleViewModel
    let display: DisplayInfo

    private var state: ColorProfileState {
        viewModel.colorProfileState(for: display)
    }

    var body: some View {
        VStack(spacing: 10) {
            ControlSectionCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.usesReferenceModes ? "当前 Apple 参考模式" : "当前颜色描述文件")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text(state.activeProfileName)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(2)
                    }
                    Spacer()
                }

                if !state.usesReferenceModes {
                    HStack(spacing: 8) {
                        Button("恢复出厂默认") {
                            viewModel.resetToFactoryColorProfile(for: display)
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                        .disabled(state.factoryProfilePath == nil)

                        Button("导入 .icc 文件…") {
                            viewModel.importCustomICCProfile(for: display)
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                    }
                }
            }

            if state.usesReferenceModes {
                ControlSectionCard {
                    Text("参考模式（Reference Modes · \(state.referencePresets.count) 项）")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    VStack(spacing: 4) {
                        ForEach(state.referencePresets) { preset in
                            SelectableListItemRow(
                                title: preset.name,
                                subtitle: preset.descriptionText.isEmpty ? nil : preset.descriptionText,
                                isSelected: preset.isActive
                            ) {
                                viewModel.applyReferencePreset(preset, for: display)
                            }
                        }
                    }
                }
            } else {
                ControlSectionCard {
                    Text("已安装的颜色描述文件（\(state.availableProfiles.count) 项）")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    if state.availableProfiles.isEmpty {
                        Text("未枚举到可用 ICC 描述文件，可点击上方按钮导入 .icc 文件。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 4) {
                            ForEach(state.availableProfiles) { profile in
                                SelectableListItemRow(
                                    title: profile.name,
                                    subtitle: profile.isFactory ? "显示器出厂 EDID 配置" : (profile.isSystem ? "系统内置" : "用户/校色文件"),
                                    badge: profile.isFactory ? "出厂" : nil,
                                    badgeColor: .green,
                                    isSelected: profile.isActive
                                ) {
                                    viewModel.applyICCProfile(profile, for: display)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Rotation Subpage

struct RotationSubpageView: View {
    @ObservedObject var viewModel: RetinaScaleViewModel
    let display: DisplayInfo

    private var current: DisplayRotation {
        viewModel.currentRotation(for: display)
    }

    var body: some View {
        VStack(spacing: 10) {
            ControlSectionCard {
                Text("屏幕旋转方向")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                if !viewModel.canRotate(display) {
                    Text("当前显示器不支持软件旋转。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 4) {
                        ForEach(DisplayRotation.allCases) { rot in
                            SelectableListItemRow(
                                title: rot.displayName,
                                subtitle: rot == .standard ? "默认横向" : (rot == .rotated180 ? "倒置" : "竖屏方向"),
                                isSelected: current == rot
                            ) {
                                viewModel.applyRotation(rot, for: display)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Image Adjustment Subpage (DDC Contrast + Software Dimming / Gamma)

struct ImageAdjustmentSubpageView: View {
    @ObservedObject var viewModel: RetinaScaleViewModel
    let display: DisplayInfo

    private var ddc: DDCDisplayState {
        viewModel.ddcState(for: display)
    }

    private var software: SoftwareImageAdjustment {
        viewModel.softwareAdjustment(for: display)
    }

    var body: some View {
        VStack(spacing: 10) {
            if !display.isBuiltin {
                ControlSectionCard {
                    HStack {
                        Text("硬件 DDC/CI 图像控制")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            viewModel.probeDDC(for: display, force: true)
                        } label: {
                            Text(viewModel.isProbingDDC(for: display) ? "探测中…" : "重新探测")
                                .font(.system(size: 10.5))
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)
                        .disabled(viewModel.isProbingDDC(for: display))
                    }

                    if ddc.supportsContrast {
                        ControlCenterSliderRow(
                            title: "硬件对比度 (VCP 0x12)",
                            badgeText: "DDC",
                            valueText: "\(ddc.contrast?.percent ?? 50)%",
                            systemImage: "circle.lefthalf.filled",
                            isIconActive: true,
                            isEnabled: true,
                            range: 0...100,
                            step: 1,
                            value: Binding(
                                get: { Double(ddc.contrast?.percent ?? 50) },
                                set: { viewModel.setDDCContrastPercent(Int($0.rounded()), for: display) }
                            )
                        )
                    } else {
                        Text(ddc.lastError ?? "当前显示器未响应 DDC 对比度（0x12），以下软件图像调节仍可随时使用。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            ControlSectionCard {
                HStack {
                    Text("软件调光与 Gamma 微调")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("恢复默认") {
                        viewModel.resetImageAdjustments(for: display)
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                    .disabled(software.isDefault)
                }

                ControlCenterSliderRow(
                    title: "软件亮度",
                    badgeText: "Gamma LUT",
                    valueText: "\(Int((software.brightness * 100).rounded()))%",
                    systemImage: "sun.min",
                    isIconActive: true,
                    isEnabled: true,
                    range: 15...100,
                    step: 1,
                    value: Binding(
                        get: { (software.brightness * 100).rounded() },
                        set: { newPct in
                            var adj = software
                            adj.brightness = SoftwareImageAdjustment.clamp(newPct / 100.0, min: 0.15, max: 1.0)
                            viewModel.setSoftwareAdjustment(adj, for: display)
                        }
                    )
                )

                ControlCenterSliderRow(
                    title: "软件对比度",
                    badgeText: nil,
                    valueText: String(format: "%.2f×", software.contrast),
                    systemImage: "circle.righthalf.filled",
                    isIconActive: true,
                    isEnabled: true,
                    range: 0.70...1.30,
                    step: 0.02,
                    value: Binding(
                        get: { software.contrast },
                        set: { newVal in
                            var adj = software
                            adj.contrast = SoftwareImageAdjustment.clamp(newVal, min: 0.70, max: 1.30)
                            viewModel.setSoftwareAdjustment(adj, for: display)
                        }
                    )
                )

                ControlCenterSliderRow(
                    title: "Gamma 系数",
                    badgeText: nil,
                    valueText: String(format: "%.2f", software.gamma),
                    systemImage: "wand.and.rays",
                    isIconActive: true,
                    isEnabled: true,
                    range: 0.70...1.30,
                    step: 0.02,
                    value: Binding(
                        get: { software.gamma },
                        set: { newVal in
                            var adj = software
                            adj.gamma = SoftwareImageAdjustment.clamp(newVal, min: 0.70, max: 1.30)
                            viewModel.setSoftwareAdjustment(adj, for: display)
                        }
                    )
                )

                Text("软件调节通过 CoreGraphics LUT 实现，退出 RetinaScale 时会自动恢复默认线性输出。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - DDC Input Source Subpage

struct InputSourceSubpageView: View {
    @ObservedObject var viewModel: RetinaScaleViewModel
    let display: DisplayInfo

    @State private var customHexText: String = ""

    private var ddc: DDCDisplayState {
        viewModel.ddcState(for: display)
    }

    var body: some View {
        VStack(spacing: 10) {
            ControlSectionCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("DDC/CI 通道状态")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text(ddc.supportsAnyHardwareControl
                             ? "已就绪（总线 \(ddc.busIdentifier ?? "-")）"
                             : "未检测到 DDC 响应（总线 \(ddc.busIdentifier ?? "-")）")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(ddc.supportsAnyHardwareControl ? Color.green : Color.orange)
                    }
                    Spacer()
                    Button(viewModel.isProbingDDC(for: display) ? "探测中…" : "重新探测") {
                        viewModel.probeDDC(for: display, force: true)
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .disabled(viewModel.isProbingDDC(for: display))
                }

                if let err = ddc.lastError, !ddc.supportsAnyHardwareControl {
                    Text("\(err)。注：M1/M1 Pro 机身自带 HDMI 口常屏蔽标准 I2C，使用 USB-C / DP 连接支持 DDC 的显示器时可正常切换。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }

            ControlSectionCard {
                Text("常用输入源（VCP 0x60）")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                VStack(spacing: 4) {
                    ForEach(DDCInputSource.standardSources) { src in
                        let isCurrent = ddc.currentInputSource == Int(src.code)
                        SelectableListItemRow(
                            title: src.name,
                            subtitle: String(format: "MCCS 0x%02X (%d)", src.code, src.code),
                            isSelected: isCurrent
                        ) {
                            viewModel.setDDCInputSource(src.code, for: display)
                        }
                        .disabled(!ddc.isBusAvailable)
                    }
                }
            }

            ControlSectionCard {
                Text("发送自定义输入源编码（十六进制，如 1B 或 11）")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    TextField("例如 1B", text: $customHexText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                    Button("发送") {
                        let cleaned = customHexText
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .replacingOccurrences(of: "0x", with: "")
                            .replacingOccurrences(of: "0X", with: "")
                        if let code = UInt16(cleaned, radix: 16) {
                            viewModel.setDDCInputSource(code, for: display)
                        } else {
                            viewModel.showBanner(.warning, "请输入合法的十六进制 VCP 输入源值（例如 11、0F、1B）。")
                        }
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .disabled(!ddc.isBusAvailable || customHexText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

// MARK: - Config Protection Subpage

struct ConfigProtectionSubpageView: View {
    @ObservedObject var viewModel: RetinaScaleViewModel
    let display: DisplayInfo

    private var profile: MonitorProfile {
        viewModel.currentProfile(for: display)
    }

    private var protection: ConfigProtectionSettings {
        profile.configProtection
    }

    var body: some View {
        VStack(spacing: 10) {
            ControlSectionCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("启用配置保护")
                            .font(.system(size: 13, weight: .semibold))
                        Text("重连显示器或休眠唤醒后自动核对并恢复已保存的偏好设置")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { protection.enabled },
                        set: { enabled in
                            viewModel.updateConfigProtection({ $0.enabled = enabled }, for: display)
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }

            ControlSectionCard {
                Text("受保护项")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                protectionToggle(
                    title: "分辨率与 HiDPI",
                    detail: profile.preferredLogicalWidth.flatMap { w in
                        profile.preferredLogicalHeight.map { "\(w)×\($0) \(profile.preferredHiDPI ? "HiDPI" : "LoDPI")" }
                    } ?? "尚未记录偏好分辨率",
                    isOn: Binding(
                        get: { protection.protectResolution },
                        set: { v in viewModel.updateConfigProtection({ $0.protectResolution = v }, for: display) }
                    ),
                    disabled: !protection.enabled || display.isBuiltin
                )

                Divider()

                protectionToggle(
                    title: "刷新率",
                    detail: profile.preferredRefreshRate.map { "\(Int($0.rounded())) Hz" } ?? "跟随当前最高刷新率",
                    isOn: Binding(
                        get: { protection.protectRefreshRate },
                        set: { v in viewModel.updateConfigProtection({ $0.protectRefreshRate = v }, for: display) }
                    ),
                    disabled: !protection.enabled || display.isBuiltin
                )

                Divider()

                protectionToggle(
                    title: "色彩模式（RGB / YCbCr / HDR）",
                    detail: profile.preferredColorSignature ?? "切换过色彩模式后自动记录",
                    isOn: Binding(
                        get: { protection.protectColorMode },
                        set: { v in viewModel.updateConfigProtection({ $0.protectColorMode = v }, for: display) }
                    ),
                    disabled: !protection.enabled
                )

                Divider()

                protectionToggle(
                    title: "颜色描述文件 / 参考模式",
                    detail: profile.preferredColorProfilePath.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
                        ?? (profile.preferredReferencePresetIndex != nil ? "已记录参考模式" : "切换过颜色配置后自动记录"),
                    isOn: Binding(
                        get: { protection.protectColorProfile },
                        set: { v in viewModel.updateConfigProtection({ $0.protectColorProfile = v }, for: display) }
                    ),
                    disabled: !protection.enabled
                )
            }

            Button {
                viewModel.applyProtectedSettingsIfNeeded(forceReapply: true)
            } label: {
                Text("立即核对并恢复受保护配置")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
            .disabled(!protection.enabled)
        }
    }

    private func protectionToggle(
        title: String,
        detail: String,
        isOn: Binding<Bool>,
        disabled: Bool
    ) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .toggleStyle(.checkbox)
        .disabled(disabled)
        .opacity(disabled ? 0.55 : 1.0)
    }
}

// MARK: - Shared Selectable Row

struct SelectableListItemRow: View {
    let title: String
    var subtitle: String? = nil
    var badge: String? = nil
    var badgeColor: Color = .accentColor
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(title)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if let badge, !badge.isEmpty {
                            Text(badge)
                                .font(.system(size: 9.5, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(badgeColor.opacity(0.15)))
                                .foregroundStyle(badgeColor)
                        }
                    }

                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .monospacedDigit()
                    }
                }

                Spacer(minLength: 4)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isSelected
                        ? Color.accentColor.opacity(0.13)
                        : (isHovered ? Color.primary.opacity(0.06) : Color(nsColor: .windowBackgroundColor).opacity(0.45))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.65) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
