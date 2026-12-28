import Foundation

/// Markdown images are removed before rendering. A remote image would tell its
/// server that the message was read, and could carry data out in its URL. The
/// shell has the same rule; the native app keeps it in one testable place.
public enum MarkdownSanitizer {
    public static func sanitize(_ text: String) -> String {
        guard let expression = try? NSRegularExpression(pattern: #"!\[([^\]]*)\]\([^)]*\)"#) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.stringByReplacingMatches(
            in: text,
            range: range,
            withTemplate: "[image: $1]"
        )
    }
}
