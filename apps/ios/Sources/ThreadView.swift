import MoEKit
import SwiftUI
import UIKit

struct ThreadView: View {
    @EnvironmentObject private var model: AppModel
    let threadID: String
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var error: String?
    @State private var offline = false
    @State private var harness = "claude"
    @State private var modelID = ""
    @State private var effort = "medium"
    @State private var didLoadPickers = false
    @State private var showWorkspace = false
    @State private var showHandOver = false
    @State private var confirmAlways: ApprovalItem?
    @State private var deciding = false
    @State private var decisionError: String?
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
            .onChange(of: activeApproval?.id) { _, id in
                decisionError = nil
                if id != nil, atEnd { scrollToEnd(proxy) }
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
        let speakers = changedSpeakers(messages)
        return VStack(alignment: .leading, spacing: 22) {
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
                MessageRow(
                    message: message,
                    speaker: speakers[message.id],
                    showsActions: message.id == messages.last?.id && state == .done
                )
                .equatable()
            }
            ForEach(pending) { item in
                MessageRow(
                    message: ChatMessage(id: item.id, role: "user", harness: "", text: item.text, images: item.images),
                    speaker: nil,
                    showsActions: false
                )
                    .equatable()
                    .opacity(0.6)
            }
            if let approval = activeApproval {
                approvalCard(approval)
            }
            if activeApproval == nil, state == .working || !pending.isEmpty {
                statusLine
            }
            Color.clear.frame(height: 1).id(Self.end)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    /// Names the agent where the answer moves from one to another. A chat that
    /// stays with one agent already says so in its title.
    private func changedSpeakers(_ messages: [ChatMessage]) -> [String: String] {
        let replies = messages.filter { !$0.isFromUser && !$0.harness.isEmpty }
        guard Set(replies.map(\.harness)).count > 1 else { return [:] }
        var names: [String: String] = [:]
        var previous = ""
        for reply in replies {
            if reply.harness != previous { names[reply.id] = model.harnessName(reply.harness) }
            previous = reply.harness
        }
        return names
    }

    /// A pill, so the title stays readable over text that scrolls behind it.
    private var titleView: some View {
        HStack(spacing: 10) {
            AgentMark(harness: summary?.harness ?? harness, size: 26, state: state)
            VStack(alignment: .leading, spacing: 0) {
                Text(summary?.title ?? "Conversation")
                    .font(.subheadline.weight(.semibold))
                Text(offline ? "Reconnecting…" : subtitle)
                    .font(.caption)
                    .foregroundStyle(state == .waiting && !offline ? Theme.attention : Theme.quiet)
            }
            .lineLimit(1)
        }
        .padding(.leading, 9)
        .padding(.trailing, 16)
        .frame(minHeight: 44)
        .moeFloating(Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("thread-status")
    }

    private var subtitle: String {
        guard let summary else { return "" }
        let name = model.harnessName(summary.harness)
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
            HStack(spacing: 6) {
                if activeApproval != nil {
                    Text("Waiting on you").foregroundStyle(Theme.attention)
                }
                Image(systemName: "arrow.down")
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, activeApproval == nil ? 0 : 16)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .moeFloating(Capsule())
        .padding(.bottom, 10)
        .transition(.scale.combined(with: .opacity))
        .accessibilityLabel(activeApproval == nil ? "Jump to the newest message" : "Jump to the question waiting on you")
        .accessibilityIdentifier("jump-to-end")
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(Self.end, anchor: .bottom) }
    }

    private func decide(_ approval: ApprovalItem, _ decision: String) {
        guard !deciding else { return }
        deciding = true
        decisionError = nil
        Task {
            await model.decide(approval, decision: decision)
            let failed = model.approvals.contains { $0.id == approval.id }
            let reason = model.lastError
            await load()
            if failed { decisionError = reason ?? "Your answer didn't reach the computer. Try again." }
            deciding = false
        }
    }

    private var statusLine: some View {
        HStack(spacing: 12) {
            AgentMark(harness: summary?.harness ?? harness, size: 24, state: .working)
            Text(Activity.live(pending.isEmpty ? detail?.messages ?? [] : []))
                .font(.subheadline)
                .foregroundStyle(Theme.quiet)
        }
        .padding(.leading, 3)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("working-line")
    }

    private func approvalCard(_ approval: ApprovalItem) -> some View {
        let agent = model.harnessName(summary?.harness ?? harness)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                AgentMark(harness: summary?.harness ?? harness, size: 32, state: .waiting)
                Text("\(agent) wants to \(Activity.request(for: approval.toolName))")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !approval.target.isEmpty {
                // All of it, always: you can't approve what you can't read.
                Text(approval.target)
                    .font(.system(.subheadline, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Theme.canvas, in: RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
            }
            if let decisionError { ErrorBanner(message: decisionError) }
            VStack(spacing: 4) {
                let buttons = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                buttons { decisionButtons(approval) }
                Button("Always allow \(approval.toolName.isEmpty ? "this" : approval.toolName)") { confirmAlways = approval }
                    .font(.subheadline)
                    .foregroundStyle(Theme.quiet)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("approve-always")
            }
            .disabled(deciding)
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 6)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.radiusLarge, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLarge, style: .continuous).strokeBorder(Theme.outline, lineWidth: 1))
    }

    @ViewBuilder
    private func decisionButtons(_ approval: ApprovalItem) -> some View {
        Button("Deny") { decide(approval, "deny") }
            .buttonStyle(MoeButtonStyle(kind: .danger))
            .accessibilityIdentifier("approve-deny")
        Button("Allow once") { decide(approval, "allow_once") }
            .buttonStyle(MoeButtonStyle())
            .accessibilityIdentifier("approve-once")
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
    let speaker: String?
    let showsActions: Bool

    nonisolated static func == (lhs: MessageRow, rhs: MessageRow) -> Bool {
        lhs.message == rhs.message && lhs.speaker == rhs.speaker && lhs.showsActions == rhs.showsActions
    }

    var body: some View {
        VStack(alignment: message.isFromUser ? .trailing : .leading, spacing: 10) {
            if message.isFromUser {
                Text(message.text)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(Theme.bubbleUser, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = message.text
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                    }
                    .padding(.leading, 48)
            } else {
                if let speaker {
                    HStack(spacing: 8) {
                        AgentMark(harness: message.harness, size: 24)
                        Text(speaker).font(.subheadline.weight(.semibold))
                    }
                }
                if !message.tools.isEmpty { StepsView(steps: message.tools) }
                if !message.text.isEmpty { MarkdownText(text: message.text) }
            }
            ForEach(message.images, id: \.self) { reference in
                MessageImage(reference: reference)
                    .frame(maxWidth: 280)
            }
            if showsActions, !message.isFromUser, !message.text.isEmpty {
                HStack(spacing: 0) {
                    CopyButton(text: message.text, label: "Copy reply")
                    ShareLink(item: message.text) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.quiet)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Share reply")
                }
                .padding(.leading, -14)
                .padding(.top, -8)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.isFromUser ? .trailing : .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(message.isFromUser ? "You" : message.harness)
    }
}

/// What the agent did on the way to its answer: one line, and the detail one tap away.
private struct StepsView: View {
    let steps: [ToolStep]
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { open.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text(Activity.summary(of: steps))
                        .multilineTextAlignment(.leading)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .font(.subheadline)
                .foregroundStyle(Theme.quiet)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "Open" : "Closed")
            .accessibilityIdentifier("steps-toggle")
            if open {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: Activity.symbol(for: step.name))
                                .font(.caption)
                                .frame(width: 18)
                            Text(step.summary.isEmpty ? step.name : step.summary)
                                .font(.system(.caption, design: .monospaced))
                                .lineLimit(3)
                                .textSelection(.enabled)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(step.name) \(step.summary)")
                    }
                }
                .foregroundStyle(Theme.quiet)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
                .padding(.top, 6)
            }
        }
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
