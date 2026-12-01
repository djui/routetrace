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
    @State private var isMapFullscreenPresented = false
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
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                heroMap
                VStack(alignment: .leading, spacing: 16) {
                    summaryCard
                    zonesSection
                    chartsSection
                }
                .padding(.horizontal)
            }
            .padding(.bottom, 28)
        }
        .ignoresSafeArea(edges: .top)
        .background(Self.pageBackground)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationTitle(activity.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The title is in the hero; an empty principal keeps the bar clear over the map.
            ToolbarItem(placement: .principal) { Text(verbatim: "") }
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
        .fullScreenCover(isPresented: $isMapFullscreenPresented) {
            RouteMapFullscreenView(
                title: activity.displayTitle,
                subtitle: "\(RouteFormatting.distance(summary.distanceMeters)) · \(RouteFormatting.duration(summary.elapsedSeconds))",
                routePoints: plannedRoute,
                trackPoints: recording?.trackPoints ?? [],
                trackZones: recording?.workoutZones(for: .heartRate),
                trackColoring: effectiveTrackColoring
            )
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
        .task(id: activity.id) {
            await load()
        }
    }

    // MARK: - Sections

    /// Full-bleed map that fades into the page, with the headline figures over its lower edge,
    /// in the manner of the Fitness app's workout summary.
    private var heroMap: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let recording {
                    RouteMapPreview(
                        routePoints: plannedRoute,
                        trackPoints: recording.trackPoints,
                        trackZones: recording.workoutZones(for: .heartRate),
                        trackColoring: effectiveTrackColoring,
                        routeColor: RouteDesign.routeColor.opacity(0.55),
                        // Flat: on 3D terrain the start and finish markers can sink out of view.
                        mapStyle: .hybrid(elevation: .flat, pointsOfInterest: .excludingAll)
                    )
                    // Frame the track in the clear part of the map, above the fade.
                    .safeAreaPadding(.top, 90)
                    .safeAreaPadding(.bottom, Self.heroFadeHeight)
                } else {
                    Rectangle().fill(.quaternary)
                        .overlay { ProgressView() }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { isMapFullscreenPresented = true }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Show activity map")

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

            heroHeadline
                .padding(.horizontal, 20)
                .padding(.bottom, 4)
        }
        .frame(height: Self.heroHeight)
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
        TrackColorMetric.allCases.filter { metric in
            switch metric {
            case .heartRateZones: recording?.workoutZones(for: .heartRate) != nil
            case .speed, .elevation: trackRanges[metric] != nil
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
        let decoded = routeStore.recording(for: activity)
        recording = decoded

        linkedRoute = try? routeStore.fetchRoute(id: decoded.routeId)
        let liveRoute = linkedRoute.flatMap { try? routeStore.loadRoutePackage(for: $0) }
        plannedRoute = decoded.resolvedPlannedRoutePoints(liveRoute: liveRoute)

        let trackPoints = decoded.trackPoints
        (profile, trackRanges) = await Task.detached(priority: .userInitiated) {
            var ranges: [TrackColorMetric: ClosedRange<Double>] = [:]
            for metric in [TrackColorMetric.speed, .elevation] {
                ranges[metric] = MetricTrackSegmenter.track(from: trackPoints, metric: metric)?.range
            }
            return (ActivityTrackStatistics.profileSamples(from: trackPoints), ranges)
        }.value
    }

    private func deleteActivity() {
        do {
            try routeStore.deleteActivity(activity)
            dismiss()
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
