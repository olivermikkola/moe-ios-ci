import XCTest
@testable import MoEKit

final class ProjectListTests: XCTestCase {
    /// What Deck's /api/projects answers: the home folder first, then ~/Projects.
    private func projects() throws -> [Project] {
        let json = #"""
        {"projects":[
          {"workdir":"/home/o","name":"o","is_git":false,"branch":null,"modified_files":[],"recent_commits":[],"worktrees":[]},
          {"workdir":"/home/o/Projects/worktrees","name":"worktrees","is_git":false,"branch":null,"worktrees":[]},
          {"workdir":"/home/o/Projects/MoE","name":"MoE","is_git":true,"branch":"main","worktrees":[
            {"path":"/home/o/Projects/MoE","branch":"main","head":"f8b5271","is_main":true},
            {"path":"/home/o/Projects/worktrees/MoE-photo","branch":"fix/photo","head":"fd3d368","is_main":false},
            {"path":"/home/o/Projects/MoE-beside","branch":"feat/beside","head":"fd3d368","is_main":false}]},
          {"workdir":"/home/o/Projects/MoE-beside","name":"MoE-beside","is_git":true,"branch":"feat/beside","worktrees":[
            {"path":"/home/o/Projects/MoE","branch":"main","head":"f8b5271","is_main":true},
            {"path":"/home/o/Projects/MoE-beside","branch":"feat/beside","head":"fd3d368","is_main":false}]},
          {"workdir":"/home/o/Projects/MoEdeck","name":"MoEdeck","is_git":true,"branch":"main"}
        ]}
        """#
        return try JSONDecoder().decode(ProjectsResponse.self, from: Data(json.utf8)).projects
    }

    private func chat(_ id: String, _ workdir: String?, harness: String = "claude", status: String = "idle", at: Double = 1) -> ChatThread {
        ChatThread(id: id, title: id, workdir: workdir, harness: harness, status: status, updatedAt: 1_800_000_000 + at)
    }

    private func grouped(_ chats: [ChatThread], approvals: [ApprovalItem] = []) throws -> [String: [String]] {
        let all = ProjectList.summaries(projects: try projects(), threads: chats, approvals: approvals)
        return Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0.threads.map(\.id).sorted()) })
    }

    func testChatsInSeparateCopiesBelongToTheirProject() throws {
        let groups = try grouped([
            chat("folder", "/home/o/Projects/MoE", harness: "codex"),
            chat("inside", "/home/o/Projects/MoE/apps/ios/"),
            chat("worktree", "/home/o/Projects/worktrees/MoE-photo/apps"),
            chat("beside", "/home/o/Projects/MoE-beside"),
            chat("removed", "/home/o/Projects/MoE-wt/gone"),
            chat("other", "/home/o/Projects/MoEdeck"),
        ])
        XCTAssertEqual(groups["MoE"], ["beside", "folder", "inside", "removed", "worktree"])
        XCTAssertEqual(groups["MoEdeck"], ["other"])
        XCTAssertEqual(Set(groups.keys), ["MoE", "MoEdeck"], "Home, copies and the folder that holds them are not projects")
    }

    func testHomeAndUnlistedFoldersDoNotSwallowEachOther() throws {
        let groups = try grouped([
            chat("home", "/home/o"),
            chat("old", "/home/o/Projects/old-game/src"),
            chat("nowhere", nil),
        ])
        XCTAssertEqual(groups["o"], ["home"])
        XCTAssertEqual(groups["old-game"], ["old"])
        XCTAssertEqual(groups["MoE"], [])
        XCTAssertFalse(groups.values.joined().contains("nowhere"))
    }

    func testProjectsThatNeedYouComeFirst() throws {
        let approval = ApprovalItem(id: "a", conversationID: "ask", toolName: "shell", target: "ls")
        let summaries = ProjectList.summaries(
            projects: try projects(),
            threads: [
                chat("recent", "/home/o/Projects/recent", at: 900),
                chat("busy", "/home/o/Projects/MoEdeck", status: "busy", at: 5),
                chat("ask", "/home/o/Projects/MoE", status: "busy", at: 1),
                chat("done", "/home/o/Projects/MoE", harness: "codex", at: 2),
            ],
            approvals: [approval]
        )
        XCTAssertEqual(summaries.map(\.name), ["MoE", "MoEdeck", "recent"])
        XCTAssertEqual(summaries[0].waiting, 1)
        XCTAssertEqual(summaries[0].working, 0)
        XCTAssertEqual(summaries[0].harnesses, ["claude", "codex"])
        XCTAssertEqual(ProjectList.sections(summaries[0].threads, approvals: [approval]).map(\.title), ["Waiting on you", "Done"])
    }

    func testCopyBranchIsOnlyForSeparateCopies() throws {
        let moe = try XCTUnwrap(try projects().first { $0.name == "MoE" })
        XCTAssertEqual(ProjectList.copyBranch(of: chat("a", "/home/o/Projects/worktrees/MoE-photo"), in: moe), "fix/photo")
        XCTAssertNil(ProjectList.copyBranch(of: chat("b", "/home/o/Projects/MoE"), in: moe))
    }

    func testPullRequestLinksAreOptional() throws {
        let with = try JSONDecoder().decode(ChatThread.self, from: Data(#"{"id":"1","pr_links":["https://github.com/a/b/pull/7"]}"#.utf8))
        let without = try JSONDecoder().decode(ChatThread.self, from: Data(#"{"id":"1"}"#.utf8))
        XCTAssertEqual(with.prLinks, ["https://github.com/a/b/pull/7"])
        XCTAssertEqual(without.prLinks, [])
    }
}
