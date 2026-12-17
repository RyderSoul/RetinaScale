import AppKit
import CoreGraphics
import SwiftUI

enum OSDHudKind {
    case volume(percent: Int, isMuted: Bool)
    case brightness(percent: Int, badge: String)

    var symbolName: String {
        switch self {
        case .volume(let percent, let isMuted):
            if isMuted || percent <= 0 { return "speaker.slash.fill" }
            if percent < 34 { return "speaker.wave.1.fill" }
            if percent < 67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        case .brightness(let percent, _):
            return percent <= 20 ? "sun.min.fill" : "sun.max.fill"
        }
    }

    var fillFraction: Double {
        switch self {
        case .volume(let percent, let isMuted):
            return isMuted ? 0.0 : Double(max(0, min(100, percent))) / 100.0
        case .brightness(let percent, _):
            return Double(max(0, min(100, percent))) / 100.0
        }
    }

    var valueText: String {
        switch self {
        case .volume(let percent, let isMuted):
            return isMuted ? "静音" : "\(percent)%"
        case .brightness(let percent, let badge):
            return "\(percent)% · \(badge)"
        }
    }
}

/// Non-activating macOS HUD window shown on the target display when adjusting DDC volume or external brightness via keyboard keys.
@MainActor
final class OSDHudController {
    static let shared = OSDHudController()

    private var panel: NSPanel?
    private var hostingView: NSHostingView<OSDHudContentView>?
    private var dismissTask: Task<Void, Never>?

    private init() {}

    func show(kind: OSDHudKind, displayName: String, on displayID: CGDirectDisplayID) {
        let hudSize = NSSize(width: 200, height: 200)
        let content = OSDHudContentView(kind: kind, displayName: displayName)

        let panel = ensurePanel(size: hudSize)
        if let hostingView {
            hostingView.rootView = content
        } else {
            let hosting = NSHostingView(rootView: content)
            hosting.frame = NSRect(origin: .zero, size: hudSize)
            panel.contentView = hosting
            self.hostingView = hosting
        }

        positionPanel(panel, size: hudSize, on: displayID)

        dismissTask?.cancel()
        panel.alphaValue = 1.0
        panel.orderFrontRegardless()

        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_250_000_000)
            guard !Task.isCancelled else { return }
            self?.fadeOut()
        }
    }

    private func ensurePanel(size: NSSize) -> NSPanel {
        if let existing = panel {
            return existing
        }
        let p = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        p.hidesOnDeactivate = false
        self.panel = p
        return p
    }

    private func positionPanel(_ panel: NSPanel, size: NSSize, on displayID: CGDirectDisplayID) {
        let screen = screenForDisplayID(displayID) ?? NSScreen.main ?? NSScreen.screens.first
        guard let frame = screen?.visibleFrame else { return }
        let x = frame.midX - size.width * 0.5
        let y = frame.minY + max(80, frame.height * 0.14)
        panel.setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height), display: true)
    }

    private func screenForDisplayID(_ displayID: CGDirectDisplayID) -> NSScreen? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return NSScreen.screens.first { screen in
            (screen.deviceDescription[key] as? NSNumber)?.uint32Value == displayID
        }
    }

    private func fadeOut() {
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.28
            panel.animator().alphaValue = 0.0
        } completionHandler: {
            Task { @MainActor in
                if panel.alphaValue < 0.05 {
                    panel.orderOut(nil)
                }
            }
        }
    }
}

private struct OSDHudContentView: View {
    let kind: OSDHudKind
    let displayName: String

    private let segmentCount = 16

    var body: some View {
        ZStack {
            VisualEffectBackdrop(material: .hudWindow, blendingMode: .behindWindow)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                )

            VStack(spacing: 12) {
                Spacer(minLength: 6)

                Image(systemName: kind.symbolName)
                    .font(.system(size: 56, weight: .regular))
                    .foregroundStyle(.primary.opacity(0.88))
                    .frame(height: 68)

                VStack(spacing: 3) {
                    Text(displayName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 14)

                    Text(kind.valueText)
                        .font(.system(size: 12.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary.opacity(0.9))
                }

                // 16-segment native macOS-style bar
                HStack(spacing: 2.5) {
                    let filledUnits = kind.fillFraction * Double(segmentCount)
                    ForEach(0..<segmentCount, id: \.self) { idx in
                        let segFill = max(0.0, min(1.0, filledUnits - Double(idx)))
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                    .fill(Color.primary.opacity(0.16))
                                if segFill > 0.01 {
                                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                        .fill(Color.primary.opacity(0.9))
                                        .frame(width: geo.size.width * CGFloat(segFill))
                                }
                            }
                        }
                        .frame(height: 7)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
            }
        }
        .frame(width: 200, height: 200)
    }
}

private struct VisualEffectBackdrop: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}
