import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The address of a MoE core as the phone reaches it: an HTTPS origin with no
/// path. Loopback HTTP is allowed only so a developer can run the core locally.
public struct MoEServer: Hashable, Sendable, CustomStringConvertible {
    public let scheme: String
    public let host: String
    public let port: Int?

    public init(_ raw: String) throws {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw MoEError.invalidAddress("Enter the MoE address shown on your computer.") }
        if !text.contains("://") { text = "https://" + text }
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              let host = components.host,
              !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil,
              components.path.isEmpty || components.path == "/"
        else {
            throw MoEError.invalidAddress("Use an address like your-machine.tailnet.ts.net:8443, with no path.")
        }
        let loopback = host == "127.0.0.1" || host == "localhost" || host == "::1"
        guard scheme == "https" || (scheme == "http" && loopback) else {
            throw MoEError.invalidAddress("MoE needs HTTPS. Plain HTTP is only allowed on this machine.")
        }
        self.scheme = scheme
        self.host = host
        self.port = components.port
    }

    public var origin: String {
        var value = "\(scheme)://\(host)"
        if let port { value += ":\(port)" }
        return value
    }

    /// The `Host` header the core checks against the address it was configured
    /// with. It includes the port whenever one was given.
    public var hostHeader: String {
        var value = host
        if let port { value += ":\(port)" }
        return value
    }

    public var baseURL: URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = port
        return components.url ?? URL(string: "https://invalid.example")!
    }

    public var description: String { origin }
}

public enum MoEError: LocalizedError, Equatable {
    case invalidAddress(String)
    case notPaired
    case phoneOff
    case http(Int, String)
    case unusable(String)
    case transport(String)

    public var errorDescription: String? {
        switch self {
        case .invalidAddress(let message): return message
        case .notPaired: return "This phone isn't paired. Pair it again from Settings on your computer."
        case .phoneOff: return "Phone access is off. Turn it on in Settings on your computer."
        case .http(let status, let message):
            return message.isEmpty ? "MoE refused the request (\(status))." : message
        case .unusable(let message): return message
        case .transport(let message): return "Couldn't reach MoE: \(message)"
        }
    }
}

public protocol MoETransport: AnyObject {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Refuse redirects. A device cookie must never follow a redirect to another host.
public final class MoENoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public final class URLSessionTransport: MoETransport, @unchecked Sendable {
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 90
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration, delegate: MoENoRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw MoEError.transport("the reply wasn't HTTP")
            }
            return (data, http)
        } catch let error as MoEError {
            throw error
        } catch {
            throw MoEError.transport(error.localizedDescription)
        }
    }
}

public struct Enrollment: Sendable {
    public let token: String
    public let deviceName: String?
}

/// A typed client for the MoE core. Nothing here knows which module answers a
/// route: the core does, and the interface names are the same ones the PWA uses.
public final class MoEClient: @unchecked Sendable {
    public let server: MoEServer
    public private(set) var token: String?
    private let transport: MoETransport
    private let streamTransport: MoEStreamTransport
    /// Only for tests against a phone listener whose real Host and Origin are a
    /// tailnet name, while the socket is reached on loopback.
    private let hostOverride: String?
    private let originOverride: String?

    public init(
        server: MoEServer,
        token: String? = nil,
        transport: MoETransport = URLSessionTransport(),
        streamTransport: MoEStreamTransport = URLSessionStreamTransport(),
        hostOverride: String? = nil,
        originOverride: String? = nil
    ) {
        self.server = server
        self.token = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.transport = transport
        self.streamTransport = streamTransport
        self.hostOverride = hostOverride
        self.originOverride = originOverride
    }

    private var requestOrigin: String { originOverride ?? server.origin }

    public func setToken(_ token: String?) {
        self.token = token?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Device

    public func enroll(code: String, name: String) async throws -> Enrollment {
        struct Body: Encodable { let code: String; let name: String }
        let (data, response) = try await request(
            path: "/api/device/enroll",
            method: "POST",
            body: Body(code: code, name: name)
        )
        try check(response, data)
        let cookie = response.value(forHTTPHeaderField: "Set-Cookie") ?? ""
        guard let token = Self.deviceToken(fromCookie: cookie) else {
            throw MoEError.unusable("MoE paired the phone but returned no device token.")
        }
        self.token = token
        return Enrollment(token: token, deviceName: name)
    }

    public func me() async throws -> DeviceMe {
        try await get("/api/device/me")
    }

    public static func deviceToken(fromCookie cookie: String) -> String? {
        for part in cookie.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("moe_device=") else { continue }
            let value = String(trimmed.dropFirst("moe_device=".count))
            return value.isEmpty ? nil : value
        }
        return nil
    }

    // MARK: - Agents

    public func bootstrap() async throws -> Bootstrap {
        try await call("agents", "thread.list")
    }

    public func thread(id: String) async throws -> ThreadDetail {
        try await call("agents", "thread.get", query: ["id": id])
    }

    public func streamThread(id: String, tail: Int? = nil) -> AsyncThrowingStream<ThreadDetail, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var query = ["id": id]
                    if let tail { query["tail"] = String(tail) }
                    let req = try buildRequest(
                        path: "/api/call/agents/thread.stream",
                        method: "GET",
                        query: query,
                        body: nil,
                        accept: "text/event-stream"
                    )
                    let (response, chunks) = try await streamTransport.open(req)
                    try check(response, Data())
                    let contentType = response.value(forHTTPHeaderField: "Content-Type") ?? ""
                    guard contentType.lowercased().contains("text/event-stream") else {
                        throw MoEError.unusable("MoE didn't open a live event stream.")
                    }
                    var parser = SSEParser()
                    let decoder = JSONDecoder()
                    for try await chunk in chunks {
                        try Task.checkCancellation()
                        for event in parser.feed(chunk) where event.event == "thread" || event.event == "message" {
                            guard let data = event.data.data(using: .utf8) else { continue }
                            do {
                                let detail = try decoder.decode(ThreadDetail.self, from: data)
                                continuation.yield(detail)
                            } catch {
                                throw MoEError.unusable("MoE sent a stream update this app didn't understand.")
                            }
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func createThread(title: String, harness: String, model: String, effort: String, workdir: String?, copy: ProjectCopy = .auto) async throws -> ChatThread {
        struct Body: Encodable {
            let title: String
            let harness: String
            let model: String?
            let effort: String
            let workdir: String?
            let copy: ProjectCopy
        }
        return try await call(
            "agents", "thread.create", method: "POST",
            body: Body(title: title, harness: harness, model: model.isEmpty ? nil : model, effort: effort, workdir: workdir?.isEmpty == true ? nil : workdir, copy: copy)
        )
    }

    public func send(threadID: String, text: String, harness: String, model: String, effort: String, images: [String] = []) async throws {
        struct Body: Encodable {
            let text: String
            let harness: String
            let model: String?
            let effort: String
            let images: [String]
        }
        let _: EmptyResponse = try await call(
            "agents", "thread.send", query: ["id": threadID], method: "POST",
            body: Body(text: text, harness: harness, model: model.isEmpty ? nil : model, effort: effort, images: images)
        )
    }

    /// Starts another agent on a chat's work and returns the new chat's id.
    public func handOver(threadID: String, to harness: String, ownCopy: Bool, note: String) async throws -> String {
        struct Body: Encodable {
            let target_harness: String
            let isolated_worktree: Bool
            let custom_instructions: String?
        }
        struct Response: Decodable {
            struct Session: Decodable { let target_conversation_id: String }
            let session: Session
        }
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let response: Response = try await call(
            "agents", "thread.handoff", query: ["id": threadID], method: "POST",
            body: Body(target_harness: harness, isolated_worktree: ownCopy, custom_instructions: note.isEmpty ? nil : note)
        )
        return response.session.target_conversation_id
    }

    @discardableResult
    public func stop(threadID: String) async throws -> Bool {
        struct StopResponse: Decodable { let stopped: Bool }
        let response: StopResponse = try await call("agents", "thread.stop", query: ["id": threadID], method: "POST")
        return response.stopped
    }

    public func decide(approvalID: String, decision: String) async throws {
        struct Body: Encodable { let decision: String }
        let _: EmptyResponse = try await call("agents", "approval.decide", query: ["id": approvalID], method: "POST", body: Body(decision: decision))
    }

    public func projects() async throws -> [Project] {
        let response: ProjectsResponse = try await call("agents", "workspace.projects")
        return response.projects
    }

    public func workspaceInfo(workdir: String?) async throws -> WorkspaceInfo {
        try await call("agents", "workspace.info", query: workdir.map { ["workdir": $0] } ?? [:])
    }

    public func workspaceDiff(workdir: String?) async throws -> String {
        let response: DiffResponse = try await call("agents", "workspace.diff", query: workdir.map { ["workdir": $0] } ?? [:])
        return response.diff
    }

    public func upload(filename: String, data: Data) async throws -> String {
        struct Body: Encodable { let filename: String; let data_base64: String }
        let response: UploadResponse = try await call(
            "agents", "upload.create", method: "POST",
            body: Body(filename: filename, data_base64: data.base64EncodedString())
        )
        return response.url
    }

    // MARK: - Library

    public func pages() async throws -> [Page] {
        try await call("library", "page.list")
    }

    public func page(id: String) async throws -> PageDetail {
        try await call("library", "page.get", query: ["id": id])
    }

    public func createPage(id: String = UUID().uuidString.lowercased(), title: String, space: String = "Inbox") async throws -> Page {
        struct Body: Encodable { let id: String; let title: String; let space: String }
        return try await call("library", "page.create", method: "POST", body: Body(id: id, title: title, space: space))
    }

    public func editPage(
        id: String,
        version: Int,
        title: String,
        space: String,
        agentAccess: Bool,
        pinned: Bool,
        deleted: Bool = false
    ) async throws -> Page {
        struct Body: Encodable {
            let version: Int
            let title: String
            let space: String
            let agent_access: Bool
            let pinned: Bool
            let deleted: Bool
        }
        return try await call(
            "library", "page.edit", query: ["id": id], method: "PATCH",
            body: Body(version: version, title: title, space: space, agent_access: agentAccess, pinned: pinned, deleted: deleted)
        )
    }

    public func pageHistory(id: String) async throws -> [Revision] {
        try await call("library", "page.history", query: ["id": id])
    }

    public struct PageSyncResult: Decodable, Sendable {
        public let document: String

        public init(document: String = "") {
            self.document = document
        }
    }

    /// Sends a Yjs update for a page. The update can be a delta or a full state;
    /// Stillroom and Yjs merge both. The returned document is the merged state.
    public func syncPage(id: String, updateBase64: String, operationID: String = UUID().uuidString.lowercased()) async throws -> String {
        struct Body: Encodable {
            let operation_id: String
            let update: String
        }
        let response: PageSyncResult = try await call(
            "library", "page.sync", query: ["id": id], method: "POST",
            body: Body(operation_id: operationID, update: updateBase64)
        )
        return response.document
    }

    public func bookmarks(pageID: String) async throws -> [BookmarkItem] {
        try await call("library", "bookmark.list", query: ["id": pageID])
    }

    public func captureBookmark(pageID: String, url: String, id: String = UUID().uuidString.lowercased()) async throws {
        struct Body: Encodable { let url: String }
        let _: EmptyResponse = try await call(
            "library", "bookmark.capture", query: ["page": pageID, "id": id], method: "PUT",
            body: Body(url: url)
        )
    }

    public func files(pageID: String) async throws -> [FileItem] {
        try await call("library", "file.list", query: ["id": pageID])
    }

    public func fileData(id: String) async throws -> Data {
        let (data, response) = try await request(
            path: "/api/call/library/file.download",
            method: "GET",
            query: ["id": id]
        )
        try check(response, data)
        return data
    }

    // MARK: - Updates

    public func updates() async throws -> [AppUpdate] {
        let response: UpdatesResponse = try await get("/api/updates")
        return response.apps
    }

    public func startUpdate(id: String) async throws {
        let (data, response) = try await request(path: "/api/updates/\(id)", method: "POST")
        try check(response, data)
    }

    // MARK: - Images

    /// Turns a message image reference into the core route that may serve it.
    /// Remote images are never loaded: their server would learn the message was read.
    public func imagePath(for reference: String) -> (path: String, query: [String: String])? {
        if reference.hasPrefix("/api/local-image?"), let question = reference.firstIndex(of: "?") {
            let query = Self.queryItems(String(reference[reference.index(after: question)...]))
            return ("/api/call/agents/workspace.local-image", query)
        }
        if reference.hasPrefix("/api/uploads/") {
            let file = String(reference.dropFirst("/api/uploads/".count))
            guard !file.isEmpty else { return nil }
            return ("/api/call/agents/upload.get", ["file": file])
        }
        return nil
    }

    public func imageData(for reference: String) async throws -> Data {
        guard let target = imagePath(for: reference) else { throw MoEError.unusable("That image isn't on this machine.") }
        let (data, response) = try await request(path: target.path, method: "GET", query: target.query)
        try check(response, data)
        return data
    }

    // MARK: - Request building

    public func call<Response: Decodable>(
        _ interface: String,
        _ route: String,
        query: [String: String] = [:],
        method: String = "GET",
        body: (any Encodable)? = nil
    ) async throws -> Response {
        let (data, response) = try await request(
            path: "/api/call/\(interface)/\(route)",
            method: method,
            query: query,
            body: body
        )
        try check(response, data)
        return try Self.decode(Response.self, from: data)
    }

    private func get<Response: Decodable>(_ path: String) async throws -> Response {
        let (data, response) = try await request(path: path, method: "GET")
        try check(response, data)
        return try Self.decode(Response.self, from: data)
    }

    private func buildRequest(
        path: String,
        method: String,
        query: [String: String] = [:],
        body: (any Encodable)? = nil,
        accept: String = "application/json"
    ) throws -> URLRequest {
        var components = URLComponents(url: server.baseURL, resolvingAgainstBaseURL: false)
        components?.path = path
        if !query.isEmpty {
            components?.queryItems = query
                .sorted { $0.key < $1.key }
                .map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components?.url else { throw MoEError.invalidAddress("That address can't be used.") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(requestOrigin, forHTTPHeaderField: "Origin")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let hostOverride {
            request.setValue(hostOverride, forHTTPHeaderField: "Host")
        }
        if let token, !token.isEmpty {
            request.setValue("moe_device=\(token)", forHTTPHeaderField: "Cookie")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do {
                request.httpBody = try JSONEncoder().encode(AnyEncodable(body))
            } catch {
                throw MoEError.unusable("Couldn't prepare that request.")
            }
        }
        return request
    }

    private func request(
        path: String,
        method: String,
        query: [String: String] = [:],
        body: (any Encodable)? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        let req = try buildRequest(path: path, method: method, query: query, body: body)
        return try await transport.send(req)
    }

    private func check(_ response: HTTPURLResponse, _ data: Data) throws {
        guard !(200...299).contains(response.statusCode) else { return }
        let message = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error ?? ""
        if response.statusCode == 401 { throw MoEError.notPaired }
        if response.statusCode == 403, message.localizedCaseInsensitiveContains("off") { throw MoEError.phoneOff }
        throw MoEError.http(response.statusCode, message)
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        if data.isEmpty, let empty = EmptyResponse() as? T { return empty }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw MoEError.unusable("MoE sent a reply this app didn't understand.")
        }
    }

    private static func queryItems(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in text.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let name = parts.first?.removingPercentEncoding else { continue }
            let value = parts.count > 1 ? (String(parts[1]).removingPercentEncoding ?? "") : ""
            result[name] = value
        }
        return result
    }

    private struct ErrorBody: Decodable { let error: String? }
}

private struct AnyEncodable: Encodable {
    private let value: any Encodable
    init(_ value: any Encodable) { self.value = value }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}
