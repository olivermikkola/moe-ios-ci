import SwiftUI
import CoreSpotlight

@main
@MainActor
struct MoEApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var lock = AppLock()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        BackgroundRefresh.register()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(lock)
                .preferredColorScheme(nil)
                .task {
                    await model.start()
                    if model.phase == .ready, !model.isFixture {
                        Notifications.requestIfNeeded()
                    }
                    model.loadCaptures()
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        model.loadCaptures()
                        if lock.isLocked {
                            Task { await lock.unlock() }
                        } else {
                            Task { await model.refreshAll() }
                        }
                    case .background:
                        lock.lockIfNeeded()
                        BackgroundRefresh.schedule()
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
}
