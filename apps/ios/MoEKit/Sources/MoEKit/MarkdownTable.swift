import Foundation

/// A GitHub-Flavored Markdown table parsed into headers, column alignments, and rows.
public struct MarkdownTable: Hashable, Sendable {
    public enum Alignment: Hashable, Sendable {
        case leading
        case center
        case trailing
    }

    public let headers: [String]
    public let alignments: [Alignment]
    public let rows: [[String]]

    public init(headers: [String], alignments: [Alignment], rows: [[String]]) {
        self.headers = headers
        self.alignments = alignments
        self.rows = rows
    }

    public static func parse(lines: [String], startingAt index: Int) -> (table: MarkdownTable, nextIndex: Int)? {
        guard index + 1 < lines.count else { return nil }
        let headerLine = lines[index].trimmingCharacters(in: .whitespaces)
        let separatorLine = lines[index + 1].trimmingCharacters(in: .whitespaces)
        guard headerLine.contains("|"), separatorLine.contains("|") else { return nil }

        let headers = splitRow(headerLine)
        let separatorCells = splitRow(separatorLine)
        guard !headers.isEmpty, separatorCells.count == headers.count else { return nil }

        var alignments: [Alignment] = []
        alignments.reserveCapacity(separatorCells.count)
        for cell in separatorCells {
            guard let alignment = parseAlignment(cell) else { return nil }
            alignments.append(alignment)
        }

        var rows: [[String]] = []
        var next = index + 2
        while next < lines.count {
            let candidate = lines[next].trimmingCharacters(in: .whitespaces)
            if candidate.isEmpty || !candidate.contains("|") || candidate.hasPrefix("```") {
                break
            }
            var cells = splitRow(candidate)
            if cells.count < headers.count {
                cells.append(contentsOf: Array(repeating: "", count: headers.count - cells.count))
            } else if cells.count > headers.count {
                let head = Array(cells.prefix(headers.count - 1))
                let tail = cells[(headers.count - 1)...].joined(separator: " | ")
                cells = head + [tail]
            }
            rows.append(cells)
            next += 1
        }
        return (MarkdownTable(headers: headers, alignments: alignments, rows: rows), next)
    }

    public func filteredRows(matching query: String) -> [[String]] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return rows }
        return rows.filter { row in
            row.contains { $0.lowercased().contains(needle) }
        }
    }

    public var markdown: String {
        func formatRow(_ cells: [String]) -> String {
            "| " + cells.map { $0.replacingOccurrences(of: "|", with: "\\|") }.joined(separator: " | ") + " |"
        }
        let sep = alignments.map { alignment -> String in
            switch alignment {
            case .leading: return "---"
            case .center: return ":---:"
            case .trailing: return "---:"
            }
        }
        return ([formatRow(headers), "| " + sep.joined(separator: " | ") + " |"] + rows.map(formatRow))
            .joined(separator: "\n")
    }

    public var csv: String {
        func escape(_ cell: String) -> String {
            if cell.contains(",") || cell.contains("\"") || cell.contains("\n") || cell.contains("\r") {
                return "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return cell
        }
        return ([headers] + rows)
            .map { $0.map(escape).joined(separator: ",") }
            .joined(separator: "\n")
    }

    private static func splitRow(_ raw: String) -> [String] {
        var line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("|") {
            line.removeFirst()
        }
        if line.hasSuffix("|"), !isEscaped(line, at: line.index(before: line.endIndex)) {
            line.removeLast()
        }
        var cells: [String] = []
        var current = ""
        var inCode = false
        var escaped = false
        for char in line {
            if escaped {
                current.append(char)
                escaped = false
                continue
            }
            if char == "\\" {
                escaped = true
                continue
            }
            if char == "`" {
                inCode.toggle()
                current.append(char)
                continue
            }
            if char == "|" && !inCode {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(char)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func isEscaped(_ text: String, at index: String.Index) -> Bool {
        var slashes = 0
        var cursor = index
        while cursor > text.startIndex {
            cursor = text.index(before: cursor)
            if text[cursor] == "\\" {
                slashes += 1
            } else {
                break
            }
        }
        return slashes % 2 == 1
    }

    private static func parseAlignment(_ cell: String) -> Alignment? {
        let trimmed = cell.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let startsColon = trimmed.hasPrefix(":")
        let endsColon = trimmed.hasSuffix(":")
        var core = trimmed[...]
        if startsColon { core = core.dropFirst() }
        if endsColon, !core.isEmpty { core = core.dropLast() }
        guard !core.isEmpty, core.allSatisfy({ $0 == "-" }) else { return nil }
        if startsColon && endsColon { return .center }
        if endsColon { return .trailing }
        return .leading
    }
}
