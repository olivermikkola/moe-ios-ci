import MoEKit
import SwiftUI

/// A native plain-text editor for a Stillroom page. The body is a Yjs
/// `XmlFragment`; this uses the bundled Yjs engine in JavaScriptCore to send a
/// real update. Rich blocks become paragraphs, and the editor says so.
struct PlainPageEditor: View {
    @EnvironmentObject private var model: AppModel
    let page: Page
    let document: String
    let onSaved: (Page) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var text: String
    @State private var saving = false
    @State private var error: String?
    @State private var confirmDiscard = false
    @FocusState private var focused: Bool

    private var changed: Bool { text != page.plainText }

    init(page: Page, document: String, onSaved: @escaping (Page) -> Void) {
        self.page = page
        self.document = document
        self.onSaved = onSaved
        _text = State(initialValue: page.plainText)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                if let error {
                    ErrorBanner(message: error)
                }
                TextEditor(text: $text)
                    .font(.body)
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .accessibilityIdentifier("plain-editor")
                Label("Saves as plain text. Headings, tables, tasks and links lose their formatting. Stillroom keeps the old version.", systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(Theme.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Theme.canvas)
            .navigationTitle(page.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if changed { confirmDiscard = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Save") {
                        Task { await save() }
                    }
                    .disabled(saving || !changed)
                    .accessibilityIdentifier("plain-editor-save")
                }
            }
            .onAppear { focused = true }
            .interactiveDismissDisabled(changed)
            .confirmationDialog("Discard your changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        guard let updated = await model.replacePageText(page: page, document: document, text: text) else {
            error = model.lastError ?? "Couldn't save that page."
            return
        }
        onSaved(updated)
        dismiss()
    }
}
