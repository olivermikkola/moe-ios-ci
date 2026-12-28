import Foundation

/// A link or sentence handed over by the iOS share sheet. The app shows it on
/// the next foreground and saves it to a page the owner picks.
public struct PendingCapture: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let url: String?
    public let text: String?
    public let createdAt: Double

    public init(id: String = UUID().uuidString.lowercased(), url: String? = nil, text: String? = nil, createdAt: Double = Date().timeIntervalSince1970) {
        self.id = id
        self.url = url
        self.text = text
        self.createdAt = createdAt
    }

    public var display: String {
        if let url, !url.isEmpty { return url }
        return text ?? ""
    }
}

/// Files shared by the app, its widget and its share extension. No token is
/// ever written here; the token lives in Keychain.
public struct SharedStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public var snapshotURL: URL { directory.appendingPathComponent("snapshot.json") }
    public var capturesURL: URL { directory.appendingPathComponent("captures.json") }

    public func loadSnapshot() -> Snapshot? {
        guard let data = try? Data(contentsOf: snapshotURL) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    public func saveSnapshot(_ snapshot: Snapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        write(data, to: snapshotURL)
    }

    public func removeSnapshot() {
        try? FileManager.default.removeItem(at: snapshotURL)
        try? FileManager.default.removeItem(at: snapshotURL.appendingPathExtension("tmp"))
    }

    public func loadCaptures() -> [PendingCapture] {
        guard let data = try? Data(contentsOf: capturesURL) else { return [] }
        return (try? JSONDecoder().decode([PendingCapture].self, from: data)) ?? []
    }

    public func addCapture(_ capture: PendingCapture) {
        var items = loadCaptures()
        items.append(capture)
        saveCaptures(items)
    }

    public func removeCaptures(ids: Set<String>) {
        saveCaptures(loadCaptures().filter { !ids.contains($0.id) })
    }

    private func saveCaptures(_ items: [PendingCapture]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        write(data, to: capturesURL)
    }

    private func write(_ data: Data, to url: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let temporary = url.appendingPathExtension("tmp")
            try data.write(to: temporary, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } catch {
            try? data.write(to: url, options: .atomic)
        }
    }
}
