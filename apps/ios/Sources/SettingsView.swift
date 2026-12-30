import MoEKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var lock: AppLock
    @State private var confirmDisconnect = false
    @State private var confirmUpdate: AppUpdate?

    var body: some View {
        NavigationStack {
            Form {
                connection
                if !model.updates.isEmpty { updates }
                otherApps
                Section {
                    Toggle("Require \(lock.biometryName)", isOn: Binding(
                        get: { lock.isEnabled },
                        set: { lock.isEnabled = $0 }
                    ))
                    .accessibilityIdentifier("face-id-toggle")
                    Toggle("Notify when an agent finishes", isOn: $model.notifyOnFinish)
                        .accessibilityIdentifier("notify-finish-toggle")
                    Button("Allow notifications") { Notifications.request() }
                        .accessibilityIdentifier("notifications-allow")
                } header: {
                    Text("This phone")
                } footer: {
                    Text("MoE locks when you leave it. It notifies when a run finishes while you're in another screen or right after locking; iOS decides when background checks run after the app suspends.")
                }
                Section {
                    Button("Unpair this phone", role: .destructive) { confirmDisconnect = true }
                } footer: {
                    Text("MoE for iPhone \(version)")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
            .navigationTitle("Settings")
            .refreshable { await model.refreshAll() }
            .confirmationDialog("Unpair this phone?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button("Unpair and erase the token", role: .destructive) { model.disconnect() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("MoE keeps working on your computer. Pair again with a new code.")
            }
            .confirmationDialog(
                confirmUpdate.map { "Update \($0.name)?" } ?? "Update?",
                isPresented: Binding(get: { confirmUpdate != nil }, set: { if !$0 { confirmUpdate = nil } }),
                titleVisibility: .visible
            ) {
                if let app = confirmUpdate {
                    Button("Update now", role: .destructive) {
                        confirmUpdate = nil
                        Task { await model.startUpdate(app) }
                    }
                }
                Button("Cancel", role: .cancel) { confirmUpdate = nil }
            } message: {
                if let app = confirmUpdate {
                    Text(app.id == "moe" ? "MoE restarts and reconnects in a few seconds." : "Running chats on that app stop while it updates.")
                }
            }
        }
    }

    private var connection: some View {
        Section("Connection") {
            LabeledContent("Computer", value: model.address)
            LabeledContent("Paired as", value: model.deviceName ?? "Unknown")
            LabeledContent("Last sync", value: model.lastSynced?.formatted(date: .omitted, time: .shortened) ?? "Never")
            if let error = model.lastError {
                Text(error).font(.footnote).foregroundStyle(Theme.danger)
            }
        }
    }

    private var updates: some View {
        Section("Updates") {
            ForEach(model.updates) { app in
                LabeledContent {
                    if let status = app.status, status.state == "running" {
                        Text("\(status.message)…")
                    } else if app.isBehind {
                        Button("Update") { confirmUpdate = app }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("update-\(app.id)")
                    } else {
                        Text(app.latest == nil ? "Couldn't check" : "Up to date")
                    }
                } label: {
                    Text(app.name)
                }
            }
        }
    }

    @ViewBuilder
    private var otherApps: some View {
        if let apps = model.me?.apps, !apps.isEmpty {
            Section("Other apps") {
                ForEach(apps) { app in
                    if let url = URL(string: app.url) {
                        Link(destination: url) { Label(app.name, systemImage: "arrow.up.forward") }
                    }
                }
            }
        }
    }

    private var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}
