import MoEKit
import SwiftUI
import UIKit

enum Markdown {
    /// Markdown images would make the phone fetch a remote URL just by reading a
    /// message. The shell already refuses that; the native app keeps the same rule.
    static func sanitized(_ text: String) -> String {
        MarkdownSanitizer.sanitize(text)
    }

    static func inline(_ text: String) -> AttributedString {
        let cleaned = sanitized(text)
        guard var value = try? AttributedString(
            markdown: cleaned,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        ) else {
            return AttributedString(cleaned)
        }
        var codeRanges: [Range<AttributedString.Index>] = []
        for run in value.runs where run.inlinePresentationIntent?.contains(.code) == true {
            codeRanges.append(run.range)
        }
        for range in codeRanges {
            value[range].font = .system(.body, design: .monospaced)
        }
        return value
    }
}

struct MarkdownBlock: Identifiable {
    enum Kind {
        case paragraph(String)
        case heading(String, Int)
        case bullet(String)
        case numbered(String, String)
        case task(String, Bool)
        case quote(String)
        case code(String)
        case rule
    }

    let id = UUID()
    let kind: Kind
}

enum MarkdownParser {
    static func parse(_ text: String) -> [MarkdownBlock] {
        let lines = Markdown.sanitized(text).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var code: [String] = []
        var inCode = false

        func flushParagraph() {
            let joined = paragraph.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if !joined.isEmpty { blocks.append(MarkdownBlock(kind: .paragraph(joined))) }
            paragraph.removeAll()
        }

        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if inCode {
                    blocks.append(MarkdownBlock(kind: .code(code.joined(separator: "\n"))))
                    code.removeAll()
                    inCode = false
                } else {
                    flushParagraph()
                    inCode = true
                }
                continue
            }
            if inCode {
                code.append(raw)
                continue
            }
            if line.isEmpty {
                flushParagraph()
                continue
            }
            if line == "---" || line == "***" {
                flushParagraph()
                blocks.append(MarkdownBlock(kind: .rule))
                continue
            }
            if let (value, level) = heading(line) {
                flushParagraph()
                blocks.append(MarkdownBlock(kind: .heading(value, level)))
                continue
            }
            if let (checked, value) = task(line) {
                flushParagraph()
                blocks.append(MarkdownBlock(kind: .task(value, checked)))
                continue
            }
            if let value = bullet(line) {
                flushParagraph()
                blocks.append(MarkdownBlock(kind: .bullet(value)))
                continue
            }
            if let (number, value) = numbered(line) {
                flushParagraph()
                blocks.append(MarkdownBlock(kind: .numbered(number, value)))
                continue
            }
            if let value = quote(line) {
                flushParagraph()
                blocks.append(MarkdownBlock(kind: .quote(value)))
                continue
            }
            if line.hasPrefix("|") && line.hasSuffix("|") {
                flushParagraph()
                blocks.append(MarkdownBlock(kind: .code(line)))
                continue
            }
            paragraph.append(line)
        }
        if inCode, !code.isEmpty {
            blocks.append(MarkdownBlock(kind: .code(code.joined(separator: "\n"))))
        }
        flushParagraph()
        return blocks
    }

    private static func heading(_ line: String) -> (String, Int)? {
        let chars = Array(line)
        var hashes = 0
        while hashes < chars.count, hashes < 6, chars[hashes] == "#" { hashes += 1 }
        guard hashes > 0, hashes + 1 < chars.count, chars[hashes] == " " else { return nil }
        let value = String(chars[(hashes + 1)...]).trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return nil }
        return (value, hashes)
    }

    private static func task(_ line: String) -> (Bool, String)? {
        let chars = Array(line)
        guard chars.count >= 6,
              chars[0] == "-" || chars[0] == "*",
              chars[1] == " ",
              chars[2] == "[",
              chars[4] == "]",
              chars[3] == " " || chars[3] == "x" || chars[3] == "X"
        else { return nil }
        let value = String(chars[5...]).trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return nil }
        return (chars[3] == "x" || chars[3] == "X", value)
    }

    private static func bullet(_ line: String) -> String? {
        let chars = Array(line)
        guard chars.count >= 3, chars[0] == "-" || chars[0] == "*", chars[1] == " " else { return nil }
        let value = String(chars[2...]).trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    private static func numbered(_ line: String) -> (String, String)? {
        let chars = Array(line)
        var index = 0
        while index < chars.count, chars[index].isNumber { index += 1 }
        guard index > 0, index + 2 < chars.count,
              chars[index] == "." || chars[index] == ")",
              chars[index + 1] == " "
        else { return nil }
        let value = String(chars[(index + 2)...]).trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return nil }
        return (String(chars[0..<index]), value)
    }

    private static func quote(_ line: String) -> String? {
        guard line.hasPrefix(">") else { return nil }
        let value = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }
}

struct MarkdownText: View {
    let text: String

    var body: some View {
        let blocks = MarkdownParser.parse(text)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                switch block.kind {
                case .paragraph(let value):
                    inlineText(value)
                case .heading(let value, let level):
                    Text(Markdown.inline(value))
                        .font(level <= 2 ? .headline : .subheadline.weight(.semibold))
                        .padding(.top, 2)
                case .bullet(let value):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("•").foregroundStyle(Theme.quiet)
                        inlineText(value)
                    }
                case .numbered(let number, let value):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("\(number).").foregroundStyle(Theme.quiet)
                        inlineText(value)
                    }
                case .task(let value, let checked):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Image(systemName: checked ? "checkmark.square.fill" : "square")
                            .foregroundStyle(checked ? Theme.text : Theme.quiet)
                        inlineText(value)
                    }
                case .quote(let value):
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Theme.quiet.opacity(0.5))
                            .frame(width: 2)
                        inlineText(value)
                            .foregroundStyle(Theme.quiet)
                    }
                case .code(let value):
                    Text(value)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Theme.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                case .rule:
                    Divider().overlay(Theme.line)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inlineText(_ value: String) -> some View {
        Text(Markdown.inline(value))
            .font(.body)
            .lineSpacing(3)
            .textSelection(.enabled)
            .tint(Theme.text)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Message images come from the core with a device cookie. `AsyncImage` cannot
/// send that cookie, and a URL in a message must never be fetched directly.
struct MessageImage: View {
    @EnvironmentObject private var model: AppModel
    let reference: String
    @State private var data: Data?

    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityLabel("Attached image")
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.bubble)
                    .frame(height: 120)
                    .overlay(ProgressView())
            }
        }
        .task(id: reference) {
            data = await model.imageData(reference)
        }
    }
}
