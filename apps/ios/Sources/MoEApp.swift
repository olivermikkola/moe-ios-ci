import SwiftUI
import CoreSpotlight
import UIKit
import UserNotifications

@main
@MainActor
struct MoEApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var lock = AppLock()
    @Environment(\.scenePhase) private var scenePhase
    @State private var backgroundWatch: Task<Void, Never>?
    @State private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    init() {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        BackgroundRefresh.register()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(lock)
                .preferredColorScheme(Self.testedScheme)
                .task {
                    let appModel = model
                    NotificationDelegate.shared.onOpenThread = { [weak appModel] id in
                        appModel?.route = .thread(id)
                    }
                    await model.start()
                    if model.phase == .ready, !model.isFixture {
                        Notifications.requestIfNeeded()
                    }
                    model.loadCaptures()
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        endBackgroundWatch()
                        Notifications.clearBadge()
                        model.loadCaptures()
                        if lock.isLocked {
                            Task { await lock.unlock() }
                        } else {
                            Task { await model.refreshAll() }
                        }
                    case .background:
                        lock.lockIfNeeded()
                        BackgroundRefresh.schedule()
                        startBackgroundWatch()
                    default:
                        break
                    }
                }
                .onOpenURL { model.open($0) }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    if let id = Spotlight.pageID(from: activity) {
                        model.route = .page(id)
                    }
                }
        }
    }

    /// Follows the phone, except in UI tests, which have to see both.
    private static var testedScheme: ColorScheme? {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-mo-dark") ? .dark : arguments.contains("-mo-light") ? .light : nil
    }

    private func startBackgroundWatch() {
        endBackgroundWatch()
        guard !model.isFixture, model.workingCount > 0 else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "MoEWatchRuns") {
            Task { @MainActor in endBackgroundWatch() }
        }
        backgroundWatch = Task {
            while !Task.isCancelled, model.workingCount > 0 {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { break }
                await model.refreshThreads()
            }
            endBackgroundWatch()
        }
    }

    private func endBackgroundWatch() {
        backgroundWatch?.cancel()
        backgroundWatch = nil
        if backgroundTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTaskID)
            backgroundTaskID = .invalid
        }
    }
}
