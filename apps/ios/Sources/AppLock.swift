import Foundation
import LocalAuthentication

/// Face ID or the device passcode in front of a bearer token that can run
/// agents. The PWA has no equivalent.
@MainActor
final class AppLock: ObservableObject {
    @Published var isLocked = false
    @Published var lastError: String?

    private let enabledKey = "moe.requireFaceID"

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            if !newValue { isLocked = false }
        }
    }

    var biometryName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "the device passcode"
        }
    }

    func lockIfNeeded() {
        if isEnabled { isLocked = true }
    }

    func unlock() async {
        guard isEnabled else {
            isLocked = false
            return
        }
        let context = LAContext()
        context.localizedCancelTitle = "Stay locked"
        do {
            let ok = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Unlock MoE to reach your conversations and approvals."
            )
            isLocked = !ok
            if !ok { lastError = "MoE stayed locked." }
        } catch {
            lastError = error.localizedDescription
        }
    }
}
