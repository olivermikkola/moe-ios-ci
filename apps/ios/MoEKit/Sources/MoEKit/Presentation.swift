import Foundation

// The words and shapes the screens show for what agents do. Kept out of the
// views so they can be tested without a Mac.

public extension Activity {
    private enum Kind: Hashable {
        case read, search, edit, command, lookup, other

        init(_ tool: String) {
            switch Activity.phrase(for: tool, done: true) {
            case "Read a file": self = .read
            case "Searched the project": self = .search
            case "Edited a file": self = .edit
            case "Ran a command": self = .command
            case "Looked something up": self = .lookup
            default: self = .other
            }
        }

        func past(_ count: Int) -> String {
            switch self {
            case .read: return count == 1 ? "read a file" : "read \(count) files"
            case .search: return "searched the project"
            case .edit: return count == 1 ? "edited a file" : "edited \(count) files"
            case .command: return count == 1 ? "ran a command" : "ran \(count) commands"
            case .lookup: return "looked something up"
            case .other: return count == 1 ? "took a step" : "took \(count) steps"
            }
        }
    }

    /// One line for a finished set of steps: "Read 2 files, ran a command".
    /// The same file read twice is one file.
    static func summary(of steps: [ToolStep]) -> String {
        var order: [Kind] = []
        var targets: [Kind: [String]] = [:]
        for step in steps {
            let kind = Kind(step.name)
            if targets[kind] == nil { order.append(kind) }
            let isFile = kind == .read || kind == .edit
            if isFile, !step.summary.isEmpty, targets[kind, default: []].contains(step.summary) { continue }
            targets[kind, default: []].append(step.summary)
        }
        let line = order.map { $0.past(targets[$0]?.count ?? 1) }.joined(separator: ", ")
        return line.prefix(1).uppercased() + line.dropFirst()
    }

    /// What a run is doing now, in the present tense of its latest step.
    static func live(_ messages: [ChatMessage]) -> String {
        guard let last = messages.last, !last.isFromUser, let step = last.tools.last else { return "Working on it" }
        return phrase(for: step.name, done: false)
    }

    /// How a request reads after "wants to": "run a command".
    static func request(for tool: String) -> String {
        switch Kind(tool) {
        case .read: return "read a file"
        case .search: return "search the project"
        case .edit: return "edit a file"
        case .command: return "run a command"
        case .lookup: return "look something up"
        case .other: return tool.isEmpty ? "continue" : "use \(tool)"
        }
    }

    static func symbol(for tool: String) -> String {
        switch Kind(tool) {
        case .read: return "doc.text"
        case .search: return "magnifyingglass"
        case .edit: return "pencil"
        case .command: return "terminal"
        case .lookup: return "globe"
        case .other: return "circle"
        }
    }
}

public extension HarnessInfo {
    /// The effort a new chat starts with. The list runs from low to high, so its
    /// first entry is the weakest choice, not the usual one.
    func startingEffort(model id: String = "") -> String {
        let suggested = models.first { $0.id == id }?.defaultEffort
        if let suggested, !suggested.isEmpty, efforts.isEmpty || efforts.contains(suggested) { return suggested }
        if efforts.isEmpty || efforts.contains("medium") { return "medium" }
        return efforts[0]
    }
}

public struct DiffLine: Hashable, Sendable {
    public enum Kind: Sendable { case added, removed, context, hunk }
    public let kind: Kind
    public let text: String
}

public struct DiffFile: Hashable, Identifiable, Sendable {
    public let id: Int
    public let path: String
    public let lines: [DiffLine]
    public let added: Int
    public let removed: Int
}

public enum Diff {
    /// Splits `git diff` output into files, so a change can be read one at a time.
    public static func parse(_ text: String) -> [DiffFile] {
        var files: [DiffFile] = []
        var path = ""
        var lines: [DiffLine] = []
        var inHunk = false
        var open = false

        func close() {
            if open {
                files.append(DiffFile(
                    id: files.count, path: path, lines: lines,
                    added: lines.filter { $0.kind == .added }.count,
                    removed: lines.filter { $0.kind == .removed }.count
                ))
            }
            lines = []
            inHunk = false
        }

        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if line.hasPrefix("diff --git ") {
                close()
                open = true
                path = line.range(of: " b/", options: .backwards).map { String(line[$0.upperBound...]) } ?? line
            } else if !open {
                continue
            } else if line.hasPrefix("@@") {
                inHunk = true
                lines.append(DiffLine(kind: .hunk, text: line))
            } else if !inHunk {
                if line.hasPrefix("+++ b/") { path = String(line.dropFirst(6)) }
                if line.hasPrefix("Binary files") { lines.append(DiffLine(kind: .context, text: "Binary file")) }
            } else if line.hasPrefix("+") {
                lines.append(DiffLine(kind: .added, text: String(line.dropFirst())))
            } else if line.hasPrefix("-") {
                lines.append(DiffLine(kind: .removed, text: String(line.dropFirst())))
            } else if line.hasPrefix(" ") {
                lines.append(DiffLine(kind: .context, text: String(line.dropFirst())))
            }
        }
        close()
        return files
    }
}

public extension ModifiedFile {
    /// Git's status letter as a word.
    var statusWord: String {
        let code = status.trimmingCharacters(in: .whitespaces)
        if code.hasPrefix("?") || code.hasPrefix("A") { return "New" }
        if code.hasPrefix("D") { return "Deleted" }
        if code.hasPrefix("R") { return "Renamed" }
        return "Changed"
    }
}
