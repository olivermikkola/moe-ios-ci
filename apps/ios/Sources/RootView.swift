import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var lock: AppLock
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()
            switch model.phase {
            case .starting:
                VStack(spacing: 20) {
                    MoeMark(size: 56)
                    ProgressView().tint(Theme.quiet)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Connecting to MoE")
            case .pairing:
                PairingView()
            case .phoneOff:
                PhoneOffView()
            case .failed(let message):
                FailureView(message: message)
            case .ready:
                MainTabs()
            }
            if lock.isLocked, model.phase == .ready {
                LockView()
                    .transition(.opacity)
            } else if scenePhase != .active, model.phase == .ready {
                PrivacyCover()
                    .transition(.opacity)
            }
        }
        .foregroundStyle(Theme.text)
        .animation(.easeInOut(duration: 0.18), value: lock.isLocked)
    }
}

private struct PhoneOffView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        StatusScreen(
            symbol: "iphone.slash",
            title: "Phone access is off",
            message: "Turn it on in MoE's Settings on your computer, then try again."
        ) {
            Button("Try again") { Task { await model.retry() } }
                .buttonStyle(MoeButtonStyle())
            UnpairButton()
        }
        .accessibilityIdentifier("phone-off")
    }
}

private struct FailureView: View {
    @EnvironmentObject private var model: AppModel
    let message: String

    var body: some View {
        StatusScreen(
            symbol: "wifi.slash",
            title: "Can't reach your computer",
            message: "Check that it's on and that Tailscale is connected on this phone.\n\n\(message)"
        ) {
            Button("Try again") { Task { await model.retry() } }
                .buttonStyle(MoeButtonStyle())
            UnpairButton()
        }
        .accessibilityIdentifier("connection-failed")
    }
}

/// Unpairing erases the pairing, so it says that and asks before it does it.
private struct UnpairButton: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirming = false

    var body: some View {
        Button("Unpair this phone") { confirming = true }
            .font(.subheadline)
            .foregroundStyle(Theme.quiet)
            .frame(maxWidth: .infinity, minHeight: 44)
            .buttonStyle(.plain)
            .confirmationDialog("Unpair this phone?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Unpair", role: .destructive) { model.disconnect() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You'll need a new code from your computer to pair again.")
            }
    }
}

private struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()
            VStack(spacing: 14) {
                MoeMark(size: 56)
                Text("MoE")
                    .font(.system(.title2, design: .serif).weight(.semibold))
                    .foregroundStyle(Theme.quiet)
            }
        }
        .accessibilityIdentifier("privacy-cover")
    }
}

private struct LockView: View {
    @EnvironmentObject private var lock: AppLock

    var body: some View {
        StatusScreen(
            title: "MoE is locked",
            message: lock.lastError ?? "Your chats and approvals stay behind \(lock.biometryName)."
        ) {
            Button("Unlock") { Task { await lock.unlock() } }
                .buttonStyle(MoeButtonStyle())
            UnpairButton()
        }
        .accessibilityIdentifier("locked")
    }
}
