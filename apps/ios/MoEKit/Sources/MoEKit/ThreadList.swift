import Foundation

/// The four states from the architecture, mapped from what Deck reports today.
public enum RunState: Int, Comparable, Sendable {
    case waiting = 0
    case working = 1
    case done = 2

    public static func < (lhs: RunState, rhs: RunState) -> Bool { lhs.rawValue < rhs.rawValue }

    public var label: String {
        switch self {
        case .waiting: return "waiting for you"
        case .working: return "working"
        case .done: return "done"
        }
    }
}

public enum ThreadList {
    public static func isUnused(_ thread: ChatThread) -> Bool {
        thread.title == "New ChatThread" && thread.lastPreview == "Ready for commands"
    }

    public static func state(_ thread: ChatThread, approvals: [ApprovalItem]) -> RunState {
        if thread.pendingApproval != nil || approvals.contains(where: { $0.conversationID == thread.id }) {
            return .waiting
        }
        return thread.isBusy ? .working : .done
    }

    public static func matches(_ thread: ChatThread, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return true }
        return [thread.title, thread.lastPreview, thread.harness]
            .contains { $0.lowercased().contains(needle) }
    }

    /// Every chat stays listed, newest first. Runs that need attention come
    /// first, then working runs, then finished ones. Only an untouched empty
    /// stub is hidden, and even that stays while it needs attention.
    public static func visible(
        _ threads: [ChatThread],
        query: String,
        approvals: [ApprovalItem]
    ) -> [ChatThread] {
        threads
            .filter { matches($0, query: query) }
            .filter { !isUnused($0) || state($0, approvals: approvals) != .done }
            .sorted { lhs, rhs in
                let left = state(lhs, approvals: approvals)
                let right = state(rhs, approvals: approvals)
                if left != right { return left < right }
                return (lhs.updatedAt ?? 0) > (rhs.updatedAt ?? 0)
            }
    }

    public struct Section: Identifiable, Sendable {
        public let title: String
        public let threads: [ChatThread]
        public var id: String { title }
    }

    /// Groups an already ordered list: what is running now, then by day.
    public static func sections(
        _ threads: [ChatThread],
        approvals: [ApprovalItem],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [Section] {
        let names = ["Now", "Today", "Yesterday", "Previous 7 days", "Earlier"]
        let groups = Dictionary(grouping: threads) { thread -> String in
            if state(thread, approvals: approvals) != .done { return names[0] }
            guard let date = thread.updatedDate else { return names[4] }
            let days = calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)
            ).day ?? 99
            return days <= 0 ? names[1] : days == 1 ? names[2] : days <= 7 ? names[3] : names[4]
        }
        return names.compactMap { name in groups[name].map { Section(title: name, threads: $0) } }
    }

    /// The time for today, the date for anything older.
    public static func stamp(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = .current
        if calendar.isDateInToday(date) { formatter.timeStyle = .short } else { formatter.setLocalizedDateFormatFromTemplate("dMMM") }
        return formatter.string(from: date)
    }

    public static func waitingCount(_ threads: [ChatThread], approvals: [ApprovalItem]) -> Int {
        threads.filter { state($0, approvals: approvals) == .waiting }.count
    }

    public static func workingCount(_ threads: [ChatThread], approvals: [ApprovalItem]) -> Int {
        threads.filter { state($0, approvals: approvals) == .working }.count
    }

    public static func workingIDs(_ threads: [ChatThread], approvals: [ApprovalItem]) -> Set<String> {
        Set(threads.filter { state($0, approvals: approvals) == .working }.map(\.id))
    }

    /// Runs that were working and have now finished (not waiting on approval and not stopped by hand).
    public static func finished(
        previouslyWorking: Set<String>,
        current: [ChatThread],
        approvals: [ApprovalItem],
        stopped: Set<String> = []
    ) -> [ChatThread] {
        current.filter { thread in
            previouslyWorking.contains(thread.id)
                && !stopped.contains(thread.id)
                && state(thread, approvals: approvals) == .done
        }
    }

    public static func latestActivity(_ messages: [ChatMessage]) -> (phrase: String, steps: [ToolStep]) {
        guard let message = messages.last(where: { !$0.isFromUser }) else { return ("Working on it", []) }
        let tools = message.tools
        guard let last = tools.last else { return ("Working on it", tools) }
        let phrase: String
        if tools.count > 1 {
            phrase = "Finished \(tools.count) steps"
        } else {
            phrase = Activity.phrase(for: last.name, done: true)
        }
        return (phrase, tools)
    }
}

public enum Activity {
    public static func phrase(for tool: String, done: Bool) -> String {
        let name = tool.lowercased()
        func say(_ live: String, _ past: String) -> String { done ? past : live }
        if name.contains("read") || name.contains("open") || name.contains("view") { return say("Reading a file", "Read a file") }
        if name.contains("search") || name.contains("grep") || name.contains("find") || name.contains("glob") { return say("Searching the project", "Searched the project") }
        if name.contains("edit") || name.contains("write") || name.contains("patch") || name.contains("replace") { return say("Editing a file", "Edited a file") }
        if name.contains("shell") || name.contains("command") || name.contains("bash") || name.contains("exec") || name.contains("run") { return say("Running a command", "Ran a command") }
        if name.contains("web") || name.contains("fetch") || name.contains("browse") { return say("Looking something up", "Looked something up") }
        return say("Working", "Took a step")
    }
}
