import MoEKit
import SwiftUI
import UIKit

/// How each agent looks. Plain system symbols and the harness hues from
/// docs/DESIGN.md; other products' logos stay out.
enum AgentStyle {
    static func symbol(_ id: String) -> String {
        let name = id.lowercased()
        if name.contains("claude") { return "asterisk" }
        if name.contains("codex") { return "chevron.left.forwardslash.chevron.right" }
        if name.contains("gemini") || name.contains("antigravity") { return "sparkles" }
        if name.contains("opencode") { return "curlybraces" }
        if name.contains("keel") { return "sailboat" }
        return "cpu"
    }

    static func hue(_ id: String) -> Color {
        let name = id.lowercased()
        if name.contains("claude") { return Theme.harnessClaude }
        if name.contains("codex") { return Theme.harnessCodex }
        if name.contains("gemini") || name.contains("antigravity") { return Theme.harnessGemini }
        if name.contains("opencode") { return Theme.harnessOpencode }
        if name.contains("keel") { return Theme.harnessKeel }
        return Theme.quiet
    }
}

/// Who is working, and whether they need you: a turning ring while the agent
/// works, an amber badge when it waits for an answer.
struct AgentMark: View {
    let harness: String
    var size: CGFloat = 36
    var state: RunState = .done

    var body: some View {
        Image(systemName: AgentStyle.symbol(harness))
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(AgentStyle.hue(harness))
            .frame(width: size, height: size)
            .background(AgentStyle.hue(harness).opacity(0.14), in: Circle())
            .overlay {
                if state == .working {
                    TurningRing(lineWidth: max(1.5, size * 0.05)).padding(-3)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if state == .waiting {
                    Circle()
                        .fill(Theme.attention)
                        .frame(width: size * 0.32, height: size * 0.32)
                        .overlay(Circle().stroke(Theme.canvas, lineWidth: 2))
                        .offset(x: 1, y: 1)
                }
            }
            .accessibilityHidden(true)
    }
}

private struct TurningRing: View {
    let lineWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.28)
            .stroke(Theme.quiet, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            // Only the turn is animated. An animation on the whole view would also
            // repeat every move the chat makes, and the ring would drift off its mark.
            .animation(reduceMotion ? nil : .linear(duration: 1.4).repeatForever(autoreverses: false)) {
                $0.rotationEffect(.degrees(turning ? 360 : 0))
            }
            .geometryGroup()
            .onAppear { turning = true }
    }
}

struct MoeButtonStyle: ButtonStyle {
    enum Kind { case filled, outline, danger }
    var kind: Kind = .filled

    func makeBody(configuration: Configuration) -> some View {
        Face(kind: kind, configuration: configuration)
    }

    private struct Face: View {
        let kind: Kind
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.body.weight(.semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(ink)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(kind == .filled ? Theme.accent : Color.clear, in: Capsule())
                .overlay(Capsule().strokeBorder(kind == .filled ? Color.clear : Theme.outline, lineWidth: 1))
                .contentShape(Capsule())
                .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
        }

        private var ink: Color {
            switch kind {
            case .filled: return Theme.accentInk
            case .outline: return Theme.text
            case .danger: return Theme.danger
            }
        }
    }
}

/// Copies, and says so, because the clipboard gives no other sign.
struct CopyButton: View {
    let text: String
    var label = "Copy"
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            Haptics.tap()
            copied = true
            Task {
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.quiet)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(copied ? "Copied" : label)
    }
}

/// A whole screen that says one thing: locked, off, or unreachable.
struct StatusScreen<Actions: View>: View {
    var symbol: String?
    let title: String
    let message: String
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(Theme.quiet)
                    .frame(width: 72, height: 72)
                    .background(Theme.raised, in: Circle())
                    .accessibilityHidden(true)
            } else {
                MoeMark(size: 64)
            }
            Text(title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .padding(.top, 22)
            Text(message)
                .foregroundStyle(Theme.quiet)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
            Spacer()
            VStack(spacing: 8) { actions }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 16)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
    }
}

extension View {
    /// The one surface that floats over content. Glass where iOS has it.
    @ViewBuilder
    func moeFloating<S: InsettableShape>(_ shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            moeRaisedFloat(shape)
        }
        #else
        moeRaisedFloat(shape)
        #endif
    }

    private func moeRaisedFloat<S: InsettableShape>(_ shape: S) -> some View {
        background(Theme.raised, in: shape)
            .overlay(shape.strokeBorder(Theme.outline, lineWidth: 1))
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    }
}
