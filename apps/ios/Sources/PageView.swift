import MoEKit
import SwiftUI
import UIKit

struct PageView: View {
    @EnvironmentObject private var model: AppModel
    let pageID: String
    @Binding var path: [String]

    private enum Field: Hashable {
        case title, space
    }

    @State private var page: Page?
    @State private var title = ""
    @State private var space = "Inbox"
    @State private var agentAccess = true
    @State private var pinned = false
    @State private var bookmarks: [BookmarkItem] = []
    @State private var files: [FileItem] = []
    @State private var history: [Revision] = []
    @State private var bookmarkURL = ""
    @State private var showAddBookmark = false
    @State private var status: String?
    @State private var saving = false
    @State private var loading = true
    @State private var didSeed = false
    @State private var document = ""
    @State private var editorPage: Page?
    @State private var downloadingFileID: String?
    @State private var shareFileURL: URL?
    @State private var fileError: String?
    @FocusState private var editingField: Field?

    var body: some View {
        List {
            if loading {
                HStack { Spacer(); ProgressView(); Spacer() }
                    .listRowBackground(Color.clear)
            } else if let page {
                documentSection(page)
                linksSection(page)
                bookmarksSection(page)
                if !files.isEmpty { filesSection }
                detailsSection(page)
            } else {
                Text("That page isn't in the library any more.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.quiet)
                    .listRowBackground(Theme.raised)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.canvas)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await load() }
        .navigationTitle(page?.title ?? "Page")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            if editingField != nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        editingField = nil
                        Task { await saveIfChanged() }
                    }
                    .accessibilityIdentifier("page-done")
                }
            } else if let page {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editorPage = page
                    } label: {
                        Image(systemName: "pencil")
                    }
                    .accessibilityLabel("Edit text")
                    .accessibilityIdentifier("quick-edit")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ShareLink(item: page.plainText.isEmpty ? page.title : "\(page.title)\n\n\(page.plainText)") {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            pinned.toggle()
                        } label: {
                            Label(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin")
                        }
                        if let url = stillroomURL {
                            Link(destination: url) {
                                Label("Open Stillroom", systemImage: "arrow.up.forward.app")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("Page actions")
                    .accessibilityIdentifier("page-actions")
                }
            }
        }
        .onChange(of: editingField) { previous, current in
            if previous != nil, current == nil {
                Task { await saveIfChanged() }
            }
        }
        .onChange(of: agentAccess) { _, _ in
            if didSeed { Task { await saveIfChanged() } }
        }
        .onChange(of: pinned) { _, _ in
            if didSeed { Task { await saveIfChanged() } }
        }
        .task(id: pageID) { await load() }
        .alert("Save a link", isPresented: $showAddBookmark) {
            TextField("https://example.com", text: $bookmarkURL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("bookmark-url")
            Button("Cancel", role: .cancel) { bookmarkURL = "" }
            Button("Save") {
                guard let page else { return }
                let target = bookmarkURL
                bookmarkURL = ""
                Task {
                    await model.addBookmark(page: page, url: target)
                    bookmarks = await model.bookmarks(pageID: page.id)
                }
            }
            .accessibilityIdentifier("bookmark-save")
        }
        .sheet(item: $editorPage) { target in
            PlainPageEditor(page: target, document: document) { updated in
                self.page = updated
                self.title = updated.title
                status = "Saved"
                Task { await load() }
            }
            .environmentObject(model)
            .presentationDetents([.large])
        }
        .sheet(isPresented: Binding(get: { shareFileURL != nil }, set: { if !$0 { shareFileURL = nil } })) {
            if let url = shareFileURL {
                ActivitySheet(items: [url])
            }
        }
    }

    private func documentSection(_ page: Page) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Title", text: $title, axis: .vertical)
                    .font(.title.bold())
                    .textFieldStyle(.plain)
                    .focused($editingField, equals: .title)
                    .onSubmit { Task { await saveIfChanged() } }
                    .accessibilityIdentifier("page-title-input")
                HStack(spacing: 8) {
                    Text(page.space)
                    if pinned {
                        Image(systemName: "pin.fill").font(.caption2).accessibilityLabel("Pinned")
                    }
                    if !agentAccess {
                        Label("Hidden from agents", systemImage: "eye.slash")
                    }
                    Spacer()
                    if let status {
                        Text(status)
                            .foregroundStyle(status == "Not saved" ? Theme.danger : Theme.quiet)
                            .accessibilityIdentifier("page-status")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Theme.quiet)
                if let error = model.lastError {
                    ErrorBanner(message: error)
                }
                if page.plainText.isEmpty {
                    Button("Start writing") { editorPage = page }
                        .buttonStyle(MoeButtonStyle(kind: .outline))
                        .padding(.top, 12)
                } else {
                    MarkdownText(text: page.plainText)
                        .padding(.top, 10)
                }
            }
            // The page sits on the canvas like paper. Only what surrounds it is in cards.
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 12, trailing: 4))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder
    private func linksSection(_ page: Page) -> some View {
        let linked = page.linkIDs.compactMap { id in model.pages.first(where: { $0.id == id }) }
        if !linked.isEmpty {
            Section("Linked pages") {
                ForEach(linked) { linkedPage in
                    NavigationLink(value: linkedPage.id) {
                        Label(linkedPage.title, systemImage: "doc.text")
                    }
                    .listRowBackground(Theme.raised)
                }
            }
        }
    }

    private func bookmarksSection(_ page: Page) -> some View {
        Section("Saved links") {
            ForEach(bookmarks) { bookmark in
                if let url = URL(string: bookmark.url),
                   let scheme = url.scheme?.lowercased(),
                   scheme == "http" || scheme == "https" {
                    Link(destination: url) {
                        HStack {
                            Label(url.host ?? bookmark.url, systemImage: "link")
                                .font(.subheadline)
                                .lineLimit(1)
                            Spacer()
                            bookmarkState(bookmark)
                        }
                    }
                    .listRowBackground(Theme.raised)
                } else {
                    HStack {
                        Label(bookmark.url, systemImage: "link").font(.subheadline).lineLimit(1)
                        Spacer()
                        bookmarkState(bookmark)
                    }
                    .listRowBackground(Theme.raised)
                }
            }
            Button {
                bookmarkURL = ""
                showAddBookmark = true
            } label: {
                Label("Save a link", systemImage: "plus")
            }
            .listRowBackground(Theme.raised)
            .accessibilityIdentifier("bookmark-add")
        }
    }

    /// Only a link that isn't saved yet has anything to say.
    @ViewBuilder
    private func bookmarkState(_ bookmark: BookmarkItem) -> some View {
        if bookmark.errorCode != nil || bookmark.status == "failed" {
            Text("Couldn't save").font(.caption).foregroundStyle(Theme.danger)
        } else if ["queued", "pending", "processing"].contains(bookmark.status) {
            Text("Saving…").font(.caption).foregroundStyle(Theme.quiet)
        }
    }

    private var filesSection: some View {
        Section("Files") {
            if let fileError {
                Text(fileError).font(.footnote).foregroundStyle(Theme.danger).listRowBackground(Theme.raised)
            }
            ForEach(files) { file in
                Button {
                    Task { await openFile(file) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "doc").foregroundStyle(Theme.quiet)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.name).font(.subheadline).foregroundStyle(Theme.text)
                            Text(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                                .font(.caption)
                                .foregroundStyle(Theme.quiet)
                        }
                        Spacer()
                        if downloadingFileID == file.id {
                            ProgressView()
                        } else {
                            Image(systemName: "square.and.arrow.down").font(.caption).foregroundStyle(Theme.quiet)
                        }
                    }
                }
                .disabled(downloadingFileID != nil)
                .listRowBackground(Theme.raised)
            }
        }
    }

    private func detailsSection(_ page: Page) -> some View {
        Section {
            LabeledContent("Space") {
                TextField("Inbox", text: $space)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.words)
                    .focused($editingField, equals: .space)
                    .onSubmit { Task { await saveIfChanged() } }
                    .accessibilityIdentifier("page-space-input")
            }
            .listRowBackground(Theme.raised)
            Toggle("Agents can read this", isOn: $agentAccess)
                .listRowBackground(Theme.raised)
                .accessibilityIdentifier("page-agent-access")
            Toggle("Pinned", isOn: $pinned)
                .listRowBackground(Theme.raised)
                .accessibilityIdentifier("page-pinned")
            if !history.isEmpty {
                NavigationLink {
                    PageHistoryView(title: page.title, revisions: history)
                } label: {
                    LabeledContent("Earlier versions", value: "\(history.count)")
                }
                .listRowBackground(Theme.raised)
                .accessibilityIdentifier("page-revisions")
            }
        } header: {
            Text("Details")
        }
    }

    private var stillroomURL: URL? {
        guard let value = model.me?.apps.first(where: { $0.name.localizedCaseInsensitiveContains("stillroom") })?.url else { return nil }
        return URL(string: value)
    }

    private func load() async {
        let firstLoad = page == nil
        if firstLoad { loading = true }
        defer { if firstLoad { loading = false } }
        if let detail = await model.loadPage(id: pageID) {
            didSeed = false
            page = detail.page
            document = detail.document
            title = detail.page.title
            space = detail.page.space
            agentAccess = detail.page.agentAccess
            pinned = detail.page.pinned
            didSeed = true
            bookmarks = await model.bookmarks(pageID: pageID)
            files = await model.files(pageID: pageID)
            history = await model.pageHistory(id: pageID)
        }
    }

    private func saveIfChanged() async {
        guard let current = page, !saving else { return }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = trimmedTitle.isEmpty ? current.title : trimmedTitle
        let finalSpace = space.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Inbox" : space.trimmingCharacters(in: .whitespacesAndNewlines)
        guard finalTitle != current.title || finalSpace != current.space || agentAccess != current.agentAccess || pinned != current.pinned else { return }
        saving = true
        status = "Saving…"
        defer { saving = false }
        if let updated = await model.savePage(current, title: finalTitle, space: finalSpace, agentAccess: agentAccess, pinned: pinned) {
            didSeed = false
            page = updated
            title = updated.title
            space = updated.space
            agentAccess = updated.agentAccess
            pinned = updated.pinned
            didSeed = true
            status = "Saved"
        } else {
            status = "Not saved"
        }
    }

    private func openFile(_ file: FileItem) async {
        fileError = nil
        downloadingFileID = file.id
        defer { downloadingFileID = nil }
        guard let data = await model.fileData(id: file.id) else {
            fileError = model.lastError ?? "Couldn't download \(file.name)."
            return
        }
        let rawName = URL(fileURLWithPath: file.name).lastPathComponent
        let safeName = (rawName.isEmpty || rawName == "." || rawName == "..") ? "file" : rawName
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("moe-files/\(file.id)", isDirectory: true)
        let url = dir.appendingPathComponent(safeName)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            shareFileURL = url
        } catch {
            fileError = "Couldn't open \(file.name)."
        }
    }
}

private struct PageHistoryView: View {
    let title: String
    let revisions: [Revision]

    var body: some View {
        List(revisions) { revision in
            Section {
                Text(revision.text.isEmpty ? "Empty revision" : revision.text)
                    .font(.body)
                    .textSelection(.enabled)
                    .foregroundStyle(revision.text.isEmpty ? Theme.quiet : Theme.text)
                    .listRowBackground(Theme.raised)
            } header: {
                HStack {
                    Text("Version \(revision.version)")
                    Spacer()
                    if let createdAt = revision.createdAt { Text(Self.day(createdAt)) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.canvas)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Stillroom sends an ISO time. Anything else is shown as it came.
    private static func day(_ value: String) -> String {
        let exact = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        guard let date = (try? exact.parse(value)) ?? (try? Date.ISO8601FormatStyle().parse(value)) else { return value }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
