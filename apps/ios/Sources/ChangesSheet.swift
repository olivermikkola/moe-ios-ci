import MoEKit
import SwiftUI

/// What the agent changed in its folder, one file at a time.
struct WorkspaceSheet: View {
    @EnvironmentObject private var model: AppModel
    let thread: ChatThread?
    @Environment(\.dismiss) private var dismiss
    @State private var info: WorkspaceInfo?
    @State private var files: [DiffFile] = []
    @State private var loading = true

    /// Files git lists but the diff leaves out, such as new ones.
    private var listedOnly: [ModifiedFile] {
        let shown = Set(files.map(\.path))
        return (info?.modifiedFiles ?? []).filter { !shown.contains($0.path) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if !loading, info != nil {
                        summary
                        ForEach(files) { DiffFileCard(file: $0, startsOpen: files.count <= 3) }
                        ForEach(listedOnly) { file in
                            HStack(spacing: 8) {
                                FileName(path: file.path)
                                Spacer(minLength: 8)
                                Text(file.statusWord).font(.caption).foregroundStyle(Theme.quiet)
                            }
                            .moeCard()
                        }
                    }
                }
                .padding(16)
            }
            .overlay { empty }
            .background(Theme.canvas)
            .navigationTitle("Changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                let result = await model.workspace(thread: thread ?? ChatThread(id: "", title: "", harness: ""))
                info = result.0
                files = Diff.parse(result.1)
                loading = false
            }
        }
    }

    @ViewBuilder
    private var empty: some View {
        if loading {
            ProgressView()
        } else if info == nil {
            ContentUnavailableView(
                "Couldn't read the changes",
                systemImage: "exclamationmark.triangle",
                description: Text("MoE didn't get an answer from your computer. Close this and try again.")
            )
        } else if files.isEmpty, listedOnly.isEmpty {
            ContentUnavailableView(
                info?.isGit == false ? "Not a Git folder" : "No changes",
                systemImage: "checkmark.circle",
                description: Text(info?.isGit == false
                    ? "MoE can only show changes in a folder that uses Git."
                    : "Everything in this folder is committed.")
            )
        }
    }

    private var summary: some View {
        let count = files.count + listedOnly.count
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(info?.name ?? "").font(.headline)
                if let branch = info?.branch {
                    Label(branch, systemImage: "arrow.triangle.branch")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.quiet)
                        .lineLimit(1)
                }
            }
            if count > 0 {
                HStack(spacing: 8) {
                    Text(count == 1 ? "1 file" : "\(count) files").foregroundStyle(Theme.quiet)
                    ChangeCounts(added: files.reduce(0) { $0 + $1.added }, removed: files.reduce(0) { $0 + $1.removed })
                }
                .font(.subheadline)
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
    }
}

private struct ChangeCounts: View {
    let added: Int
    let removed: Int

    var body: some View {
        HStack(spacing: 6) {
            if added > 0 { Text("+\(added)").foregroundStyle(Theme.added) }
            if removed > 0 { Text("−\(removed)").foregroundStyle(Theme.danger) }
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(added) lines added, \(removed) removed")
    }
}

private struct FileName: View {
    let path: String

    var body: some View {
        let parts = path.split(separator: "/")
        VStack(alignment: .leading, spacing: 1) {
            Text(parts.last.map(String.init) ?? path)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.text)
            if parts.count > 1 {
                Text(parts.dropLast().joined(separator: "/"))
                    .font(.caption)
                    .foregroundStyle(Theme.quiet)
                    .truncationMode(.head)
            }
        }
        .lineLimit(1)
    }
}

private struct DiffFileCard: View {
    let file: DiffFile
    @State private var open: Bool
    @State private var showAll = false

    /// A generated file can run to thousands of lines, which would stall the sheet.
    private static let limit = 200

    init(file: DiffFile, startsOpen: Bool) {
        self.file = file
        _open = State(initialValue: startsOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { open.toggle() }
            } label: {
                HStack(spacing: 8) {
                    FileName(path: file.path)
                    Spacer(minLength: 8)
                    ChangeCounts(added: file.added, removed: file.removed).font(.caption.weight(.semibold))
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.quiet)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "Open" : "Closed")
            if open, !file.lines.isEmpty {
                Divider().overlay(Theme.line)
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.offset) { _, line in row(line) }
                    }
                    .padding(.vertical, 8)
                }
                if file.lines.count > shown.count {
                    Button("Show all \(file.lines.count) lines") { showAll = true }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.quiet)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        }
        .background(Theme.raised)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMedium, style: .continuous))
    }

    private var shown: [DiffLine] { showAll ? file.lines : Array(file.lines.prefix(Self.limit)) }

    private func row(_ line: DiffLine) -> some View {
        HStack(spacing: 8) {
            Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ")
            Text(line.text.isEmpty ? " " : line.text)
        }
        .font(.system(.caption, design: .monospaced))
        .foregroundStyle(ink(line.kind))
        .fixedSize()
        .padding(.horizontal, 14)
        .padding(.vertical, 1.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill(line.kind))
    }

    private func ink(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: return Theme.added
        case .removed: return Theme.danger
        case .context: return Theme.text
        case .hunk: return Theme.quiet
        }
    }

    private func fill(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: return Theme.added.opacity(0.1)
        case .removed: return Theme.danger.opacity(0.1)
        case .context, .hunk: return .clear
        }
    }
}
