import SwiftUI
import MoEKit
import UIKit

enum Haptics {
    static func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }

    static func error() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

/// The tokens from docs/DESIGN.md, translated once. Dark is the primary scheme.
enum Theme {
    static let canvas = Color(light: Color(hex: 0xF4F4F6), dark: Color(hex: 0x0C0C0E))
    static let raised = Color(light: .white, dark: Color(hex: 0x17171A))
    static let bubble = Color(light: Color(hex: 0xE7E7EC), dark: Color(hex: 0x232329))
    static let bubbleUser = Color(light: Color(hex: 0xDEDEE4), dark: Color(hex: 0x2C2C33))
    static let line = Color(light: Color(hex: 0x000000, alpha: 0.08), dark: Color(hex: 0xFFFFFF, alpha: 0.08))
    static let text = Color(light: Color(hex: 0x16161A), dark: Color(hex: 0xF3F3F5))
    static let quiet = Color(light: Color(hex: 0x5C5C66), dark: Color(hex: 0xABABB4))
    static let accent = Color(light: Color(hex: 0x16161A), dark: Color(hex: 0xF3F3F5))
    static let accentInk = Color(light: Color(hex: 0xF4F4F6), dark: Color(hex: 0x141416))
    static let attention = Color(light: Color(hex: 0x8A5D00), dark: Color(hex: 0xE6B54A))
    static let danger = Color(light: Color(hex: 0xA33B32), dark: Color(hex: 0xF0A8A2))
    /// The edge of something you can press or type in. Stronger than a divider.
    static let outline = Color(light: Color(hex: 0x000000, alpha: 0.16), dark: Color(hex: 0xFFFFFF, alpha: 0.16))
    /// Added lines in a diff, and nothing else.
    static let added = Color(light: Color(hex: 0x1F7A3D), dark: Color(hex: 0x8FD19E))
    static let harnessClaude = Color(light: Color(hex: 0xB4532F), dark: Color(hex: 0xD97757))
    static let harnessCodex = Color(light: Color(hex: 0x3B62C4), dark: Color(hex: 0x7AA2F7))
    static let harnessGemini = Color(light: Color(hex: 0x8250DF), dark: Color(hex: 0xC099FF))
    static let harnessOpencode = Color(light: Color(hex: 0x1C7399), dark: Color(hex: 0x7DCFFF))
    static let harnessKeel = Color(light: Color(hex: 0x4A7A22), dark: Color(hex: 0x9ECE6A))
    static let radiusSmall: CGFloat = 12
    static let radiusMedium: CGFloat = 20
    static let radiusLarge: CGFloat = 28
}

private extension Color {
    init(light: Color, dark: Color) {
        self.init(UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
    }

    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

extension View {
    func moeCard() -> some View {
        padding(16)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.radiusMedium, style: .continuous))
    }

    func moeField() -> some View {
        padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
    }
}

struct MoeMark: View {
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(Theme.accent)
            Text("M")
                .font(.system(size: size * 0.54, weight: .bold, design: .serif))
                .foregroundStyle(Theme.accentInk)
                .offset(y: -size * 0.01)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct ErrorBanner: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.circle")
            .font(.footnote)
            .foregroundStyle(Theme.danger)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Theme.danger.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityIdentifier("error-banner")
    }
}
