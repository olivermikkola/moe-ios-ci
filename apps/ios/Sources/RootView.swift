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
                ProgressView("Connecting to MoE…")
                    .tint(Theme.quiet)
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
        VStack(spacing: 20) {
            MoeMark(size: 56)
            Text("Phone access is off")
                .font(.title.bold())
            Text("Turn it on in Settings on your computer, then try again.")
                .foregroundStyle(Theme.quiet)
                .multilineTextAlignment(.center)
            Button("Try again") {
                Task { await model.retry() }
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .foregroundStyle(Theme.accentInk)
            Button("Pair again") { model.disconnect() }
                .foregroundStyle(Theme.quiet)
        }
        .padding(32)
        .accessibilityIdentifier("phone-off")
    }
}

private struct FailureView: View {
    @EnvironmentObject private var model: AppModel
    let message: String

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(.system(size: 42))
                .foregroundStyle(Theme.quiet)
            Text("Can't reach MoE")
                .font(.title2.bold())
            Text(message)
                .foregroundStyle(Theme.quiet)
                .multilineTextAlignment(.center)
            Button("Try again") {
                Task { await model.retry() }
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .foregroundStyle(Theme.accentInk)
            Button("Pair this phone") { model.disconnect() }
                .foregroundStyle(Theme.quiet)
        }
        .padding(32)
        .accessibilityIdentifier("connection-failed")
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
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()
            VStack(spacing: 22) {
                MoeMark(size: 64)
                Text("MoE is locked")
                    .font(.title2.bold())
                Text("Your conversations and approvals stay behind \(lock.biometryName).")
                    .foregroundStyle(Theme.quiet)
                    .multilineTextAlignment(.center)
                Button("Unlock") {
                    Task { await lock.unlock() }
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .foregroundStyle(Theme.accentInk)
                if let error = lock.lastError {
                    Text(error).font(.footnote).foregroundStyle(Theme.danger)
                }
                Button("Pair a different phone") { model.disconnect() }
                    .font(.footnote)
                    .foregroundStyle(Theme.quiet)
            }
            .padding(32)
        }
        .accessibilityIdentifier("locked")
    }
}
