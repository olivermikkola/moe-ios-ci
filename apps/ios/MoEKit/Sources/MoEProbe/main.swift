import Foundation
import MoEKit

/// A command-line proof of the same MoEKit client the iOS app uses. It talks to
/// a real core, a real Deck and a real Stillroom over the phone listener.
@main
struct Probe {
    static func main() async {
        do {
            try await run()
        } catch {
            FileHandle.standardError.write(Data("FAIL \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    static func run() async throws {
        var arguments = Array(CommandLine.arguments.dropFirst())
        guard let origin = arguments.first else {
            throw MoEError.unusable("usage: moe-probe <origin> [--code CODE] [--host HOST] [--token FILE] [--live]")
        }
        arguments.removeFirst()
        func value(_ name: String) -> String? {
            guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        let code = value("--code")
        let host = value("--host")
        let tokenPath = value("--token")
        let live = arguments.contains("--live")

        let server = try MoEServer(origin)
        var token: String?
        if let tokenPath, let saved = try? String(contentsOfFile: tokenPath, encoding: .utf8) {
            token = saved.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let client = MoEClient(server: server, token: token, hostOverride: host, originOverride: host.map { "https://\($0)" })

        if let code {
            let enrollment = try await client.enroll(code: code, name: "iOS probe")
            token = enrollment.token
            if let tokenPath {
                try enrollment.token.write(toFile: tokenPath, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenPath)
            }
            print("PASS enroll returned a device token")
        } else if token == nil {
            throw MoEError.unusable("pass --code CODE or --token FILE")
        }

        let me = try await client.me()
        print("PASS device/me paired=\(me.paired) surface=\(me.surface) off=\(me.off)")

        let bootstrap = try await client.bootstrap()
        print("PASS thread.list conversations=\(bootstrap.conversations.count) harnesses=\(bootstrap.harnesses.map(\.id).sorted().joined(separator: ",")) approvals=\(bootstrap.pendingApprovals.count)")

        let pages = try await client.pages()
        print("PASS page.list pages=\(pages.count) titles=\(pages.prefix(4).map(\.title).joined(separator: " | "))")
        if let first = pages.first(where: { !$0.isDeleted }) {
            let detail = try await client.page(id: first.id)
            print("PASS page.get title=\(detail.page.title) documentBytes=\(detail.document.count / 2) text=\(detail.page.plainText.prefix(40).replacingOccurrences(of: "\n", with: " "))")
            let history = try await client.pageHistory(id: first.id)
            print("PASS page.history revisions=\(history.count)")
            let bookmarks = try await client.bookmarks(pageID: first.id)
            print("PASS bookmark.list items=\(bookmarks.count)")
            let files = try await client.files(pageID: first.id)
            print("PASS file.list items=\(files.count)")
        }

        let projects = try await client.projects()
        print("PASS workspace.projects projects=\(projects.count)")

        do {
            let updates = try await client.updates()
            print("PASS updates apps=\(updates.map(\.id).joined(separator: ","))")
        } catch let error as MoEError {
            if case .http(404, _) = error {
                print("SKIP updates aren't configured on this machine")
            } else {
                throw error
            }
        }

        if live {
            try await liveRun(client: client, projects: projects)
        }
    }

    static func liveRun(client: MoEClient, projects: [Project]) async throws {
        let title = "iOS probe \(Int(Date().timeIntervalSince1970))"
        let thread = try await client.createThread(
            title: title,
            harness: "claude",
            model: "",
            effort: "medium",
            workdir: projects.first?.workdir
        )
        print("PASS thread.create id=\(thread.id) status=\(thread.status)")

        try await client.send(threadID: thread.id, text: "QA approval-one", harness: "claude", model: "", effort: "medium")
        print("PASS thread.send accepted")

        var pending: ApprovalItem?
        for _ in 0..<60 {
            let detail = try await client.thread(id: thread.id)
            pending = detail.summary.pendingApproval ?? pending
            if pending != nil { break }
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        guard let pending else { throw MoEError.unusable("the fixture harness never asked for approval") }
        print("PASS approval appeared tool=\(pending.toolName) target=\(pending.target)")

        try await client.decide(approvalID: pending.id, decision: "allow_once")
        print("PASS approval.decide allow_once")

        var detail = try await client.thread(id: thread.id)
        for _ in 0..<60 where detail.summary.isBusy {
            try await Task.sleep(nanoseconds: 500_000_000)
            detail = try await client.thread(id: thread.id)
        }
        guard !detail.summary.isBusy, let reply = detail.messages.last(where: { !$0.isFromUser }) else {
            throw MoEError.unusable("the turn produced no reply")
        }
        print("PASS thread.get messages=\(detail.messages.count) status=\(detail.summary.status) reply=\(reply.text.prefix(40).replacingOccurrences(of: "\n", with: " "))")

        let stoppedWhileIdle = try await client.stop(threadID: thread.id)
        guard !stoppedWhileIdle else {
            throw MoEError.unusable("Deck reported stopping a turn when the chat was idle")
        }
        print("PASS idle stop reports that no turn was stopped")

        let replyCount = fixtureReplyCount(detail)
        try await client.send(threadID: thread.id, text: "QA slow", harness: "claude", model: "", effort: "medium")
        for _ in 0..<40 {
            detail = try await client.thread(id: thread.id)
            if detail.summary.isBusy { break }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        guard detail.summary.isBusy else {
            throw MoEError.unusable("the slow turn never reached the running state")
        }
        print("PASS slow turn is running before Stop")

        guard try await client.stop(threadID: thread.id) else {
            throw MoEError.unusable("Deck did not stop a running turn")
        }
        for _ in 0..<40 {
            detail = try await client.thread(id: thread.id)
            if !detail.summary.isBusy { break }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        guard !detail.summary.isBusy, fixtureReplyCount(detail) == replyCount else {
            throw MoEError.unusable("Stop did not end the slow turn before it replied")
        }
        print("PASS thread.stop ended the running turn without a reply")

        try await client.send(threadID: thread.id, text: "QA follow-up after Stop", harness: "claude", model: "", effort: "medium")
        for _ in 0..<40 {
            detail = try await client.thread(id: thread.id)
            if !detail.summary.isBusy,
               detail.messages.contains(where: { !$0.isFromUser && $0.text == "MoE follow-up after Stop succeeded." }) {
                print("PASS follow-up after Stop produced a new reply")
                return
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        let lastReply = detail.messages.last(where: { !$0.isFromUser })?.text ?? "(none)"
        throw MoEError.unusable("no follow-up reply after Stop (status=\(detail.summary.status), last reply=\(lastReply.prefix(100)))")
    }

    private static func fixtureReplyCount(_ detail: ThreadDetail) -> Int {
        detail.messages.filter { !$0.isFromUser && $0.text.hasPrefix("**Reply from MoE chat**") }.count
    }
}
