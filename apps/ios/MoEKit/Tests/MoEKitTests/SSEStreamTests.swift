import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import MoEKit

private final class StubStreamTransport: MoEStreamTransport, @unchecked Sendable {
    var status = 200
    var contentType = "text/event-stream"
    var chunks: [Data] = []
    private(set) var lastRequest: URLRequest?

    func open(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        lastRequest = request
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": contentType]
        )!
        let payload = chunks
        let stream = AsyncThrowingStream<Data, Error> { continuation in
            for chunk in payload {
                continuation.yield(chunk)
            }
            continuation.finish()
        }
        return (response, stream)
    }
}

final class SSEStreamTests: XCTestCase {
    func testParserHandlesMultilineCRLFCommentsAndSplitUTF8() {
        var parser = SSEParser()
        let full = ": keepalive\r\nevent: thread\r\nid: 7\r\ndata: hyvää \r\ndata: päivää\r\n\r\ndata: second\n\n"
        let bytes = Array(full.utf8)
        var events: [SSEEvent] = []
        // Feed 1 byte at a time to force every multi-byte UTF-8 sequence across chunk boundaries.
        for byte in bytes {
            events.append(contentsOf: parser.feed(Data([byte])))
        }
        XCTAssertEqual(events, [
            SSEEvent(event: "thread", data: "hyvää \npäivää", id: "7"),
            SSEEvent(event: "message", data: "second", id: nil),
        ])
    }

    func testStreamThreadDecodesEventsAndMapsErrors() async throws {
        let transport = StubStreamTransport()
        let first = #"{"summary":{"id":"t1","title":"Live","harness":"claude","status":"busy"},"messages":[{"id":"m1","role":"assistant","harness":"claude","text":"part 1"}]}"#
        let second = #"{"summary":{"id":"t1","title":"Live","harness":"claude","status":"idle"},"messages":[{"id":"m1","role":"assistant","harness":"claude","text":"part 2"}]}"#
        transport.chunks = [
            Data("event: thread\ndata: \(first)\n\n".utf8),
            Data(": keepalive\n\nevent: thread\ndata: \(second)\n\n".utf8),
        ]
        let client = MoEClient(
            server: try MoEServer("https://moe.tail.ts.net:8443"),
            token: "secret",
            streamTransport: transport
        )
        var received: [ThreadDetail] = []
        for try await detail in client.streamThread(id: "t1", tail: 40) {
            received.append(detail)
        }
        XCTAssertEqual(received.count, 2)
        XCTAssertEqual(received[0].summary.status, "busy")
        XCTAssertEqual(received[0].messages.first?.text, "part 1")
        XCTAssertEqual(received[1].summary.status, "idle")
        XCTAssertEqual(received[1].messages.first?.text, "part 2")
        XCTAssertEqual(transport.lastRequest?.value(forHTTPHeaderField: "Accept"), "text/event-stream")
        XCTAssertEqual(transport.lastRequest?.value(forHTTPHeaderField: "Cookie"), "moe_device=secret")
        XCTAssertEqual(transport.lastRequest?.url?.query, "id=t1&tail=40")

        transport.status = 401
        do {
            for try await _ in client.streamThread(id: "t1") {}
            XCTFail("expected notPaired")
        } catch let error as MoEError {
            XCTAssertEqual(error, .notPaired)
        }

        transport.status = 404
        do {
            for try await _ in client.streamThread(id: "t1") {}
            XCTFail("expected 404")
        } catch let error as MoEError {
            XCTAssertEqual(error, .http(404, ""))
        }
    }
}
