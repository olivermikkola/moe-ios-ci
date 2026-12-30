import Foundation
import MoEKit

/// Deterministic data for UI tests, screenshots and previews. It is never used
/// in a normal launch: `-mo-fixture` has to be passed on the command line.
struct FixtureWorld {
    var threads: [ChatThread]
    var harnesses: [HarnessInfo]
    var approvals: [ApprovalItem]
    var pages: [Page]
    var details: [String: ThreadDetail]
    var projects: [Project]
    var updates: [AppUpdate]

    static let live = FixtureWorld(
        threads: [
            ChatThread(
                id: "fixture-thread-1",
                title: "Fix the failing build",
                workdir: "/home/oliver/Projects/moe",
                harness: "claude",
                model: "sonnet",
                modelLabel: "Sonnet",
                effort: "high",
                status: "busy",
                lastPreview: "Running the test suite",
                updatedAt: 1_762_000_000_000
            ),
            ChatThread(
                id: "fixture-thread-2",
                title: "Read the Stillroom notes",
                workdir: "/home/oliver/Projects/stillroom",
                harness: "keel",
                model: "local",
                modelLabel: "Keel 4B",
                effort: "medium",
                status: "busy",
                lastPreview: "Found three linked pages",
                updatedAt: 1_761_999_000_000
            ),
            ChatThread(
                id: "fixture-thread-3",
                title: "Deploy the new shell",
                workdir: "/home/oliver/Projects/moe-wt/new-shell",
                harness: "codex",
                model: "gpt-5",
                modelLabel: "GPT-5",
                effort: "medium",
                status: "idle",
                lastPreview: "Deployed to the Beelink",
                updatedAt: 1_761_998_000_000,
                prLinks: ["https://github.com/example/moe/pull/41"]
            ),
        ],
        harnesses: [
            HarnessInfo(id: "claude", name: "Claude Code", shortName: "Claude", models: [
                HarnessModel(id: "sonnet", label: "Sonnet", defaultEffort: "medium"),
                HarnessModel(id: "opus", label: "Opus", defaultEffort: "high"),
            ], efforts: ["low", "medium", "high"]),
            HarnessInfo(id: "codex", name: "Codex", shortName: "Codex", models: [
                HarnessModel(id: "gpt-5", label: "GPT-5", defaultEffort: "medium"),
            ], efforts: ["default"]),
            HarnessInfo(id: "keel", name: "Keel", shortName: "Keel", models: [
                HarnessModel(id: "local", label: "Keel 4B", defaultEffort: "medium"),
            ], efforts: ["default"]),
        ],
        approvals: [
            ApprovalItem(id: "fixture-approval-1", conversationID: "fixture-thread-1", toolName: "shell", target: "cargo publish"),
        ],
        pages: [
            Page(id: "fixture-page-1", title: "Trip notes", space: "Inbox", pinned: true, plainText: "Before the flight\n\nPack the charger, the camera and the small notebook.\n\n- Passport\n- Tickets\n- Reading list"),
            Page(id: "fixture-page-2", title: "Reading list", space: "Inbox", plainText: "Books for the winter.\n\n1. The Odyssey\n2. A Pattern Language\n3. The Design of Everyday Things"),
            Page(id: "fixture-page-3", title: "Project ideas", space: "Work", plainText: "A small app that turns a voice note into a Stillroom page."),
        ],
        details: [
            "fixture-thread-1": ThreadDetail(summary: ChatThread(
                id: "fixture-thread-1", title: "Fix the failing build", workdir: "/home/oliver/Projects/moe", harness: "claude", model: "sonnet",
                modelLabel: "Sonnet", effort: "high", status: "busy", lastPreview: "Running the test suite",
                updatedAt: 1_762_000_000_000,
                pendingApproval: ApprovalItem(id: "fixture-approval-1", conversationID: "fixture-thread-1", toolName: "shell", target: "cargo publish")
            ), messages: [
                ChatMessage(id: "m1", role: "user", harness: "claude", text: "The release build fails on the parser test. Can you find it?"),
                ChatMessage(id: "m2", role: "assistant", harness: "claude", text: "I found the failure in `parser::tests::handles_empty_input`. The test expects an error, but the parser now returns an empty list.\n\n```rust\nif input.trim().is_empty() {\n    return Ok(Vec::new()); // used to be Err(ParseError::Empty)\n}\n```\n\n## Plan\n\n1. Restore the old error for empty input.\n   - Keep whitespace as empty, as [the docs](https://example.com/parser) say.\n2. Add a regression test.\n3. Run the suite.", tools: [
                    ToolStep(name: "read", summary: "crates/parser/src/lib.rs"),
                    ToolStep(name: "search", summary: "handles_empty_input"),
                ]),
                ChatMessage(id: "m3", role: "user", harness: "claude", text: "Go ahead. Publish only if the tests pass."),
                ChatMessage(id: "m4", role: "assistant", harness: "claude", text: "The fix is in place and the suite is green. The next step is `cargo publish`, which needs your approval.", tools: [
                    ToolStep(name: "edit", summary: "crates/parser/src/lib.rs"),
                    ToolStep(name: "shell", summary: "cargo test"),
                ]),
            ]),
            "fixture-thread-2": ThreadDetail(summary: ChatThread(
                id: "fixture-thread-2", title: "Read the Stillroom notes", workdir: "/home/oliver/Projects/stillroom", harness: "keel", model: "local",
                modelLabel: "Keel 4B", effort: "medium", status: "busy", lastPreview: "Found three linked pages",
                updatedAt: 1_761_999_000_000
            ), messages: [
                ChatMessage(id: "k1", role: "user", harness: "keel", text: "What did I write about the winter reading list?"),
                ChatMessage(id: "k2", role: "assistant", harness: "keel", text: "You have a page called **Reading list** with three books: The Odyssey, A Pattern Language and The Design of Everyday Things. It is linked from **Trip notes**.\n\n| Book | Status | Source |\n| :--- | :---: | ---: |\n| The Odyssey | Queued | Reading list |\n| A Pattern Language | Reading | Reading list |\n| The Design of Everyday Things | Done | Reading list |"),
            ]),
            "fixture-thread-3": ThreadDetail(summary: ChatThread(
                id: "fixture-thread-3", title: "Deploy the new shell", workdir: "/home/oliver/Projects/moe-wt/new-shell", harness: "codex", model: "gpt-5",
                modelLabel: "GPT-5", effort: "medium", status: "idle", lastPreview: "Deployed to the Beelink",
                updatedAt: 1_761_998_000_000
            ), messages: longHistory + [
                ChatMessage(id: "c1", role: "user", harness: "codex", text: "Deploy the shell to the Beelink."),
                ChatMessage(id: "c2", role: "assistant", harness: "codex", text: "Deployed. `moe-core` is healthy on port 7800 and the phone listener is still on 7801."),
            ]),
        ],
        projects: [
            Project(workdir: "/home/oliver/Projects/moe", name: "moe", branch: "main", worktrees: [
                Worktree(path: "/home/oliver/Projects/moe", branch: "main", isMain: true),
                Worktree(path: "/home/oliver/Projects/moe-wt/new-shell", branch: "feat/new-shell"),
            ]),
            Project(workdir: "/home/oliver/Projects/stillroom", name: "stillroom", branch: "main"),
        ],
        updates: [
            AppUpdate(id: "moe", name: "MoE", installed: "b449043", latest: "b449043", status: nil),
            AppUpdate(id: "moedeck", name: "Deck", installed: "abc1234", latest: "def5678", status: nil),
            AppUpdate(id: "stillroom", name: "Stillroom", installed: "a0e41e7", latest: "a0e41e7", status: nil),
        ]
    )

    /// Long enough that a conversation has to scroll.
    private static let longHistory: [ChatMessage] = (1...30).flatMap { (step: Int) -> [ChatMessage] in
        [
            ChatMessage(id: "h\(step)", role: "user", harness: "codex", text: "Check step \(step)."),
            ChatMessage(id: "r\(step)", role: "assistant", harness: "codex", text: "Step \(step) passed. Nothing needed changing, so I moved on to the next one."),
        ]
    }
}
