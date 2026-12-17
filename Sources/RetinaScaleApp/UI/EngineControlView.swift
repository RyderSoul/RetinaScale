import AppKit
import RetinaScaleCore
import SwiftUI

struct EngineControlView: View {
    @ObservedObject var viewModel: RetinaScaleViewModel
    let display: DisplayInfo

    @State private var showRemoveConfirm: Bool = false

    private var isVirtualActive: Bool {
        viewModel.activeVirtualSession(for: display.displayID) != nil
    }

    var body: some View {
        VStack(spacing: 10) {
            nativeOverrideCard
            virtualHiDPICard
        }
        .confirmationDialog(
            "确认恢复系统默认显示配置？",
            isPresented: $showRemoveConfirm,
            titleVisibility: .visible
        ) {
            Button("移除系统覆写配置", role: .destructive) {
                viewModel.removeNativeOverride()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将请求管理员权限删除 \(OverridePlistService.overrideFilePath(for: display.key))，重新插拔显示器或重启电脑后生效。")
        }
    }

    // MARK: - Card 1: Native Override

    private var nativeOverrideCard: some View {
        let statusInfo = overrideStatusSummary(display.overrideStatus)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "wrench.and.screwdriver")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.tint)
                Text("原生 HiDPI 系统覆写")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("推荐 · 保留高刷 / VRR / HDR")
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                    .foregroundStyle(.tint)
                Spacer()
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(statusInfo.color)
                    .frame(width: 7, height: 7)
                Text(statusInfo.text)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(statusInfo.color)
            }

            Text("目标型号: \(display.key.modelKey) · \(viewModel.capabilities.chipBrand) 最高支持 \(viewModel.capabilities.maxBackingPixelWidth) px 渲染宽度")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .monospacedDigit()

            HStack(spacing: 8) {
                Button {
                    viewModel.installNativeOverride()
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isOperating {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(display.overrideStatus.isInstalled ? "更新覆写档位" : "一键写入原生 HiDPI 覆写")
                    }
                    .frame(maxWidth: .infinity)
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .disabled(display.isBuiltin || viewModel.isOperating)

                Button("预览 Plist") {
                    viewModel.previewNativeOverridePlist()
                }
                .controlSize(.small)
                .buttonStyle(.bordered)

                if display.overrideStatus.isInstalled {
                    Button("恢复系统默认") {
                        showRemoveConfirm = true
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .disabled(viewModel.isOperating)
                }
            }

            if display.isBuiltin {
                Text("内建视网膜屏幕已由 macOS 原生管理，无需写入外接覆写文件。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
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

    // MARK: - Card 2: Instant Virtual HiDPI

    private var virtualHiDPICard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.purple)
                Text("即时虚拟屏 HiDPI")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("免密码 · 免重启体验")
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.purple.opacity(0.14)))
                    .foregroundStyle(.purple)
                Spacer()
            }

            Text("适用于刚接入新显示器立即预览清晰缩放，或部分扩展坞不识别系统覆写时应急使用。虚拟镜像模式下高刷与 HDR 可能受限。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !VirtualHiDPIService.isSupported {
                Text("当前系统未暴露 CGVirtualDisplay 接口，暂不可用。")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }

            Button {
                viewModel.toggleVirtualHiDPI()
            } label: {
                Text(isVirtualActive ? "停止虚拟 HiDPI 并恢复物理屏" : "开启即时虚拟 HiDPI")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .tint(isVirtualActive ? .orange : .purple)
            .disabled(!VirtualHiDPIService.isSupported || display.isBuiltin)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isVirtualActive ? Color.purple.opacity(0.6) : Color.secondary.opacity(0.18), lineWidth: 1)
        )
    }

    private func overrideStatusSummary(_ status: NativeOverrideStatus) -> (text: String, color: Color) {
        switch status {
        case .notInstalled:
            return ("未配置系统覆写", .secondary)
        case .installedPendingReload(_, let count):
            return ("已写入（\(count) 项），待重插拔或重启生效", .orange)
        case .active(_, let count):
            return ("原生 HiDPI 已生效（\(count) 项）", .green)
        }
    }
}

struct PlistPreviewSheetView: View {
    let payload: PlistPreviewPayload
    @Environment(\.dismiss) private var dismiss
    @State private var copied: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Override Plist 预览 · \(payload.displayName)")
                        .font(.system(size: 14, weight: .semibold))
                    Text("目标路径: \(payload.targetPath)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Spacer()
            }

            ScrollView {
                Text(payload.xmlContent)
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
                if payload.installedXML != nil {
                    Text("磁盘中已有已安装的覆写文件")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(copied ? "已复制" : "复制 XML") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(payload.xmlContent, forType: .string)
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
        .frame(width: 520, height: 420)
    }
}
