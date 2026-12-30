import MoEKit
import SwiftUI

/// Where a new chat works when other agents may be in the same project.
struct ProjectCopyMenu: View {
    @Binding var copy: ProjectCopy

    var body: some View {
        Menu {
            Picker("Where the agent works", selection: $copy) {
                Text("Own copy if another agent is here").tag(ProjectCopy.auto)
                Text("Always its own copy").tag(ProjectCopy.own)
                Text("Shared folder").tag(ProjectCopy.shared)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.branch")
                Text(label)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Theme.quiet)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(Theme.raised, in: Capsule())
        }
        .accessibilityIdentifier("project-copy")
    }

    private var label: String {
        switch copy {
        case .auto: return "Own copy if needed"
        case .own: return "Own copy"
        case .shared: return "Shared folder"
        }
    }
}

/// Gives a chat's work to another agent, which carries on in a new chat.
struct HandOverView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let thread: ChatThread
    let onHandedOver: (String) -> Void

    @State private var harness = ""
    @State private var ownCopy = false
    @State private var note = ""
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Agent", selection: $harness) {
                        ForEach(model.harnesses) { Text($0.displayName).tag($0.id) }
                    }
                    .accessibilityIdentifier("hand-over-agent")
                    TextField("What should it do? (optional)", text: $note, axis: .vertical)
                        .lineLimit(2...6)
                        .accessibilityIdentifier("hand-over-note")
                } footer: {
                    Text("It gets the goal, recent results and files from this chat.")
                }
                Section {
                    Toggle("Work in its own copy", isOn: $ownCopy)
                        .accessibilityIdentifier("hand-over-copy")
                } footer: {
                    Text(ownCopy
                        ? "The copy starts from the last commit, so changes that aren't committed stay behind."
                        : "It continues in this chat's folder, with every change that is there now.")
                }
                if let error {
                    Section { ErrorBanner(message: error) }
                }
            }
            .navigationTitle("Hand over")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if sending {
                        ProgressView()
                    } else {
                        Button("Hand over") { Task { await handOver() } }
                            .disabled(harness.isEmpty)
                            .accessibilityIdentifier("hand-over-confirm")
                    }
                }
            }
            .interactiveDismissDisabled(sending)
            .onAppear {
                guard harness.isEmpty else { return }
                harness = (model.harnesses.first { $0.id != thread.harness } ?? model.harnesses.first)?.id ?? ""
                // An agent that is still working keeps its folder to itself.
                ownCopy = thread.isBusy
            }
        }
    }

    private func handOver() async {
        guard !sending else { return }
        sending = true
        defer { sending = false }
        error = nil
        guard let id = await model.handOver(thread, to: harness, ownCopy: ownCopy, note: note) else {
            error = model.lastError ?? "Couldn't hand this chat over."
            return
        }
        onHandedOver(id)
    }
}
