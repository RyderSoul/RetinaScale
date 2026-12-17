import AppKit
import RetinaScaleCore
import SwiftUI

struct ScalingPresetsView: View {
    @ObservedObject var viewModel: RetinaScaleViewModel
    let display: DisplayInfo

    @State private var sliderZoomPercent: Double = 125
    @State private var showAllRawModes: Bool = false

    private var presets: [ProportionalPreset] {
        viewModel.presets(for: display)
    }

    private var profile: MonitorProfile {
        viewModel.currentProfile(for: display)
    }

    private var isVirtualActive: Bool {
        viewModel.activeVirtualSession(for: display.displayID) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader
            proportionalSliderCard
            presetsGrid

            if display.supportedRefreshRates.count > 1 {
                refreshRateSection
            }

            rawModesDisclosure
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.18), lineWidth: 1)
        )
    }

    private var sectionHeader: some View {
        HStack {
            Text("等比例 HiDPI 缩放")
                .font(.system(size: 13, weight: .semibold))
            Spacer()
            Button {
                viewModel.showCustomEditorSheet = true
            } label: {
                Label("自定义缩放比例", systemImage: "slider.horizontal.3")
                    .font(.system(size: 11))
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
        }
    }

    private var proportionalSliderCard: some View {
        let zoomInt = Int(sliderZoomPercent.rounded())
        let previewPreset = ScalingCalculator.presetForZoomPercent(
            zoomInt,
            nativeWidth: display.nativePixelWidth,
            nativeHeight: display.nativePixelHeight,
            maxBackingWidth: viewModel.capabilities.maxBackingPixelWidth,
            maxBackingHeight: viewModel.capabilities.maxBackingPixelHeight
        )
        let rawLogicalW = Int((Double(display.nativePixelWidth) / (Double(zoomInt) / 100.0)).rounded())
        let rawLogicalH = Int((Double(display.nativePixelHeight) / (Double(zoomInt) / 100.0)).rounded())
        let targetW = previewPreset?.logicalWidth ?? rawLogicalW
        let targetH = previewPreset?.logicalHeight ?? rawLogicalH
        let ratioError = ScalingCalculator.aspectRatioErrorPercent(
            logicalWidth: targetW,
            logicalHeight: targetH,
            nativeWidth: display.nativePixelWidth,
            nativeHeight: display.nativePixelHeight
        )
        let exceedsLimit = previewPreset == nil

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("等比例滑块调节")
                    .font(.system(size: 11.5, weight: .medium))
                Spacer()
                Text(verbatim: "\(zoomInt)% · \(targetW)×\(targetH)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(exceedsLimit ? Color.orange : Color.primary)
            }

            Slider(value: $sliderZoomPercent, in: 100...250, step: 5)
                .controlSize(.small)

            HStack(spacing: 8) {
                Text(verbatim: "2x 渲染 \(targetW * 2)×\(targetH * 2) · 比例误差 \(String(format: "%.2f", ratioError))%")
                    .font(.system(size: 10.5))
                    .foregroundStyle(exceedsLimit ? Color.orange : Color.secondary)
                    .monospacedDigit()

                Spacer()

                Button("加入档位") {
                    viewModel.addCustomZoomPercent(zoomInt)
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)
                .disabled(exceedsLimit)

                Button("应用") {
                    if let previewPreset {
                        viewModel.applyPreset(previewPreset)
                    } else {
                        viewModel.showBanner(.warning, "当前滑块比例 \(zoomInt)% 所需渲染像素超出本机硬件上限。")
                    }
                }
                .controlSize(.mini)
                .buttonStyle(.borderedProminent)
                .disabled(exceedsLimit)
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.65))
        )
    }

    private var presetsGrid: some View {
        let columns = [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8)
        ]

        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(presets) { preset in
                presetCard(preset)
            }
        }
    }

    private func presetCard(_ preset: ProportionalPreset) -> some View {
        let isActive = viewModel.isPresetActive(preset, for: display)
        let isNativeReady = ScalingCalculator.isPresetAvailableNatively(preset, in: display.allModes)
        let exceedsLimit = preset.backingWidth > viewModel.capabilities.maxBackingPixelWidth ||
            preset.backingHeight > viewModel.capabilities.maxBackingPixelHeight

        let statusDotColor: Color
        let statusText: String
        if exceedsLimit {
            statusDotColor = .orange
            statusText = "超渲染上限"
        } else if isVirtualActive {
            statusDotColor = .purple
            statusText = "虚拟屏即时切换"
        } else if isNativeReady {
            statusDotColor = .green
            statusText = "原生可用"
        } else {
            statusDotColor = .secondary
            statusText = "待写入覆写"
        }

        let isRemovableCustom = preset.isCustom
        let shortTag: String = {
            let prefix = "\(preset.uiScalePercent)%"
            if preset.label.hasPrefix(prefix) {
                return preset.label.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            }
            return preset.label
        }()

        return Button {
            viewModel.applyPreset(preset)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text("\(preset.uiScalePercent)%")
                        .font(.system(size: 13, weight: .bold))
                        .monospacedDigit()

                    if !shortTag.isEmpty {
                        Text(shortTag)
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                Capsule()
                                    .fill(Color.secondary.opacity(0.14))
                            )
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: isRemovableCustom ? 18 : 2)
                }

                Text(preset.resolutionText)
                    .font(.system(size: 12.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.primary)

                HStack(spacing: 4) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 6, height: 6)
                    Text(statusText)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isActive ? Color.accentColor.opacity(0.13) : Color(nsColor: .windowBackgroundColor).opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isActive ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: isActive ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if isRemovableCustom {
                Button {
                    viewModel.removeCustomPreset(preset)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(6)
                }
                .buttonStyle(.plain)
                .help("删除此自定义档位")
            }
        }
    }

    private var refreshRateSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("刷新率")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(display.supportedRefreshRates, id: \.self) { hz in
                        let isSelected = abs(display.currentMode.refreshRate - hz) < 0.25 && !isVirtualActive
                        let label = abs(hz - hz.rounded()) < 0.05 ? "\(Int(hz.rounded())) Hz" : String(format: "%.1f Hz", hz)

                        Button {
                            viewModel.applyRefreshRate(hz)
                        } label: {
                            Text(label)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                .monospacedDigit()
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(isSelected ? Color.accentColor.opacity(0.18) : Color(nsColor: .windowBackgroundColor).opacity(0.6))
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.22), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.top, 2)
    }

    private var rawModesDisclosure: some View {
        let usableModes = display.allModes
            .filter(\.isUsableForDesktopGUI)
            .sorted { lhs, rhs in
                if lhs.isHiDPI != rhs.isHiDPI { return lhs.isHiDPI && !rhs.isHiDPI }
                if lhs.logicalWidth != rhs.logicalWidth { return lhs.logicalWidth > rhs.logicalWidth }
                return lhs.refreshRate > rhs.refreshRate
            }

        return DisclosureGroup("查看系统全部原生模式（含 LoDPI，共 \(usableModes.count) 项）", isExpanded: $showAllRawModes) {
            VStack(spacing: 4) {
                ForEach(usableModes) { mode in
                    let isCurrent = mode.ioDisplayModeID == display.currentMode.ioDisplayModeID && !isVirtualActive
                    Button {
                        viewModel.applyRawMode(mode)
                    } label: {
                        HStack(spacing: 6) {
                            Text(mode.resolutionLabel)
                                .font(.system(size: 11.5, weight: isCurrent ? .semibold : .regular))
                                .monospacedDigit()
                            Text(mode.isHiDPI ? "HiDPI" : "LoDPI")
                                .font(.system(size: 9.5, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule()
                                        .fill((mode.isHiDPI ? Color.green : Color.orange).opacity(0.15))
                                )
                                .foregroundStyle(mode.isHiDPI ? Color.green : Color.orange)

                            Spacer()

                            Text("渲染 \(mode.backingLabel)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()

                            Text(mode.refreshRateLabel)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .frame(width: 52, alignment: .trailing)

                            if isCurrent {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.tint)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isCurrent ? Color.accentColor.opacity(0.12) : Color(nsColor: .windowBackgroundColor).opacity(0.45))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 6)
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(.secondary)
    }
}
