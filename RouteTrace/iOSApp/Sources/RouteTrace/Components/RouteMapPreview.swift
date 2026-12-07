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
        mapScope: Namespace.ID? = nil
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
        }
        .mapStyle(mapStyle)
        .mapControlVisibility(interactive ? .automatic : .hidden)
        .onAppear(perform: frameContent)
        .onChange(of: allCoordinates.count) { _, _ in frameContent() }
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
        cameraPosition = .rect(rect.insetBy(dx: -padding, dy: -padding))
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

/// Full-screen map with standard map controls and a style switch.
struct RouteMapFullscreenView: View {
    @Environment(\.dismiss) private var dismiss
    @Namespace private var mapScope

    let title: String
    let subtitle: String
    let routePoints: [RoutePoint]
    let trackPoints: [TrackPoint]
    var trackZones: WorkoutZones?
    var trackColoring: TrackColorMetric = .heartRateZones

    @State private var style: Style = .standard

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

    var body: some View {
        RouteMapPreview(
            routePoints: routePoints,
            trackPoints: trackPoints,
            trackZones: trackZones,
            trackColoring: trackColoring,
            interactive: true,
            mapStyle: style.mapStyle,
            mapScope: mapScope
        )
        .id(style)
        .mapControls {
            MapScaleView()
        }
        .ignoresSafeArea()
        .safeAreaInset(edge: .top) {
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
        .mapScope(mapScope)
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
