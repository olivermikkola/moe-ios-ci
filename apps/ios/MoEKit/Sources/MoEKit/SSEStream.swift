import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct SSEEvent: Equatable, Sendable {
    public let event: String
    public let data: String
    public let id: String?

    public init(event: String, data: String, id: String? = nil) {
        self.event = event
        self.data = data
        self.id = id
    }
}

/// Incremental parser for Server-Sent Events (`text/event-stream`).
/// Buffers raw bytes until `\n` so multi-byte UTF-8 characters split across
/// network chunks are decoded only once a full line arrives.
public struct SSEParser: Sendable {
    private var buffer = Data()
    private var eventName: String?
    private var dataLines: [String] = []
    private var lastID: String?

    public init() {}

    public mutating func feed(_ chunk: Data) -> [SSEEvent] {
        buffer.append(chunk)
        var events: [SSEEvent] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            var lineData = buffer[buffer.startIndex..<newline]
            if lineData.last == 0x0D {
                lineData = lineData.dropLast()
            }
            let line = String(decoding: lineData, as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            if let event = handleLine(line) {
                events.append(event)
            }
        }
        return events
    }

    private mutating func handleLine(_ line: String) -> SSEEvent? {
        if line.isEmpty {
            defer {
                eventName = nil
                dataLines.removeAll(keepingCapacity: true)
                lastID = nil
            }
            guard !dataLines.isEmpty else { return nil }
            return SSEEvent(
                event: eventName ?? "message",
                data: dataLines.joined(separator: "\n"),
                id: lastID
            )
        }
        if line.hasPrefix(":") {
            return nil
        }
        let field: Substring
        let value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            let after = line.index(after: colon)
            if after < line.endIndex, line[after] == " " {
                value = line[line.index(after: after)...]
            } else {
                value = line[after...]
            }
        } else {
            field = line[...]
            value = ""
        }
        switch field {
        case "event":
            eventName = String(value)
        case "data":
            dataLines.append(String(value))
        case "id":
            let text = String(value)
            if !text.contains("\0") { lastID = text }
        default:
            break
        }
        return nil
    }
}

public protocol MoEStreamTransport: AnyObject, Sendable {
    func open(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>)
}

public final class URLSessionStreamTransport: NSObject, MoEStreamTransport, @unchecked Sendable {
    public override init() { super.init() }

    private static func makeConfig() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 0
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return config
    }

    public func open(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        #if !canImport(FoundationNetworking)
        let session = URLSession(configuration: Self.makeConfig(), delegate: MoENoRedirects(), delegateQueue: nil)
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                session.invalidateAndCancel()
                throw MoEError.transport("the reply wasn't HTTP")
            }
            let stream = AsyncThrowingStream<Data, Error> { continuation in
                let task = Task {
                    var chunk = Data()
                    chunk.reserveCapacity(1024)
                    do {
                        for try await byte in bytes {
                            chunk.append(byte)
                            if byte == 0x0A || chunk.count >= 4096 {
                                continuation.yield(chunk)
                                chunk.removeAll(keepingCapacity: true)
                            }
                        }
                        if !chunk.isEmpty { continuation.yield(chunk) }
                        continuation.finish()
                    } catch is CancellationError {
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: MoEError.transport(error.localizedDescription))
                    }
                    session.finishTasksAndInvalidate()
                }
                continuation.onTermination = { _ in task.cancel(); session.invalidateAndCancel() }
            }
            return (http, stream)
        } catch let error as MoEError {
            session.invalidateAndCancel(); throw error
        } catch {
            session.invalidateAndCancel(); throw MoEError.transport(error.localizedDescription)
        }
        #else
        return try await withCheckedThrowingContinuation { opener in
            let delegate = StreamingDelegate(opener: opener)
            let session = URLSession(configuration: Self.makeConfig(), delegate: delegate, delegateQueue: nil)
            let task = session.dataTask(with: request)
            delegate.attach(session: session, task: task)
            task.resume()
        }
        #endif
    }
}

#if canImport(FoundationNetworking)
private final class StreamingDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var opener: CheckedContinuation<(HTTPURLResponse, AsyncThrowingStream<Data, Error>), Error>?
    private var chunkContinuation: AsyncThrowingStream<Data, Error>.Continuation?
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var didResumeOpener = false

    init(opener: CheckedContinuation<(HTTPURLResponse, AsyncThrowingStream<Data, Error>), Error>) {
        self.opener = opener
    }

    func attach(session: URLSession, task: URLSessionDataTask) {
        lock.withLock { self.session = session; self.task = task }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            finishOpener(with: .failure(MoEError.transport("the reply wasn't HTTP")))
            completionHandler(.cancel)
            return
        }
        let stream = AsyncThrowingStream<Data, Error> { continuation in
            let (taskRef, sessionRef) = lock.withLock {
                self.chunkContinuation = continuation
                return (self.task, self.session)
            }
            continuation.onTermination = { _ in taskRef?.cancel(); sessionRef?.invalidateAndCancel() }
        }
        finishOpener(with: .success((http, stream)))
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.withLock { chunkContinuation }?.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (continuation, sessionRef, alreadyOpened) = lock.withLock {
            let pair = (chunkContinuation, self.session, didResumeOpener)
            chunkContinuation = nil
            return pair
        }
        if let error {
            let wrapped = MoEError.transport(error.localizedDescription)
            if !alreadyOpened { finishOpener(with: .failure(wrapped)) } else { continuation?.finish(throwing: wrapped) }
        } else if !alreadyOpened {
            finishOpener(with: .failure(MoEError.transport("connection closed before headers")))
        } else {
            continuation?.finish()
        }
        sessionRef?.finishTasksAndInvalidate()
    }

    private func finishOpener(with result: Result<(HTTPURLResponse, AsyncThrowingStream<Data, Error>), Error>) {
        guard let opener = lock.withLock({ () -> CheckedContinuation<(HTTPURLResponse, AsyncThrowingStream<Data, Error>), Error>? in
            guard !didResumeOpener, let current = self.opener else { return nil }
            didResumeOpener = true
            self.opener = nil
            return current
        }) else { return }
        opener.resume(with: result)
    }
}
#endif
