// HangryBadgeApp.swift - App entry point and background refresh handler.

import SwiftUI
import WatchKit

@main
struct HangryBadgeApp: App {
    @WKApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .environmentObject(model.badge)
                .task { await model.start() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task { await model.refresh() }
            case .background:
                model.enterBackground()
            default:
                break
            }
        }
    }
}

/// watchOS wakes the app for background refresh (about every 15-30 min when
/// the complication is on the active watch face). Each wake: read Health,
/// decide, send to the badge, disconnect. The badge does not depend on this:
/// it counts down by itself.
final class AppDelegate: NSObject, WKApplicationDelegate {
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            if let refreshTask = task as? WKApplicationRefreshBackgroundTask {
                Task { @MainActor in
                    let model = AppModel.shared
                    await model.start(refreshNow: false)
                    await model.refresh(timeout: 8)
                    model.badge.disconnectWhenIdle()
                    model.scheduleBackgroundRefresh()
                    refreshTask.setTaskCompletedWithSnapshot(false)
                }
            } else {
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}
