import HealthKit
import RouteTraceShared
import SwiftData
import SwiftUI
import WatchConnectivity
import WatchKit

@main
struct RouteTraceWatchApp: App {
    @WKApplicationDelegateAdaptor private var appDelegate: RouteTraceWatchAppDelegate

    private let modelContainer = RouteTraceModelContainerFactory.make()

    @State private var routeStore = WatchRouteStore.shared
    @State private var activityStore = WatchActivityStore.shared
    @State private var connectivity = WatchConnectivityManager.shared
    @State private var cloudSync = WatchCloudRouteSyncService.shared
    @State private var preferences = WatchPreferences.shared

    init() {
        try? RouteTracePaths.ensureDirectoriesExist()
        WatchConnectivityManager.shared.activate()
        Task { @MainActor in
            await WatchRouteStore.shared.reload()
            await WatchActivityStore.shared.reload()
        }
    }

    var body: some Scene {
        WindowGroup {
            RouteListView()
                .environment(routeStore)
                .environment(activityStore)
                .environment(connectivity)
                .environment(cloudSync)
                .environment(preferences)
                .background {
                    CloudRouteSyncView()
                    CloudActivitySyncView()
                }
        }
        .modelContainer(modelContainer)
    }
}

final class RouteTraceWatchAppDelegate: NSObject, WKApplicationDelegate {
    /// The iPhone opened the app to start a route (Siri or Shortcuts there). Which route arrives
    /// as a start request over WatchConnectivity, and the workout starts along with the route.
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {}
}
