import SwiftUI
import SwiftData
import RouteTraceShared

struct ActivityResultView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var routeStore: RouteStore

    let activity: ActivityEntity

    /// Decoded once; `ActivityEntity.recording` decodes JSON on every access.
    @State private var recording: ActivityRecording?
    @State private var plannedRoute: [RoutePoint] = []
    @State private var profile: [ActivityProfileSample] = []
    @State private var showDeleteConfirmation = false
    @State private var showRenameAlert = false
    @State private var editedActivityTitle = ""
    @State private var markerBeingRenamed: ActivityMarker?
    /// The map fills the screen and can be panned; the figures are put away.
    @State private var isMapExpanded = false
    /// How far the figures have scrolled up over the map. Only the fade layer reads it, so
    /// scrolling doesn't rebuild the map, the cards or the charts.
    @State private var mapFade = MapFadeState()
    @State private var errorMessage: String?
    /// The route this activity followed, if it's still in the library.
    @State private var linkedRoute: RouteEntity?
    /// What the track on the map is colored by; kept across activities.
    @AppStorage("activityTrackColoring") private var trackColoring: TrackColorMetric = .heartRateZones
    /// Value range of each metric the track can be colored by, for the legend. A metric is
    /// missing when the track has no usable data for it.
    @State private var trackRanges: [TrackColorMetric: ClosedRange<Double>] = [:]

    private var summary: ActivitySummary {
        routeStore.summary(for: activity)
    }

    private var speedDisplayMode: SpeedDisplayMode {
        activity.activityKind.defaultSpeedDisplayMode
    }

    var body: some View {
        ZStack(alignment: .top) {
            mapBackground

            if !isMapExpanded {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        heroHeader
                        VStack(alignment: .leading, spacing: 16) {
                            summaryCard
                            markersSection
                            zonesSection
                            chartsSection
                        }
                        .padding(.horizontal)
                    }
                    .padding(.bottom, 28)
                }
                .ignoresSafeArea(edges: .top)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top
                } action: { _, offset in
                    mapFade.update(scrollOffset: offset, fadeDistance: Self.mapFadeDistance)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(Self.pageBackground)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationTitle(activity.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isMapExpanded)
        .toolbar {
            // The title is in the hero; an empty principal keeps the bar clear over the map.
            ToolbarItem(placement: .principal) { Text(verbatim: "") }
            if isMapExpanded {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        setMapExpanded(false)
                    } label: {
                        Label("Show Summary", systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(
                    item: GPXDocument.storedActivity(id: activity.id, title: activity.displayTitle),
                    preview: SharePreview(activity.displayTitle)
                ) {
                    Label("Share GPX", systemImage: "square.and.arrow.up")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        editedActivityTitle = activity.displayTitle
                        showRenameAlert = true
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    Divider()
                    Button(role: .destructive) {
                        showDeleteConfirmation = true
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            }
        }
        .confirmationDialog("Delete this activity?", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
            Button("Delete Activity", role: .destructive) {
                deleteActivity()
            }
        } message: {
            Text("This removes the activity from RouteTrace on this iPhone. Workouts saved to the Health app are not affected.")
        }
        .alert("Couldn’t Complete Action", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .alert("Rename Activity", isPresented: $showRenameAlert) {
            TextField("Activity Name", text: $editedActivityTitle)
                .textInputAutocapitalization(.sentences)
            Button("Save") { renameActivity() }
                .disabled(editedActivityTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
        // The name being typed lives in the modifier, so a keystroke doesn't redraw this page.
        .modifier(MarkerEditAlert(
            marker: $markerBeingRenamed,
            onRename: renameMarker,
            onDelete: deleteMarker
        ))
        .task(id: activity.id) {
            await load()
        }
    }

    // MARK: - Sections

    /// How far the figures scroll before the map behind them has fully blurred and faded.
    private static let mapFadeDistance: CGFloat = 360

    /// The map stays put behind the page and blurs and fades as the figures scroll up over it,
    /// in the manner of the Fitness app's workout summary. Expanded, it fills the screen.
    private var mapBackground: some View {
        ZStack(alignment: .bottom) {
            Group {
                if let recording {
                    RouteMapPreview(
                        routePoints: plannedRoute,
                        trackPoints: recording.trackPoints,
                        trackZones: recording.workoutZones(for: .heartRate),
                        trackColoring: effectiveTrackColoring,
                        markers: recording.markers ?? [],
                        routeColor: RouteDesign.routeColor.opacity(0.55),
                        interactive: isMapExpanded,
                        // Flat: on 3D terrain the start and finish markers can sink out of view.
                        mapStyle: .hybrid(elevation: .flat, pointsOfInterest: isMapExpanded ? .all : .excludingAll)
                    )
                    // Frame the track in the clear part of the map, above the fade.
                    .safeAreaPadding(.top, 90)
                    .safeAreaPadding(.bottom, isMapExpanded ? 40 : Self.heroFadeHeight)
                } else {
                    Rectangle().fill(.quaternary)
                        .overlay { ProgressView() }
                }
            }
            .overlay {
                if !isMapExpanded {
                    // A fixed blur faded in, rather than re-blurring the live map at a new
                    // radius every frame.
                    MapFadeOverlay(state: mapFade, background: Self.pageBackground)
                }
            }

            if !isMapExpanded {
                // The fade: transparent over the map, solid page background at the bottom.
                LinearGradient(
                    stops: [
                        .init(color: Self.pageBackground.opacity(0), location: 0),
                        .init(color: Self.pageBackground.opacity(0.8), location: 0.35),
                        .init(color: Self.pageBackground.opacity(0.95), location: 0.6),
                        .init(color: Self.pageBackground, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: Self.heroFadeHeight + 80)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: isMapExpanded ? nil : Self.heroHeight)
        .clipped()
        .frame(maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }

    /// The clear top of the page, showing the map behind it, with the headline at its bottom.
    private var heroHeader: some View {
        ZStack(alignment: .bottomLeading) {
            // Taps on the map show it on its own.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { setMapExpanded(true) }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Show activity map")

            heroHeadline
                .padding(.horizontal, 20)
                .padding(.bottom, 4)
        }
        .frame(height: Self.heroHeight)
    }

    private func setMapExpanded(_ expanded: Bool) {
        guard recording != nil else { return }
        withAnimation(.smooth(duration: 0.4)) {
            isMapExpanded = expanded
            if expanded { mapFade.reset() }
        }
    }

    private var heroHeadline: some View {
        VStack(alignment: .leading, spacing: 4) {
            routeLink

            Text(activity.activityKind.displayName)
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            HStack(alignment: .lastTextBaseline) {
                Text(RouteFormatting.distance(summary.distanceMeters))
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .foregroundStyle(MetricPalette.distance)
                    .monospacedDigit()
                Spacer(minLength: 8)
                trackColoringControl
            }

            HStack(spacing: 6) {
                Text(dateRangeText)
                if recording?.isReversed == true {
                    Label("Reversed", systemImage: "arrow.uturn.backward")
                        .labelStyle(.titleAndIcon)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }

    /// Jumps to the route this activity followed, when it's still in the library.
    @ViewBuilder
    private var routeLink: some View {
        let label = Label(activity.routeName, systemImage: "point.bottomleft.forward.to.point.topright.scurvepath")
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
        if let linkedRoute {
            NavigationLink {
                RouteDetailView(route: linkedRoute)
            } label: {
                HStack(spacing: 4) {
                    label
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                }
                .foregroundStyle(MetricPalette.distance)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the route")
        } else {
            label.foregroundStyle(.secondary)
        }
    }

    /// The coloring options this activity has data for.
    private var availableTrackColorings: [TrackColorMetric] {
        Self.availableTrackColorings(zones: recording?.workoutZones(for: .heartRate), ranges: trackRanges)
    }

    private static func availableTrackColorings(
        zones: WorkoutZones?,
        ranges: [TrackColorMetric: ClosedRange<Double>]
    ) -> [TrackColorMetric] {
        TrackColorMetric.allCases.filter { metric in
            switch metric {
            case .heartRateZones: zones != nil
            case .speed, .elevation: ranges[metric] != nil
            case .plain: true
            }
        }
    }

    /// The saved choice, or plain when this activity lacks the data for it.
    private var effectiveTrackColoring: TrackColorMetric {
        availableTrackColorings.contains(trackColoring) ? trackColoring : .plain
    }

    private var trackColoringControl: some View {
        Menu {
            Picker("Color Track By", selection: $trackColoring) {
                ForEach(availableTrackColorings) { metric in
                    Label(metric.displayName, systemImage: metric.systemImage).tag(metric)
                }
            }
        } label: {
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: effectiveTrackColoring.systemImage)
                    Text(effectiveTrackColoring.displayName)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)

                if let range = trackRanges[effectiveTrackColoring] {
                    VStack(spacing: 2) {
                        Capsule()
                            .fill(TrackLevelPalette.gradient(for: effectiveTrackColoring))
                            .frame(width: 110, height: 5)
                        HStack {
                            Text(legendText(range.lowerBound))
                            Spacer(minLength: 4)
                            Text(legendText(range.upperBound))
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(width: 110)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .accessibilityLabel("Color track by \(effectiveTrackColoring.displayName)")
    }

    private func legendText(_ value: Double) -> String {
        switch effectiveTrackColoring {
        case .speed: value > 0.05 ? RouteFormatting.speedOrPace(value, mode: speedDisplayMode) : "Stopped"
        case .elevation: RouteFormatting.elevation(value)
        case .heartRateZones, .plain: ""
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(activity.displayTitle)
                .font(.title3.weight(.semibold))
                .padding(.horizontal, 4)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 18) {
                GridRow {
                    FitnessMetric(title: "Active Time", value: RouteFormatting.duration(summary.movingSeconds), tint: MetricPalette.activeTime)
                    FitnessMetric(title: "Total Time", value: RouteFormatting.duration(summary.totalSeconds), tint: MetricPalette.time)
                }
                GridRow {
                    FitnessMetric(title: "Distance", value: RouteFormatting.distance(summary.distanceMeters), tint: MetricPalette.distance)
                    FitnessMetric(
                        title: speedDisplayMode == .pace ? "Avg. Pace" : "Avg. Speed",
                        value: RouteFormatting.speedOrPace(summary.averageSpeedMetersPerSecond, mode: speedDisplayMode),
                        tint: MetricPalette.pace
                    )
                }
                GridRow {
                    FitnessMetric(title: "Elevation Gain", value: RouteFormatting.elevation(summary.elevationGainMeters), tint: MetricPalette.elevation)
                    FitnessMetric(
                        title: "Avg. Heart Rate",
                        value: summary.averageHeartRateBPM.map { "\(Int($0.rounded())) bpm" } ?? "—",
                        tint: MetricPalette.heartRate
                    )
                }
                GridRow {
                    FitnessMetric(title: "Detours", value: "\(recording?.offRouteEvents.count ?? 0)", tint: MetricPalette.detours)
                    FitnessMetric(title: "Route Completed", value: routeCompletionText, tint: MetricPalette.distance)
                }
            }
            .card(padding: 20)
        }
    }

    private var dateRangeText: String {
        let start = activity.startedAt.formatted(date: .abbreviated, time: .shortened)
        guard let end = activity.endedAt else { return start }
        return "\(start)–\(end.formatted(date: .omitted, time: .shortened))"
    }

    private static let heroHeight: CGFloat = 520
    private static let heroFadeHeight: CGFloat = 220
    private static let pageBackground = Color(.systemGroupedBackground)

    @ViewBuilder
    private var markersSection: some View {
        if let markers = recording?.markers, !markers.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "Markers", systemImage: "mappin.and.ellipse", trailing: "\(markers.count)")
                ForEach(markers) { marker in
                    Button {
                        markerBeingRenamed = marker
                    } label: {
                        markerRow(marker)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Renames or deletes the marker")
                }
            }
            .card()
        }
    }

    private func markerRow(_ marker: ActivityMarker) -> some View {
                    HStack(spacing: 12) {
                        EndpointMarker(kind: .marker)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(marker.name)
                                    .font(.subheadline.weight(.semibold))
                                Image(systemName: "pencil")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                            Text(marker.timestamp.formatted(date: .omitted, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(RouteFormatting.distance(marker.distanceMeters))
                                .font(.subheadline.monospacedDigit())
                            if let altitude = marker.altitudeMeters {
                                Text(RouteFormatting.elevation(altitude))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .contentShape(Rectangle())
    }

    @ViewBuilder
    private var zonesSection: some View {
        ForEach(recording?.workoutZones ?? [], id: \.metric) { zones in
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(
                    title: zones.metric.displayName,
                    systemImage: zones.metric.systemImage,
                    trailing: zones.dominantZoneIndex.map { "Mostly \(WorkoutZones.name(ofZone: $0))" }
                )
                ZoneTimeChart(zones: zones)
                if zones.metric == .heartRate {
                    Text("The map colors your track by these zones.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .card()
        }
    }

    @ViewBuilder
    private var chartsSection: some View {
        let elevation = ProfilePoint.series(from: profile) { $0.altitudeMeters }
        let heartRate = ProfilePoint.series(from: profile) { $0.heartRateBPM }.smoothed(window: 7)

        if elevation.count >= 2 {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "Elevation", systemImage: "mountain.2.fill")
                ProfileChart(points: elevation, color: RouteDesign.trackColor, seriesName: "Elevation", valueUnit: .elevation)
            }
            .card()
        }

        if heartRate.count >= 2 {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(
                    title: "Heart Rate",
                    systemImage: "heart.fill",
                    trailing: heartRateRangeText(heartRate)
                )
                ProfileChart(points: heartRate, color: .red, seriesName: "Heart Rate", valueUnit: .fixed("bpm"), fillsArea: false)
            }
            .card()
        }
    }

    // MARK: - Derived values

    private var routeCompletionText: String {
        guard let recording, let total = plannedRoute.last?.distanceFromStartMeters, total > 0 else { return "—" }
        let progress = ActivityTrackStatistics.routeProgressMeters(
            from: recording.trackPoints,
            fallbackRouteProgress: recording.totalDistanceMeters
        )
        return "\(Int((min(1, progress / total) * 100).rounded()))%"
    }

    private func heartRateRangeText(_ points: [ProfilePoint]) -> String? {
        let values = points.map(\.value)
        guard let min = values.min(), let max = values.max() else { return nil }
        return "\(Int(min.rounded()))–\(Int(max.rounded())) bpm"
    }

    // MARK: - Actions

    private func load() async {
        // Decoded off the main thread, so pushing this screen doesn't stall.
        let decoded = await routeStore.loadRecording(for: activity)

        linkedRoute = try? routeStore.fetchRoute(id: decoded.routeId)
        var liveRoute: RoutePackage?
        if let linkedRoute {
            liveRoute = try? await routeStore.routePackage(for: linkedRoute)
        }
        let planned = decoded.resolvedPlannedRoutePoints(liveRoute: liveRoute)

        let trackPoints = decoded.trackPoints
        let (samples, ranges) = await Task.detached(priority: .userInitiated) {
            var ranges: [TrackColorMetric: ClosedRange<Double>] = [:]
            for metric in [TrackColorMetric.speed, .elevation] {
                ranges[metric] = MetricTrackSegmenter.track(from: trackPoints, metric: metric)?.range
            }
            return (ActivityTrackStatistics.profileSamples(from: trackPoints), ranges)
        }.value

        // Ready the map's lines in the coloring it will open with, so it shows up drawn once
        // rather than empty and then again in another coloring.
        let zones = decoded.workoutZones(for: .heartRate)
        let available = Self.availableTrackColorings(zones: zones, ranges: ranges)
        _ = await RouteMapGeometryCache.shared.prepare(
            routePoints: planned,
            trackPoints: trackPoints,
            trackZones: zones,
            trackColoring: available.contains(trackColoring) ? trackColoring : .plain
        )
        guard !Task.isCancelled else { return }
        plannedRoute = planned
        trackRanges = ranges
        profile = samples
        recording = decoded
    }

    private func deleteActivity() {
        do {
            try routeStore.deleteActivity(activity)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func renameMarker(_ marker: ActivityMarker, to name: String) {
        do {
            recording = try routeStore.renameMarker(marker.id, in: activity, to: name)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteMarker(_ marker: ActivityMarker) {
        do {
            recording = try routeStore.deleteMarker(marker.id, in: activity)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func renameActivity() {
        do {
            try routeStore.renameActivity(for: activity, to: editedActivityTitle)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Scroll-driven fade of the map behind the activity summary.
@MainActor
@Observable
final class MapFadeState {
    /// 0 with the map clear, 1 once the figures have scrolled up over it.
    private(set) var progress: Double = 0

    func update(scrollOffset: CGFloat, fadeDistance: CGFloat) {
        // Steps of 1/60 are smooth to the eye and skip redundant updates while scrolling
        // below the fade or past it.
        let raw = min(1, max(0, Double(scrollOffset / fadeDistance)))
        let stepped = (raw * 60).rounded() / 60
        if stepped != progress { progress = stepped }
    }

    func reset() { progress = 0 }
}

/// Blurs and fades the map as the figures scroll over it.
private struct MapFadeOverlay: View {
    let state: MapFadeState
    let background: Color

    var body: some View {
        let progress = state.progress
        ZStack {
            Rectangle().fill(.regularMaterial)
                .opacity(min(1, progress * 1.6))
            background
                .opacity(progress * 0.9)
        }
        .allowsHitTesting(false)
    }
}

/// Renames or deletes a marker. Keeps the typed name to itself so typing stays fast.
private struct MarkerEditAlert: ViewModifier {
    @Binding var marker: ActivityMarker?
    let onRename: (ActivityMarker, String) -> Void
    let onDelete: (ActivityMarker) -> Void

    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .alert(
                "Marker",
                isPresented: Binding(
                    get: { marker != nil },
                    set: { if !$0 { marker = nil } }
                ),
                presenting: marker
            ) { marker in
                TextField("Marker Name", text: $name)
                    .textInputAutocapitalization(.sentences)
                Button("Save") { onRename(marker, name) }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Delete", role: .destructive) { onDelete(marker) }
                Button("Cancel", role: .cancel) {}
            }
            .onChange(of: marker?.id) {
                name = marker?.name ?? ""
            }
    }
}
