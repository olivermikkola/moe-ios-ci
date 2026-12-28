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
                    Section(section.title) {
                        ForEach(section.threads) { thread in
                            NavigationLink(value: thread.id) {
                                ThreadRow(
                                    thread: thread,
                                    state: ThreadList.state(thread, approvals: model.approvals),
                                    harness: model.harnesses.first(where: { $0.id == thread.harness })?.displayName ?? thread.harness
                                )
                            }
                            .listRowBackground(Color.clear)
                            .accessibilityIdentifier("thread-row-\(thread.id)")
                        }
                    }
                }
            }
            .listStyle(.plain)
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
                ThreadView(threadID: id)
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
                } actions: {
                    Button("Start a chat") { showNewChat = true }
                }
            }
        }
    }
}

struct ThreadRow: View {
    let thread: ChatThread
    let state: RunState
    let harness: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                if state != .done { PulsingDot() }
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
                .foregroundStyle(state == .waiting ? Theme.attention : Theme.quiet)
                .lineLimit(1)
        }
        .padding(.vertical, 4)
    }

    private var detail: String {
        if state == .waiting { return "\(harness) is waiting for you" }
        return [harness, thread.lastPreview].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
