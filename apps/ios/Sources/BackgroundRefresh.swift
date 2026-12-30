import BackgroundTasks
import Foundation
import MoEKit

/// Polls once in the background, so a run that starts waiting while the phone
/// is in a pocket can still raise a local notification. iOS decides when this
/// runs; it is a bonus, never the only way the app learns about a run.
enum BackgroundRefresh {
    static let identifier = "com.olivermikkola.moe.refresh"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            let work = Task { await run() }
            refresh.expirationHandler = { work.cancel() }
            Task {
                await work.value
                refresh.setTaskCompleted(success: !work.isCancelled)
            }
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    static func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }

    @MainActor
    static func run() async {
        guard let address = UserDefaults.standard.string(forKey: "moe.serverAddress"),
              let token = KeychainStore.loadToken(),
              let server = try? MoEServer(address)
        else { return }
        func pairingIsCurrent() -> Bool {
            UserDefaults.standard.string(forKey: "moe.serverAddress") == address &&
                KeychainStore.loadToken() == token
        }
        defer { if pairingIsCurrent() { schedule() } }
        let client = MoEClient(server: server, token: token)
        do {
            let bootstrap = try await client.bootstrap()
            let pages = try await client.pages()
            guard !Task.isCancelled, pairingIsCurrent() else { return }
            let store = SharedStore(directory: FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.olivermikkola.moe") ?? FileManager.default.temporaryDirectory)
            let previousSnapshot = store.loadSnapshot()
            let previous = Set(previousSnapshot?.approvals.map(\.id) ?? [])
            let previousWorking = ThreadList.workingIDs(previousSnapshot?.threads ?? [], approvals: previousSnapshot?.approvals ?? [])
            store.saveSnapshot(Snapshot(threads: bootstrap.conversations, harnesses: bootstrap.harnesses, approvals: bootstrap.pendingApprovals, pages: pages.filter { !$0.isDeleted }))
            let new = bootstrap.pendingApprovals.filter { !previous.contains($0.id) }
            if !new.isEmpty {
                Notifications.postApprovals(new, threads: bootstrap.conversations)
            }
            let finished = ThreadList.finished(
                previouslyWorking: previousWorking,
                current: bootstrap.conversations,
                approvals: bootstrap.pendingApprovals
            )
            if Notifications.notifyOnFinish && !finished.isEmpty {
                Notifications.postFinished(finished, harnesses: bootstrap.harnesses)
            }
        } catch {
            // The app will show the real error when it is next opened.
        }
    }
}
