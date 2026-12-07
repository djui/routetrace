import MapKit
import RouteTraceShared
import SwiftUI

struct LiveMapView: View {
    @Bindable var viewModel: ActiveRouteViewModel
    @Bindable var uiState: ActiveRouteUIState

    @Environment(WatchPreferences.self) private var preferences
    @Environment(WatchRouteStore.self) private var routeStore

    @FocusState private var mapCrownFocused: Bool
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var visibleCamera: MapCamera?

    private var isFocused: Bool {
        uiState.isMapFocus
    }

    private var isMapVisible: Bool {
        uiState.selectedPage == .liveMap || isFocused
    }

    private var crownEnabled: Bool {
        uiState.selectedPage == .liveMap
    }

    private var batteryPolicy: BatteryModePolicy {
        BatteryModePolicy.policy(userMode: preferences.batteryMode)
    }

    private var headingUp: Bool {
        batteryPolicy.allowsHeadingUpRotation && preferences.mapOrientation == .headingUp
    }

    private var offlineTileStore: OfflineTileStore? {
        guard let route = viewModel.routePackage, route.offlineStatus != .missing else { return nil }
        return routeStore.tileStore(for: route.id)
    }

    var body: some View {
        AlwaysOnAware {
            ZStack {
                mapSurface
                if !isFocused {
                    // Tapping the map enters focus mode (pan + crown zoom).
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            uiState.selectedPage = .liveMap
                            uiState.enterMapFocus()
                        }
                }
            }
        } dimmed: {
            ActiveRouteDimmedSummary(viewModel: viewModel)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusable(crownEnabled)
        .focused($mapCrownFocused)
        .modifier(MapCrownInteraction(
            isEnabled: crownEnabled,
            hapticFeedback: isFocused,
            mapSpan: $uiState.mapSpan
        ))
        .onChange(of: viewModel.displayCoordinate) { _, _ in
            recenterIfNeeded()
        }
        .onChange(of: uiState.mapSpan) { _, _ in
            if isFocused {
                zoomAroundVisibleCenter()
            } else {
                recenterIfNeeded(force: true)
            }
        }
        .onChange(of: uiState.isMapFocus) { _, focused in
            if !focused {
                recenterIfNeeded(force: true)
            }
            requestMapCrownFocus()
        }
        .onChange(of: uiState.selectedPage) { _, _ in
            requestMapCrownFocus()
        }
        .onAppear {
            recenterIfNeeded(force: true)
            requestMapCrownFocus()
        }
    }

    private var mapSurface: some View {
        mapContent
            .ignoresSafeArea()
    }

    @ViewBuilder
    private var mapContent: some View {
        switch preferences.mapDisplayMode {
        case .onlineNative:
            onlineMap
        case .offlineCorridor:
            WatchMapCanvas(
                viewModel: viewModel,
                uiState: uiState,
                tileStore: offlineTileStore,
                isInteractive: isFocused,
                headingUp: headingUp,
                colorsTrackBySpeed: preferences.colorsTrackBySpeed
            )
            .overlay(alignment: .bottomLeading) {
                if offlineTileStore == nil {
                    OfflineStatusPill(text: "No offline map")
                        .padding(.leading, RouteAppearance.watchOverlayHorizontalInset)
                        .padding(.bottom, 26)
                }
            }
        case .routeOnly:
            WatchMapCanvas(
                viewModel: viewModel,
                uiState: uiState,
                tileStore: nil,
                isInteractive: isFocused,
                headingUp: headingUp,
                colorsTrackBySpeed: preferences.colorsTrackBySpeed
            )
        }
    }

    private var onlineMap: some View {
        // The crown zooms through `mapSpan`, so the map itself only pans.
        Map(position: $cameraPosition, interactionModes: isFocused ? [.pan] : []) {
            if let route = viewModel.routePackage {
                let progress = viewModel.navigationSnapshot?.progressDistanceMeters ?? 0
                let split = ActiveRouteMapOverlay.splitRouteCoordinates(route, atProgressMeters: progress)

                OutlinedRoutePolyline(coordinates: split.traveled, color: RouteAppearance.routeColor.opacity(0.35))
                OutlinedRoutePolyline(coordinates: split.remaining, color: RouteAppearance.routeColor)

                if viewModel.displayTrack.count >= 2 {
                    let track = viewModel.displayTrack.map(ActiveRouteMapOverlay.clLocation)
                    if preferences.colorsTrackBySpeed, track.count == viewModel.displayTrackColorRuns.pointCount {
                        SpeedColoredTrackPolylines(coordinates: track, runs: viewModel.displayTrackColorRuns.runs)
                    } else {
                        OutlinedRoutePolyline(coordinates: track, color: RouteAppearance.trackColor)
                    }
                }

                ForEach(viewModel.recording.markers ?? []) { marker in
                    Annotation("", coordinate: ActiveRouteMapOverlay.clLocation(marker.coordinate)) {
                        ActivityMarkerPin()
                    }
                }

                if let display = viewModel.upcomingCueDisplay {
                    Annotation("", coordinate: ActiveRouteMapOverlay.clLocation(display.cue.coordinate)) {
                        TurnArrowMarker(kind: display.cue.kind, bearing: display.cue.bearingAfter, size: 28)
                    }
                }

                if let coordinate = viewModel.displayCoordinate {
                    Annotation("", coordinate: ActiveRouteMapOverlay.clLocation(coordinate)) {
                        UserHeadingMarker(headingDegrees: headingUp ? nil : viewModel.courseDegrees)
                    }
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControlVisibility(.hidden)
        .onMapCameraChange(frequency: .onEnd) { context in
            visibleCamera = context.camera
        }
        .allowsHitTesting(isFocused)
    }

    private func requestMapCrownFocus() {
        guard crownEnabled else {
            mapCrownFocused = false
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            if crownEnabled {
                mapCrownFocused = true
            }
        }
    }

    /// Keeps the online map centered on the runner (the canvas maps center themselves).
    /// In focus mode the user pans freely, so only a forced placement (on appear) applies.
    private func recenterIfNeeded(force: Bool = false) {
        guard preferences.mapDisplayMode == .onlineNative, force || !isFocused else { return }
        guard let coordinate = viewModel.displayCoordinate ?? viewModel.routePackage?.boundingBox.center else { return }
        guard preferences.mapFollowMode || force else { return }

        if !force {
            guard viewModel.displayUpdateCoordinator.shouldRecenter(
                policy: batteryPolicy.displayUpdatePolicy,
                coordinate: coordinate,
                isMapVisible: isMapVisible,
                followEnabled: preferences.mapFollowMode
            ) else { return }
        }
        viewModel.displayUpdateCoordinator.recordRecenter(at: coordinate)

        moveCamera(to: ActiveRouteMapOverlay.clLocation(coordinate), heading: headingUp ? viewModel.courseDegrees : nil)
    }

    /// Crown zoom in focus mode: keeps wherever the user panned to and only changes the span.
    private func zoomAroundVisibleCenter() {
        guard preferences.mapDisplayMode == .onlineNative else { return }
        guard let camera = visibleCamera else {
            recenterIfNeeded(force: true)
            return
        }
        moveCamera(to: camera.centerCoordinate, heading: headingUp ? camera.heading : nil)
    }

    private func moveCamera(to center: CLLocationCoordinate2D, heading: Double?) {
        let meters = uiState.mapSpan * 111_000
        if let heading {
            cameraPosition = .camera(MapCamera(centerCoordinate: center, distance: meters * 1.2, heading: heading, pitch: 0))
        } else {
            cameraPosition = .region(MKCoordinateRegion(center: center, latitudinalMeters: meters, longitudinalMeters: meters))
        }
    }
}

struct MapCrownInteraction: ViewModifier {
    let isEnabled: Bool
    let hapticFeedback: Bool
    @Binding var mapSpan: Double

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .digitalCrownRotation(
                    $mapSpan,
                    from: 0.002,
                    through: 0.04,
                    by: RouteAppearance.mapCrownStep,
                    sensitivity: .low,
                    isContinuous: false,
                    isHapticFeedbackEnabled: hapticFeedback
                )
        } else {
            content
        }
    }
}
