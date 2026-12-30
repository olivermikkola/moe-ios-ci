import MoEKit
import SwiftUI

struct ChatsView: View {
    @EnvironmentObject private var model: AppModel
    @Binding var path: [String]
    @Binding var showNewChat: Bool
    @Binding var prefill: String
    @State private var query = ""

    private var sections: [ThreadList.Section] {
        ThreadList.sections(
            ThreadList.visible(model.threads, query: query, approvals: model.approvals),
            approvals: model.approvals
        )
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let error = model.lastError {
                    ErrorBanner(message: error)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                ForEach(sections) { section in
                    Section {
                        ForEach(section.threads) { thread in
                            NavigationLink(value: thread.id) {
                                ThreadRow(
                                    thread: thread,
                                    approval: thread.pendingApproval ?? model.approvals.first { $0.conversationID == thread.id },
                                    harness: model.harnessName(thread.harness)
                                )
                            }
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .accessibilityIdentifier("thread-row-\(thread.id)")
                        }
                    } header: {
                        Text(["Waiting on you", "Working"].contains(section.title)
                            ? "\(section.title) · \(section.threads.count)" : section.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.quiet)
                    }
                }
            }
            .listStyle(.plain)
            .listSectionSpacing(.compact)
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
            .overlay { empty }
            .searchable(text: $query, prompt: "Search chats")
            .refreshable { await model.refreshAll() }
            .navigationTitle("Chats")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        prefill = ""
                        showNewChat = true
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("New chat")
                    .accessibilityIdentifier("new-chat")
                }
            }
            .navigationDestination(for: String.self) { id in
                // A new identity per chat: one that replaces another must not keep its agent or model.
                ThreadView(threadID: id)
                    .id(id)
                    .environmentObject(model)
            }
        }
    }

    @ViewBuilder
    private var empty: some View {
        if sections.isEmpty {
            if !query.isEmpty {
                ContentUnavailableView.search(text: query)
            } else if model.isRefreshing {
                ProgressView()
            } else {
                ContentUnavailableView {
                    Label("No chats yet", systemImage: "bubble.left.and.bubble.right")
                } description: {
                    Text("Ask any agent on your computer. The answer shows up here.")
                } actions: {
                    Button("Start a chat") { showNewChat = true }
                        .buttonStyle(MoeButtonStyle())
                }
            }
        }
    }
}

struct ThreadRow: View {
    let thread: ChatThread
    let approval: ApprovalItem?
    let harness: String
    @Environment(\.dynamicTypeSize) private var typeSize

    private var lines: Int { typeSize.isAccessibilitySize ? 2 : 1 }

    private var state: RunState {
        approval != nil ? .waiting : thread.isBusy ? .working : .done
    }

    var body: some View {
        HStack(spacing: 14) {
            AgentMark(harness: thread.harness, state: state)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(thread.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(lines)
                    Spacer(minLength: 4)
                    if state == .done, let date = thread.updatedDate {
                        Text(ThreadList.stamp(date))
                            .font(.caption)
                            .foregroundStyle(Theme.quiet)
                    }
                }
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(state == .waiting ? Theme.attention : Theme.quiet)
                    .lineLimit(lines)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        if let approval { return "\(harness) wants to \(Activity.request(for: approval.toolName))" }
        return [harness, thread.lastPreview].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
