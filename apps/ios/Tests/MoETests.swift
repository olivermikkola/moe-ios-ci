import XCTest
import MoEKit
@testable import MoE

final class KeychainStoreTests: XCTestCase {
    override func tearDown() {
        try? KeychainStore.deleteToken()
        super.tearDown()
    }

    func testTokenRoundTrip() throws {
        try KeychainStore.deleteToken()
        XCTAssertNil(KeychainStore.loadToken())
        try KeychainStore.saveToken("device-token-123")
        XCTAssertEqual(KeychainStore.loadToken(), "device-token-123")
        try KeychainStore.saveToken("device-token-456")
        XCTAssertEqual(KeychainStore.loadToken(), "device-token-456")
        try KeychainStore.deleteToken()
        XCTAssertNil(KeychainStore.loadToken())
    }
}

@MainActor
final class DictationTests: XCTestCase {
    func testTextFromBeforeAPauseStaysInTheMessage() {
        let dictation = Dictation()
        dictation.receive("This is how a long message starts", ended: false, at: 1)
        dictation.receive("And", ended: false, at: 4)
        dictation.receive("And this is how it ends", ended: true, at: 5)
        XCTAssertEqual(dictation.transcript, "This is how a long message starts And this is how it ends")
    }
}

#if targetEnvironment(simulator)
@MainActor
final class PairingRecoveryTests: XCTestCase {
    func testRetryAfterEnrollmentUsesTheSavedPairing() async throws {
        let transport = InterruptedPairingTransport()
        let model = AppModel(pairing: true) { server, token in
            MoEClient(server: server, token: token, transport: transport)
        }
        let restore = keepRealPairing(model)
        defer { restore() }

        await model.pair(address: "moe.example.test", code: "ABCD-2345")
        guard case .failed = model.phase else {
            XCTFail("An interrupted connection after enrollment should show Try again")
            return
        }

        await model.retry()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.deviceName, "Paired iPhone")
        XCTAssertEqual(model.threads.map(\.id), ["test-thread"])
        XCTAssertEqual(transport.enrollmentCount, 1)
        XCTAssertEqual(transport.meCookies, ["moe_device=pairing-test", "moe_device=pairing-test"])
    }

    /// Pairing in a test must not replace the simulator's own pairing.
    private func keepRealPairing(_ model: AppModel) -> () -> Void {
        let defaults = UserDefaults.standard
        let address = defaults.string(forKey: "moe.serverAddress")
        let name = defaults.string(forKey: "moe.deviceName")
        let token = KeychainStore.loadToken()
        let snapshotURL = model.sharedStore.snapshotURL
        let snapshot = try? Data(contentsOf: snapshotURL)
        return {
            model.disconnect()
            defaults.set(address, forKey: "moe.serverAddress")
            defaults.set(name, forKey: "moe.deviceName")
            if let token { try? KeychainStore.saveToken(token) }
            if let snapshot {
                try? snapshot.write(to: snapshotURL, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: snapshotURL)
            }
        }
    }

    func testQueuedMessagesGoOutOneByOneAfterLeavingTheChat() async throws {
        let transport = QueueTransport()
        let model = AppModel(pairing: true) { server, token in
            MoEClient(server: server, token: token, transport: transport)
        }
        let restore = keepRealPairing(model)
        defer { restore() }
        await model.pair(address: "moe.example.test", code: "ABCD-2345")
        XCTAssertEqual(model.phase, .ready)

        // The chat was open while the agent worked, then the person left it.
        _ = await model.loadThread(id: "t1")
        XCTAssertEqual(model.details["t1"]?.summary.isBusy, true)
        model.enqueue(threadID: "t1", text: "First", harness: "claude", model: "", effort: "", images: [])
        model.enqueue(threadID: "t1", text: "Second", harness: "claude", model: "", effort: "", images: [])
        await model.refreshThreads()
        XCTAssertEqual(transport.sendCount, 0)

        transport.status = "idle"
        await model.refreshThreads()
        XCTAssertEqual(transport.sendCount, 1)
        XCTAssertEqual(model.queued["t1"]?.map(\.text), ["Second"])

        // The first one is running now, so the second must wait for it.
        await model.refreshThreads()
        XCTAssertEqual(transport.sendCount, 1)

        transport.status = "idle"
        await model.refreshThreads()
        XCTAssertEqual(transport.sendCount, 2)
        XCTAssertNil(model.queued["t1"])
    }
}

/// One conversation whose status the test sets. Sending makes it busy.
private final class QueueTransport: MoETransport {
    @MainActor var status = "busy"
    @MainActor private(set) var sendCount = 0

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await MainActor.run {
            let url = try XCTUnwrap(request.url)
            var headers: [String: String] = [:]
            let thread = #"{"id":"t1","title":"Test","harness":"claude","status":"\#(status)"}"#
            let body: String
            switch url.path {
            case "/api/device/enroll":
                headers["Set-Cookie"] = "moe_device=queue-test; HttpOnly; Secure"
                body = "{}"
            case "/api/device/me":
                body = #"{"surface":"phone","paired":true,"off":false,"name":"Paired iPhone"}"#
            case "/api/call/agents/thread.list":
                body = #"{"conversations":[\#(thread)]}"#
            case "/api/call/agents/thread.get":
                body = #"{"summary":\#(thread),"messages":[]}"#
            case "/api/call/agents/thread.send":
                sendCount += 1
                status = "busy"
                body = "{}"
            case "/api/call/library/page.list":
                body = "[]"
            case "/api/call/agents/workspace.projects":
                body = #"{"projects":[]}"#
            case "/api/updates":
                body = #"{"apps":[]}"#
            default:
                throw MoEError.unusable("Unexpected test path \(url.path)")
            }
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers))
            return (Data(body.utf8), response)
        }
    }
}

private final class InterruptedPairingTransport: MoETransport {
    private(set) var enrollmentCount = 0
    private(set) var meCookies: [String?] = []

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await MainActor.run {
            let url = try XCTUnwrap(request.url)
            let body: String
            var headers: [String: String] = [:]
            switch url.path {
            case "/api/device/enroll":
                enrollmentCount += 1
                headers["Set-Cookie"] = "moe_device=pairing-test; HttpOnly; Secure"
                body = "{}"
            case "/api/device/me":
                meCookies.append(request.value(forHTTPHeaderField: "Cookie"))
                if meCookies.count == 1 { throw MoEError.transport("connection dropped") }
                body = #"{"surface":"phone","paired":true,"off":false,"name":"Paired iPhone"}"#
            case "/api/call/agents/thread.list":
                body = #"{"conversations":[{"id":"test-thread","title":"Test","harness":"claude"}]}"#
            case "/api/call/library/page.list":
                body = "[]"
            case "/api/call/agents/workspace.projects":
                body = #"{"projects":[]}"#
            case "/api/updates":
                body = #"{"apps":[]}"#
            default:
                throw MoEError.unusable("Unexpected test path \(url.path)")
            }
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers))
            return (Data(body.utf8), response)
        }
    }
}
#endif

final class MarkdownTests: XCTestCase {
    func testRemoteImagesNeverBecomeImageAttachments() {
        let text = "Look ![a chart](https://remote.example/leak.png) and [a link](https://example.com)."
        let cleaned = Markdown.sanitized(text)
        XCTAssertFalse(cleaned.contains("remote.example"))
        XCTAssertTrue(cleaned.contains("[image: a chart]"))
        XCTAssertTrue(cleaned.contains("[a link](https://example.com)"))
    }

    func testPlainTextSurvives() {
        XCTAssertEqual(Markdown.sanitized("No images here."), "No images here.")
    }

    func testNestedListsKeepTheirDepthAndCodeKeepsItsLanguage() {
        let blocks = MarkdownParser.parse("- one\n  - two\n    1. three\n```swift\nlet a = 1\n  let b = 2\n```")
        let seen = blocks.map { block -> String in
            switch block.kind {
            case .bullet(let text, let depth): return "\(depth) \(text)"
            case .numbered(let number, let text, let depth): return "\(depth) \(number) \(text)"
            case .code(let code, let language): return "\(language): \(code)"
            default: return "?"
            }
        }
        XCTAssertEqual(seen, ["0 one", "1 two", "2 1 three", "swift: let a = 1\n  let b = 2"])
    }

    func testLinksAreUnderlined() {
        let line = Markdown.inline("See [the docs](https://example.com).")
        let link = line.runs.first { $0.link != nil }
        XCTAssertNotNil(link?.swiftUI.underlineStyle)
    }
}

@MainActor
final class FixtureModelTests: XCTestCase {
    func testFixtureLoadsAndMutates() async throws {
        let model = AppModel(fixture: true)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.threads.count, 3)
        XCTAssertEqual(model.approvals.count, 1)
        XCTAssertEqual(model.pages.count, 3)
        XCTAssertEqual(model.waitingCount, 1)
        XCTAssertEqual(model.workingCount, 1)

        let approval = try XCTUnwrap(model.approvals.first)
        await model.decide(approval, decision: "allow_once")
        XCTAssertTrue(model.approvals.isEmpty)

        let id = await model.newThread(title: "A new chat", harness: "claude", model: "sonnet", effort: "medium", workdir: nil)
        XCTAssertNotNil(id)
        XCTAssertEqual(model.threads.first?.title, "A new chat")

        await model.send(threadID: id!, text: "Hello", harness: "claude", model: "sonnet", effort: "medium", images: [])
        XCTAssertEqual(model.threads.first?.status, "busy")

        let page = await model.createPage(title: "Native page")
        XCTAssertEqual(page?.title, "Native page")
        XCTAssertEqual(model.pages.first?.title, "Native page")
    }

    func testQueueWaitsWhileBusyPausesOnStopAndDispatchesWhenReady() async throws {
        let model = AppModel(fixture: true)
        let busyID = "fixture-thread-2"
        model.enqueue(threadID: busyID, text: "First follow-up", harness: "keel", model: "local", effort: "medium", images: [])
        model.enqueue(threadID: busyID, text: "Second follow-up", harness: "keel", model: "local", effort: "medium", images: [])
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(model.queued[busyID]?.map(\.text), ["First follow-up", "Second follow-up"])

        let second = try XCTUnwrap(model.queued[busyID]?.last)
        model.removeQueued(id: second.id, threadID: busyID)
        XCTAssertEqual(model.queued[busyID]?.map(\.text), ["First follow-up"])

        await model.stop(threadID: busyID)
        XCTAssertTrue(model.pausedQueues.contains(busyID))
        XCTAssertEqual(model.queued[busyID]?.map(\.text), ["First follow-up"])

        await model.sendQueuedNow(threadID: busyID)
        XCTAssertFalse(model.pausedQueues.contains(busyID))
        XCTAssertNil(model.queued[busyID])
        XCTAssertEqual(model.details[busyID]?.messages.last?.text, "First follow-up")
    }

    func testPairingPhaseCanBeForced() {
        let model = AppModel(pairing: true)
        XCTAssertEqual(model.phase, .pairing)
        XCTAssertFalse(model.isFixture)
    }

    func testNotifyOnFinishDefaultsTrueAndPersists() {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: Notifications.notifyOnFinishKey)
        defer {
            if let previous {
                defaults.set(previous, forKey: Notifications.notifyOnFinishKey)
            } else {
                defaults.removeObject(forKey: Notifications.notifyOnFinishKey)
            }
        }
        defaults.removeObject(forKey: Notifications.notifyOnFinishKey)
        XCTAssertTrue(Notifications.notifyOnFinish)
        Notifications.notifyOnFinish = false
        XCTAssertFalse(Notifications.notifyOnFinish)
        Notifications.notifyOnFinish = true
        XCTAssertTrue(Notifications.notifyOnFinish)
    }

    func testNotificationDelegateDeliversPendingThreadTap() {
        let delegate = NotificationDelegate()
        var opened: [String] = []
        delegate.handleTap(threadID: "thread-42")
        delegate.onOpenThread = { opened.append($0) }
        XCTAssertEqual(opened, ["thread-42"])
    }

    #if targetEnvironment(simulator)
    func testUnpairClearsTheWidgetSnapshotAndKeepsSharedDrafts() throws {
        let model = AppModel(pairing: true)
        let store = model.sharedStore
        let defaults = UserDefaults.standard
        let address = defaults.string(forKey: "moe.serverAddress")
        let name = defaults.string(forKey: "moe.deviceName")
        let token = KeychainStore.loadToken()
        let snapshot = store.loadSnapshot()
        let draft = PendingCapture(text: "Keep this draft")
        defer {
            defaults.set(address, forKey: "moe.serverAddress")
            defaults.set(name, forKey: "moe.deviceName")
            if let token { try? KeychainStore.saveToken(token) }
            if let snapshot { store.saveSnapshot(snapshot) }
            store.removeCaptures(ids: [draft.id])
        }

        store.saveSnapshot(Snapshot(threads: [ChatThread(id: "cached-chat", title: "Cached chat", harness: "claude")], harnesses: [], approvals: [], pages: []))
        store.addCapture(draft)
        XCTAssertEqual(store.loadSnapshot()?.threads.first?.id, "cached-chat")
        XCTAssertTrue(store.loadCaptures().contains(draft))

        model.disconnect()

        XCTAssertEqual(model.phase, .pairing)
        XCTAssertNil(store.loadSnapshot())
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.snapshotURL.appendingPathExtension("tmp").path))
        XCTAssertTrue(store.loadCaptures().contains(draft))
    }
    #endif
}
