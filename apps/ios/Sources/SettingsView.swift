import MoEKit
import SwiftUI
import UIKit
import UserNotifications

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var lock: AppLock
    @State private var confirmDisconnect = false
    @State private var confirmUpdate: AppUpdate?
    @State private var notifications = UNAuthorizationStatus.notDetermined
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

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
                    notificationAccess
                } header: {
                    Text("This phone")
                } footer: {
                    Text("When MoE is closed, iOS decides how often it can check for finished work, so a notification can arrive late.")
                }
                .listRowBackground(Theme.raised)
                Section {
                    Button("Unpair this phone", role: .destructive) { confirmDisconnect = true }
                } footer: {
                    Text("MoE for iPhone \(version)")
                }
                .listRowBackground(Theme.raised)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
            .navigationTitle("Settings")
            .refreshable { await model.refreshAll() }
            // The answer is given outside this screen, in an alert or in iOS Settings.
            .task(id: scenePhase) {
                notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            }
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
        Section {
            HStack(spacing: 14) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(Theme.bubble, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(computerName).font(.headline).lineLimit(1)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(model.lastError == nil ? Theme.added : Theme.danger)
                            .frame(width: 8, height: 8)
                        Text(connectionState)
                            .font(.subheadline)
                            .foregroundStyle(Theme.quiet)
                    }
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            LabeledContent("Address") {
                Text(model.address).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            LabeledContent("This phone", value: model.deviceName ?? "Unknown")
            if let error = model.lastError {
                Text(error).font(.footnote).foregroundStyle(Theme.danger)
            }
        }
        .listRowBackground(Theme.raised)
    }

    /// `beelink` out of `https://beelink.tailnet.ts.net:8443`.
    private var computerName: String {
        let host = URL(string: model.address)?.host ?? model.address
        return host.split(separator: ".").first.map(String.init) ?? "Your computer"
    }

    private var connectionState: String {
        let time = model.lastSynced?.formatted(date: .omitted, time: .shortened)
        if model.lastError != nil { return time.map { "Not connected · last seen \($0)" } ?? "Not connected" }
        return time.map { "Connected · \($0)" } ?? "Connecting…"
    }

    /// Asking only works once. After a no, only iOS Settings can turn it back on.
    @ViewBuilder
    private var notificationAccess: some View {
        switch notifications {
        case .denied:
            Button("Turn on notifications in iOS Settings") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
            }
            .accessibilityIdentifier("notifications-allow")
        case .notDetermined:
            Button("Allow notifications") {
                Notifications.request()
            }
            .accessibilityIdentifier("notifications-allow")
        default:
            EmptyView()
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
        .listRowBackground(Theme.raised)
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
            .listRowBackground(Theme.raised)
        }
    }

    private var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}
