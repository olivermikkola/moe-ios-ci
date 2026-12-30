import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import MoEKit

final class StubTransport: MoETransport {
    var responses: [(Data, Int, [String: String])] = []
    var requests: [URLRequest] = []

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard !responses.isEmpty else {
            throw MoEError.transport("no stub response")
        }
        let (data, status, headers) = responses.removeFirst()
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
        return (data, response)
    }

    var lastBody: [String: Any]? {
        guard let body = requests.last?.httpBody else { return nil }
        return try? JSONSerialization.jsonObject(with: body) as? [String: Any]
    }
}

final class MoEKitTests: XCTestCase {
    func testAddressRequiresHTTPSExceptLoopback() throws {
        XCTAssertEqual(try MoEServer("my-machine.tail.ts.net:8443").origin, "https://my-machine.tail.ts.net:8443")
        XCTAssertEqual(try MoEServer("https://my-machine.tail.ts.net:8443").hostHeader, "my-machine.tail.ts.net:8443")
        XCTAssertEqual(try MoEServer("http://127.0.0.1:7811").origin, "http://127.0.0.1:7811")
        XCTAssertThrowsError(try MoEServer("http://my-machine.tail.ts.net:8443"))
        XCTAssertThrowsError(try MoEServer("https://my-machine.tail.ts.net:8443/path"))
        XCTAssertThrowsError(try MoEServer("https://user:pass@my-machine.tail.ts.net"))
        XCTAssertThrowsError(try MoEServer(""))
    }

    func testNewChatSaysWhereItWorksAndHandOverReturnsTheNewChat() async throws {
        let transport = StubTransport()
        transport.responses = [
            (Data(#"{"id":"helm:1"}"#.utf8), 200, [:]),
            (Data(#"{"ok":true,"session":{"id":"swm_1","source_conversation_id":"helm:1","target_conversation_id":"helm:swarm_2","branch":"HEAD"}}"#.utf8), 200, [:]),
        ]
        let client = MoEClient(server: try MoEServer("https://moe.tail.ts.net:8443"), transport: transport)

        _ = try await client.createThread(title: "Docs", harness: "codex", model: "", effort: "high", workdir: "/p/moe", copy: .own)
        XCTAssertEqual(transport.lastBody?["copy"] as? String, "own")

        let id = try await client.handOver(threadID: "helm:1", to: "claude", ownCopy: false, note: "  ")
        XCTAssertEqual(id, "helm:swarm_2")
        XCTAssertEqual(transport.requests.last?.url?.absoluteString, "https://moe.tail.ts.net:8443/api/call/agents/thread.handoff?id=helm:1")
        XCTAssertEqual(transport.lastBody?["target_harness"] as? String, "claude")
        XCTAssertEqual(transport.lastBody?["isolated_worktree"] as? Bool, false)
        XCTAssertNil(transport.lastBody?["custom_instructions"])
    }

    func testDeviceTokenFromCookie() {
        let cookie = "moe_device=abc123; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=31536000"
        XCTAssertEqual(MoEClient.deviceToken(fromCookie: cookie), "abc123")
        XCTAssertNil(MoEClient.deviceToken(fromCookie: "other=1; HttpOnly"))
    }

    func testEnrollSendsOriginAndParsesCookie() async throws {
        let transport = StubTransport()
        transport.responses = [(Data("{}".utf8), 200, ["Set-Cookie": "moe_device=token-1; HttpOnly; Secure; SameSite=Strict"])]
        let client = MoEClient(server: try MoEServer("https://moe.tail.ts.net:8443"), transport: transport)

        let enrollment = try await client.enroll(code: "ABCD-2345", name: "iPhone")
        XCTAssertEqual(enrollment.token, "token-1")

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://moe.tail.ts.net:8443/api/device/enroll")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://moe.tail.ts.net:8443")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), nil)
        let body = try XCTUnwrap(transport.lastBody)
        XCTAssertEqual(body["code"] as? String, "ABCD-2345")
        XCTAssertEqual(body["name"] as? String, "iPhone")
    }

    func testCallsCarryDeviceCookieAndOrigin() async throws {
        let transport = StubTransport()
        transport.responses = [(Data(Self.bootstrapJSON.utf8), 200, [:])]
        let client = MoEClient(server: try MoEServer("https://moe.tail.ts.net:8443"), token: "secret", transport: transport)

        let bootstrap = try await client.bootstrap()
        XCTAssertEqual(bootstrap.conversations.count, 2)
        XCTAssertEqual(bootstrap.harnesses.first?.shortName, "Claude")
        XCTAssertEqual(bootstrap.harnesses.first?.models.first?.defaultEffort, "medium")
        XCTAssertEqual(bootstrap.pendingApprovals.count, 1)
        XCTAssertEqual(bootstrap.home, "/Users/oliver")

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.path, "/api/call/agents/thread.list")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "moe_device=secret")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://moe.tail.ts.net:8443")
    }

    func testUnauthorizedAndPhoneOffAreDistinct() async throws {
        let transport = StubTransport()
        transport.responses = [
            (Data(#"{"error":"pair"}"#.utf8), 401, [:]),
            (Data(#"{"error":"phone access is off"}"#.utf8), 403, [:]),
        ]
        let client = MoEClient(server: try MoEServer("https://moe.tail.ts.net"), token: "x", transport: transport)
        do {
            let _: Bootstrap = try await client.bootstrap()
            XCTFail("expected unauthorized")
        } catch let error as MoEError {
            XCTAssertEqual(error, .notPaired)
        }
        do {
            let _: Bootstrap = try await client.bootstrap()
            XCTFail("expected phone off")
        } catch let error as MoEError {
            XCTAssertEqual(error, .phoneOff)
        }
    }

    func testPageSyncSendsUpdateAndReadsDocument() async throws {
        let transport = StubTransport()
        transport.responses = [(Data(#"{"document":"AA=="}"#.utf8), 200, [:])]
        let client = MoEClient(server: try MoEServer("https://moe.tail.ts.net"), token: "x", transport: transport)
        let document = try await client.syncPage(id: "page-1", updateBase64: "AQID", operationID: "op-1")
        XCTAssertEqual(document, "AA==")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/api/call/library/page.sync")
        XCTAssertEqual(request.url?.query, "id=page-1")
        let body = try XCTUnwrap(transport.lastBody)
        XCTAssertEqual(body["operation_id"] as? String, "op-1")
        XCTAssertEqual(body["update"] as? String, "AQID")
    }

    func testThreadGetQueryAndDetail() async throws {
        let transport = StubTransport()
        transport.responses = [(Data(Self.detailJSON.utf8), 200, [:])]
        let client = MoEClient(server: try MoEServer("https://moe.tail.ts.net"), token: "x", transport: transport)
        let detail = try await client.thread(id: "abc-123")
        XCTAssertEqual(detail.messages.count, 2)
        XCTAssertEqual(detail.messages[1].tools.first?.name, "shell")
        XCTAssertEqual(detail.summary.pendingApproval?.toolName, "shell")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.query, "id=abc-123")
    }

    func testPageEditUsesSnakeCaseAndVersion() async throws {
        let transport = StubTransport()
        transport.responses = [(Data(Self.pageJSON.utf8), 200, [:])]
        let client = MoEClient(server: try MoEServer("https://moe.tail.ts.net"), token: "x", transport: transport)
        _ = try await client.editPage(id: "page-1", version: 4, title: "Trip", space: "Inbox", agentAccess: false, pinned: true)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "PATCH")
        XCTAssertEqual(request.url?.path, "/api/call/library/page.edit")
        XCTAssertEqual(request.url?.query, "id=page-1")
        let body = try XCTUnwrap(transport.lastBody)
        XCTAssertEqual(body["version"] as? Int, 4)
        XCTAssertEqual(body["agent_access"] as? Bool, false)
        XCTAssertEqual(body["pinned"] as? Bool, true)
        XCTAssertEqual(body["deleted"] as? Bool, false)
    }

    func testUploadAndImageRoutes() async throws {
        let transport = StubTransport()
        transport.responses = [
            (Data(#"{"url":"/api/uploads/abc.png"}"#.utf8), 200, [:]),
            (Data([0x89, 0x50, 0x4e, 0x47]), 200, [:]),
        ]
        let client = MoEClient(server: try MoEServer("https://moe.tail.ts.net"), token: "x", transport: transport)
        let url = try await client.upload(filename: "shot.png", data: Data([1, 2, 3]))
        XCTAssertEqual(url, "/api/uploads/abc.png")
        let uploadBody = try XCTUnwrap(transport.lastBody)
        XCTAssertEqual(uploadBody["filename"] as? String, "shot.png")
        XCTAssertEqual(uploadBody["data_base64"] as? String, "AQID")

        XCTAssertNotNil(client.imagePath(for: "/api/uploads/abc.png"))
        XCTAssertNotNil(client.imagePath(for: "/api/local-image?path=%2Ftmp%2Fx.png"))
        XCTAssertNil(client.imagePath(for: "https://remote.example/leak.png"))

        let image = try await client.imageData(for: "/api/uploads/abc.png")
        XCTAssertEqual(image, Data([0x89, 0x50, 0x4e, 0x47]))
        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url?.path, "/api/call/agents/upload.get")
        XCTAssertEqual(request.url?.query, "file=abc.png")
    }

    func testFileDownloadUsesLibraryRouteAndCookie() async throws {
        let transport = StubTransport()
        transport.responses = [(Data("PDF-BYTES".utf8), 200, [:])]
        let client = MoEClient(server: try MoEServer("https://moe.tail.ts.net"), token: "tok", transport: transport)
        let bytes = try await client.fileData(id: "f1")
        XCTAssertEqual(String(data: bytes, encoding: .utf8), "PDF-BYTES")
        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.path, "/api/call/library/file.download")
        XCTAssertEqual(request.url?.query, "id=f1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "moe_device=tok")
    }

    func testSentMessageStaysUntilTheTranscriptHasIt() {
        let old = [
            ChatMessage(id: "u1", role: "user", harness: "claude", text: "yes"),
            ChatMessage(id: "a1", role: "assistant", harness: "claude", text: "Done"),
        ]
        // The same words as an earlier message must not count as delivered.
        let first = Transcript.pending(text: "yes", images: [], after: old, pending: [])
        let second = Transcript.pending(text: "and this", images: [], after: old, pending: [first])
        XCTAssertEqual(Transcript.unconfirmed([first, second], in: old), [first, second])

        let one = old + [ChatMessage(id: "u2", role: "user", harness: "claude", text: "yes (rewritten)")]
        XCTAssertEqual(Transcript.unconfirmed([first, second], in: one), [second])
        let two = one + [ChatMessage(id: "u3", role: "user", harness: "claude", text: "and this")]
        XCTAssertEqual(Transcript.unconfirmed([first, second], in: two), [])

        // The server may drop old messages, taking the anchor with them.
        XCTAssertEqual(Transcript.unconfirmed([first], in: Array(two.suffix(1))), [])

        let opening = Transcript.pending(text: "hi", images: [], after: [], pending: [])
        XCTAssertEqual(Transcript.unconfirmed([opening], in: []), [opening])
        XCTAssertEqual(Transcript.unconfirmed([opening], in: Array(old.prefix(1))), [])
    }

    func testThreadListShowsEveryChatNewestFirst() {
        let threads = [
            ChatThread(id: "old-claude", title: "Old", harness: "claude", updatedAt: 10),
            ChatThread(id: "new-claude", title: "New", harness: "claude", updatedAt: 20),
            ChatThread(id: "codex", title: "Codex work", harness: "codex", updatedAt: 5),
            ChatThread(id: "waiting", title: "Needs me", harness: "codex", updatedAt: 1, pendingApproval: ApprovalItem(id: "a", conversationID: "waiting", toolName: "shell", target: "ls")),
            ChatThread(id: "unused", title: "New ChatThread", harness: "gemini", lastPreview: "Ready for commands", updatedAt: 99),
        ]
        XCTAssertTrue(ThreadList.isUnused(threads[4]))

        // Starting a new Claude chat must not hide the older Claude chat.
        let visible = ThreadList.visible(threads, query: "", approvals: [])
        XCTAssertEqual(visible.map(\.id), ["waiting", "new-claude", "old-claude", "codex"])

        let search = ThreadList.visible(threads, query: "old", approvals: [])
        XCTAssertEqual(search.map(\.id), ["old-claude"])

        XCTAssertEqual(ThreadList.waitingCount(threads, approvals: []), 1)
        XCTAssertEqual(ThreadList.workingCount(threads, approvals: []), 0)
    }

    func testThreadListGroupsByDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Helsinki"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 0, minute: 30)))
        func thread(_ id: String, hoursAgo: Double, scale: Double = 1, status: String = "idle") -> ChatThread {
            ChatThread(id: id, title: id, harness: "claude", status: status, updatedAt: (now.timeIntervalSince1970 - hoursAgo * 3600) * scale)
        }
        let sections = ThreadList.sections([
            ChatThread(id: "asking", title: "asking", harness: "claude", status: "busy", pendingApproval: ApprovalItem(id: "a", conversationID: "asking", toolName: "shell", target: "ls")),
            thread("running", hoursAgo: 900, status: "busy"),
            thread("today", hoursAgo: 0.2),
            thread("an-hour-ago-but-yesterday", hoursAgo: 1),
            thread("milliseconds", hoursAgo: 72, scale: 1000),
            thread("old", hoursAgo: 500),
            ChatThread(id: "undated", title: "undated", harness: "claude"),
        ], approvals: [], now: now, calendar: calendar)
        XCTAssertEqual(sections.map(\.title), ["Waiting on you", "Working", "Today", "Yesterday", "Previous 7 days", "Earlier"])
        XCTAssertEqual(sections.map { $0.threads.map(\.id) }, [["asking"], ["running"], ["today"], ["an-hour-ago-but-yesterday"], ["milliseconds"], ["old", "undated"]])
    }

    func testThreadListOrdersWaitingThenWorkingThenDone() {
        let threads = [
            ChatThread(id: "done-old", title: "Done old", harness: "claude", updatedAt: 1),
            ChatThread(id: "done-new", title: "Done new", harness: "claude", updatedAt: 30),
            ChatThread(id: "working-old", title: "Working old", harness: "codex", status: "busy", updatedAt: 2),
            ChatThread(id: "working-new", title: "Working new", harness: "claude", status: "busy", updatedAt: 20),
            ChatThread(id: "waiting", title: "Needs me", harness: "keel", updatedAt: 0, pendingApproval: ApprovalItem(id: "a", conversationID: "waiting", toolName: "shell", target: "ls")),
        ]
        let visible = ThreadList.visible(threads, query: "", approvals: [])
        XCTAssertEqual(visible.map(\.id), ["waiting", "working-new", "working-old", "done-new", "done-old"])
        XCTAssertEqual(ThreadList.waitingCount(threads, approvals: []), 1)
        XCTAssertEqual(ThreadList.workingCount(threads, approvals: []), 2)
    }

    func testSnapshotAndCapturesRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SharedStore(directory: directory)
        let snapshot = Snapshot(threads: [ChatThread(id: "t", title: "T", harness: "claude")], harnesses: [], approvals: [], pages: [])
        store.saveSnapshot(snapshot)
        XCTAssertEqual(store.loadSnapshot()?.threads.first?.id, "t")
        XCTAssertFalse(String(data: try Data(contentsOf: store.snapshotURL), encoding: .utf8)?.contains("secret") ?? true)

        store.addCapture(PendingCapture(url: "https://example.com"))
        XCTAssertEqual(store.loadCaptures().count, 1)
        store.removeCaptures(ids: [store.loadCaptures()[0].id])
        XCTAssertTrue(store.loadCaptures().isEmpty)
    }

    func testCapturedBootstrapShape() throws {
        let data = try fixture("bootstrap")
        let bootstrap = try JSONDecoder().decode(Bootstrap.self, from: data)
        XCTAssertEqual(bootstrap.conversations.count, 2)
        XCTAssertEqual(bootstrap.conversations[1].pendingApproval?.target, "cargo publish")
        XCTAssertEqual(bootstrap.conversations[0].updatedAt, 1_794_410_522_949)
        XCTAssertEqual(bootstrap.harnesses.first?.shortName, "Claude")
        XCTAssertEqual(bootstrap.home, "/home/oliver")
    }

    func testCapturedThreadShape() throws {
        let data = try fixture("thread")
        let detail = try JSONDecoder().decode(ThreadDetail.self, from: data)
        XCTAssertEqual(detail.messages.count, 2)
        XCTAssertEqual(detail.messages[1].tools.first?.name, "shell")
        XCTAssertEqual(detail.summary.pendingApproval?.toolName, "shell")
    }

    func testCapturedPageShape() throws {
        let data = try fixture("page")
        let detail = try JSONDecoder().decode(PageDetail.self, from: data)
        XCTAssertEqual(detail.page.title, "Trip notes")
        XCTAssertEqual(detail.page.plainText, "Before the flight")
        XCTAssertEqual(detail.document, "AA==")
    }

    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    func testMarkdownImagesAreSanitized() {
        let text = "Look ![a chart](https://remote.example/leak.png) and [a link](https://example.com)."
        let cleaned = MarkdownSanitizer.sanitize(text)
        XCTAssertEqual(cleaned, "Look [image: a chart] and [a link](https://example.com).")
        XCTAssertFalse(cleaned.contains("remote.example"))
    }

    func testFlexibleUpdatedAt() throws {
        let json = #"[{"id":"x","title":"X","harness":"keel","model":"","model_label":"Keel","status":"idle","last_preview":"p","updated_at":"1762000000.5"}]"#
        let threads = try JSONDecoder().decode([ChatThread].self, from: Data(json.utf8))
        XCTAssertEqual(threads.first?.updatedAt, 1762000000.5)
    }

    static let bootstrapJSON = """
    {
      "conversations": [
        {"id":"t1","title":"Fix the build","harness":"claude","model":"sonnet","model_label":"Sonnet","status":"idle","last_preview":"Done","updated_at":1762000000,"pending_approval":null},
        {"id":"t2","title":"New ChatThread","harness":"codex","model":"","model_label":"Codex","status":"idle","last_preview":"Ready for commands","updated_at":1762000001}
      ],
      "harnesses": [
        {"id":"claude","name":"Claude Code","short_name":"Claude","models":[{"id":"sonnet","label":"Sonnet","default_effort":"medium"}],"efforts":["low","medium","high"]}
      ],
      "pending_approvals": [{"id":"a1","conversation_id":"t1","tool_name":"shell","target":"cargo publish"}],
      "home": "/Users/oliver"
    }
    """

    static let detailJSON = """
    {
      "summary": {"id":"abc-123","title":"Fix","harness":"claude","model":"sonnet","model_label":"Sonnet","status":"busy","last_preview":"ok","updated_at":1762000000,"pending_approval":{"id":"a1","conversation_id":"abc-123","tool_name":"shell","target":"cargo publish"}},
      "messages": [
        {"id":"m1","role":"user","harness":"claude","text":"do it","tools":[]},
        {"id":"m2","role":"assistant","harness":"claude","text":"**Done**","tools":[{"name":"shell","summary":"cargo publish"}],"images":[]}
      ]
    }
    """

    static let pageJSON = """
    {"id":"page-1","title":"Trip","space":"Inbox","agent_access":false,"pinned":true,"metadata_version":5,"document_version":2,"plain_text":"Before the flight","deleted_at":null,"link_ids":[]}
    """
}
