import Foundation
import MoEKit
import SwiftUI
import UIKit
import WidgetKit

@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case starting
        case pairing
        case ready
        case phoneOff
        case failed(String)
    }

    enum Route: Equatable {
        case chats
        case approvals
        case thread(String)
        case page(String)
        case newChat(String?)
    }

    @Published private(set) var phase: Phase = .starting
    @Published var address: String = ""
    @Published private(set) var deviceName: String?
    @Published private(set) var threads: [ChatThread] = []
    /// Conversations already opened, so going back to one is instant.
    @Published private(set) var details: [String: ThreadDetail] = [:]
    @Published private(set) var pending: [String: [PendingMessage]] = [:]
    @Published private(set) var queued: [String: [QueuedMessage]] = [:]
    @Published private(set) var pausedQueues: Set<String> = []
    /// Unsent text per conversation. Not published: only the composer reads it.
    var drafts: [String: String] = [:]
    @Published private(set) var harnesses: [HarnessInfo] = []
    @Published private(set) var approvals: [ApprovalItem] = []
    @Published private(set) var pages: [Page] = []
    @Published private(set) var projects: [Project] = []
    @Published private(set) var updates: [AppUpdate] = []
    @Published private(set) var me: DeviceMe?
    @Published private(set) var isRefreshing = false
    @Published private(set) var isPairing = false
    @Published var lastError: String?
    @Published private(set) var lastSynced: Date?
    @Published private(set) var pendingCaptures: [PendingCapture] = []
    @Published var route: Route?
    @Published private(set) var isFixture = false
    @Published var notifyOnFinish: Bool = Notifications.notifyOnFinish {
        didSet { Notifications.notifyOnFinish = notifyOnFinish }
    }
    /// The conversation currently open on screen, so we vibrate instead of raising a banner.
    var activeThreadID: String?

    private var client: MoEClient?
    private let makeClient: (MoEServer, String?) -> MoEClient
    private var fixtureWorld: FixtureWorld?
    private var rejectNextFixtureSend = false
    private var flushingQueues: Set<String> = []
    private var trackedWorkingIDs: Set<String> = []
    private var manuallyStoppedIDs: Set<String> = []
    private var polling: Task<Void, Never>?
    private let savedAddressKey = "moe.serverAddress"
    private let savedNameKey = "moe.deviceName"
    private var lastPersisted = Date.distantPast

    init(
        fixture: Bool = false,
        pairing: Bool = false,
        makeClient: @escaping (MoEServer, String?) -> MoEClient = { MoEClient(server: $0, token: $1) }
    ) {
        self.makeClient = makeClient
        address = UserDefaults.standard.string(forKey: savedAddressKey) ?? ""
        deviceName = UserDefaults.standard.string(forKey: savedNameKey)
        if pairing || ProcessInfo.processInfo.arguments.contains("-mo-pairing") {
            phase = .pairing
            return
        }
        if fixture || ProcessInfo.processInfo.arguments.contains("-mo-fixture") {
            isFixture = true
            rejectNextFixtureSend = ProcessInfo.processInfo.arguments.contains("-mo-reject-first-send")
            fixtureWorld = .live
            address = "moe-fixture"
            deviceName = "iPhone (fixture)"
            phase = .ready
            applyFixture()
        }
    }

    var sharedStore: SharedStore {
        let directory: URL
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.olivermikkola.moe") {
            directory = group
        } else {
            directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        }
        return SharedStore(directory: directory)
    }

    var waitingCount: Int {
        ThreadList.waitingCount(threads, approvals: approvals)
    }

    var workingCount: Int {
        ThreadList.workingCount(threads, approvals: approvals)
    }

    var projectSummaries: [ProjectSummary] {
        ProjectList.summaries(projects: projects, threads: threads, approvals: approvals)
    }

    func harnessName(_ id: String) -> String {
        harnesses.first { $0.id == id }?.displayName ?? id
    }

    var updateCount: Int {
        updates.filter(\.isBehind).count
    }

    // MARK: - Launch and connection

    func start() async {
        guard !isFixture else { return }
        guard phase == .starting else { return }
        guard let token = KeychainStore.loadToken(), !address.isEmpty else {
            phase = .pairing
            return
        }
        restoreSnapshot()
        do {
            let server = try MoEServer(address)
            await connect(makeClient(server, token), duringLaunch: true)
        } catch {
            lastError = error.localizedDescription
            phase = .pairing
        }
    }

    func pair(address rawAddress: String, code: String) async {
        guard !isPairing else { return }
        isPairing = true
        lastError = nil
        defer { isPairing = false }
        do {
            let server = try MoEServer(rawAddress)
            let client = makeClient(server, nil)
            let name = UIDevice.current.name
            let enrollment = try await client.enroll(
                code: code.trimmingCharacters(in: .whitespacesAndNewlines),
                name: name
            )
            try KeychainStore.saveToken(enrollment.token)
            address = server.origin
            UserDefaults.standard.set(address, forKey: savedAddressKey)
            deviceName = name
            UserDefaults.standard.set(name, forKey: savedNameKey)
            await connect(client, duringLaunch: false)
            if phase == .ready {
                Haptics.success()
            } else if phase != .phoneOff {
                Haptics.error()
            }
        } catch {
            lastError = error.localizedDescription
            Haptics.error()
        }
    }

    private func connect(_ client: MoEClient, duringLaunch: Bool) async {
        self.client = client
        lastError = nil
        do {
            let me = try await client.me()
            self.me = me
            if me.off {
                phase = .phoneOff
                return
            }
            guard me.paired else { throw MoEError.notPaired }
            if let name = me.name {
                deviceName = name
                UserDefaults.standard.set(name, forKey: savedNameKey)
            }
            phase = .ready
            await refreshAll()
            guard phase == .ready else { return }
            startPolling()
            BackgroundRefresh.schedule()
        } catch let error as MoEError {
            handle(error, duringLaunch: duringLaunch)
            lastError = error.localizedDescription
        } catch {
            phase = .failed(error.localizedDescription)
            lastError = error.localizedDescription
        }
    }

    func retry() async {
        phase = .starting
        await start()
    }

    func disconnect() {
        polling?.cancel()
        BackgroundRefresh.cancel()
        try? KeychainStore.deleteToken()
        UserDefaults.standard.removeObject(forKey: savedAddressKey)
        UserDefaults.standard.removeObject(forKey: savedNameKey)
        client = nil
        me = nil
        threads = []
        details = [:]
        pending = [:]
        queued = [:]
        pausedQueues = []
        flushingQueues = []
        drafts = [:]
        harnesses = []
        approvals = []
        pages = []
        projects = []
        updates = []
        isRefreshing = false
        trackedWorkingIDs = []
        manuallyStoppedIDs = []
        lastSynced = nil
        lastPersisted = .distantPast
        sharedStore.removeSnapshot()
        WidgetCenter.shared.reloadAllTimelines()
        Spotlight.index(pages: [])
        phase = .pairing
        lastError = nil
    }

    private func handle(_ error: MoEError, duringLaunch: Bool = false) {
        switch error {
        case .notPaired:
            phase = .pairing
        case .phoneOff:
            phase = .phoneOff
        default:
            // One failed request must not replace a working screen.
            if !threads.isEmpty || !pages.isEmpty {
                phase = .ready
                lastError = error.localizedDescription
                if duringLaunch { startPolling() }
            } else {
                phase = .failed(error.localizedDescription)
                lastError = error.localizedDescription
            }
        }
    }

    // MARK: - Refresh

    func refreshAll() async {
        guard phase == .ready, !isFixture, let client else { return }
        isRefreshing = true
        defer { if self.client === client { isRefreshing = false } }
        let previousApprovals = Set(approvals.map(\.id))
        do {
            async let bootstrap = client.bootstrap()
            async let pageList = client.pages()
            async let projectList = client.projects()
            let (loadedBootstrap, loadedPages, loadedProjects) = try await (bootstrap, pageList, projectList)
            guard self.client === client, phase == .ready else { return }
            let loadedUpdates = (try? await client.updates()) ?? []
            guard self.client === client, phase == .ready else { return }
            threads = loadedBootstrap.conversations
            harnesses = loadedBootstrap.harnesses
            approvals = loadedBootstrap.pendingApprovals
            pages = loadedPages.filter { !$0.isDeleted }
            projects = loadedProjects
            updates = loadedUpdates
            lastSynced = Date()
            lastError = nil
            persist()
            lastPersisted = Date()
            checkFinishedRuns(current: threads)
            notifyNewApprovals(previous: previousApprovals)
            await flushIdleQueues()
        } catch let error as MoEError {
            guard self.client === client, phase == .ready else { return }
            handle(error)
            if phase == .ready { lastError = error.localizedDescription }
        } catch {
            guard self.client === client, phase == .ready else { return }
            lastError = error.localizedDescription
        }
    }

    func refreshThreads() async {
        guard phase == .ready, !isFixture, let client else { return }
        let previousApprovals = Set(approvals.map(\.id))
        do {
            let bootstrap = try await client.bootstrap()
            guard self.client === client, phase == .ready else { return }
            // Publishing an equal value would still redraw every screen.
            if threads != bootstrap.conversations { threads = bootstrap.conversations }
            if harnesses != bootstrap.harnesses { harnesses = bootstrap.harnesses }
            if approvals != bootstrap.pendingApprovals { approvals = bootstrap.pendingApprovals }
            if lastError != nil { lastError = nil }
            lastSynced = Date()
            if Date().timeIntervalSince(lastPersisted) > 30 {
                persist()
                lastPersisted = Date()
            }
            checkFinishedRuns(current: threads)
            notifyNewApprovals(previous: previousApprovals)
            await flushIdleQueues()
        } catch let error as MoEError {
            guard self.client === client, phase == .ready else { return }
            if case .notPaired = error { phase = .pairing }
            if case .phoneOff = error { phase = .phoneOff }
        } catch {
            // A poll that fails while the app is open is not worth a banner.
        }
    }

    /// Agents add and remove copies while the app is open, so opening Projects asks again.
    func refreshProjects() async {
        guard phase == .ready, !isFixture, let client else { return }
        guard let loaded = try? await client.projects(), self.client === client else { return }
        if projects != loaded { projects = loaded }
    }

    func loadThread(id: String) async -> ThreadDetail? {
        if isFixture {
            guard let summary = threads.first(where: { $0.id == id }) else { return nil }
            let detail = ThreadDetail(summary: summary, messages: fixtureWorld?.details[id]?.messages ?? [])
            keep(detail, id: id)
            return detail
        }
        guard let client else { return nil }
        do {
            let detail = try await client.thread(id: id)
            guard self.client === client else { return nil }
            applyLoadedThread(detail, id: id)
            await flushQueueIfReady(threadID: id)
            return detail
        } catch let error as MoEError {
            if case .notPaired = error { phase = .pairing }
            if details[id] == nil { lastError = error.localizedDescription }
            return nil
        } catch {
            if details[id] == nil { lastError = error.localizedDescription }
            return nil
        }
    }

    func streamThread(id: String) -> AsyncThrowingStream<ThreadDetail, Error> {
        AsyncThrowingStream { continuation in
            guard let client else {
                continuation.finish()
                return
            }
            let task = Task { @MainActor [weak self] in
                guard let self else {
                    continuation.finish()
                    return
                }
                do {
                    for try await detail in client.streamThread(id: id) {
                        guard self.client === client else {
                            continuation.finish()
                            return
                        }
                        self.applyLoadedThread(detail, id: id)
                        if !detail.summary.isBusy, !(self.queued[id] ?? []).isEmpty {
                            _ = await self.loadThread(id: id)
                        }
                        continuation.yield(detail)
                    }
                    continuation.finish()
                } catch let error as MoEError {
                    if case .notPaired = error { self.phase = .pairing }
                    if case .phoneOff = error { self.phase = .phoneOff }
                    continuation.finish(throwing: error)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func applyLoadedThread(_ detail: ThreadDetail, id: String) {
        keep(detail, id: id)
        if let index = threads.firstIndex(where: { $0.id == id }), threads[index] != detail.summary {
            threads[index] = detail.summary
        }
        if let approval = detail.summary.pendingApproval,
           !approvals.contains(where: { $0.id == approval.id }) {
            approvals.append(approval)
        }
        checkFinishedRuns(current: threads)
    }

    private func keep(_ detail: ThreadDetail, id: String) {
        if details[id] != detail { details[id] = detail }
        if let waiting = pending[id], !waiting.isEmpty {
            let left = Transcript.unconfirmed(waiting, in: detail.messages)
            if left != waiting { pending[id] = left }
        }
    }

    func loadPage(id: String) async -> PageDetail? {
        if isFixture {
            guard let page = pages.first(where: { $0.id == id }) else { return nil }
            return PageDetail(page: page, document: "")
        }
        guard let client else { return nil }
        do {
            let detail = try await client.page(id: id)
            if let index = pages.firstIndex(where: { $0.id == id }) {
                pages[index] = detail.page
            }
            return detail
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func pageHistory(id: String) async -> [Revision] {
        if isFixture {
            return [Revision(id: "r1", version: 1, text: pages.first(where: { $0.id == id })?.plainText ?? "")]
        }
        return (try? await client?.pageHistory(id: id)) ?? []
    }

    func bookmarks(pageID: String) async -> [BookmarkItem] {
        if isFixture {
            return [BookmarkItem(id: "b1", pageID: pageID, url: "https://example.com/moe", status: "ready")]
        }
        return (try? await client?.bookmarks(pageID: pageID)) ?? []
    }

    func files(pageID: String) async -> [FileItem] {
        if isFixture {
            return [FileItem(id: "f1", pageID: pageID, name: "boarding-pass.pdf", mediaType: "application/pdf", size: 48_000, processingStatus: "ready")]
        }
        return (try? await client?.files(pageID: pageID)) ?? []
    }

    func fileData(id: String) async -> Data? {
        if isFixture { return nil }
        return try? await client?.fileData(id: id)
    }

    func workspace(thread: ChatThread) async -> (WorkspaceInfo?, String) {
        if isFixture {
            return (
                WorkspaceInfo(
                    workdir: "/home/oliver/Projects/moe",
                    name: "moe",
                    isGit: true,
                    branch: "fix/empty-input",
                    modifiedFiles: [
                        ModifiedFile(path: "crates/parser/src/lib.rs", status: "M"),
                        ModifiedFile(path: "crates/parser/tests/empty_input.rs", status: "??"),
                    ]
                ),
                """
                diff --git a/crates/parser/src/lib.rs b/crates/parser/src/lib.rs
                --- a/crates/parser/src/lib.rs
                +++ b/crates/parser/src/lib.rs
                @@ -41,7 +41,7 @@ pub fn parse(input: &str) -> Result<Vec<Node>, ParseError> {
                     let input = input.trim();
                     if input.is_empty() {
                -        return Ok(Vec::new());
                +        return Err(ParseError::Empty);
                     }
                """
            )
        }
        guard let client else { return (nil, "") }
        let info = try? await client.workspaceInfo(workdir: thread.workdir)
        let diff = (try? await client.workspaceDiff(workdir: thread.workdir)) ?? ""
        return (info, diff)
    }

    // MARK: - Actions

    func newThread(title: String, harness: String, model: String, effort: String, workdir: String?, copy: ProjectCopy = .auto) async -> String? {
        lastError = nil
        if isFixture {
            let thread = ChatThread(
                id: "fixture-new-\(UUID().uuidString.prefix(6))",
                title: title,
                workdir: workdir,
                harness: harness,
                model: model,
                modelLabel: model,
                effort: effort,
                status: "busy",
                lastPreview: title,
                updatedAt: Date().timeIntervalSince1970 * 1000
            )
            threads.insert(thread, at: 0)
            return thread.id
        }
        guard let client else { return nil }
        do {
            let thread = try await client.createThread(title: title, harness: harness, model: model, effort: effort, workdir: workdir, copy: copy)
            threads.insert(thread, at: 0)
            return thread.id
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    /// Starts another agent on this chat's work. Returns the new chat's id.
    func handOver(_ thread: ChatThread, to harness: String, ownCopy: Bool, note: String) async -> String? {
        lastError = nil
        if isFixture {
            let id = "fixture-handover-\(UUID().uuidString.prefix(6))"
            threads.insert(ChatThread(
                id: id,
                title: thread.title,
                workdir: thread.workdir,
                harness: harness,
                status: "busy",
                lastPreview: note,
                updatedAt: Date().timeIntervalSince1970 * 1000
            ), at: 0)
            return id
        }
        guard let client else { return nil }
        do {
            let id = try await client.handOver(threadID: thread.id, to: harness, ownCopy: ownCopy, note: note)
            trackedWorkingIDs.insert(id)
            await refreshThreads()
            await refreshProjects()
            return id
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    /// Shows the message at once, then delivers it. A failed send takes it back
    /// out, and the composer returns the text to the person.
    func post(threadID: String, text: String, harness: String, model: String, effort: String, images: [String]) async -> Bool {
        let item = Transcript.pending(
            text: text,
            images: images,
            after: details[threadID]?.messages ?? [],
            pending: pending[threadID] ?? []
        )
        pending[threadID, default: []].append(item)
        guard await send(threadID: threadID, text: text, harness: harness, model: model, effort: effort, images: images) else {
            pending[threadID]?.removeAll { $0.id == item.id }
            return false
        }
        _ = await loadThread(id: threadID)
        return true
    }

    @discardableResult
    func send(threadID: String, text: String, harness: String, model: String, effort: String, images: [String]) async -> Bool {
        lastError = nil
        if isFixture {
            if rejectNextFixtureSend {
                rejectNextFixtureSend = false
                lastError = "MoE couldn’t send this message. Try again."
                return false
            }
            guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return false }
            threads[index] = ChatThread(
                id: threadID,
                title: threads[index].title,
                workdir: threads[index].workdir,
                harness: harness,
                model: model,
                modelLabel: model,
                effort: effort,
                status: "busy",
                lastPreview: text,
                updatedAt: Date().timeIntervalSince1970 * 1000
            )
            var messages = fixtureWorld?.details[threadID]?.messages ?? []
            messages.append(ChatMessage(id: UUID().uuidString, role: "user", harness: harness, text: text, images: images))
            fixtureWorld?.details[threadID] = ThreadDetail(summary: threads[index], messages: messages)
            return true
        }
        guard let client else { return false }
        do {
            try await client.send(threadID: threadID, text: text, harness: harness, model: model, effort: effort, images: images)
            manuallyStoppedIDs.remove(threadID)
            trackedWorkingIDs.insert(threadID)
            Haptics.tap()
            return true
        } catch let error as MoEError {
            if case .notPaired = error { phase = .pairing }
            lastError = error.localizedDescription
            Haptics.error()
        } catch {
            lastError = error.localizedDescription
        }
        return false
    }

    // MARK: - Message queue

    func enqueue(threadID: String, text: String, harness: String, model: String, effort: String, images: [String]) {
        let message = QueuedMessage(text: text, images: images, harness: harness, model: model, effort: effort)
        queued[threadID, default: []].append(message)
        pausedQueues.remove(threadID)
        Haptics.tap()
        Task { await flushQueueIfReady(threadID: threadID) }
    }

    func removeQueued(id: String, threadID: String) {
        guard var list = queued[threadID] else { return }
        list.removeAll { $0.id == id }
        if list.isEmpty {
            queued.removeValue(forKey: threadID)
            pausedQueues.remove(threadID)
        } else {
            queued[threadID] = list
        }
    }

    func sendQueuedNow(threadID: String) async {
        pausedQueues.remove(threadID)
        await flushQueueIfReady(threadID: threadID)
    }

    /// `details` only follows the open chat, so a chat someone left would look
    /// busy for ever. When the list says it is idle, ask again before sending.
    private func flushIdleQueues() async {
        for id in Array(queued.keys) where !pausedQueues.contains(id) {
            guard threads.first(where: { $0.id == id })?.isBusy == false else { continue }
            _ = await loadThread(id: id)
        }
    }

    func flushQueueIfReady(threadID: String) async {
        let summary = details[threadID]?.summary ?? threads.first(where: { $0.id == threadID })
        let hasApproval = summary?.pendingApproval != nil || approvals.contains(where: { $0.conversationID == threadID })
        let queue = queued[threadID] ?? []
        guard MessageQueue.shouldDispatch(
            summary: summary,
            hasApproval: hasApproval,
            isDispatching: flushingQueues.contains(threadID),
            isPaused: pausedQueues.contains(threadID),
            queue: queue
        ), let next = queue.first else { return }
        var remaining = queue
        remaining.removeFirst()
        if remaining.isEmpty {
            queued.removeValue(forKey: threadID)
        } else {
            queued[threadID] = remaining
        }
        flushingQueues.insert(threadID)
        defer { flushingQueues.remove(threadID) }
        let sent = await post(
            threadID: threadID,
            text: next.text,
            harness: next.harness,
            model: next.model,
            effort: next.effort,
            images: next.images
        )
        if !sent {
            queued[threadID, default: []].insert(next, at: 0)
            pausedQueues.insert(threadID)
        }
    }

    func stop(threadID: String) async {
        if !(queued[threadID] ?? []).isEmpty {
            pausedQueues.insert(threadID)
        }
        manuallyStoppedIDs.insert(threadID)
        trackedWorkingIDs.remove(threadID)
        if isFixture {
            if let index = threads.firstIndex(where: { $0.id == threadID }) {
                threads[index] = ChatThread(
                    id: threadID, title: threads[index].title, workdir: threads[index].workdir, harness: threads[index].harness,
                    model: threads[index].model, modelLabel: threads[index].modelLabel, effort: threads[index].effort,
                    status: "idle", lastPreview: "Stopped", updatedAt: threads[index].updatedAt
                )
            }
            return
        }
        guard let client else { return }
        do {
            if try await client.stop(threadID: threadID) {
                Haptics.warning()
            }
            await refreshThreads()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func decide(_ approval: ApprovalItem, decision: String) async {
        if isFixture {
            approvals.removeAll { $0.id == approval.id }
            Haptics.success()
            return
        }
        do {
            try await client?.decide(approvalID: approval.id, decision: decision)
            approvals.removeAll { $0.id == approval.id }
            Haptics.success()
            await refreshThreads()
        } catch {
            lastError = error.localizedDescription
            Haptics.error()
        }
    }

    func uploadImage(_ data: Data, filename: String) async -> String? {
        if isFixture { return "/api/uploads/fixture.png" }
        guard let client else { return nil }
        do {
            return try await client.upload(filename: filename, data: data)
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func imageData(_ reference: String) async -> Data? {
        if isFixture { return nil }
        return try? await client?.imageData(for: reference)
    }

    func createPage(title: String) async -> Page? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if isFixture {
            let page = Page(id: "fixture-page-\(pages.count + 1)", title: trimmed)
            pages.insert(page, at: 0)
            return page
        }
        guard let client else { return nil }
        do {
            let page = try await client.createPage(title: trimmed)
            pages.insert(page, at: 0)
            Haptics.success()
            return page
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func savePage(_ page: Page, title: String, space: String, agentAccess: Bool, pinned: Bool) async -> Page? {
        if isFixture {
            let updated = Page(
                id: page.id, title: title, space: space, agentAccess: agentAccess, pinned: pinned,
                metadataVersion: page.metadataVersion + 1, documentVersion: page.documentVersion,
                plainText: page.plainText, linkIDs: page.linkIDs
            )
            if let index = pages.firstIndex(where: { $0.id == page.id }) { pages[index] = updated }
            Haptics.success()
            return updated
        }
        guard let client else { return nil }
        do {
            let updated = try await client.editPage(
                id: page.id,
                version: page.metadataVersion,
                title: title,
                space: space,
                agentAccess: agentAccess,
                pinned: pinned
            )
            if let index = pages.firstIndex(where: { $0.id == page.id }) { pages[index] = updated }
            Haptics.success()
            return updated
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func replacePageText(page: Page, document: String, text: String) async -> Page? {
        if isFixture {
            let updated = Page(
                id: page.id, title: page.title, space: page.space, agentAccess: page.agentAccess,
                pinned: page.pinned, metadataVersion: page.metadataVersion,
                documentVersion: page.documentVersion + 1, plainText: text, linkIDs: page.linkIDs
            )
            if let index = pages.firstIndex(where: { $0.id == page.id }) { pages[index] = updated }
            return updated
        }
        guard let client else { return nil }
        do {
            let update = try YjsBridge.replaceText(documentBase64: document, text: text)
            _ = try await client.syncPage(id: page.id, updateBase64: update)
            let detail = try await client.page(id: page.id)
            if let index = pages.firstIndex(where: { $0.id == page.id }) { pages[index] = detail.page }
            Haptics.success()
            return detail.page
        } catch {
            lastError = error.localizedDescription
            Haptics.error()
            return nil
        }
    }

    func addBookmark(page: Page, url: String) async {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isFixture {
            Haptics.success()
            return
        }
        do {
            try await client?.captureBookmark(pageID: page.id, url: trimmed)
            Haptics.success()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func startUpdate(_ app: AppUpdate) async {
        if isFixture {
            if let index = updates.firstIndex(where: { $0.id == app.id }) {
                updates[index] = AppUpdate(id: app.id, name: app.name, installed: app.latest, latest: app.latest)
            }
            return
        }
        do {
            try await client?.startUpdate(id: app.id)
            Haptics.success()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await refreshAll()
        } catch {
            lastError = error.localizedDescription
            Haptics.error()
        }
    }

    // MARK: - Captures and deep links

    func loadCaptures() {
        guard !isFixture else { return }
        pendingCaptures = sharedStore.loadCaptures()
    }

    func dismissCapture(_ capture: PendingCapture) {
        sharedStore.removeCaptures(ids: [capture.id])
        pendingCaptures.removeAll { $0.id == capture.id }
    }

    func saveCapture(_ capture: PendingCapture, to page: Page) async {
        guard let url = capture.url, !url.isEmpty else { return }
        await addBookmark(page: page, url: url)
        dismissCapture(capture)
    }

    func open(_ url: URL) {
        guard url.scheme == "moe" else { return }
        let path = url.host ?? ""
        switch path {
        case "chats":
            route = .chats
        case "approvals":
            route = .approvals
        case "thread":
            if let id = url.pathComponents.dropFirst().first { route = .thread(id) }
        case "page":
            if let id = url.pathComponents.dropFirst().first { route = .page(id) }
        case "new":
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            route = .newChat(components?.queryItems?.first(where: { $0.name == "text" })?.value)
        default:
            break
        }
    }

    // MARK: - Persistence, widget, Spotlight

    private func persist() {
        let snapshot = Snapshot(threads: threads, harnesses: harnesses, approvals: approvals, pages: pages)
        sharedStore.saveSnapshot(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
        Spotlight.index(pages: pages)
    }

    private func restoreSnapshot() {
        guard let snapshot = sharedStore.loadSnapshot() else { return }
        threads = snapshot.threads
        harnesses = snapshot.harnesses
        approvals = snapshot.approvals
        pages = snapshot.pages
        trackedWorkingIDs = ThreadList.workingIDs(snapshot.threads, approvals: snapshot.approvals)
        lastSynced = Date(timeIntervalSince1970: snapshot.savedAt)
    }

    private func applyFixture() {
        guard let fixture = fixtureWorld else { return }
        threads = fixture.threads
        harnesses = fixture.harnesses
        approvals = fixture.approvals
        pages = fixture.pages
        projects = fixture.projects
        updates = fixture.updates
        lastSynced = Date()
    }

    private func startPolling() {
        polling?.cancel()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.refreshThreads()
            }
        }
    }

    private func checkFinishedRuns(current: [ChatThread]) {
        let finished = ThreadList.finished(
            previouslyWorking: trackedWorkingIDs,
            current: current,
            approvals: approvals,
            stopped: manuallyStoppedIDs
        )
        trackedWorkingIDs = ThreadList.workingIDs(current, approvals: approvals)
        manuallyStoppedIDs = manuallyStoppedIDs.intersection(trackedWorkingIDs)
        guard !finished.isEmpty else { return }
        let isActive = UIApplication.shared.applicationState == .active
        let onScreen = finished.filter { isActive && $0.id == activeThreadID }
        let elsewhere = finished.filter { !(isActive && $0.id == activeThreadID) }
        if !onScreen.isEmpty {
            Haptics.success()
        }
        if notifyOnFinish && !elsewhere.isEmpty {
            Notifications.postFinished(elsewhere, harnesses: harnesses)
        }
    }

    private func notifyNewApprovals(previous: Set<String>) {
        let new = approvals.filter { !previous.contains($0.id) }
        guard !new.isEmpty, UIApplication.shared.applicationState != .active else { return }
        Notifications.postApprovals(new, threads: threads)
    }
}
