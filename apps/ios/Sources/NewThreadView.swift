import MoEKit
import SwiftUI

struct NewThreadView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let prefill: String
    /// Set when the chat starts inside a project, which then can't be changed.
    var project: Project?
    let onCreated: (String) -> Void

    @State private var harness = ""
    @State private var modelID = ""
    @State private var effort = "medium"
    @State private var workdir = ""
    @State private var copy = ProjectCopy.auto
    @State private var sending = false
    @State private var createdThreadID: String?
    @AppStorage("moe.lastHarness") private var lastHarness = ""
    @AppStorage("moe.lastProject") private var lastProject = ""

    private var harnesses: [HarnessInfo] { model.harnesses }
    private var projects: [Project] { model.projects }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Spacer()
                VStack(spacing: 14) {
                    Text("What should we work on?")
                        .font(.title2.weight(.semibold))
                    if let project {
                        Label(project.name, systemImage: "folder")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.quiet)
                            .accessibilityIdentifier("project-fixed")
                    } else if !projects.isEmpty {
                        projectMenu
                    }
                    if isGitProject {
                        ProjectCopyMenu(copy: $copy)
                            .disabled(sending || createdThreadID != nil)
                    }
                }
                .padding(24)
                Spacer()

                ComposerView(
                    harnesses: harnesses,
                    harness: $harness,
                    modelID: $modelID,
                    effort: $effort,
                    busy: false,
                    prefill: prefill,
                    startsFocused: true,
                    onSend: { text, images in
                        return await send(text: text, images: images)
                    }
                )
            }
            .background(Theme.canvas)
            .navigationTitle("New chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                guard harness.isEmpty else { return }
                let chosen = harnesses.first(where: { $0.id == lastHarness }) ?? harnesses.first
                harness = chosen?.id ?? "claude"
                effort = chosen?.efforts.first ?? "medium"
                workdir = project?.workdir ?? projects.first(where: { $0.workdir == lastProject })?.workdir ?? projects.first?.workdir ?? ""
            }
        }
    }

    /// Only a git project can be copied for one agent.
    private var isGitProject: Bool {
        (project ?? projects.first { $0.workdir == workdir })?.branch != nil
    }

    private var projectMenu: some View {
        Menu {
            Picker("Project", selection: $workdir) {
                ForEach(projects) { project in
                    Text(project.branch.map { "\(project.name) (\($0))" } ?? project.name)
                        .tag(project.workdir)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "folder")
                Text(projects.first(where: { $0.workdir == workdir })?.name ?? "Choose a project")
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Theme.quiet)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(Theme.raised, in: Capsule())
        }
        .disabled(sending || createdThreadID != nil)
        .accessibilityIdentifier("project-select")
    }

    private func send(text: String, images: [String]) async -> Bool {
        guard !sending else { return false }
        sending = true
        defer { sending = false }
        let id: String
        if let createdThreadID {
            id = createdThreadID
        } else {
            guard let newID = await model.newThread(
                title: String(text.prefix(64)),
                harness: harness,
                model: modelID,
                effort: effort,
                workdir: workdir.isEmpty ? nil : workdir,
                copy: isGitProject ? copy : .auto
            ) else {
                return false
            }
            createdThreadID = newID
            id = newID
        }
        guard await model.post(threadID: id, text: text, harness: harness, model: modelID, effort: effort, images: images) else {
            return false
        }
        lastHarness = harness
        lastProject = workdir
        onCreated(id)
        return true
    }
}
