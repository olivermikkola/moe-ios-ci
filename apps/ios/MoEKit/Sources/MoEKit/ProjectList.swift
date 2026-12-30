import Foundation

/// One project as the phone shows it: the folder, and every chat working in it
/// or in one of its separate copies, whichever harness runs the chat.
public struct ProjectSummary: Identifiable, Hashable, Sendable {
    public let project: Project
    public let threads: [ChatThread]
    public let waiting: Int
    public let working: Int

    public var id: String { project.workdir }
    public var name: String { project.name }
    public var lastActivity: Date? { threads.compactMap(\.updatedDate).max() }

    /// Harness ids in the project, the most recently listed chat first.
    public var harnesses: [String] {
        threads.reduce(into: [String]()) { found, thread in
            if !found.contains(thread.harness) { found.append(thread.harness) }
        }
    }
}

public enum ProjectList {
    /// Puts every chat in the project it works in. Deck lists only the most
    /// recently used folders, so a chat in an older one still gets a project.
    public static func summaries(
        projects: [Project],
        threads: [ChatThread],
        approvals: [ApprovalItem]
    ) -> [ProjectSummary] {
        let index = Index(projects)
        var added: [Project] = []
        var groups: [String: [ChatThread]] = [:]
        for thread in ThreadList.visible(threads, query: "", approvals: approvals) {
            guard let root = index.root(for: thread.workdir) else { continue }
            if groups[root] == nil, !index.projects.contains(where: { $0.workdir == root }) {
                added.append(Project(workdir: root, name: Path.name(root)))
            }
            groups[root, default: []].append(thread)
        }
        let all = index.projects + added
        return all
            .filter { groups[$0.workdir] != nil || !index.isContainer($0.workdir) }
            .map { project in
                let chats = groups[project.workdir] ?? []
                return ProjectSummary(
                    project: project,
                    threads: chats,
                    waiting: ThreadList.waitingCount(chats, approvals: approvals),
                    working: ThreadList.workingCount(chats, approvals: approvals)
                )
            }
            .enumerated()
            .sorted { lhs, rhs in
                let left = rank(lhs.element), right = rank(rhs.element)
                if left != right { return left < right }
                let leftDate = lhs.element.lastActivity ?? .distantPast
                let rightDate = rhs.element.lastActivity ?? .distantPast
                return leftDate == rightDate ? lhs.offset < rhs.offset : leftDate > rightDate
            }
            .map(\.element)
    }

    /// The separate copy a chat works in, or nil when it is in the project folder.
    public static func copyBranch(of thread: ChatThread, in project: Project) -> String? {
        guard let workdir = thread.workdir.map(Path.clean) else { return nil }
        return project.worktrees
            .filter { !$0.isMain && Path.contains($0.path, workdir) }
            .max { $0.path.count < $1.path.count }?
            .branch
    }

    /// What is waiting for you, what is running, and the rest.
    public static func sections(_ threads: [ChatThread], approvals: [ApprovalItem]) -> [ThreadList.Section] {
        let groups = Dictionary(grouping: threads) { ThreadList.state($0, approvals: approvals) }
        return [(RunState.waiting, "Waiting on you"), (.working, "Working"), (.done, "Done")].compactMap { state, title in
            groups[state].map { ThreadList.Section(title: title, threads: $0) }
        }
    }

    private static func rank(_ summary: ProjectSummary) -> Int {
        summary.waiting > 0 ? 0 : summary.working > 0 ? 1 : 2
    }

    private struct Index {
        let projects: [Project]
        private let copies: [(path: String, root: String)]
        private let parents: Set<String>

        init(_ listed: [Project]) {
            var kept: [Project] = []
            var copies: [(path: String, root: String)] = []
            for project in listed {
                let main = project.worktrees.first(where: \.isMain)?.path ?? project.workdir
                copies += project.worktrees.filter { !$0.isMain }.map { ($0.path, main) }
                // A copy that Deck lists beside its project is not a second project.
                if main != project.workdir, listed.contains(where: { $0.workdir == main }) { continue }
                if !kept.contains(where: { $0.workdir == project.workdir }) { kept.append(project) }
            }
            projects = kept
            self.copies = copies
            // Deck lists the home folder and the folders inside ~/Projects.
            parents = Set(kept.map { Path.parent($0.workdir) }.filter { parent in
                kept.contains { $0.workdir != parent && Path.contains($0.workdir, parent) }
            })
        }

        /// The home folder and folders that only hold copies of other projects.
        func isContainer(_ path: String) -> Bool {
            projects.contains { $0.workdir != path && Path.contains(path, $0.workdir) }
                || copies.contains { $0.path != path && $0.root != path && Path.contains(path, $0.path) }
        }

        func root(for workdir: String?) -> String? {
            guard let path = workdir.map(Path.clean), path.hasPrefix("/") else { return nil }
            if let copy = copies.filter({ Path.contains($0.path, path) }).max(by: { $0.path.count < $1.path.count }) {
                return copy.root
            }
            let inside = projects.map(\.workdir)
                .filter { $0 == path || (Path.contains($0, path) && !isContainer($0)) }
                .max { $0.count < $1.count }
            if let inside { return inside }
            guard let parent = parents.filter({ $0 != path && Path.contains($0, path) }).max(by: { $0.count < $1.count }) else {
                return path
            }
            let rest = path.dropFirst(parent.count).split(separator: "/")
            let root = Path.join(parent, String(rest[0]))
            // Deck keeps the copies of `name` in `name-wt`, and a removed copy is no longer listed.
            if root.hasSuffix("-wt"), projects.contains(where: { $0.workdir == root.dropLast(3) }) {
                return String(root.dropLast(3))
            }
            return root
        }
    }
}

private enum Path {
    static func clean(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    static func contains(_ folder: String, _ path: String) -> Bool {
        path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
    }

    static func parent(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/"), slash != path.startIndex else { return "/" }
        return String(path[..<slash])
    }

    static func join(_ folder: String, _ name: String) -> String {
        folder == "/" ? "/" + name : folder + "/" + name
    }

    static func name(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }
}
