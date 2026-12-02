import MapKit
import RouteTraceShared
import SwiftUI

/// Full-screen flow for an activity recorded on this iPhone: navigation, then the result.
struct PhoneRecordingFlowView: View {
    @EnvironmentObject private var routeStore: RouteStore
    let recorder: PhoneActivityRecorder
    let onClose: () -> Void

    @State private var finishedActivity: ActivityEntity?

    var body: some View {
        if let finishedActivity {
            NavigationStack {
                ActivityResultView(activity: finishedActivity)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done", action: onClose)
                        }
                    }
            }
        } else {
            PhoneNavigationView(recorder: recorder) { saved in
                if let saved, let entity = try? routeStore.fetchActivity(id: saved.id) {
                    finishedActivity = entity
                } else {
                    onClose()
                }
            }
        }
    }
}

/// Map-first navigation (design variant A): cue banner on top, metrics sheet at the bottom.
struct PhoneNavigationView: View {
    @EnvironmentObject private var routeStore: RouteStore
    let recorder: PhoneActivityRecorder
    /// Called with the saved activity, or nil when discarded.
    let onEnded: (ActivityRecording?) -> Void

    @State private var cameraPosition: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var isFollowing = true
    @State private var isExpanded = false
    @State private var showEndDialog = false
    @State private var isSaving = false

    private var kind: ActivityKind { recorder.activityKind }
    private var snapshot: NavigationSnapshot? { recorder.snapshot }

    var body: some View {
        ZStack {
            map
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBanner
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                Spacer()
                bottomSheet
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            }
        }
        .confirmationDialog("End \(kind.informalName)?", isPresented: $showEndDialog, titleVisibility: .visible) {
            Button("Save") { end(save: true) }
            Button("Discard", role: .destructive) { end(save: false) }
            Button("Keep Going", role: .cancel) {}
        } message: {
            Text("Saving adds it to Activities and to the Health app.")
        }
        .overlay {
            if isSaving {
                ProgressView("Saving…")
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    // MARK: - Map

    private var map: some View {
        Map(position: $cameraPosition) {
            if let route = recorder.route {
                let coordinates = route.route.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                MapPolyline(coordinates: coordinates)
                    .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: coordinates)
                    .stroke(RouteDesign.routeColor.opacity(0.85), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }
            if recorder.track.count >= 2 {
                MapPolyline(coordinates: recorder.track.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
                    .stroke(RouteDesign.trackColor, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }
            UserAnnotation()
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        .onMapCameraChange(frequency: .onEnd) { _ in
            isFollowing = cameraPosition.followsUserLocation
        }
    }

    // MARK: - Top banner

    @ViewBuilder
    private var topBanner: some View {
        if let snapshot, snapshot.isOffRoute {
            banner(
                symbol: "exclamationmark.triangle.fill",
                headline: "Off route",
                detail: "\(RouteFormatting.distance(snapshot.offRouteDistanceMeters)) from the route",
                tint: .red
            )
        } else if recorder.gpsState != .ready {
            banner(symbol: "location.slash", headline: "Finding GPS…", detail: "Recording starts with a good fix", tint: .gray)
        } else if kind.announcesTurns,
                  let cue = snapshot?.nextCue,
                  cue.kind != .start,
                  let distance = snapshot?.distanceToNextCueMeters {
            banner(
                symbol: cue.kind.systemImage,
                headline: RouteFormatting.distance(distance),
                detail: cue.instruction,
                tint: RouteDesign.routeColor
            )
        }
    }

    private func banner(symbol: String, headline: String, detail: String, tint: Color) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .bold))
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(headline)
                    .font(.title.weight(.bold).monospacedDigit())
                Text(detail)
                    .font(.subheadline)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(tint.opacity(0.95), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Bottom sheet

    private var bottomSheet: some View {
        VStack(spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                stat("Elapsed", RouteFormatting.duration(recorder.elapsedSeconds), tint: MetricPalette.time)
                stat("Distance", RouteFormatting.distance(recorder.distanceMeters))
                if let remaining = snapshot?.distanceRemainingMeters {
                    stat("Remaining", RouteFormatting.distance(remaining))
                }
            }

            if isExpanded {
                HStack(alignment: .firstTextBaseline) {
                    stat(
                        kind.defaultSpeedDisplayMode.shortLabel,
                        RouteFormatting.speedOrPace(recorder.currentSpeedMetersPerSecond, mode: kind.defaultSpeedDisplayMode),
                        tint: MetricPalette.pace
                    )
                    stat(
                        kind.defaultSpeedDisplayMode.averageLabel,
                        RouteFormatting.speedOrPace(recorder.averageSpeedMetersPerSecond, mode: kind.defaultSpeedDisplayMode),
                        tint: MetricPalette.pace
                    )
                    if kind.showsElevation {
                        stat("Climbed", RouteFormatting.elevation(recorder.elevationGainMeters ?? 0), tint: MetricPalette.elevation)
                    }
                }
                ProgressView(value: recorder.progressFraction)
                    .tint(RouteDesign.routeColor)
            }

            if let error = recorder.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 10) {
                Button {
                    recorder.phase == .paused ? recorder.resume() : recorder.pause()
                } label: {
                    Label(recorder.phase == .paused ? "Resume" : "Pause",
                          systemImage: recorder.phase == .paused ? "play.fill" : "pause.fill")
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .tint(recorder.phase == .paused ? .green : .gray)

                Button {
                    showEndDialog = true
                } label: {
                    Label("End", systemImage: "stop.fill")
                        .frame(minHeight: 34)
                }
                .buttonStyle(.bordered)
                .tint(.red)

                iconButton(isFollowing ? "location.fill" : "location", label: "Follow my location") {
                    withAnimation { cameraPosition = .userLocation(fallback: .automatic) }
                    isFollowing = true
                }

                iconButton(isExpanded ? "chevron.down" : "chevron.up", label: isExpanded ? "Fewer metrics" : "More metrics") {
                    withAnimation(.snappy) { isExpanded.toggle() }
                }
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func stat(_ title: String, _ value: String, tint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(label)
    }

    private func end(save: Bool) {
        guard save else {
            recorder.discard()
            onEnded(nil)
            return
        }
        isSaving = true
        Task {
            let saved = await recorder.finish(routeStore: routeStore)
            isSaving = false
            onEnded(saved)
        }
    }
}
