import AppKit
import Foundation
import MiFiBarCore
import SwiftUI

struct MagpieTheme: Equatable {
    let isDark: Bool
    let accent: Color
    let accentHex: String

    static func == (lhs: MagpieTheme, rhs: MagpieTheme) -> Bool {
        lhs.isDark == rhs.isDark && lhs.accentHex == rhs.accentHex
    }

    var canvas: Color { isDark ? Color(hex: 0x16171B) : Color(hex: 0xF4F5F7) }
    var card: Color { isDark ? Color(hex: 0x202228) : Color(hex: 0xFFFFFF) }
    var track: Color { isDark ? Color(hex: 0x121317) : Color(hex: 0xE9EBF0) }
    var border: Color { isDark ? Color(hex: 0x2E313A) : Color(hex: 0xE5E7EB) }
    var hairline: Color { isDark ? Color(hex: 0x272A32) : Color(hex: 0xEFEFF3) }
    var text: Color { isDark ? Color(hex: 0xF3F4F6) : Color(hex: 0x111827) }
    var muted: Color { isDark ? Color(hex: 0x9CA3AF) : Color(hex: 0x6B7280) }
    var subtle: Color { isDark ? Color(hex: 0x6B7280) : Color(hex: 0x9CA3AF) }
    var hover: Color { isDark ? Color(hex: 0x292C34) : Color(hex: 0xF3F4F6) }

    var green: Color { isDark ? Color(hex: 0x22C55E) : Color(hex: 0x16A34A) }
    var teal: Color { isDark ? Color(hex: 0x14B8A6) : Color(hex: 0x0D9488) }
    var orange: Color { isDark ? Color(hex: 0xFB923C) : Color(hex: 0xEA580C) }
    var red: Color { isDark ? Color(hex: 0xF87171) : Color(hex: 0xDC2626) }

    var onAccent: Color { Self.onColor(forHex: accentHex) }
    var accentSoft: Color { accent.opacity(isDark ? 0.18 : 0.12) }
    var accentBorder: Color { accent.opacity(isDark ? 0.45 : 0.32) }
    var pillShadow: Color { isDark ? Color.black.opacity(0.35) : Color(hex: 0x111827).opacity(0.08) }

    static func onColor(forHex hex: String) -> Color {
        Color.relativeLuminance(ofHex: hex) > 0.42 ? Color(hex: 0x111827) : .white
    }

    func gradeColor(_ grade: SignalGrade) -> Color {
        switch grade {
        case .excellent: return green
        case .good: return teal
        case .fair: return orange
        case .poor: return red
        }
    }

    func thermalColor(_ level: ThermalLevel) -> Color {
        switch level {
        case .normal: return green
        case .warm: return orange
        case .hot: return red
        case .unknown: return muted
        }
    }

    static func resolve(
        appearance: AppAppearance,
        systemScheme: ColorScheme,
        preset: PresetAccent,
        customHex: String?
    ) -> MagpieTheme {
        let dark: Bool = {
            switch appearance {
            case .light: return false
            case .dark: return true
            case .system: return systemScheme == .dark
            }
        }()

        if let rawCustom = customHex, let parsed = Color(hexString: rawCustom) {
            let normalized = Color.normalizedHex(rawCustom) ?? "#4F46E5"
            return MagpieTheme(isDark: dark, accent: parsed, accentHex: normalized)
        }

        let hex = preset.hexString(isDark: dark)
        let color = Color(hexString: hex) ?? Color(hex: 0x4F46E5)
        return MagpieTheme(isDark: dark, accent: color, accentHex: hex)
    }
}

private struct MagpieThemeKey: EnvironmentKey {
    static let defaultValue = MagpieTheme(isDark: false, accent: Color(hex: 0x4F46E5), accentHex: "#4F46E5")
}

extension EnvironmentValues {
    var magpieTheme: MagpieTheme {
        get { self[MagpieThemeKey.self] }
        set { self[MagpieThemeKey.self] = newValue }
    }
}

extension PresetAccent {
    var displayName: String { title }

    func hexString(isDark: Bool) -> String {
        isDark ? darkHex : lightHex
    }

    func color(isDark: Bool) -> Color {
        Color(hexString: hexString(isDark: isDark)) ?? Color(hex: 0x4F46E5)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }

    init?(hexString: String) {
        guard let normalized = Self.normalizedHex(hexString) else { return nil }
        let hexPart = String(normalized.dropFirst())
        guard let value = UInt32(hexPart, radix: 16) else { return nil }
        self.init(hex: value)
    }

    static func normalizedHex(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard cleaned.count == 6,
              cleaned.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }
        return "#" + cleaned.uppercased()
    }

    /// Computes WCAG 2.x relative luminance (0.0...1.0) for a 6-digit sRGB hex string.
    static func relativeLuminance(ofHex raw: String) -> Double {
        guard let normalized = normalizedHex(raw),
              let value = UInt32(normalized.dropFirst(), radix: 16) else {
            return 0.0
        }
        func linearize(_ channel: Double) -> Double {
            channel <= 0.04045 ? (channel / 12.92) : pow((channel + 0.055) / 1.055, 2.4)
        }
        let r = linearize(Double((value >> 16) & 0xFF) / 255.0)
        let g = linearize(Double((value >> 8) & 0xFF) / 255.0)
        let b = linearize(Double(value & 0xFF) / 255.0)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}

struct MagpieCardModifier: ViewModifier {
    @Environment(\.magpieTheme) private var theme
    var cornerRadius: CGFloat = 12

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(theme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(theme.border, lineWidth: 1)
            )
    }
}

extension View {
    func magpieCard(cornerRadius: CGFloat = 12) -> some View {
        modifier(MagpieCardModifier(cornerRadius: cornerRadius))
    }
}

// MARK: - Interactive Button Style (Hover + Press Feedback)

private struct MagpieButtonHoveredKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

private struct MagpieHoverResetTokenKey: EnvironmentKey {
    static let defaultValue: UInt64 = 0
}

extension EnvironmentValues {
    var isMagpieButtonHovered: Bool {
        get { self[MagpieButtonHoveredKey.self] }
        set { self[MagpieButtonHoveredKey.self] = newValue }
    }

    var magpieHoverResetToken: UInt64 {
        get { self[MagpieHoverResetTokenKey.self] }
        set { self[MagpieHoverResetTokenKey.self] = newValue }
    }
}

struct MagpieButtonStyle: ButtonStyle {
    var pressScale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        MagpieButtonStyleBody(configuration: configuration, pressScale: pressScale)
    }
}

private struct MagpieButtonStyleBody: View {
    let configuration: ButtonStyle.Configuration
    let pressScale: CGFloat

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.magpieHoverResetToken) private var hoverResetToken
    @State private var isHovered: Bool = false

    var body: some View {
        let activePress = configuration.isPressed && isEnabled
        configuration.label
            .environment(\.isMagpieButtonHovered, isHovered && isEnabled)
            .brightness((isHovered && isEnabled && !activePress) ? 0.02 : 0)
            .scaleEffect((activePress && !reduceMotion) ? pressScale : 1.0)
            .opacity(activePress ? 0.88 : 1.0)
            .animation(.easeOut(duration: 0.12), value: activePress)
            .onHover { hovering in
                isHovered = hovering
            }
            .onChange(of: isEnabled) { enabled in
                if !enabled {
                    isHovered = false
                }
            }
            .onChange(of: hoverResetToken) { _ in
                if isHovered {
                    isHovered = false
                }
            }
    }
}

struct MagpieHoverFillButton<Label: View>: View {
    enum Kind {
        case card(cornerRadius: CGFloat)
        case canvas(cornerRadius: CGFloat)
        case primary(cornerRadius: CGFloat)
        case accentSoft(cornerRadius: CGFloat)
        case dangerSoft(cornerRadius: CGFloat)
        case dangerSolid(cornerRadius: CGFloat)
        case ghost(cornerRadius: CGFloat)
        case ghostDanger(cornerRadius: CGFloat)
    }

    let kind: Kind
    let action: () -> Void
    @ViewBuilder let label: (_ isHovered: Bool) -> Label

    var body: some View {
        Button(action: action) {
            MagpieHoverFillLabel(kind: kind, label: label)
        }
        .buttonStyle(MagpieButtonStyle())
    }
}

private struct MagpieHoverFillLabel<Label: View>: View {
    @Environment(\.magpieTheme) private var theme
    @Environment(\.isMagpieButtonHovered) private var isHovered
    let kind: MagpieHoverFillButton<Label>.Kind
    let label: (_ isHovered: Bool) -> Label

    var body: some View {
        switch kind {
        case .card(let r):
            label(isHovered)
                .background(
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .fill(isHovered ? theme.hover : theme.card)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .strokeBorder(theme.border, lineWidth: 1)
                )
                .contentShape(Rectangle())

        case .canvas(let r):
            label(isHovered)
                .background(
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .fill(isHovered ? theme.hover : theme.canvas)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .strokeBorder(theme.border, lineWidth: 1)
                )
                .contentShape(Rectangle())

        case .primary(let r):
            label(isHovered)
                .background(
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .fill(theme.accent.opacity(isHovered ? 0.90 : 1.0))
                )
                .contentShape(Rectangle())

        case .accentSoft(let r):
            label(isHovered)
                .background(
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .fill(theme.accent.opacity(isHovered ? (theme.isDark ? 0.26 : 0.18) : (theme.isDark ? 0.18 : 0.12)))
                )
                .contentShape(Rectangle())

        case .dangerSoft(let r):
            label(isHovered)
                .background(
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .fill(theme.red.opacity(isHovered ? 0.18 : 0.11))
                )
                .contentShape(Rectangle())

        case .dangerSolid(let r):
            label(isHovered)
                .background(
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .fill(theme.red.opacity(isHovered ? 0.88 : 1.0))
                )
                .contentShape(Rectangle())

        case .ghost(let r):
            label(isHovered)
                .background(
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .fill(isHovered ? theme.hover : Color.clear)
                )
                .contentShape(Rectangle())

        case .ghostDanger(let r):
            label(isHovered)
                .background(
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .fill(isHovered ? theme.red.opacity(0.11) : Color.clear)
                )
                .contentShape(Rectangle())
        }
    }
}
