import AppKit
import RetinaScaleCore
import SwiftUI

struct CustomPresetEditorView: View {
    enum Mode: Int {
        case percent = 0
        case dimensions = 1
    }

    @ObservedObject var viewModel: RetinaScaleViewModel
    let display: DisplayInfo
    @Environment(\.dismiss) private var dismiss

    @State private var mode: Mode = .percent
    @State private var percentValue: Double = 135
    @State private var percentText: String = "135"
    @State private var customWidthText: String = ""
    @State private var customHeightText: String = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自定义 HiDPI 缩放档位")
                        .font(.system(size: 14.5, weight: .semibold))
                    Text("\(display.name) · 原生 \(display.nativePixelWidth)×\(display.nativePixelHeight) (\(display.aspectRatioLabel))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
            }

            Picker("创建方式", selection: $mode) {
                Text("按等比例放大百分比").tag(Mode.percent)
                Text("自定义宽高").tag(Mode.dimensions)
            }
            .pickerStyle(.segmented)

            if mode == .percent {
                percentEditor
            } else {
                dimensionEditor
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.red)
            }

            Spacer()

            HStack {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .buttonStyle(.bordered)

                Button("保存档位") {
                    saveAndClose()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 400, height: 320)
        .onAppear {
            let initialW = max(800, Int((Double(display.nativePixelWidth) / 1.25).rounded()))
            let initialH = max(600, Int((Double(display.nativePixelHeight) / 1.25).rounded()))
            customWidthText = "\(initialW)"
            customHeightText = "\(initialH)"
        }
    }

    private var percentEditor: some View {
        let zoomInt = min(250, max(100, Int(percentValue.rounded())))
        let preview = ScalingCalculator.presetForZoomPercent(
            zoomInt,
            nativeWidth: display.nativePixelWidth,
            nativeHeight: display.nativePixelHeight,
            maxBackingWidth: viewModel.capabilities.maxBackingPixelWidth,
            maxBackingHeight: viewModel.capabilities.maxBackingPixelHeight
        )

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("放大比例")
                    .font(.system(size: 12))
                Slider(value: $percentValue, in: 100...250, step: 1)
                    .onChange(of: percentValue) { _, newValue in
                        percentText = "\(Int(newValue.rounded()))"
                        errorMessage = nil
                    }
                TextField("100-250", text: $percentText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 58)
                    .monospacedDigit()
                    .onChange(of: percentText) { _, newValue in
                        if let parsed = Int(newValue.trimmingCharacters(in: .whitespaces)),
                           (100...250).contains(parsed) {
                            percentValue = Double(parsed)
                            errorMessage = nil
                        }
                    }
                Text("%")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            if let preview {
                let err = ScalingCalculator.aspectRatioErrorPercent(
                    logicalWidth: preview.logicalWidth,
                    logicalHeight: preview.logicalHeight,
                    nativeWidth: display.nativePixelWidth,
                    nativeHeight: display.nativePixelHeight
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text("等效逻辑分辨率: \(preview.resolutionText)")
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                    Text("2x 渲染像素: \(preview.backingText) · 比例误差: \(String(format: "%.2f", err))%")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
            } else {
                Text("当前比例计算出的 2x 渲染像素超出本机硬件上限（最大宽度 \(viewModel.capabilities.maxBackingPixelWidth) px）。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
            }
        }
    }

    private var dimensionEditor: some View {
        let parsedW = Int(customWidthText.trimmingCharacters(in: .whitespaces))
        let parsedH = Int(customHeightText.trimmingCharacters(in: .whitespaces))
        let validation: Result<ProportionalPreset, RetinaScaleError>? = {
            guard let w = parsedW, let h = parsedH else { return nil }
            return ScalingCalculator.validateCustomResolution(
                logicalWidth: w,
                logicalHeight: h,
                nativeWidth: display.nativePixelWidth,
                nativeHeight: display.nativePixelHeight,
                maxBackingWidth: viewModel.capabilities.maxBackingPixelWidth,
                maxBackingHeight: viewModel.capabilities.maxBackingPixelHeight
            )
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("逻辑宽度")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("例如 2048", text: $customWidthText)
                        .textFieldStyle(.roundedBorder)
                        .monospacedDigit()
                }

                Text("×")
                    .font(.system(size: 14, weight: .medium))
                    .padding(.top, 16)

                VStack(alignment: .leading, spacing: 4) {
                    Text("逻辑高度")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("例如 1280", text: $customHeightText)
                        .textFieldStyle(.roundedBorder)
                        .monospacedDigit()
                }

                Spacer()

                Button("按比例补齐高度") {
                    if let w = parsedW, w > 0, display.nativePixelWidth > 0 {
                        let rawH = Int((Double(w) * Double(display.nativePixelHeight) / Double(display.nativePixelWidth)).rounded())
                        let evenH = max(500, ((rawH + 1) / 2) * 2)
                        customHeightText = "\(evenH)"
                    }
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .padding(.top, 16)
            }

            if let validation {
                switch validation {
                case .success(let preset):
                    let err = ScalingCalculator.aspectRatioErrorPercent(
                        logicalWidth: preset.logicalWidth,
                        logicalHeight: preset.logicalHeight,
                        nativeWidth: display.nativePixelWidth,
                        nativeHeight: display.nativePixelHeight
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        Text("校验通过 · 等效缩放 \(preset.uiScalePercent)% · 2x 渲染 \(preset.backingText)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.green)
                            .monospacedDigit()
                        Text("宽高比误差: \(String(format: "%.2f", err))%\(err > 2.0 ? "（非标准比例，可能出现轻微黑边或拉伸）" : "（等比例无变形）")")
                            .font(.system(size: 11))
                            .foregroundStyle(err > 2.0 ? Color.orange : Color.secondary)
                            .monospacedDigit()
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                case .failure(let err):
                    Text(err.localizedDescription)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private func saveAndClose() {
        switch mode {
        case .percent:
            guard let zoom = Int(percentText.trimmingCharacters(in: .whitespaces)),
                  (100...250).contains(zoom) else {
                errorMessage = "请输入 100 到 250 之间的整数百分比。"
                return
            }
            guard ScalingCalculator.presetForZoomPercent(
                zoom,
                nativeWidth: display.nativePixelWidth,
                nativeHeight: display.nativePixelHeight,
                maxBackingWidth: viewModel.capabilities.maxBackingPixelWidth,
                maxBackingHeight: viewModel.capabilities.maxBackingPixelHeight
            ) != nil else {
                errorMessage = "该缩放比例超出本机硬件渲染上限，请调高百分比或改用原生档位。"
                return
            }
            viewModel.addCustomZoomPercent(zoom)
            dismiss()

        case .dimensions:
            guard let w = Int(customWidthText.trimmingCharacters(in: .whitespaces)),
                  let h = Int(customHeightText.trimmingCharacters(in: .whitespaces)) else {
                errorMessage = "请输入有效的整数宽度和高度。"
                return
            }
            switch viewModel.addCustomResolution(width: w, height: h) {
            case .success:
                dismiss()
            case .failure(let err):
                errorMessage = err.localizedDescription
            }
        }
    }
}

struct DiagnosticsSheetView: View {
    @ObservedObject var viewModel: RetinaScaleViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var reportText: String = ""
    @State private var copied: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("系统与显示器诊断信息")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("刷新") {
                    reportText = viewModel.buildDiagnosticReport()
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            }

            ScrollView {
                Text(reportText)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
            )

            HStack {
                Spacer()
                Button(copied ? "已复制" : "复制诊断信息") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(reportText, forType: .string)
                    copied = true
                }
                .buttonStyle(.bordered)

                Button("关闭") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 540, height: 440)
        .onAppear {
            reportText = viewModel.buildDiagnosticReport()
        }
    }
}
