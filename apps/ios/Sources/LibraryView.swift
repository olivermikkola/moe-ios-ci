import MoEKit
import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var model: AppModel
    @Binding var path: [String]
    @State private var query = ""
    @State private var showNewPage = false
    @State private var newTitle = ""

    private var shown: [Page] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pages = model.pages.filter { !$0.isDeleted }
        guard !needle.isEmpty else { return pages }
        return pages.filter {
            $0.title.lowercased().contains(needle)
                || $0.space.lowercased().contains(needle)
                || $0.plainText.lowercased().contains(needle)
        }
    }

    private var pinned: [Page] { shown.filter(\.pinned) }

    /// The rest by space, in the order Stillroom lists their pages.
    private var spaces: [(name: String, pages: [Page])] {
        var names: [String] = []
        let groups = Dictionary(grouping: shown.filter { !$0.pinned }) { $0.space.isEmpty ? "Inbox" : $0.space }
        for page in shown where !page.pinned {
            let name = page.space.isEmpty ? "Inbox" : page.space
            if !names.contains(name) { names.append(name) }
        }
        return names.map { ($0, groups[$0] ?? []) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let error = model.lastError {
                    ErrorBanner(message: error)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                if !pinned.isEmpty { section("Pinned", pages: pinned, showsSpace: true) }
                ForEach(spaces, id: \.name) { space in section(space.name, pages: space.pages) }
            }
            .listStyle(.plain)
            .listSectionSpacing(.compact)
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
            .overlay {
                if !query.isEmpty, shown.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else if shown.isEmpty, model.isRefreshing {
                    ProgressView()
                } else if shown.isEmpty {
                    ContentUnavailableView {
                        Label("No pages yet", systemImage: "books.vertical")
                    } description: {
                        Text("Pages from Stillroom show up here, and your agents can read the ones you allow.")
                    } actions: {
                        Button("New page") {
                            newTitle = ""
                            showNewPage = true
                        }
                        .buttonStyle(MoeButtonStyle())
                    }
                }
            }
            .searchable(text: $query, prompt: "Search the library")
            .refreshable { await model.refreshAll() }
            .navigationTitle("Library")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        newTitle = ""
                        showNewPage = true
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("New page")
                    .accessibilityIdentifier("new-page")
                }
            }
            .navigationDestination(for: String.self) { id in
                PageView(pageID: id, path: $path)
                    .environmentObject(model)
            }
            .alert("New page", isPresented: $showNewPage) {
                TextField("Title", text: $newTitle)
                Button("Cancel", role: .cancel) {}
                Button("Create") {
                    Task {
                        if let page = await model.createPage(title: newTitle) {
                            path.append(page.id)
                        }
                    }
                }
            } message: {
                Text("A page starts empty. Write it here or in the Stillroom editor.")
            }
        }
    }

    /// The first lines of the text, without the marks that format it.
    private func preview(_ page: Page) -> String {
        page.plainText
            .split(separator: "\n", omittingEmptySubsequences: true)
            .prefix(6)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#>*-_` \t")) }
            .filter { !$0.isEmpty && $0 != page.title }
            .joined(separator: " ")
    }

    private func section(_ title: String, pages: [Page], showsSpace: Bool = false) -> some View {
        Section {
            ForEach(pages) { page in
                let text = preview(page)
                NavigationLink(value: page.id) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(page.title)
                                .font(.body.weight(.medium))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                            if showsSpace {
                                Spacer(minLength: 4)
                                Text(page.space).font(.caption).foregroundStyle(Theme.quiet)
                            }
                        }
                        Text(text.isEmpty ? "Empty page" : text)
                            .font(.subheadline)
                            .foregroundStyle(Theme.quiet)
                            .lineLimit(2)
                    }
                    .padding(.vertical, 6)
                }
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(Theme.line)
                .accessibilityIdentifier("page-row-\(page.id)")
            }
        } header: {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.quiet)
        }
    }
}
