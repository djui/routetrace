import MapKit
import SwiftUI
import RouteTraceShared

/// Planned route (blue) and optional recorded track (green, or in zone colours) on a map,
/// framed to fit.
struct RouteMapPreview: View {
    private let routeCoordinates: [CLLocationCoordinate2D]
    private let trackSegments: [TrackSegment]
    private let trackZones: WorkoutZones?
    private let zoneSegments: [ZonedTrackSegment]
    /// The track split into speed or elevation levels, when coloring by one of those.
    private let leveledTrack: LeveledTrack?
    private let trackColorMetric: TrackColorMetric
    /// Start and finish of what was actually recorded, or of the planned route without a track.
    private let startCoordinate: CLLocationCoordinate2D?
    private let finishCoordinate: CLLocationCoordinate2D?
    private let allCoordinates: [CLLocationCoordinate2D]
    private let isLoop: Bool
    /// Spots marked during the activity.
    private let markers: [ActivityMarker]

    var routeColor: Color = RouteDesign.routeColor
    var trackColor: Color = RouteDesign.trackColor
    var interactive = false
    var mapStyle: MapStyle = .standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll)
    /// Lets callers place map controls (location button, compass) themselves.
    var mapScope: Namespace.ID?
    /// Share of the map's height covered by overlays at the top and bottom, so the route is
    /// framed in the part that stays visible.
    var framingCover: (top: Double, bottom: Double) = (0, 0)
    /// A spot to point out on the route, such as the one inspected on the elevation profile.
    var highlightCoordinate: CLLocationCoordinate2D?

    @State private var cameraPosition: MapCameraPosition = .automatic

    /// With `trackZones`, the track takes the colour of the zone its recorded heart rate was in.
    init(
        routePoints: [RoutePoint],
        trackPoints: [TrackPoint] = [],
        trackZones: WorkoutZones? = nil,
        trackColoring: TrackColorMetric = .heartRateZones,
        markers: [ActivityMarker] = [],
        routeColor: Color = RouteDesign.routeColor,
        trackColor: Color = RouteDesign.trackColor,
        interactive: Bool = false,
        mapStyle: MapStyle = .standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll),
        mapScope: Namespace.ID? = nil,
        framingCover: (top: Double, bottom: Double) = (0, 0),
        highlightCoordinate: CLLocationCoordinate2D? = nil
    ) {
        routeCoordinates = routePoints.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        trackSegments = trackPoints.count >= 2 ? TrackSegmentSplitter.segments(from: trackPoints) : []
        self.trackZones = trackZones
        trackColorMetric = trackColoring
        leveledTrack = MetricTrackSegmenter.track(from: trackPoints, metric: trackColoring)
        if trackColoring == .heartRateZones, let trackZones, trackPoints.count >= 2 {
            zoneSegments = ZonedTrackSegmenter.segments(from: trackPoints, zones: trackZones)
        } else {
            zoneSegments = []
        }
        allCoordinates = routeCoordinates
            + trackPoints.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        // An activity's markers show where it really started and stopped.
        let ends: (GeoCoordinate, GeoCoordinate)? = if trackPoints.count >= 2, let first = trackPoints.first, let last = trackPoints.last {
            (first.coordinate, last.coordinate)
        } else if routePoints.count >= 2, let first = routePoints.first, let last = routePoints.last {
            (first.coordinate, last.coordinate)
        } else {
            nil
        }
        if let (first, last) = ends {
            isLoop = MapMath.haversineMeters(from: first, to: last) < 60
            startCoordinate = CLLocationCoordinate2D(latitude: first.latitude, longitude: first.longitude)
            finishCoordinate = CLLocationCoordinate2D(latitude: last.latitude, longitude: last.longitude)
        } else {
            isLoop = false
            startCoordinate = routeCoordinates.first
            finishCoordinate = nil
        }
        self.markers = markers
        self.routeColor = routeColor
        self.trackColor = trackColor
        self.interactive = interactive
        self.mapStyle = mapStyle
        self.mapScope = mapScope
        self.framingCover = framingCover
        self.highlightCoordinate = highlightCoordinate
    }

    var body: some View {
        Map(position: $cameraPosition, interactionModes: interactive ? .all : [], scope: mapScope) {
            if routeCoordinates.count >= 2 {
                MapPolyline(coordinates: routeCoordinates)
                    .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: Self.routeCasingWidth, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: routeCoordinates)
                    .stroke(routeColor, style: StrokeStyle(lineWidth: Self.routeWidth, lineCap: .round, lineJoin: .round))
            }

            if let leveledTrack {
                trackCasing
                ForEach(Array(leveledTrack.segments.enumerated()), id: \.offset) { _, segment in
                    let coordinates = segment.coordinates.map {
                        CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                    }
                    if let level = segment.level {
                        MapPolyline(coordinates: coordinates)
                            .stroke(
                                TrackLevelPalette.color(level: level, of: leveledTrack.levelCount, metric: trackColorMetric),
                                style: StrokeStyle(lineWidth: Self.trackWidth, lineCap: .round, lineJoin: .round)
                            )
                    } else {
                        MapPolyline(coordinates: coordinates)
                            .stroke(Color.secondary.opacity(0.7), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 5]))
                    }
                }
            } else if zoneSegments.isEmpty {
                ForEach(Array(trackSegments.enumerated()), id: \.offset) { _, segment in
                    let coordinates = segment.coordinates.map {
                        CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                    }
                    if segment.isGapConnector {
                        MapPolyline(coordinates: coordinates)
                            .stroke(Color.secondary.opacity(0.7), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 5]))
                    } else {
                        MapPolyline(coordinates: coordinates)
                            .stroke(trackColor, style: StrokeStyle(lineWidth: Self.trackWidth, lineCap: .round, lineJoin: .round))
                    }
                }
            } else {
                trackCasing
                ForEach(Array(zoneSegments.enumerated()), id: \.offset) { _, segment in
                    let coordinates = segment.coordinates.map {
                        CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                    }
                    if segment.isGapConnector {
                        MapPolyline(coordinates: coordinates)
                            .stroke(Color.secondary.opacity(0.7), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 5]))
                    } else {
                        MapPolyline(coordinates: coordinates)
                            .stroke(zoneColor(for: segment), style: StrokeStyle(lineWidth: Self.trackWidth, lineCap: .round, lineJoin: .round))
                    }
                }
            }

            if let start = startCoordinate {
                Annotation(isLoop ? "Start & Finish" : "Start", coordinate: start, anchor: .center) {
                    EndpointMarker(kind: isLoop ? .loop : .start)
                }
                .annotationTitles(.hidden)
            }

            ForEach(markers) { marker in
                Annotation(
                    marker.name,
                    coordinate: CLLocationCoordinate2D(latitude: marker.coordinate.latitude, longitude: marker.coordinate.longitude),
                    anchor: .center
                ) {
                    EndpointMarker(kind: .marker)
                }
                .annotationTitles(interactive ? .automatic : .hidden)
            }

            if !isLoop, let finish = finishCoordinate {
                Annotation("Finish", coordinate: finish, anchor: .center) {
                    EndpointMarker(kind: .finish)
                }
                .annotationTitles(.hidden)
            }

            if let highlightCoordinate {
                Annotation("Selected", coordinate: highlightCoordinate, anchor: .center) {
                    Circle()
                        .fill(routeColor)
                        .frame(width: 16, height: 16)
                        .overlay(Circle().stroke(.white, lineWidth: 3))
                        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                        .accessibilityHidden(true)
                }
                .annotationTitles(.hidden)
            }

            if interactive {
                // You on the map, matching the marker on the full-screen elevation profile.
                UserAnnotation()
            }
        }
        .mapStyle(mapStyle)
        .mapControlVisibility(interactive ? .automatic : .hidden)
        .onAppear(perform: frameContent)
        .onChange(of: allCoordinates.count) { _, _ in frameContent() }
        .onChange(of: framingCover.top) { _, _ in frameContent() }
        .onChange(of: framingCover.bottom) { _, _ in frameContent() }
    }

    private static let routeWidth: CGFloat = 3
    private static let routeCasingWidth: CGFloat = 5
    private static let trackWidth: CGFloat = 3
    private static let trackCasingWidth: CGFloat = 4.5

    /// A thin light casing under multi-colored tracks keeps them apart from the blue route.
    @MapContentBuilder
    private var trackCasing: some MapContent {
        ForEach(Array(trackSegments.enumerated()), id: \.offset) { _, segment in
            if !segment.isGapConnector {
                MapPolyline(coordinates: segment.coordinates.map {
                    CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                })
                .stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: Self.trackCasingWidth, lineCap: .round, lineJoin: .round))
            }
        }
    }

    private func zoneColor(for segment: ZonedTrackSegment) -> Color {
        guard let trackZones, let zone = segment.zoneIndex else { return trackColor }
        return trackZones.color(forZone: zone)
    }

    private func frameContent() {
        guard let first = allCoordinates.first else { return }

        guard allCoordinates.count > 1 else {
            cameraPosition = .region(MKCoordinateRegion(center: first, latitudinalMeters: 800, longitudinalMeters: 800))
            return
        }

        var rect = MKMapRect.null
        for coordinate in allCoordinates {
            let point = MKMapPoint(coordinate)
            rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 0.1, height: 0.1))
        }
        // Pad by the larger side so north-south routes don't touch the edges.
        let padding = max(rect.size.width, rect.size.height) * 0.18
        rect = rect.insetBy(dx: -padding, dy: -padding)

        // Grow the rect under the covered bands (map y grows southward), so the route sits
        // in the visible part between them.
        let top = min(max(framingCover.top, 0), 0.45)
        let bottom = min(max(framingCover.bottom, 0), 0.45)
        if top + bottom > 0 {
            let height = rect.size.height / (1 - top - bottom)
            rect = MKMapRect(
                x: rect.origin.x,
                y: rect.origin.y - height * top,
                width: rect.size.width,
                height: height
            )
        }
        cameraPosition = .rect(rect)
    }
}

struct EndpointMarker: View {
    enum Kind { case start, finish, loop, marker }
    let kind: Kind

    var body: some View {
        ZStack {
            Circle()
                .fill(fill)
                .frame(width: 22, height: 22)
                .overlay(Circle().stroke(.white, lineWidth: 2.5))
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
        }
        .accessibilityHidden(true)
    }

    private var fill: Color {
        switch kind {
        case .start, .loop: .green
        case .finish: .red
        case .marker: .blue
        }
    }

    private var symbol: String {
        switch kind {
        case .start: "play.fill"
        case .finish: "flag.checkered"
        case .loop: "arrow.triangle.2.circlepath"
        case .marker: "mappin"
        }
    }
}

/// Full-screen map with standard map controls and a style switch. For a planned route, a panel
/// at the bottom shows its elevation profile and, once your location is known, where you are on
/// it with the distance and climbing done and left.
struct RouteMapFullscreenView: View {
    @Environment(\.dismiss) private var dismiss
    @Namespace private var mapScope

    let title: String
    let subtitle: String
    let routePoints: [RoutePoint]
    let trackPoints: [TrackPoint]
    var trackZones: WorkoutZones?
    var trackColoring: TrackColorMetric = .heartRateZones
    /// The route's stored climbing, so the panel agrees with the totals shown elsewhere.
    var elevationGainMeters: Double?
    var elevationLossMeters: Double?

    @State private var style: Style = .standard
    @State private var progress: RouteProgressEstimate?
    @State private var isPanelExpanded = true
    @State private var mapHeight: CGFloat = 0
    @State private var topBarHeight: CGFloat = 0
    /// Where the panel starts, in screen points from the top.
    @State private var panelTop: CGFloat = 0
    /// The spot inspected on the elevation profile, in metres along the route.
    @State private var scrubbedDistance: Double?

    enum Style: String, CaseIterable, Identifiable {
        case standard = "Standard"
        case satellite = "Satellite"
        var id: String { rawValue }

        var mapStyle: MapStyle {
            switch self {
            // Flat: on 3D terrain the start and finish markers can sink out of view.
            case .standard: .standard(elevation: .flat, emphasis: .muted)
            case .satellite: .hybrid(elevation: .flat)
            }
        }
    }

    /// A recorded activity already has its own detail screen; the panel is for planning and
    /// following a route.
    private var showsRoutePanel: Bool {
        trackPoints.isEmpty && routePoints.count >= 2
    }

    private var framingCover: (top: Double, bottom: Double) {
        guard mapHeight > 0 else { return (0, 0) }
        let bottom = showsRoutePanel && panelTop > 0 ? (mapHeight - panelTop) / mapHeight : 0
        return (Double(topBarHeight / mapHeight), Double(bottom))
    }

    var body: some View {
        RouteMapPreview(
            routePoints: routePoints,
            trackPoints: trackPoints,
            trackZones: trackZones,
            trackColoring: trackColoring,
            interactive: true,
            mapStyle: style.mapStyle,
            mapScope: mapScope,
            framingCover: framingCover,
            highlightCoordinate: scrubbedDistance.flatMap(routeCoordinate(atDistance:))
        )
        .id(style)
        .mapControls {
            MapScaleView()
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { mapHeight = $0 }
        .ignoresSafeArea()
        .safeAreaInset(edge: .top) {
            topBar
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { topBarHeight = $0 }
        }
        .safeAreaInset(edge: .bottom) {
            if showsRoutePanel {
                RouteProgressPanel(
                    routePoints: routePoints,
                    gainMeters: elevationGainMeters,
                    lossMeters: elevationLossMeters,
                    progress: progress,
                    isExpanded: $isPanelExpanded,
                    onScrub: { scrubbedDistance = $0 }
                )
                .padding(.horizontal, 10)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top in
                    // Only frame around the full panel; collapsing it later shouldn't move the map.
                    if isPanelExpanded { panelTop = top }
                }
            }
        }
        .mapScope(mapScope)
        .task {
            guard showsRoutePanel else { return }
            await followLocation()
        }
    }

    private var topBar: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            Spacer(minLength: 0)

            VStack(spacing: 10) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Close")

                Menu {
                    Picker("Map Style", selection: $style) {
                        ForEach(Style.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }
                } label: {
                    Image(systemName: "square.2.layers.3d")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Map Style")

                MapUserLocationButton(scope: mapScope)
                    .buttonBorderShape(.circle)
                MapCompass(scope: mapScope)
            }
        }
        .padding(.horizontal)
    }

    /// The point `distance` metres along the route, between the two route points around it.
    private func routeCoordinate(atDistance distance: Double) -> CLLocationCoordinate2D? {
        guard let first = routePoints.first else { return nil }
        guard let upper = routePoints.firstIndex(where: { $0.distanceFromStartMeters >= distance }) else {
            return routePoints.last.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        }
        guard upper > 0 else { return CLLocationCoordinate2D(latitude: first.latitude, longitude: first.longitude) }
        let a = routePoints[upper - 1], b = routePoints[upper]
        let span = b.distanceFromStartMeters - a.distanceFromStartMeters
        let t = span > 0 ? (distance - a.distanceFromStartMeters) / span : 0
        return CLLocationCoordinate2D(
            latitude: a.latitude + (b.latitude - a.latitude) * t,
            longitude: a.longitude + (b.longitude - a.longitude) * t
        )
    }

    /// Places you on the route as you move. Uses the location permission the app already has;
    /// without it the panel just shows the route's totals.
    private func followLocation() async {
        do {
            for try await update in CLLocationUpdate.liveUpdates(.fitness) {
                guard let location = update.location, location.horizontalAccuracy >= 0 else { continue }
                let coordinate = GeoCoordinate(
                    latitude: location.coordinate.latitude,
                    longitude: location.coordinate.longitude
                )
                let route = routePoints
                let estimate = await Task.detached(priority: .utility) {
                    RouteProgressEstimate.estimate(for: coordinate, on: route)
                }.value
                withAnimation(.snappy) { progress = estimate }
            }
        } catch {
            // Location unavailable: keep showing the route totals.
        }
    }
}

/// The route's elevation profile with its totals and, when you are near it, your position and
/// what is left to the finish.
struct RouteProgressPanel: View {
    let routePoints: [RoutePoint]
    let progress: RouteProgressEstimate?
    @Binding var isExpanded: Bool
    /// Told the distance inspected on the profile while you drag across it, and nil after.
    var onScrub: ((Double?) -> Void)?

    /// Further than this and you are not on the route, so there is no "you are here".
    static let onRouteToleranceMeters: Double = 300

    private let profile: [ProfilePoint]
    private let totals: (gain: Double, loss: Double)
    private let totalDistance: Double

    init(
        routePoints: [RoutePoint],
        gainMeters: Double? = nil,
        lossMeters: Double? = nil,
        progress: RouteProgressEstimate?,
        isExpanded: Binding<Bool>,
        onScrub: ((Double?) -> Void)? = nil
    ) {
        self.routePoints = routePoints
        self.progress = progress
        _isExpanded = isExpanded
        self.onScrub = onScrub
        profile = ProfilePoint.elevation(from: routePoints)
        let elevations = routePoints.compactMap(\.elevationMeters)
        let gainLoss = ElevationStatistics.gainAndLoss(
            of: elevations,
            thresholdMeters: ElevationStatistics.routeThresholdMeters
        )
        totals = (gainMeters ?? gainLoss.gain, lossMeters ?? gainLoss.loss)
        totalDistance = routePoints.last?.distanceFromStartMeters ?? 0
    }

    private var onRouteProgress: RouteProgressEstimate? {
        guard let progress, progress.distanceFromRouteMeters <= Self.onRouteToleranceMeters else { return nil }
        return progress
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy) { isExpanded.toggle() }
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 6) {
                        statLine(
                            symbol: "point.topleft.down.to.point.bottomright.curvepath",
                            tint: RouteDesign.routeColor,
                            distance: totalDistance,
                            gain: totals.gain,
                            loss: totals.loss,
                            extra: nil
                        )
                        .accessibilityLabel("Route")
                        progressLine
                    }
                    Spacer(minLength: 0)
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isExpanded ? "Hides the elevation profile" : "Shows the elevation profile")

            if isExpanded, profile.count >= 2 {
                ProfileChart(
                    points: profile,
                    color: .green,
                    seriesName: "Elevation",
                    valueUnit: .elevation,
                    height: 140,
                    markerDistanceMeters: onRouteProgress?.distanceAlongMeters,
                    onSelectionChange: onScrub
                )
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(16)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    @ViewBuilder
    private var progressLine: some View {
        if let progress = onRouteProgress {
            statLine(
                symbol: "flag.checkered",
                tint: .red,
                distance: progress.distanceRemainingMeters,
                gain: progress.gainRemainingMeters,
                loss: progress.lossRemainingMeters,
                extra: "to finish"
            )
            .accessibilityLabel("To the finish")
        } else if let progress {
            Label(
                "\(RouteFormatting.distance(progress.distanceFromRouteMeters)) from the route",
                systemImage: "location.slash"
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }

    private func statLine(
        symbol: String,
        tint: Color,
        distance: Double,
        gain: Double,
        loss: Double,
        extra: String?
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .frame(width: 20)
            Text(RouteFormatting.distance(distance))
            Label(RouteFormatting.elevation(gain), systemImage: "arrow.up.right")
                .labelStyle(CompactStatLabelStyle())
            Label(RouteFormatting.elevation(loss), systemImage: "arrow.down.right")
                .labelStyle(CompactStatLabelStyle())
            if let extra {
                Text(extra)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline.weight(.medium).monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .accessibilityElement(children: .combine)
    }
}

private struct CompactStatLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) {
            configuration.icon
                .foregroundStyle(.secondary)
                .imageScale(.small)
            configuration.title
        }
    }
}

/// Colors for speed and elevation levels: red for slow up to green for fast, as in workout apps,
/// and teal for low up to red for high ground.
enum TrackLevelPalette {
    static func color(level: Int, of count: Int, metric: TrackColorMetric) -> Color {
        let fraction = count > 1 ? Double(level) / Double(count - 1) : 0
        return color(fraction: fraction, metric: metric)
    }

    static func color(fraction: Double, metric: TrackColorMetric) -> Color {
        let hue: Double = switch metric {
        case .elevation: 0.5 * (1 - fraction)
        default: 0.33 * fraction
        }
        return Color(hue: hue, saturation: 0.85, brightness: 0.92)
    }

    static func gradient(for metric: TrackColorMetric) -> LinearGradient {
        LinearGradient(
            colors: stride(from: 0.0, through: 1.0, by: 0.25).map { color(fraction: $0, metric: metric) },
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}
