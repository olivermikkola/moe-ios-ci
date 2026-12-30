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
            value[range].font = .system(.callout, design: .monospaced)
            value[range].swiftUI.backgroundColor = Theme.bubble
        }
        // Links share the text colour, so an underline is what shows them.
        for range in value.runs.filter({ $0.link != nil }).map(\.range) {
            value[range].swiftUI.underlineStyle = .single
        }
        return value
    }
}

struct MarkdownBlock {
    enum Kind {
        case paragraph(String)
        case heading(String, Int)
        case bullet(String, Int)
        case numbered(String, String, Int)
        case task(String, Bool, Int)
        case quote(String)
        case code(String, String)
        case table(MarkdownTable)
        case rule
    }

    let kind: Kind
}

enum MarkdownParser {
    static func parse(_ text: String) -> [MarkdownBlock] {
        let lines = Markdown.sanitized(text).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var code: [String] = []
        var language = ""
        var inCode = false

        func flushParagraph() {
            let joined = paragraph.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if !joined.isEmpty { blocks.append(MarkdownBlock(kind: .paragraph(joined))) }
            paragraph.removeAll()
        }

        var index = 0
        while index < lines.count {
            let raw = lines[index]
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if inCode {
                    blocks.append(MarkdownBlock(kind: .code(code.joined(separator: "\n"), language)))
                    code.removeAll()
                    inCode = false
                } else {
                    flushParagraph()
                    language = String(line.drop { $0 == "`" }.prefix { !$0.isWhitespace })
                    inCode = true
                }
                index += 1
                continue
            }
            if inCode {
                code.append(raw)
                index += 1
                continue
            }
            let depth = min(3, raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) } / 2)
            if line.isEmpty {
                flushParagraph()
                index += 1
                continue
            }
            if line == "---" || line == "***" {
                flushParagraph()
                blocks.append(MarkdownBlock(kind: .rule))
                index += 1
                continue
            }
            if let (value, level) = heading(line) {
                flushParagraph()
                blocks.append(MarkdownBlock(kind: .heading(value, level)))
                index += 1
                continue
            }
            if let (checked, value) = task(line) {
                flushParagraph()
                blocks.append(MarkdownBlock(kind: .task(value, checked, depth)))
                index += 1
                continue
            }
            if let value = bullet(line) {
                flushParagraph()
                blocks.append(MarkdownBlock(kind: .bullet(value, depth)))
                index += 1
                continue
            }
            if let (number, value) = numbered(line) {
                flushParagraph()
                blocks.append(MarkdownBlock(kind: .numbered(number, value, depth)))
                index += 1
                continue
            }
            if let value = quote(line) {
                flushParagraph()
                blocks.append(MarkdownBlock(kind: .quote(value)))
                index += 1
                continue
            }
            if let parsed = MarkdownTable.parse(lines: lines, startingAt: index) {
                flushParagraph()
                blocks.append(MarkdownBlock(kind: .table(parsed.table)))
                index = parsed.nextIndex
                continue
            }
            paragraph.append(line)
            index += 1
        }
        if inCode, !code.isEmpty {
            blocks.append(MarkdownBlock(kind: .code(code.joined(separator: "\n"), language)))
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
        VStack(alignment: .leading, spacing: 10) {
            // By position, so text that is still arriving keeps its place on screen.
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                switch block.kind {
                case .paragraph(let value):
                    inlineText(value)
                case .heading(let value, let level):
                    Text(Markdown.inline(value))
                        .font(level == 1 ? .title2.bold() : level == 2 ? .title3.weight(.semibold) : .headline)
                        .padding(.top, index == 0 ? 0 : 8)
                        .accessibilityAddTraits(.isHeader)
                case .bullet(let value, let depth):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("•").foregroundStyle(Theme.quiet)
                        inlineText(value)
                    }
                    .padding(.leading, CGFloat(depth) * 18)
                case .numbered(let number, let value, let depth):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("\(number).").foregroundStyle(Theme.quiet).monospacedDigit()
                        inlineText(value)
                    }
                    .padding(.leading, CGFloat(depth) * 18)
                case .task(let value, let checked, let depth):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Image(systemName: checked ? "checkmark.square.fill" : "square")
                            .foregroundStyle(checked ? Theme.text : Theme.quiet)
                        inlineText(value)
                    }
                    .padding(.leading, CGFloat(depth) * 18)
                case .quote(let value):
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Theme.quiet.opacity(0.5))
                            .frame(width: 2)
                        inlineText(value)
                            .foregroundStyle(Theme.quiet)
                    }
                case .code(let value, let language):
                    CodeBlock(code: value, language: language)
                case .table(let table):
                    MarkdownTableCard(table: table)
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
            // Inside a list row, text that isn't told to wrap is cut to one line.
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Code keeps its line breaks and scrolls sideways, so indentation still reads.
private struct CodeBlock: View {
    let code: String
    let language: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "Code" : language)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.quiet)
                Spacer()
                CopyButton(text: code, label: "Copy code")
            }
            .padding(.leading, 14)
            Divider().overlay(Theme.line)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(.footnote, design: .monospaced))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(14)
            }
        }
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
    }
}

private struct MarkdownTableCard: View {
    let table: MarkdownTable
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("\(table.headers.count) columns · \(table.rows.count) rows")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.quiet)
                Spacer()
                Menu {
                    Button { UIPasteboard.general.string = table.markdown } label: { Label("Copy as Markdown", systemImage: "doc.on.doc") }
                    Button { UIPasteboard.general.string = table.csv } label: { Label("Copy as CSV", systemImage: "tablecells") }
                } label: {
                    Image(systemName: "doc.on.doc").font(.caption).foregroundStyle(Theme.quiet)
                }
                .accessibilityLabel("Copy table")
                Button {
                    expanded = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.text)
                }
                .accessibilityLabel("Open table")
                .accessibilityIdentifier("expand-table")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Theme.bubble.opacity(0.6))
            Divider().overlay(Theme.line)
            ScrollView(.horizontal, showsIndicators: true) {
                TableGridView(table: table, rows: table.rows)
            }
        }
        .background(Theme.raised)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous).stroke(Theme.line, lineWidth: 1))
        .sheet(isPresented: $expanded) {
            TableDetailSheet(table: table)
        }
    }
}

private struct TableGridView: View {
    let table: MarkdownTable
    let rows: [[String]]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(table.headers.enumerated()), id: \.offset) { col, header in
                    cell(header, column: col, isHeader: true)
                }
            }
            .background(Theme.bubble.opacity(0.45))
            Divider().overlay(Theme.line)
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { col, value in
                        cell(value, column: col, isHeader: false)
                    }
                }
                if rowIndex + 1 < rows.count {
                    Divider().overlay(Theme.line)
                }
            }
        }
    }

    private func cell(_ text: String, column: Int, isHeader: Bool) -> some View {
        let alignment = column < table.alignments.count ? table.alignments[column] : .leading
        let frameAlign: Alignment = alignment == .trailing ? .trailing : alignment == .center ? .center : .leading
        let textAlign: TextAlignment = alignment == .trailing ? .trailing : alignment == .center ? .center : .leading
        return Text(Markdown.inline(text))
            .font(isHeader ? .footnote.weight(.semibold) : .footnote)
            .foregroundStyle(Theme.text)
            .multilineTextAlignment(textAlign)
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minWidth: 72, maxWidth: 220, alignment: frameAlign)
    }
}

private struct TableDetailSheet: View {
    enum Mode: String, CaseIterable {
        case table = "Table"
        case rows = "Rows"
    }

    let table: MarkdownTable
    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = .table
    @State private var query = ""

    private var shownRows: [[String]] {
        table.filteredRows(matching: query)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                if shownRows.isEmpty && !query.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if mode == .table {
                    ScrollView([.horizontal, .vertical]) {
                        TableGridView(table: table, rows: shownRows)
                            .background(Theme.raised)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous).stroke(Theme.line, lineWidth: 1))
                            .padding(16)
                    }
                } else {
                    List(Array(shownRows.enumerated()), id: \.offset) { index, row in
                        Section("Row \(index + 1)") {
                            ForEach(Array(table.headers.enumerated()), id: \.offset) { col, header in
                                LabeledContent(header) {
                                    Text(Markdown.inline(col < row.count ? row[col] : ""))
                                        .multilineTextAlignment(.trailing)
                                        .textSelection(.enabled)
                                }
                                .listRowBackground(Theme.raised)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Theme.canvas)
            .searchable(text: $query, prompt: "Filter rows")
            .navigationTitle("Table")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button { UIPasteboard.general.string = table.markdown } label: { Label("Copy Markdown", systemImage: "doc.on.doc") }
                        Button { UIPasteboard.general.string = table.csv } label: { Label("Copy CSV", systemImage: "tablecells") }
                        ShareLink(item: table.markdown) { Label("Share Markdown", systemImage: "square.and.arrow.up") }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Table actions")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("table-done")
                }
            }
        }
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
