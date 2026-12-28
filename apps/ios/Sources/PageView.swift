import MoEKit
import SwiftUI

struct PageView: View {
    @EnvironmentObject private var model: AppModel
    let pageID: String
    @Binding var path: [String]

    @State private var page: Page?
    @State private var title = ""
    @State private var space = "Inbox"
    @State private var agentAccess = true
    @State private var pinned = false
    @State private var bookmarks: [BookmarkItem] = []
    @State private var files: [FileItem] = []
    @State private var history: [Revision] = []
    @State private var bookmarkURL = ""
    @State private var status: String?
    @State private var saving = false
    @State private var loading = true
    @State private var document = ""
    @State private var editorPage: Page?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if loading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                } else if let page {
                    metadata(page)
                    bodyCard(page)
                    linksCard(page)
                    bookmarksCard(page)
                    filesCard
                    historyCard
                } else {
                    EmptyLine(text: "That page isn't in the library any more.")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .background(Theme.canvas)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(page?.title ?? "Page")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let page {
                    ShareLink(item: page.plainText.isEmpty ? page.title : "\(page.title)\n\n\(page.plainText)") {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share page")
                }
            }
        }
        .task(id: pageID) { await load() }
        .sheet(item: $editorPage) { page in
            PlainPageEditor(page: page, document: document) { updated in
                self.page = updated
                self.title = updated.title
                status = "Saved"
                Task { await load() }
            }
            .environmentObject(model)
            .presentationDetents([.large])
        }
    }

    private func metadata(_ page: Page) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Title", text: $title, axis: .vertical)
                .font(.system(size: 26, weight: .bold))
                .textFieldStyle(.plain)
                .accessibilityIdentifier("page-title-input")
            TextField("Space", text: $space)
                .textInputAutocapitalization(.words)
                .moeField()
                .accessibilityIdentifier("page-space-input")
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Agent readable", isOn: $agentAccess)
                    .accessibilityIdentifier("page-agent-access")
                Toggle("Pinned", isOn: $pinned)
                    .accessibilityIdentifier("page-pinned")
            }
            .font(.footnote)
            HStack {
                Button {
                    Task { await save(page) }
                } label: {
                    Text(saving ? "Saving…" : "Save")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(Theme.accent, in: Capsule())
                        .foregroundStyle(Theme.accentInk)
                }
                .disabled(saving)
                .accessibilityIdentifier("page-save")
                if let status {
                    Text(status).font(.caption).foregroundStyle(Theme.quiet)
                        .accessibilityIdentifier("page-status")
                }
                Spacer()
            }
            if let error = model.lastError {
                ErrorBanner(message: error)
            }
        }
        .moeCard()
    }

    private func bodyCard(_ page: Page) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Page")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.quiet)
                Spacer()
                Text("v\(page.documentVersion)")
                    .font(.caption)
                    .foregroundStyle(Theme.quiet)
            }
            if page.plainText.isEmpty {
                Text("This page is empty. The rich editor is in Stillroom; MoE shows the same page here.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.quiet)
            } else {
                Text(page.plainText)
                    .font(.body)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 16) {
                Button {
                    editorPage = page
                } label: {
                    Label("Quick edit", systemImage: "pencil")
                        .font(.subheadline)
                }
                .accessibilityIdentifier("quick-edit")
                if let url = stillroomURL {
                    Link(destination: url) {
                        Label("Stillroom editor", systemImage: "arrow.up.forward.app")
                            .font(.subheadline)
                    }
                    .accessibilityIdentifier("open-stillroom")
                }
            }
        }
        .moeCard()
    }

    private func linksCard(_ page: Page) -> some View {
        let linked = page.linkIDs.compactMap { id in model.pages.first(where: { $0.id == id }) }
        return Group {
            if !linked.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Linked pages")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.quiet)
                    FlowButtons(items: linked) { linkedPage in
                        path.append(linkedPage.id)
                    }
                }
                .moeCard()
            }
        }
    }

    private func bookmarksCard(_ page: Page) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Saved links")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.quiet)
            if bookmarks.isEmpty {
                Text("No links saved to this page.").font(.footnote).foregroundStyle(Theme.quiet)
            } else {
                ForEach(bookmarks) { bookmark in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "link").font(.caption).foregroundStyle(Theme.quiet)
                        Text(bookmark.url).font(.footnote).lineLimit(1)
                        Spacer()
                        Text(bookmark.status).font(.caption2).foregroundStyle(Theme.quiet)
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("https://example.com", text: $bookmarkURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .moeField()
                    .accessibilityIdentifier("bookmark-url")
                Button("Save link") {
                    Task {
                        await model.addBookmark(page: page, url: bookmarkURL)
                        bookmarkURL = ""
                        bookmarks = await model.bookmarks(pageID: page.id)
                    }
                }
                .font(.subheadline)
                .disabled(bookmarkURL.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("bookmark-save")
            }
        }
        .moeCard()
    }

    private var filesCard: some View {
        Group {
            if !files.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Files")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.quiet)
                    ForEach(files) { file in
                        HStack {
                            Image(systemName: "doc").foregroundStyle(Theme.quiet)
                            Text(file.name).font(.footnote)
                            Spacer()
                            Text(file.processingStatus ?? "saved")
                                .font(.caption2)
                                .foregroundStyle(Theme.quiet)
                        }
                    }
                }
                .moeCard()
            }
        }
    }

    private var historyCard: some View {
        Group {
            if !history.isEmpty {
                DisclosureGroup("History (\(history.count) revisions)") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(history) { revision in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("v\(revision.version)")
                                    .font(.caption.weight(.semibold))
                                Text(revision.text)
                                    .font(.footnote)
                                    .foregroundStyle(Theme.quiet)
                                    .lineLimit(3)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
                .font(.subheadline)
                .moeCard()
                .accessibilityIdentifier("page-revisions")
            }
        }
    }

    private var stillroomURL: URL? {
        guard let value = model.me?.apps.first(where: { $0.name.localizedCaseInsensitiveContains("stillroom") })?.url else { return nil }
        return URL(string: value)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        if let detail = await model.loadPage(id: pageID) {
            page = detail.page
            document = detail.document
            title = detail.page.title
            space = detail.page.space
            agentAccess = detail.page.agentAccess
            pinned = detail.page.pinned
            bookmarks = await model.bookmarks(pageID: pageID)
            files = await model.files(pageID: pageID)
            history = await model.pageHistory(id: pageID)
        }
    }

    private func save(_ page: Page) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        if let updated = await model.savePage(page, title: title, space: space, agentAccess: agentAccess, pinned: pinned) {
            self.page = updated
            status = "Saved"
            Haptics.success()
        } else {
            status = "Not saved"
        }
    }
}

private struct FlowButtons: View {
    let items: [Page]
    let action: (Page) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items) { item in
                Button {
                    action(item)
                } label: {
                    HStack {
                        Image(systemName: "doc.text")
                        Text(item.title)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.bubble, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }
}
