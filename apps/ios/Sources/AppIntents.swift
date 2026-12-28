import AppIntents
import UIKit

/// Siri and Shortcuts reach the same deep links the app already handles.
struct AskMoEIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask MoE"
    static let description = IntentDescription("Open a new MoE chat with a question ready to send.")
    static let openAppWhenRun = true

    @Parameter(title: "Question")
    var question: String

    func perform() async throws -> some IntentResult {
        var components = URLComponents()
        components.scheme = "moe"
        components.host = "new"
        components.queryItems = [URLQueryItem(name: "text", value: question)]
        if let url = components.url {
            await UIApplication.shared.open(url)
        }
        return .result()
    }
}

struct ShowApprovalsIntent: AppIntent {
    static let title: LocalizedStringResource = "Show MoE approvals"
    static let description = IntentDescription("Open the approvals inbox.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        if let url = URL(string: "moe://approvals") {
            await UIApplication.shared.open(url)
        }
        return .result()
    }
}

struct MoEShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskMoEIntent(),
            phrases: ["Ask \(.applicationName)", "Start a chat in \(.applicationName)"],
            shortTitle: "Ask MoE",
            systemImageName: "bubble.left.and.bubble.right"
        )
        AppShortcut(
            intent: ShowApprovalsIntent(),
            phrases: ["Show approvals in \(.applicationName)", "What is waiting in \(.applicationName)"],
            shortTitle: "Approvals",
            systemImageName: "checkmark.shield"
        )
    }
}
