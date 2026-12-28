import XCTest
@testable import MoEKit

final class MessageQueueTests: XCTestCase {
    private func thread(status: String) -> ChatThread {
        ChatThread(id: "t1", title: "Work", harness: "claude", status: status)
    }

    private func item(_ id: String, text: String) -> QueuedMessage {
        QueuedMessage(id: id, text: text, images: ["/api/uploads/a.png"], harness: "claude", model: "sonnet", effort: "high")
    }

    func testShouldDispatchOnlyWhenIdleAndUnblocked() {
        let queue = [item("q1", text: "Next step")]
        XCTAssertFalse(MessageQueue.shouldDispatch(summary: nil, hasApproval: false, isDispatching: false, isPaused: false, queue: queue))
        XCTAssertFalse(MessageQueue.shouldDispatch(summary: thread(status: "busy"), hasApproval: false, isDispatching: false, isPaused: false, queue: queue))
        XCTAssertFalse(MessageQueue.shouldDispatch(summary: thread(status: "idle"), hasApproval: true, isDispatching: false, isPaused: false, queue: queue))
        XCTAssertFalse(MessageQueue.shouldDispatch(summary: thread(status: "idle"), hasApproval: false, isDispatching: true, isPaused: false, queue: queue))
        XCTAssertFalse(MessageQueue.shouldDispatch(summary: thread(status: "idle"), hasApproval: false, isDispatching: false, isPaused: true, queue: queue))
        XCTAssertFalse(MessageQueue.shouldDispatch(summary: thread(status: "idle"), hasApproval: false, isDispatching: false, isPaused: false, queue: []))
        XCTAssertTrue(MessageQueue.shouldDispatch(summary: thread(status: "idle"), hasApproval: false, isDispatching: false, isPaused: false, queue: queue))
    }

    func testQueuedMessagePreservesFIFOOrderAndCodableRoundTrip() throws {
        let original = [item("q1", text: "First"), item("q2", text: "Second")]
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode([QueuedMessage].self, from: data)
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.map(\.id), ["q1", "q2"])
    }
}
