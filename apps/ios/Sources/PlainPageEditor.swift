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

    init(page: Page, document: String, onSaved: @escaping (Page) -> Void) {
        self.page = page
        self.document = document
        self.onSaved = onSaved
        _text = State(initialValue: page.plainText)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("Plain text")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.quiet)
                Text("Saving turns every block into a paragraph. Headings, tables, tasks and links lose their formatting. Stillroom keeps the old revision, so you can restore it there.")
                    .font(.footnote)
                    .foregroundStyle(Theme.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                if let error {
                    ErrorBanner(message: error)
                }
                TextEditor(text: $text)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityIdentifier("plain-editor")
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(Theme.canvas)
            .navigationTitle(page.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Save") {
                        Task { await save() }
                    }
                    .disabled(saving)
                    .accessibilityIdentifier("plain-editor-save")
                }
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
