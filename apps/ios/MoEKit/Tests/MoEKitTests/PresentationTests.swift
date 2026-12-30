import XCTest
@testable import MoEKit

final class PresentationTests: XCTestCase {
    func testStepsReadAsOneSentence() {
        XCTAssertEqual(Activity.summary(of: [
            ToolStep(name: "Read", summary: "a.swift"),
            ToolStep(name: "Bash", summary: "swift test"),
            ToolStep(name: "Read", summary: "b.swift"),
            ToolStep(name: "Read", summary: "a.swift"),
        ]), "Read 2 files, ran a command")
        XCTAssertEqual(Activity.summary(of: [ToolStep(name: "grep", summary: "x"), ToolStep(name: "grep", summary: "y")]), "Searched the project")
        XCTAssertEqual(Activity.summary(of: [ToolStep(name: "todo", summary: ""), ToolStep(name: "todo", summary: "")]), "Took 2 steps")
    }

    func testARunningAgentIsDescribedInThePresent() {
        let steps = [ToolStep(name: "read", summary: "a"), ToolStep(name: "shell", summary: "cargo test")]
        let reply = ChatMessage(id: "2", role: "assistant", harness: "claude", text: "", tools: steps)
        XCTAssertEqual(Activity.live([reply]), "Running a command")
        // A new message has no steps of its own yet; the old ones are over.
        XCTAssertEqual(Activity.live([reply, ChatMessage(id: "3", role: "user", harness: "claude", text: "More")]), "Working on it")
        XCTAssertEqual(Activity.live([]), "Working on it")
    }

    func testRequestsReadAfterWantsTo() {
        XCTAssertEqual(Activity.request(for: "shell"), "run a command")
        XCTAssertEqual(Activity.request(for: "mcp__calendar"), "use mcp__calendar")
        XCTAssertEqual(Activity.request(for: ""), "continue")
    }

    func testNewChatsDoNotStartAtTheLowestEffort() {
        let models = [HarnessModel(id: "opus", label: "Opus", defaultEffort: "high"), HarnessModel(id: "odd", label: "Odd", defaultEffort: "gone")]
        let claude = HarnessInfo(id: "claude", name: "Claude", models: models, efforts: ["low", "medium", "high"])
        XCTAssertEqual(claude.startingEffort(), "medium")
        XCTAssertEqual(claude.startingEffort(model: "opus"), "high")
        XCTAssertEqual(claude.startingEffort(model: "odd"), "medium")
        XCTAssertEqual(HarnessInfo(id: "keel", name: "Keel", efforts: ["default"]).startingEffort(), "default")
    }

    func testDiffIsSplitByFile() {
        let files = Diff.parse("""
        diff --git a/app/One.swift b/app/One.swift
        index 111..222 100644
        --- a/app/One.swift
        +++ b/app/One.swift
        @@ -1,3 +1,3 @@ struct One {
         same
        -old
        +new
        +--- not a header
        diff --git a/gone.txt b/gone.txt
        deleted file mode 100644
        --- a/gone.txt
        +++ /dev/null
        @@ -1 +0,0 @@
        -bye
        diff --git a/pic.png b/pic.png
        Binary files a/pic.png and b/pic.png differ
        """)
        XCTAssertEqual(files.map(\.path), ["app/One.swift", "gone.txt", "pic.png"])
        XCTAssertEqual(files.map(\.added), [2, 0, 0])
        XCTAssertEqual(files.map(\.removed), [1, 1, 0])
        XCTAssertEqual(files[0].lines.last, DiffLine(kind: .added, text: "--- not a header"))
        XCTAssertEqual(files[2].lines.map(\.text), ["Binary file"])
        XCTAssertTrue(Diff.parse("").isEmpty)
    }

    func testStatusLettersBecomeWords() {
        XCTAssertEqual(["M", " M", "??", "A", "D", "R100"].map { ModifiedFile(path: "x", status: $0).statusWord },
                       ["Changed", "Changed", "New", "New", "Deleted", "Renamed"])
    }
}
