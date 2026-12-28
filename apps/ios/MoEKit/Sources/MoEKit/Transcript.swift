import Foundation

/// A message shown the moment it is sent, before the computer has it.
public struct PendingMessage: Hashable, Identifiable, Sendable {
    public let id: String
    public let text: String
    public let images: [String]
    /// The newest message from the person when this one was sent.
    let anchor: String?
    /// How many earlier sends were still unconfirmed at that moment.
    let ahead: Int
}

public enum Transcript {
    public static func pending(
        text: String,
        images: [String],
        after messages: [ChatMessage],
        pending: [PendingMessage]
    ) -> PendingMessage {
        PendingMessage(
            id: "pending-\(UUID().uuidString)",
            text: text,
            images: images,
            anchor: messages.last(where: \.isFromUser)?.id,
            ahead: pending.count
        )
    }

    /// The sends the transcript doesn't show yet. The match is by position, not
    /// by text, because a harness may rewrite what it was sent.
    public static func unconfirmed(_ pending: [PendingMessage], in messages: [ChatMessage]) -> [PendingMessage] {
        let sent = messages.filter(\.isFromUser)
        return pending.filter { item in
            guard let anchor = item.anchor else { return sent.count <= item.ahead }
            // An anchor that left the window means the transcript moved past it.
            guard let index = sent.lastIndex(where: { $0.id == anchor }) else { return false }
            return sent.count - index - 1 <= item.ahead
        }
    }
}
