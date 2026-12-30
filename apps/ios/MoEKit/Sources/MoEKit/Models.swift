import Foundation

/// The JSON MoE Deck and Stillroom send is written by other programs, so these
/// types accept the shapes the web interface already accepts: numbers that may
/// arrive as strings, missing labels, and unknown fields.
public struct HarnessModel: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let defaultEffort: String?

    public init(id: String, label: String, defaultEffort: String? = nil) {
        self.id = id
        self.label = label
        self.defaultEffort = defaultEffort
    }

    enum CodingKeys: String, CodingKey {
        case id, label
        case defaultEffort = "default_effort"
    }
}

public struct HarnessInfo: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let shortName: String
    public let models: [HarnessModel]
    public let efforts: [String]

    public init(id: String, name: String, shortName: String = "", models: [HarnessModel] = [], efforts: [String] = []) {
        self.id = id
        self.name = name
        self.shortName = shortName
        self.models = models
        self.efforts = efforts
    }

    public var displayName: String { shortName.isEmpty ? name : shortName }

    enum CodingKeys: String, CodingKey {
        case id, name, models, efforts
        case shortName = "short_name"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? id
        shortName = try values.decodeIfPresent(String.self, forKey: .shortName) ?? ""
        models = try values.decodeIfPresent([HarnessModel].self, forKey: .models) ?? []
        efforts = try values.decodeIfPresent([String].self, forKey: .efforts) ?? []
    }
}

public struct ToolStep: Codable, Hashable, Identifiable, Sendable {
    public let name: String
    public let summary: String

    public var id: String { "\(name)|\(summary)" }

    public init(name: String, summary: String) {
        self.name = name
        self.summary = summary
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        summary = try values.decodeIfPresent(String.self, forKey: .summary) ?? ""
    }
}

public struct ChatMessage: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let role: String
    public let harness: String
    public let model: String?
    public let text: String
    public let tools: [ToolStep]
    public let images: [String]

    public init(id: String, role: String, harness: String, model: String? = nil, text: String, tools: [ToolStep] = [], images: [String] = []) {
        self.id = id
        self.role = role
        self.harness = harness
        self.model = model
        self.text = text
        self.tools = tools
        self.images = images
    }

    public var isFromUser: Bool { role == "user" }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        role = try values.decodeIfPresent(String.self, forKey: .role) ?? "assistant"
        harness = try values.decodeIfPresent(String.self, forKey: .harness) ?? ""
        model = try values.decodeIfPresent(String.self, forKey: .model)
        text = try values.decodeIfPresent(String.self, forKey: .text) ?? ""
        tools = try values.decodeIfPresent([ToolStep].self, forKey: .tools) ?? []
        images = try values.decodeIfPresent([String].self, forKey: .images) ?? []
    }
}

public struct ApprovalItem: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let conversationID: String
    public let toolName: String
    public let target: String

    public init(id: String, conversationID: String, toolName: String, target: String) {
        self.id = id
        self.conversationID = conversationID
        self.toolName = toolName
        self.target = target
    }

    enum CodingKeys: String, CodingKey {
        case id, target
        case conversationID = "conversation_id"
        case toolName = "tool_name"
    }
}

public struct ChatThread: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let workdir: String?
    public let harness: String
    public let model: String
    public let modelLabel: String
    public let effort: String?
    public let status: String
    public let lastPreview: String
    public let updatedAt: Double?
    public let pendingApproval: ApprovalItem?
    public let prLinks: [String]

    public init(
        id: String,
        title: String,
        workdir: String? = nil,
        harness: String,
        model: String = "",
        modelLabel: String = "",
        effort: String? = nil,
        status: String = "idle",
        lastPreview: String = "",
        updatedAt: Double? = nil,
        pendingApproval: ApprovalItem? = nil,
        prLinks: [String] = []
    ) {
        self.id = id
        self.title = title
        self.workdir = workdir
        self.harness = harness
        self.model = model
        self.modelLabel = modelLabel
        self.effort = effort
        self.status = status
        self.lastPreview = lastPreview
        self.updatedAt = updatedAt
        self.pendingApproval = pendingApproval
        self.prLinks = prLinks
    }

    public var isBusy: Bool { status == "busy" }

    /// Harnesses report seconds or milliseconds.
    public var updatedDate: Date? {
        guard let updatedAt, updatedAt > 0 else { return nil }
        return Date(timeIntervalSince1970: updatedAt > 100_000_000_000 ? updatedAt / 1000 : updatedAt)
    }

    enum CodingKeys: String, CodingKey {
        case id, title, workdir, harness, model, effort, status
        case modelLabel = "model_label"
        case lastPreview = "last_preview"
        case updatedAt = "updated_at"
        case pendingApproval = "pending_approval"
        case prLinks = "pr_links"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? "Untitled"
        workdir = try values.decodeIfPresent(String.self, forKey: .workdir)
        harness = try values.decodeIfPresent(String.self, forKey: .harness) ?? "claude"
        model = try values.decodeIfPresent(String.self, forKey: .model) ?? ""
        modelLabel = try values.decodeIfPresent(String.self, forKey: .modelLabel) ?? ""
        effort = try values.decodeIfPresent(String.self, forKey: .effort)
        status = try values.decodeIfPresent(String.self, forKey: .status) ?? "idle"
        lastPreview = try values.decodeIfPresent(String.self, forKey: .lastPreview) ?? ""
        pendingApproval = try values.decodeIfPresent(ApprovalItem.self, forKey: .pendingApproval)
        prLinks = (try? values.decodeIfPresent([String].self, forKey: .prLinks)) ?? []
        updatedAt = ChatThread.flexibleDouble(values, key: .updatedAt)
    }

    private static func flexibleDouble(_ values: KeyedDecodingContainer<CodingKeys>, key: CodingKeys) -> Double? {
        if let number = try? values.decodeIfPresent(Double.self, forKey: key) { return number }
        if let text = try? values.decodeIfPresent(String.self, forKey: key) { return Double(text) }
        return nil
    }
}

public struct ThreadDetail: Codable, Hashable, Sendable {
    public let summary: ChatThread
    public let messages: [ChatMessage]

    public init(summary: ChatThread, messages: [ChatMessage]) {
        self.summary = summary
        self.messages = messages
    }
}

public struct Bootstrap: Codable, Sendable {
    public let conversations: [ChatThread]
    public let harnesses: [HarnessInfo]
    public let pendingApprovals: [ApprovalItem]
    public let home: String?

    public init(conversations: [ChatThread] = [], harnesses: [HarnessInfo] = [], pendingApprovals: [ApprovalItem] = [], home: String? = nil) {
        self.conversations = conversations
        self.harnesses = harnesses
        self.pendingApprovals = pendingApprovals
        self.home = home
    }

    enum CodingKeys: String, CodingKey {
        case conversations, harnesses, home
        case pendingApprovals = "pending_approvals"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        conversations = try values.decodeIfPresent([ChatThread].self, forKey: .conversations) ?? []
        harnesses = try values.decodeIfPresent([HarnessInfo].self, forKey: .harnesses) ?? []
        pendingApprovals = try values.decodeIfPresent([ApprovalItem].self, forKey: .pendingApprovals) ?? []
        home = try values.decodeIfPresent(String.self, forKey: .home)
    }
}

public struct Page: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let space: String
    public let agentAccess: Bool
    public let pinned: Bool
    public let metadataVersion: Int
    public let documentVersion: Int
    public let plainText: String
    public let deletedAt: String?
    public let linkIDs: [String]

    public init(
        id: String,
        title: String,
        space: String = "Inbox",
        agentAccess: Bool = true,
        pinned: Bool = false,
        metadataVersion: Int = 0,
        documentVersion: Int = 0,
        plainText: String = "",
        deletedAt: String? = nil,
        linkIDs: [String] = []
    ) {
        self.id = id
        self.title = title
        self.space = space
        self.agentAccess = agentAccess
        self.pinned = pinned
        self.metadataVersion = metadataVersion
        self.documentVersion = documentVersion
        self.plainText = plainText
        self.deletedAt = deletedAt
        self.linkIDs = linkIDs
    }

    public var isDeleted: Bool { deletedAt != nil }

    enum CodingKeys: String, CodingKey {
        case id, title, space, pinned
        case agentAccess = "agent_access"
        case metadataVersion = "metadata_version"
        case documentVersion = "document_version"
        case plainText = "plain_text"
        case deletedAt = "deleted_at"
        case linkIDs = "link_ids"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? "Untitled"
        space = try values.decodeIfPresent(String.self, forKey: .space) ?? "Inbox"
        agentAccess = try values.decodeIfPresent(Bool.self, forKey: .agentAccess) ?? true
        pinned = try values.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        metadataVersion = try values.decodeIfPresent(Int.self, forKey: .metadataVersion) ?? 0
        documentVersion = try values.decodeIfPresent(Int.self, forKey: .documentVersion) ?? 0
        plainText = try values.decodeIfPresent(String.self, forKey: .plainText) ?? ""
        deletedAt = try values.decodeIfPresent(String.self, forKey: .deletedAt)
        linkIDs = try values.decodeIfPresent([String].self, forKey: .linkIDs) ?? []
    }
}

public struct PageDetail: Codable, Sendable {
    public let page: Page
    public let document: String

    public init(page: Page, document: String = "") {
        self.page = page
        self.document = document
    }
}

public struct Revision: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let version: Int
    public let text: String
    public let createdAt: String?

    public init(id: String, version: Int, text: String, createdAt: String? = nil) {
        self.id = id
        self.version = version
        self.text = text
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, version, text
        case createdAt = "created_at"
    }
}

public struct BookmarkItem: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let pageID: String
    public let url: String
    public let status: String
    public let errorCode: String?

    public init(id: String, pageID: String, url: String, status: String = "queued", errorCode: String? = nil) {
        self.id = id
        self.pageID = pageID
        self.url = url
        self.status = status
        self.errorCode = errorCode
    }

    enum CodingKeys: String, CodingKey {
        case id, url, status
        case pageID = "page_id"
        case errorCode = "error_code"
    }
}

public struct FileItem: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let pageID: String
    public let name: String
    public let mediaType: String
    public let size: Int
    public let processingStatus: String?

    public init(id: String, pageID: String, name: String, mediaType: String = "", size: Int = 0, processingStatus: String? = nil) {
        self.id = id
        self.pageID = pageID
        self.name = name
        self.mediaType = mediaType
        self.size = size
        self.processingStatus = processingStatus
    }

    enum CodingKeys: String, CodingKey {
        case id, name, size
        case pageID = "page_id"
        case mediaType = "media_type"
        case processingStatus = "processing_status"
    }
}

/// A folder git has checked out for a project: the project itself, or a
/// separate copy where another agent works on its own branch.
public struct Worktree: Codable, Hashable, Sendable {
    public let path: String
    public let branch: String
    public let isMain: Bool

    public init(path: String, branch: String, isMain: Bool = false) {
        self.path = path
        self.branch = branch
        self.isMain = isMain
    }

    enum CodingKeys: String, CodingKey {
        case path, branch
        case isMain = "is_main"
    }
}

/// Whether a new chat works in the project's folder or in its own copy of it.
public enum ProjectCopy: String, Codable, Sendable {
    /// Its own copy only when another agent is working in the folder.
    case auto
    case own
    case shared
}

public struct Project: Codable, Hashable, Identifiable, Sendable {
    public let workdir: String
    public let name: String
    public let branch: String?
    public let worktrees: [Worktree]

    public var id: String { workdir }

    public init(workdir: String, name: String, branch: String? = nil, worktrees: [Worktree] = []) {
        self.workdir = workdir
        self.name = name
        self.branch = branch
        self.worktrees = worktrees
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        workdir = try values.decode(String.self, forKey: .workdir)
        name = try values.decode(String.self, forKey: .name)
        branch = try values.decodeIfPresent(String.self, forKey: .branch)
        worktrees = (try? values.decodeIfPresent([Worktree].self, forKey: .worktrees)) ?? []
    }
}

public struct ProjectsResponse: Codable, Sendable {
    public let projects: [Project]

    public init(projects: [Project] = []) {
        self.projects = projects
    }
}

public struct ModifiedFile: Codable, Hashable, Identifiable, Sendable {
    public let path: String
    public let status: String

    public var id: String { "\(status)|\(path)" }

    public init(path: String, status: String) {
        self.path = path
        self.status = status
    }
}

public struct WorkspaceInfo: Codable, Sendable {
    public let workdir: String
    public let name: String
    public let isGit: Bool
    public let branch: String?
    public let modifiedFiles: [ModifiedFile]

    public init(workdir: String, name: String, isGit: Bool, branch: String? = nil, modifiedFiles: [ModifiedFile] = []) {
        self.workdir = workdir
        self.name = name
        self.isGit = isGit
        self.branch = branch
        self.modifiedFiles = modifiedFiles
    }

    enum CodingKeys: String, CodingKey {
        case workdir, name, branch
        case isGit = "is_git"
        case modifiedFiles = "modified_files"
    }
}

public struct DiffResponse: Codable, Sendable {
    public let diff: String

    public init(diff: String = "") {
        self.diff = diff
    }
}

public struct UpdateStatus: Codable, Hashable, Sendable {
    public let state: String
    public let message: String
    public let from: String
    public let to: String
    public let at: Double

    public init(state: String, message: String, from: String = "", to: String = "", at: Double = 0) {
        self.state = state
        self.message = message
        self.from = from
        self.to = to
        self.at = at
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        state = try values.decodeIfPresent(String.self, forKey: .state) ?? "done"
        message = try values.decodeIfPresent(String.self, forKey: .message) ?? ""
        from = try values.decodeIfPresent(String.self, forKey: .from) ?? ""
        to = try values.decodeIfPresent(String.self, forKey: .to) ?? ""
        if let number = try values.decodeIfPresent(Double.self, forKey: .at) {
            at = number
        } else if let text = try values.decodeIfPresent(String.self, forKey: .at) {
            at = Double(text) ?? 0
        } else {
            at = 0
        }
    }
}

public struct AppUpdate: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let installed: String?
    public let latest: String?
    public let status: UpdateStatus?

    public init(id: String, name: String, installed: String? = nil, latest: String? = nil, status: UpdateStatus? = nil) {
        self.id = id
        self.name = name
        self.installed = installed
        self.latest = latest
        self.status = status
    }

    public var isBehind: Bool {
        guard let latest, let installed else { return false }
        return latest != installed
    }
}

public struct UpdatesResponse: Codable, Sendable {
    public let apps: [AppUpdate]

    public init(apps: [AppUpdate] = []) {
        self.apps = apps
    }
}

public struct DeviceApp: Codable, Hashable, Identifiable, Sendable {
    public let name: String
    public let url: String

    public var id: String { url }

    public init(name: String, url: String) {
        self.name = name
        self.url = url
    }
}

public struct DeviceMe: Codable, Sendable {
    public let surface: String
    public let paired: Bool
    public let name: String?
    public let off: Bool
    public let apps: [DeviceApp]

    public init(surface: String, paired: Bool, name: String? = nil, off: Bool = false, apps: [DeviceApp] = []) {
        self.surface = surface
        self.paired = paired
        self.name = name
        self.off = off
        self.apps = apps
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        surface = try values.decodeIfPresent(String.self, forKey: .surface) ?? "phone"
        paired = try values.decodeIfPresent(Bool.self, forKey: .paired) ?? false
        name = try values.decodeIfPresent(String.self, forKey: .name)
        off = try values.decodeIfPresent(Bool.self, forKey: .off) ?? false
        apps = try values.decodeIfPresent([DeviceApp].self, forKey: .apps) ?? []
    }
}

public struct UploadResponse: Codable, Sendable {
    public let url: String

    public init(url: String = "") {
        self.url = url
    }
}

public struct EmptyResponse: Codable, Sendable {
    public init() {}
    public init(from decoder: Decoder) throws {}
    public func encode(to encoder: Encoder) throws {}
}

/// What the app keeps between launches so a cold start shows the last state
/// instead of an empty screen. It never holds a token; that stays in Keychain.
public struct Snapshot: Codable, Sendable {
    public let threads: [ChatThread]
    public let harnesses: [HarnessInfo]
    public let approvals: [ApprovalItem]
    public let pages: [Page]
    public let savedAt: Double

    public init(threads: [ChatThread], harnesses: [HarnessInfo], approvals: [ApprovalItem], pages: [Page], savedAt: Double = Date().timeIntervalSince1970) {
        self.threads = threads
        self.harnesses = harnesses
        self.approvals = approvals
        self.pages = pages
        self.savedAt = savedAt
    }

    public var waitingCount: Int {
        Set(approvals.map(\.conversationID)).union(threads.filter { $0.pendingApproval != nil }.map(\.id)).count
    }

    public var workingCount: Int {
        threads.filter { $0.isBusy }.count
    }
}
