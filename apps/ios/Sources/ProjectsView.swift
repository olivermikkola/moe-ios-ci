import MoEKit
import SwiftUI

/// Every project on the computer. A project holds the chats of all harnesses
/// that work in it.
struct ProjectsView: View {
    enum Screen: Hashable {
        case project(String)
        case thread(String)
    }

    @EnvironmentObject private var model: AppModel
    @Binding var path: [Screen]
    @State private var query = ""

    var body: some View {
        let shown = model.projectSummaries.filter {
            let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            return needle.isEmpty || $0.name.localizedCaseInsensitiveContains(needle)
        }
        NavigationStack(path: $path) {
            List {
                if let error = model.lastError {
                    ErrorBanner(message: error)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                ForEach(shown) { summary in
                    NavigationLink(value: Screen.project(summary.id)) {
                        ProjectRow(summary: summary)
                    }
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("project-row-\(summary.name)")
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
            .overlay {
                if shown.isEmpty {
                    if !query.isEmpty {
                        ContentUnavailableView.search(text: query)
                    } else if model.isRefreshing {
                        ProgressView()
                    } else {
                        ContentUnavailableView(
                            "No projects yet",
                            systemImage: "square.stack",
                            description: Text("Folders in Projects on your computer show up here.")
                        )
                    }
                }
            }
            .searchable(text: $query, prompt: "Search projects")
            .refreshable { await model.refreshAll() }
            .navigationTitle("Projects")
            .task { await model.refreshProjects() }
            .navigationDestination(for: Screen.self) { screen in
                switch screen {
                case .project(let id):
                    ProjectView(projectID: id, path: $path)
                        .environmentObject(model)
                case .thread(let id):
                    ThreadView(threadID: id)
                        .environmentObject(model)
                }
            }
        }
    }
}

private struct ProjectRow: View {
    @EnvironmentObject private var model: AppModel
    let summary: ProjectSummary

    var body: some View {
        HStack(spacing: 12) {
            ProjectMark(name: summary.name)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(summary.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if let date = summary.lastActivity {
                        Text(ThreadList.stamp(date))
                            .font(.caption)
                            .foregroundStyle(Theme.quiet)
                    }
                }
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(summary.waiting > 0 ? Theme.attention : Theme.quiet)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts: [String] = []
        if summary.waiting > 0 { parts.append("\(summary.waiting) waiting on you") }
        if summary.working > 0 { parts.append("\(summary.working) working") }
        let names = summary.harnesses.map { model.harnessName($0) }
        parts.append(names.isEmpty ? "No chats yet" : names.formatted(.list(type: .and)))
        return parts.joined(separator: " · ")
    }
}

/// One project: what is waiting on you, what is running and what is done,
/// across every harness.
struct ProjectView: View {
    @EnvironmentObject private var model: AppModel
    let projectID: String
    @Binding var path: [ProjectsView.Screen]
    @State private var showNewChat = false

    var body: some View {
        let summary = model.projectSummaries.first { $0.id == projectID }
        let sections = ProjectList.sections(summary?.threads ?? [], approvals: model.approvals)
        List {
            ForEach(sections) { section in
                Section("\(section.title) · \(section.threads.count)") {
                    ForEach(section.threads) { thread in
                        NavigationLink(value: ProjectsView.Screen.thread(thread.id)) {
                            ProjectThreadRow(
                                thread: thread,
                                approval: thread.pendingApproval ?? model.approvals.first { $0.conversationID == thread.id },
                                harness: model.harnessName(thread.harness),
                                copyBranch: summary.flatMap { ProjectList.copyBranch(of: thread, in: $0.project) }
                            )
                        }
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("project-thread-\(thread.id)")
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.canvas)
        .overlay {
            if sections.isEmpty {
                ContentUnavailableView(
                    "No chats yet",
                    systemImage: "bubble.left.and.bubble.right",
                    description: Text("Start one with any agent. It opens in this project.")
                )
            }
        }
        .refreshable { await model.refreshAll() }
        .navigationTitle(summary?.name ?? "Project")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    ProjectMark(name: summary?.name ?? "", size: 26)
                    Text(summary?.name ?? "Project").font(.headline)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("project-title")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let project = summary?.project {
                newChatBar(project)
            }
        }
        .sheet(isPresented: $showNewChat) {
            if let project = summary?.project {
                NewThreadView(prefill: "", project: project) { id in
                    showNewChat = false
                    path.append(.thread(id))
                }
                .environmentObject(model)
            }
        }
    }

    private func newChatBar(_ project: Project) -> some View {
        Button {
            showNewChat = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus").font(.body.weight(.medium))
                Text("Ask an agent in \(project.name)").lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.quiet)
            .padding(.horizontal, 18)
            .frame(minHeight: 52)
            .background(Theme.raised, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.line))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .accessibilityIdentifier("project-new-chat")
    }
}

private struct ProjectThreadRow: View {
    let thread: ChatThread
    let approval: ApprovalItem?
    let harness: String
    let copyBranch: String?

    private var state: RunState {
        approval != nil ? .waiting : thread.isBusy ? .working : .done
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.medium))
                .foregroundStyle(state == .done ? Theme.quiet : Theme.attention)
                .frame(width: 22)
                .padding(.top, 1)
                .accessibilityLabel(state.label)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(thread.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if state == .done, let date = thread.updatedDate {
                        Text(ThreadList.stamp(date))
                            .font(.caption)
                            .foregroundStyle(Theme.quiet)
                    }
                }
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Theme.quiet)
                    .lineLimit(1)
                if copyBranch != nil || !pullRequests.isEmpty {
                    HStack(spacing: 6) {
                        if let copyBranch { chip(copyBranch, icon: "arrow.triangle.branch") }
                        ForEach(pullRequests, id: \.self) { url in
                            Link(destination: url) {
                                chip("#\(url.lastPathComponent)", icon: "arrow.triangle.pull")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Pull request \(url.lastPathComponent)")
                        }
                    }
                    .padding(.top, 3)
                }
            }
        }
        .padding(.vertical, 5)
    }

    private var icon: String {
        switch state {
        case .waiting: return "circle.lefthalf.filled"
        case .working: return "circle.dotted"
        case .done: return "checkmark.circle"
        }
    }

    private var detail: String {
        if let approval { return "\(harness) wants to use \(approval.toolName): \(approval.target)" }
        return [harness, thread.lastPreview].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Links come out of an agent's text, so only GitHub pull requests are opened.
    private var pullRequests: [URL] {
        Array(thread.prLinks.compactMap(URL.init(string:)).filter {
            $0.scheme == "https" && $0.host == "github.com" && $0.pathComponents.dropLast().last == "pull"
        }.suffix(2))
    }

    private func chip(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(Theme.quiet)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Theme.bubble, in: Capsule())
    }
}

private struct ProjectMark: View {
    let name: String
    var size: CGFloat = 38

    var body: some View {
        Text(name.prefix(1).uppercased())
            .font(.system(size: size * 0.46, weight: .semibold, design: .serif))
            .foregroundStyle(Theme.text)
            .frame(width: size, height: size)
            .background(Theme.bubble, in: Circle())
            .accessibilityHidden(true)
    }
}
