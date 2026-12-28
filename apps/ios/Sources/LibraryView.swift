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
    private var others: [Page] { shown.filter { !$0.pinned } }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if !pinned.isEmpty { section("Pinned", pages: pinned) }
                if !others.isEmpty { section("Pages", pages: others) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
            .overlay {
                if !query.isEmpty, shown.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else if shown.isEmpty {
                    ContentUnavailableView("No pages yet", systemImage: "books.vertical")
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

    private func preview(_ page: Page) -> String {
        page.plainText
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("- ") && !$0.hasPrefix("* ") } ?? page.plainText
    }

    private func section(_ title: String, pages: [Page]) -> some View {
        Section(title) {
            ForEach(pages) { page in
                NavigationLink(value: page.id) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(page.title)
                            .font(.body.weight(.medium))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Text([page.space, preview(page)].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(Theme.quiet)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("page-row-\(page.id)")
            }
        }
    }
}
