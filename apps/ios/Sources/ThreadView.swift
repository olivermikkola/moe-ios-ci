import MoEKit
import SwiftUI
import UIKit

struct ThreadView: View {
    @EnvironmentObject private var model: AppModel
    let threadID: String

    @State private var error: String?
    @State private var offline = false
    @State private var harness = "claude"
    @State private var modelID = ""
    @State private var effort = "medium"
    @State private var didLoadPickers = false
    @State private var showWorkspace = false
    @State private var showHandOver = false
    @State private var confirmAlways: ApprovalItem?
    @State private var shown = Self.window
    @State private var viewport: CGFloat = 0
    @State private var atEnd = true

    private static let window = 40
    private static let end = "transcript-end"

    private var detail: ThreadDetail? { model.details[threadID] }
    private var pending: [PendingMessage] { model.pending[threadID] ?? [] }

    private var summary: ChatThread? {
        detail?.summary ?? model.threads.first(where: { $0.id == threadID })
    }

    private var state: RunState {
        guard let summary else { return .working }
        return ThreadList.state(summary, approvals: model.approvals)
    }

    private var activeApproval: ApprovalItem? {
        detail?.summary.pendingApproval ?? model.approvals.first(where: { $0.conversationID == threadID })
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                transcript
                    .onGeometryChange(for: Bool.self) { [viewport] geometry in
                        geometry.frame(in: .named("transcript")).maxY < viewport + 80
                    } action: { atEnd = $0 }
            }
            .coordinateSpace(.named("transcript"))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
            .startsAtNewest()
            .background(Theme.canvas)
            .scrollDismissesKeyboard(.interactively)
            .overlay(alignment: .bottom) {
                if !atEnd, detail != nil {
                    jumpButton { scrollToEnd(proxy) }
                }
            }
            .animation(.snappy(duration: 0.2), value: atEnd)
            .onChange(of: detail?.messages.last) { _, _ in
                // Follow new text only for someone already reading the end.
                if atEnd { scrollToEnd(proxy) }
            }
            .onChange(of: pending.count) { before, after in
                if after > before { scrollToEnd(proxy) }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        }
        .navigationTitle(summary?.title ?? "Conversation")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .principal) { titleView }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showWorkspace = true
                } label: {
                    Image(systemName: "arrow.triangle.branch")
                }
                .accessibilityLabel("Changes")
                .accessibilityIdentifier("workspace-toggle")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showHandOver = true
                    } label: {
                        Label("Hand over to another agent", systemImage: "arrow.left.arrow.right")
                    }
                    .disabled(summary == nil)
                    .accessibilityIdentifier("hand-over")
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("More")
                .accessibilityIdentifier("thread-more")
            }
        }
        .sheet(isPresented: $showWorkspace) {
            WorkspaceSheet(thread: summary)
                .environmentObject(model)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showHandOver) {
            if let summary {
                HandOverView(thread: summary) { id in
                    showHandOver = false
                    model.route = .thread(id)
                }
                .environmentObject(model)
            }
        }
        .confirmationDialog(
            "Always allow \(confirmAlways?.toolName ?? "this")?",
            isPresented: Binding(
                get: { confirmAlways != nil },
                set: { if !$0 { confirmAlways = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let approval = confirmAlways {
                Button("Always allow", role: .destructive) {
                    confirmAlways = nil
                    decide(approval, "allow_always")
                }
            }
            Button("Cancel", role: .cancel) { confirmAlways = nil }
        } message: {
            Text("This remembers the decision for future runs.")
        }
        .onAppear { model.activeThreadID = threadID }
        .onDisappear {
            if model.activeThreadID == threadID { model.activeThreadID = nil }
        }
        .task(id: threadID) {
            loadPickers()
            if model.isFixture {
                await load()
                return
            }
            var backoff: UInt64 = 1_000_000_000
            while !Task.isCancelled {
                do {
                    for try await _ in model.streamThread(id: threadID) {
                        error = nil
                        offline = false
                        backoff = 1_000_000_000
                        loadPickers()
                    }
                    guard !Task.isCancelled else { return }
                } catch let streamError as MoEError {
                    if case .http(let status, _) = streamError, [404, 405, 501].contains(status) {
                        await pollFallback()
                        return
                    }
                    if case .notPaired = streamError { return }
                    if case .phoneOff = streamError { return }
                    guard !Task.isCancelled else { return }
                    offline = detail != nil
                    error = detail == nil ? streamError.localizedDescription : nil
                } catch is CancellationError {
                    return
                } catch let streamError {
                    guard !Task.isCancelled else { return }
                    offline = detail != nil
                    error = detail == nil ? streamError.localizedDescription : nil
                }
                try? await Task.sleep(nanoseconds: backoff)
                backoff = min(backoff * 2, 5_000_000_000)
            }
        }
    }

    private var transcript: some View {
        let messages = detail?.messages ?? []
        return VStack(alignment: .leading, spacing: 20) {
            if messages.count > shown {
                Button("Show earlier messages") { shown += Self.window }
                    .font(.footnote)
                    .foregroundStyle(Theme.quiet)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("show-earlier")
            }
            if let error {
                ErrorBanner(message: error)
            }
            if detail == nil, pending.isEmpty, error == nil {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
            }
            ForEach(messages.suffix(shown)) { message in
                MessageRow(message: message).equatable()
            }
            ForEach(pending) { item in
                MessageRow(message: ChatMessage(id: item.id, role: "user", harness: "", text: item.text, images: item.images))
                    .equatable()
                    .opacity(0.6)
            }
            if let approval = activeApproval {
                approvalCard(approval)
            }
            if state == .working || !pending.isEmpty {
                statusLine
            }
            Color.clear.frame(height: 1).id(Self.end)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    private var titleView: some View {
        VStack(spacing: 1) {
            Text(summary?.title ?? "Conversation")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text(offline ? "Reconnecting…" : subtitle)
                .font(.caption2)
                .foregroundStyle(state == .waiting && !offline ? Theme.attention : Theme.quiet)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("thread-status")
    }

    private var subtitle: String {
        guard let summary else { return "" }
        let name = model.harnesses.first(where: { $0.id == summary.harness })?.displayName ?? summary.harness
        let ending = state == .done ? summary.modelLabel : state.label
        return [name, ending].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var composer: some View {
        ComposerView(
            harnesses: model.harnesses,
            harness: $harness,
            modelID: $modelID,
            effort: $effort,
            busy: summary?.isBusy ?? false,
            draftKey: threadID,
            queued: model.queued[threadID] ?? [],
            queuePaused: model.pausedQueues.contains(threadID),
            onSend: { text, images in
                await model.post(
                    threadID: threadID,
                    text: text,
                    harness: harness,
                    model: modelID,
                    effort: effort,
                    images: images
                )
            },
            onQueue: { text, images in
                model.enqueue(
                    threadID: threadID,
                    text: text,
                    harness: harness,
                    model: modelID,
                    effort: effort,
                    images: images
                )
            },
            onRemoveQueued: { item in
                model.removeQueued(id: item.id, threadID: threadID)
            },
            onSendQueuedNow: {
                await model.sendQueuedNow(threadID: threadID)
            },
            onStop: {
                await model.stop(threadID: threadID)
                await load()
            }
        )
    }

    private func jumpButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "arrow.down")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 38, height: 38)
                .background(.regularMaterial, in: Circle())
                .overlay(Circle().stroke(Theme.line, lineWidth: 1))
        }
        .padding(.bottom, 10)
        .transition(.scale.combined(with: .opacity))
        .accessibilityLabel("Jump to the newest message")
        .accessibilityIdentifier("jump-to-end")
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(Self.end, anchor: .bottom) }
    }

    private func decide(_ approval: ApprovalItem, _ decision: String) {
        Task {
            await model.decide(approval, decision: decision)
            await load()
        }
    }

    private var statusLine: some View {
        HStack(spacing: 8) {
            PulsingDot()
            Text(ThreadList.latestActivity(detail?.messages ?? []).phrase)
                .font(.footnote)
                .foregroundStyle(Theme.quiet)
        }
        .accessibilityIdentifier("working-line")
    }

    private func approvalCard(_ approval: ApprovalItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Allow this?")
                .font(.headline)
            Text("\(approval.toolName) · \(approval.target)")
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(Theme.quiet)
                .textSelection(.enabled)
            HStack(spacing: 10) {
                Button("Allow once") { decide(approval, "allow_once") }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .foregroundStyle(Theme.accentInk)
                .accessibilityIdentifier("approve-once")

                Button("Always") { confirmAlways = approval }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("approve-always")

                Button("Deny", role: .destructive) { decide(approval, "deny") }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("approve-deny")
            }
        }
        .moeCard()
    }

    private func pollFallback() async {
        await load()
        while !Task.isCancelled {
            let delay: UInt64 = (summary?.isBusy ?? false) ? 1_000_000_000 : 3_000_000_000
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            await load()
        }
    }

    private func load() async {
        if await model.loadThread(id: threadID) != nil {
            error = nil
            offline = false
            loadPickers()
        } else if !Task.isCancelled {
            offline = detail != nil
            error = detail == nil ? (model.lastError ?? "Couldn't load this conversation.") : nil
        }
    }

    private func loadPickers() {
        guard !didLoadPickers, let loaded = detail?.summary else { return }
        didLoadPickers = true
        harness = loaded.harness
        modelID = loaded.model
        effort = loaded.effort ?? "medium"
    }
}

/// Equatable, so a poll that changes nothing doesn't rebuild the text under a
/// finger that is selecting it.
private struct MessageRow: View, Equatable {
    let message: ChatMessage

    nonisolated static func == (lhs: MessageRow, rhs: MessageRow) -> Bool { lhs.message == rhs.message }

    var body: some View {
        VStack(alignment: message.isFromUser ? .trailing : .leading, spacing: 8) {
            if message.isFromUser {
                Text(message.text)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 10)
                    .background(Theme.bubbleUser, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .contextMenu { copyButton }
                    .padding(.leading, 48)
            } else {
                if !message.tools.isEmpty { steps }
                if !message.text.isEmpty { MarkdownText(text: message.text) }
            }
            ForEach(message.images, id: \.self) { reference in
                MessageImage(reference: reference)
                    .frame(maxWidth: 280)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.isFromUser ? .trailing : .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(message.isFromUser ? "You" : message.harness)
    }

    private var copyButton: some View {
        Button {
            UIPasteboard.general.string = message.text
        } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }
    }

    private var steps: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(message.tools.enumerated()), id: \.offset) { _, step in
                    Text("\(Text(step.name).fontWeight(.semibold))  \(step.summary)")
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
        } label: {
            Text(ThreadList.latestActivity([message]).phrase)
        }
        .font(.footnote)
        .foregroundStyle(Theme.quiet)
        .tint(Theme.quiet)
    }
}

private extension View {
    /// Open at the newest message; a short conversation still starts at the top.
    @ViewBuilder
    func startsAtNewest() -> some View {
        if #available(iOS 18.0, *) {
            defaultScrollAnchor(.bottom).defaultScrollAnchor(.top, for: .alignment)
        } else {
            defaultScrollAnchor(.bottom)
        }
    }
}

struct PulsingDot: View {
    @State private var visible = true

    var body: some View {
        Circle()
            .fill(Theme.attention)
            .frame(width: 7, height: 7)
            .opacity(visible ? 1 : 0.3)
            .onAppear {
                withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                    visible = false
                }
            }
    }
}

struct WorkspaceSheet: View {
    @EnvironmentObject private var model: AppModel
    let thread: ChatThread?
    @Environment(\.dismiss) private var dismiss
    @State private var info: WorkspaceInfo?
    @State private var diff = ""
    @State private var loading = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if loading {
                        ProgressView()
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "folder")
                            Text(info?.workdir ?? thread?.workdir ?? "~")
                                .font(.system(.caption, design: .monospaced))
                            if let branch = info?.branch {
                                Text("(\(branch))").font(.caption).foregroundStyle(Theme.quiet)
                            }
                        }
                        if let files = info?.modifiedFiles, !files.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Changed files")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.quiet)
                                ForEach(files) { file in
                                    HStack {
                                        Text(file.status).font(.system(.caption, design: .monospaced))
                                        Text(file.path).font(.system(.caption, design: .monospaced))
                                    }
                                }
                            }
                            .moeCard()
                        }
                        Text(diff.isEmpty ? "Working tree clean." : diff)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .padding(16)
            }
            .background(Theme.canvas)
            .navigationTitle("Changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                let result = await model.workspace(thread: thread ?? ChatThread(id: "", title: "", harness: ""))
                info = result.0
                diff = result.1
                loading = false
            }
        }
    }
}
