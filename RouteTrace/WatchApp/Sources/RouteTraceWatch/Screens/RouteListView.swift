import RouteTraceShared
import SwiftUI

struct RouteListView: View {
    @Environment(WatchRouteStore.self) private var routeStore
    @Environment(WatchActivityStore.self) private var activityStore
    @Environment(WatchConnectivityManager.self) private var connectivity
    @Environment(WatchCloudRouteSyncService.self) private var cloudSync
    @Environment(WatchPreferences.self) private var preferences
    @State private var activeViewModel = ActiveRouteViewModel()
    @State private var showingSettings = false
    @State private var didAttemptRestore = false
    /// Start requests wait until an interrupted activity has had its chance to be restored.
    @State private var isReadyForStartRequests = false
    private let startRequests = RouteStartRequests.shared
    @State private var routePendingDelete: RoutePackage?
    @State private var activityPendingDelete: ActivityRecording?

    var body: some View {
        Group {
            if activeViewModel.isActive {
                ActiveRouteContainerView(viewModel: activeViewModel)
            } else if isReadyForStartRequests {
                libraryNavigationStack
            } else {
                // Not the library yet: a route in progress reopens first, and the library's reorder
                // container crashed inside SwiftUI when removed right after it was created.
                ProgressView()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: RouteTraceIntentNotifications.pauseResumeActivity)) { _ in
            activeViewModel.togglePauseResume(preferences: preferences)
        }
        .onReceive(NotificationCenter.default.publisher(for: RouteTraceIntentNotifications.toggleMapDirections)) { _ in
            // Handled in ActiveRouteContainerView when active.
        }
        .onChange(of: preferences.batteryMode) { _, _ in
            if activeViewModel.isActive {
                activeViewModel.applyBatterySettings(from: preferences)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            if activeViewModel.isActive {
                activeViewModel.applyBatterySettings(from: preferences)
            }
        }
        .onChange(of: startRequests.pending) { _, _ in
            handleStartRequest()
        }
        .onChange(of: routeStore.routes.map(\.id)) { _, _ in
            // A requested route may just have arrived from the iPhone.
            handleStartRequest()
        }
        .onChange(of: routeStore.routes.map(\.name)) { _, _ in
            RouteTraceShortcuts.updateAppShortcutParameters()
        }
        .onOpenURL { url in
            handleDeepLink(url)
        }
        .task {
            guard !didAttemptRestore else { return }
            didAttemptRestore = true
            await routeStore.reload()
            await activityStore.reload()
            _ = await activeViewModel.restoreIfNeeded(from: routeStore, preferences: preferences)
            isReadyForStartRequests = true
            handleStartRequest()
            RouteTraceShortcuts.updateAppShortcutParameters()
        }
    }

    private var libraryNavigationStack: some View {
        NavigationStack {
            Group {
                if isLoadingLibrary && routeStore.routes.isEmpty && activityStore.activities.isEmpty {
                    ProgressView(cloudSync.isSyncing ? "Syncing routes…" : "Loading…")
                } else if routeStore.routes.isEmpty && activityStore.activities.isEmpty {
                    ContentUnavailableView {
                        Label("No Routes", systemImage: "point.bottomleft.forward.to.point.topright.scurvepath")
                    } description: {
                        Text("Import a GPX file in RouteTrace on your iPhone. It appears here automatically.")
                    }
                } else {
                    libraryList
                }
            }
            .navigationTitle("RouteTrace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let route = routeStore.route(with: id) {
                    RouteDetailView(route: route, activeViewModel: activeViewModel)
                } else if let activity = activityStore.activity(with: id) {
                    WatchActivityDetailView(activity: activity)
                }
            }
            .confirmationDialog(
                "Remove this route?",
                isPresented: Binding(
                    get: { routePendingDelete != nil },
                    set: { if !$0 { routePendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) {
                    if let route = routePendingDelete {
                        Task {
                            try? await routeStore.deleteRoute(id: route.id)
                            routePendingDelete = nil
                        }
                    }
                }
                Button("Cancel", role: .cancel) {
                    routePendingDelete = nil
                }
            } message: {
                Text("It stays on your iPhone and can be sent again from there.")
            }
            .confirmationDialog(
                "Remove from Watch?",
                isPresented: Binding(
                    get: { activityPendingDelete != nil },
                    set: { if !$0 { activityPendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) {
                    if let activity = activityPendingDelete {
                        Task {
                            try? await activityStore.delete(id: activity.id)
                            activityPendingDelete = nil
                        }
                    }
                }
                Button("Cancel", role: .cancel) {
                    activityPendingDelete = nil
                }
            } message: {
                Text("This only removes the activity from your Apple Watch. Your iPhone copy is not affected.")
            }
            .navigationDestination(isPresented: $showingSettings) {
                SettingsView()
            }
            .refreshable {
                await routeStore.reload()
                await activityStore.reload()
            }
        }
    }

    private var isLoadingLibrary: Bool {
        routeStore.isLoading || activityStore.isLoading || cloudSync.isSyncing
    }

    /// Routes in the order set on iPhone or here, newest first until reordered.
    private var orderedRoutes: [RoutePackage] {
        RouteOrderStore.shared.sorted(routeStore.routes, id: \.id, importedAt: \.importedAt)
    }

    private var libraryList: some View {
        List {
            if !routeStore.routes.isEmpty {
                Section("Routes") {
                    reorderableRouteRows
                }
            }

            Section("Recent Activities") {
                if activityStore.activities.isEmpty {
                    Text("Finished routes appear here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(activityStore.activities) { activity in
                        NavigationLink(value: activity.id) {
                            WatchActivityRowView(activity: activity)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                activityPendingDelete = activity
                            } label: {
                                Label("Remove", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .modifier(RouteReorderContainer(move: moveRoutes))
    }

    private var routeRows: some DynamicViewContent {
        ForEach(orderedRoutes) { route in
            NavigationLink(value: route.id) {
                RouteRowView(route: route)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) {
                    routePendingDelete = route
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
    }

    /// Dragging routes into a new order needs watchOS 27.
    @ViewBuilder
    private var reorderableRouteRows: some View {
        #if compiler(>=6.4)
        if #available(watchOS 27.0, *) {
            routeRows.reorderable()
        } else {
            routeRows
        }
        #else
        routeRows
        #endif
    }

    private func moveRoutes(_ sources: [UUID], before destination: UUID?) {
        let displayed = orderedRoutes.map(\.id)
        let current = RouteOrderStore.shared.order ?? RouteOrder(routeIDs: displayed)
        let updated = current.moving(sources, before: destination, displayed: displayed)
        RouteOrderStore.shared.update(updated)
        connectivity.sendRouteOrder(updated)
    }

    /// Starts the route Siri, Shortcuts or the iPhone asked for, once its route is on the watch.
    private func handleStartRequest() {
        guard isReadyForStartRequests, startRequests.pending != nil else { return }
        guard !activeViewModel.isActive else {
            // Never replace an activity in progress.
            startRequests.cancel()
            return
        }
        guard let route = startRequests.takeRoute(from: routeStore) else { return }
        routeStore.lastSelectedRouteID = route.id
        Task {
            await activeViewModel.start(
                route: route,
                activityKind: route.activityHint,
                preferences: preferences
            )
        }
    }

    private func handleDeepLink(_ url: URL) {
        guard url.scheme == "routetrace", url.host == "active" else { return }
    }
}

/// Lets the route list take drops from `reorderable()` rows on watchOS 27.
private struct RouteReorderContainer: ViewModifier {
    let move: (_ sources: [UUID], _ destination: UUID?) -> Void

    func body(content: Content) -> some View {
        #if compiler(>=6.4)
        if #available(watchOS 27.0, *) {
            content.reorderContainer(for: RoutePackage.self) { difference in
                let destination: UUID? = switch difference.destination.position {
                case .before(let routeID): routeID
                case .end: nil
                }
                move(difference.sources, destination)
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct RouteRowView: View {
    let route: RoutePackage

    @Environment(WatchRouteStore.self) private var routeStore

    var body: some View {
        let preview = routeStore.rowPreview(for: route)
        HStack(spacing: 10) {
            MapRouteThumbnail(
                coordinates: preview.coordinates,
                tileStore: route.offlineStatus == .missing ? nil : routeStore.tileStore(for: route.id),
                cacheKey: "\(route.id.uuidString)-\(Int(route.offlineMapManifest?.packBuiltAt.timeIntervalSince1970 ?? 0))-\(route.route.count)"
            )
            .accessibilityLabel(route.offlineStatus == .missing ? "" : "Offline map")

            VStack(alignment: .leading, spacing: 2) {
                Text(route.name)
                    .font(.headline)
                    .lineLimit(2)

                StatsWithProfile(profile: preview.elevationProfile) {
                    HStack(spacing: 6) {
                        ListDistance(meters: route.distanceMeters, isLoop: preview.isLoop)
                        if let gain = route.elevationGainMeters, gain >= 1 {
                            Text("↑\(RouteFormatting.elevation(gain))")
                        }
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
        }
        .padding(.vertical, 2)
    }
}
