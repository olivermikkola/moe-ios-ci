import Foundation
import MoEKit
import UserNotifications

enum Notifications {
    private static let askedKey = "moe.askedForNotifications"
    static let notifyOnFinishKey = "moe.notifyOnFinish"

    static var notifyOnFinish: Bool {
        get {
            guard UserDefaults.standard.object(forKey: notifyOnFinishKey) != nil else { return true }
            return UserDefaults.standard.bool(forKey: notifyOnFinishKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: notifyOnFinishKey)
        }
    }

    static func requestIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: askedKey) else { return }
        UserDefaults.standard.set(true, forKey: askedKey)
        request()
    }

    static func request() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }
    }

    static func clearBadge() {
        UNUserNotificationCenter.current().setBadgeCount(0, withCompletionHandler: nil)
    }

    static func postFinished(_ threads: [ChatThread], harnesses: [HarnessInfo]) {
        guard !threads.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        for thread in threads.prefix(4) {
            let content = UNMutableNotificationContent()
            content.title = thread.title.isEmpty ? "Agent finished" : thread.title
            let agent = harnesses.first(where: { $0.id == thread.harness })?.displayName ?? thread.harness
            content.subtitle = agent.isEmpty ? "Finished" : "\(agent) finished"
            let preview = thread.lastPreview.trimmingCharacters(in: .whitespacesAndNewlines)
            content.body = preview.isEmpty ? "Ready to review." : preview
            content.sound = .default
            content.threadIdentifier = thread.id
            content.userInfo = ["thread": thread.id]
            let stamp = Int(thread.updatedAt ?? Date().timeIntervalSince1970)
            let request = UNNotificationRequest(
                identifier: "moe-done-\(thread.id)-\(stamp)",
                content: content,
                trigger: nil
            )
            center.add(request)
        }
    }

    static func postApprovals(_ approvals: [ApprovalItem], threads: [ChatThread]) {
        guard !approvals.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        for approval in approvals.prefix(4) {
            let content = UNMutableNotificationContent()
            content.title = "MoE is waiting for you"
            content.body = "\(approval.toolName) · \(approval.target)"
            content.sound = .default
            content.threadIdentifier = approval.conversationID
            content.userInfo = ["thread": approval.conversationID]
            let request = UNNotificationRequest(
                identifier: "moe-approval-\(approval.id)",
                content: content,
                trigger: nil
            )
            center.add(request)
        }
        let waiting = approvals.count
        if waiting > 0 {
            UNUserNotificationCenter.current().setBadgeCount(waiting, withCompletionHandler: nil)
        }
    }
}

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = NotificationDelegate()

    @MainActor private var pendingThreadID: String?
    @MainActor var onOpenThread: ((String) -> Void)? {
        didSet {
            if let handler = onOpenThread, let id = pendingThreadID {
                pendingThreadID = nil
                handler(id)
            }
        }
    }

    @MainActor
    func handleTap(threadID: String) {
        if let onOpenThread {
            onOpenThread(threadID)
        } else {
            pendingThreadID = threadID
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let threadID = response.notification.request.content.userInfo["thread"] as? String {
            Task { @MainActor in
                self.handleTap(threadID: threadID)
            }
        }
        completionHandler()
    }
}
