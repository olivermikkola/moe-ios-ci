import MoEKit
import SwiftUI

struct MainTabs: View {
    @EnvironmentObject private var model: AppModel
    @State private var tab: Tab = .chats
    @State private var chatsPath: [String] = []
    @State private var projectsPath: [ProjectsView.Screen] = []
    @State private var libraryPath: [String] = []
    @State private var showNewChat = false
    @State private var newChatPrefill = ""

    enum Tab: Hashable {
        case chats, projects, library, settings
    }

    var body: some View {
        TabView(selection: $tab) {
            ChatsView(path: $chatsPath, showNewChat: $showNewChat, prefill: $newChatPrefill)
                .tabItem { Label("Chats", systemImage: "bubble.left.and.bubble.right") }
                .badge(model.waitingCount)
                .tag(Tab.chats)

            ProjectsView(path: $projectsPath)
                .tabItem { Label("Projects", systemImage: "square.stack") }
                .tag(Tab.projects)

            LibraryView(path: $libraryPath)
                .tabItem { Label("Library", systemImage: "books.vertical") }
                .tag(Tab.library)

            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(Tab.settings)
        }
        .tint(Theme.text)
        .onChange(of: model.route) { _, _ in
            applyRoute()
        }
        .onAppear {
            applyRoute()
            if !model.isFixture {
                Notifications.requestIfNeeded()
                model.loadCaptures()
            }
        }
        .sheet(isPresented: $showNewChat) {
            NewThreadView(prefill: newChatPrefill) { id in
                showNewChat = false
                tab = .chats
                chatsPath = [id]
            }
            .environmentObject(model)
        }
        .sheet(item: Binding(
            get: { model.pendingCaptures.first },
            set: { value in if value == nil, let first = model.pendingCaptures.first { model.dismissCapture(first) } }
        )) { capture in
            CaptureSheet(capture: capture)
                .environmentObject(model)
                .presentationDetents([.medium, .large])
        }
    }

    private func applyRoute() {
        guard let route = model.route else { return }
        switch route {
        case .chats:
            tab = .chats
        case .approvals:
            // Waiting runs sit at the top of the chat list.
            tab = .chats
            chatsPath = []
        case .thread(let id):
            tab = .chats
            chatsPath = [id]
        case .page(let id):
            tab = .library
            libraryPath = [id]
        case .newChat(let text):
            tab = .chats
            newChatPrefill = text ?? ""
            showNewChat = true
        }
        model.route = nil
    }
}

private struct CaptureSheet: View {
    @EnvironmentObject private var model: AppModel
    let capture: PendingCapture
    @Environment(\.dismiss) private var dismiss
    @State private var chosenPage: Page?
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Shared with MoE") {
                    Text(capture.display)
                        .lineLimit(4)
                        .textSelection(.enabled)
                }
                if capture.url != nil {
                    Section("Save the link to a page") {
                        ForEach(model.pages.prefix(8)) { page in
                            Button {
                                chosenPage = page
                            } label: {
                                HStack {
                                    Text(page.title)
                                    Spacer()
                                    if chosenPage?.id == page.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                } else {
                    Section {
                        Text("Send this text to a new chat, or close this sheet.")
                            .foregroundStyle(Theme.quiet)
                    }
                }
            }
            .navigationTitle("New capture")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let page = chosenPage, capture.url != nil {
                        Button(isSaving ? "Saving…" : "Save") {
                            isSaving = true
                            Task {
                                await model.saveCapture(capture, to: page)
                                isSaving = false
                                dismiss()
                            }
                        }
                        .disabled(isSaving)
                    } else if let text = capture.text, capture.url == nil {
                        Button("Ask") {
                            model.dismissCapture(capture)
                            model.route = .newChat(text)
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}
