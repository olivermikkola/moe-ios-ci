import XCTest
@testable import MoEKit

final class CompletionNotificationTests: XCTestCase {
    private func thread(_ id: String, status: String, title: String = "Task") -> ChatThread {
        ChatThread(id: id, title: title, harness: "claude", status: status, lastPreview: "Done")
    }

    func testOnlyWorkingToDoneTransitionsNotify() {
        let before = [
            thread("finished", status: "busy"),
            thread("still-busy", status: "busy"),
            thread("idle-before", status: "idle"),
            thread("waiting-now", status: "busy"),
            thread("stopped", status: "busy"),
            thread("also-finished", status: "busy"),
        ]
        let previouslyWorking = ThreadList.workingIDs(before, approvals: [])
        XCTAssertEqual(previouslyWorking, ["finished", "still-busy", "waiting-now", "stopped", "also-finished"])

        let approval = ApprovalItem(id: "a1", conversationID: "waiting-now", toolName: "shell", target: "ls")
        let after = [
            thread("finished", status: "idle"),
            thread("still-busy", status: "busy"),
            thread("idle-before", status: "idle"),
            thread("waiting-now", status: "idle"),
            thread("stopped", status: "idle"),
            thread("also-finished", status: "idle"),
        ]
        let completed = ThreadList.finished(
            previouslyWorking: previouslyWorking,
            current: after,
            approvals: [approval],
            stopped: ["stopped"]
        )
        XCTAssertEqual(completed.map(\.id), ["finished", "also-finished"])
    }
}
