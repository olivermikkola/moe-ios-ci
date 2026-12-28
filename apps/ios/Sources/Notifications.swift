import Foundation
import MoEKit
import UserNotifications

enum Notifications {
    private static let askedKey = "moe.askedForNotifications"

    static func requestIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: askedKey) else { return }
        UserDefaults.standard.set(true, forKey: askedKey)
        request()
    }

    static func request() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }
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
