import AppKit
import SwiftUI

/// macOS Control Center / BetterDisplay style thick capsule slider with left icon & right readout.
struct ControlCenterSliderRow: View {
    let title: String
    let badgeText: String?
    let valueText: String
    let systemImage: String
    let isIconActive: Bool
    let isEnabled: Bool
    let range: ClosedRange<Double>
    let step: Double?
    @Binding var value: Double
    var onIconTap: (() -> Void)? = nil
    var onEditingChanged: ((Bool) -> Void)? = nil
    var onRightBadgeTap: (() -> Void)? = nil

    @State private var isDragging: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isEnabled ? Color.primary : Color.secondary)

                if let badgeText, !badgeText.isEmpty {
                    if let onRightBadgeTap {
                        Button(action: onRightBadgeTap) {
                            badgeLabel(badgeText)
                        }
                        .buttonStyle(.plain)
                    } else {
                        badgeLabel(badgeText)
                    }
                }

                Spacer()

                Text(valueText)
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 10) {
                if let onIconTap {
                    Button(action: onIconTap) {
                        iconView
                    }
                    .buttonStyle(.plain)
                    .disabled(!isEnabled)
                } else {
                    iconView
                }

                CapsuleSlider(
                    value: $value,
                    range: range,
                    step: step,
                    isEnabled: isEnabled,
                    isDragging: $isDragging,
                    onEditingChanged: onEditingChanged
                )
                .frame(height: 22)
            }
        }
        .opacity(isEnabled ? 1.0 : 0.62)
    }

    private var iconView: some View {
        Image(systemName: systemImage)
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(isIconActive ? Color.primary : Color.secondary)
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
    }

    private func badgeLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .medium))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                Capsule()
                    .fill(Color.secondary.opacity(0.14))
            )
            .foregroundStyle(.secondary)
    }
}

/// Custom tactile capsule track + circular white thumb inspired by macOS Control Center & BetterDisplay.
private struct CapsuleSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double?
    let isEnabled: Bool
    @Binding var isDragging: Bool
    var onEditingChanged: ((Bool) -> Void)?

    private var fraction: Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return max(0, min(1, (value - range.lowerBound) / span))
    }

    var body: some View {
        GeometryReader { geo in
            let trackHeight: CGFloat = 10
            let thumbSize: CGFloat = 20
            let usableWidth = max(1, geo.size.width - thumbSize)
            let thumbX = CGFloat(fraction) * usableWidth

            ZStack(alignment: .leading) {
                // Background track
                Capsule()
                    .fill(Color.primary.opacity(0.11))
                    .frame(height: trackHeight)

                // Filled track
                Capsule()
                    .fill(isEnabled ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.35))
                    .frame(width: max(trackHeight, thumbX + thumbSize * 0.5), height: trackHeight)

                // Circular thumb
                Circle()
                    .fill(Color.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .shadow(color: Color.black.opacity(0.22), radius: 2.5, x: 0, y: 1)
                    .overlay(
                        Circle()
                            .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
                    )
                    .offset(x: thumbX)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard isEnabled else { return }
                        if !isDragging {
                            isDragging = true
                            onEditingChanged?(true)
                        }
                        let rawFrac = (drag.location.x - thumbSize * 0.5) / usableWidth
                        let clampedFrac = max(0, min(1, Double(rawFrac)))
                        let span = range.upperBound - range.lowerBound
                        var nextVal = range.lowerBound + clampedFrac * span
                        if let step, step > 0 {
                            nextVal = (nextVal / step).rounded() * step
                            nextVal = max(range.lowerBound, min(range.upperBound, nextVal))
                        }
                        if abs(nextVal - value) > 0.0001 {
                            value = nextVal
                        }
                    }
                    .onEnded { _ in
                        guard isEnabled else { return }
                        isDragging = false
                        onEditingChanged?(false)
                    }
            )
        }
    }
}

/// BetterDisplay-style navigation row with left SF Symbol, title, trailing summary, and right chevron.
struct ControlCenterMenuRow: View {
    let title: String
    let systemImage: String
    let trailingText: String?
    var trailingAccent: Color = .secondary
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, alignment: .center)

                Text(title)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)

                Spacer(minLength: 6)

                if let trailingText, !trailingText.isEmpty {
                    Text(trailingText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(trailingAccent)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 140, alignment: .trailing)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.075) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

/// BetterDisplay-style bottom circular icon toggle row (e.g. "高分辨率 (HiDPI)", "启用 HDR 模式").
struct ControlCenterCircularToggleRow: View {
    let title: String
    let subtitle: String?
    let systemImage: String
    let isOn: Bool
    var isEnabled: Bool = true
    var activeColor: Color = .accentColor
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(isOn ? activeColor : Color.primary.opacity(0.10))
                        .frame(width: 24, height: 24)
                    Image(systemName: systemImage)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(isOn ? Color.white : Color.secondary)
                }

                Text(title)
                    .font(.system(size: 13, weight: isOn ? .medium : .regular))
                    .foregroundStyle(isEnabled ? Color.primary : Color.secondary)

                Spacer()

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(isOn ? activeColor : Color.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered && isEnabled ? Color.primary.opacity(0.075) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1.0 : 0.55)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

/// Drill-down subpage header bar with Back chevron and title.
struct SubpageHeaderBar<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let onBack: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    init(
        title: String,
        subtitle: String? = nil,
        onBack: @escaping () -> Void,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.onBack = onBack
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("返回")
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                )
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            trailing()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// Shared rounded section card used inside subpages.
struct ControlSectionCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            content()
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.16), lineWidth: 1)
        )
    }
}
