import MapKit
import RouteTraceShared
import SwiftUI

enum ActiveRouteMapOverlay {
    /// The route as map coordinates. Converted once per route and kept, since the live map
    /// asks for them on every location update.
    @MainActor
    static func routeCoordinates(_ route: RoutePackage) -> [CLLocationCoordinate2D] {
        let key = RouteCoordinatesKey(route)
        if let cached = coordinateCache, cached.key == key {
            return cached.coordinates
        }
        let coordinates = route.route.map {
            CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
        }
        coordinateCache = (key, coordinates)
        return coordinates
    }

    private struct RouteCoordinatesKey: Equatable {
        let id: UUID
        let count: Int
        let first: GeoCoordinate?
        let last: GeoCoordinate?

        init(_ route: RoutePackage) {
            id = route.id
            count = route.route.count
            first = route.route.first?.coordinate
            last = route.route.last?.coordinate
        }
    }

    @MainActor private static var coordinateCache: (key: RouteCoordinatesKey, coordinates: [CLLocationCoordinate2D])?

    static func clLocation(_ coordinate: GeoCoordinate) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    @MainActor
    static func actualTrackCoordinates(from viewModel: ActiveRouteViewModel) -> [CLLocationCoordinate2D] {
        viewModel.displayTrack.map(clLocation)
    }

    /// The route split at `progress` metres into the part behind you and the part ahead.
    /// Finds the split by binary search over the cached coordinates rather than walking and
    /// converting the whole route on every location update.
    @MainActor
    static func splitRouteCoordinates(
        _ route: RoutePackage,
        atProgressMeters progress: Double
    ) -> (traveled: [CLLocationCoordinate2D], remaining: [CLLocationCoordinate2D]) {
        let points = route.route
        let coords = routeCoordinates(route)
        guard points.count >= 2, let last = points.last else {
            return progress > 0 ? (coords, []) : ([], coords)
        }
        guard progress < last.distanceFromStartMeters else {
            return (coords, [])
        }

        // The first point beyond the progress.
        var low = 0, high = points.count - 1
        while low < high {
            let mid = (low + high) / 2
            if points[mid].distanceFromStartMeters > progress { high = mid } else { low = mid + 1 }
        }
        let next = low
        guard next > 0 else { return ([], coords) }

        let start = points[next - 1], end = points[next]
        guard progress > start.distanceFromStartMeters else {
            return (Array(coords[..<(next - 1)]), Array(coords[(next - 1)...]))
        }
        let ratio = (progress - start.distanceFromStartMeters) / max(0.001, end.distanceFromStartMeters - start.distanceFromStartMeters)
        let split = CLLocationCoordinate2D(
            latitude: start.latitude + (end.latitude - start.latitude) * ratio,
            longitude: start.longitude + (end.longitude - start.longitude) * ratio
        )
        var traveled = Array(coords[..<next])
        traveled.append(split)
        var remaining = [split]
        remaining.append(contentsOf: coords[next...])
        return (traveled, remaining)
    }

    static func cueSymbol(for kind: RouteCueKind) -> String {
        switch kind {
        case .start: "flag.fill"
        case .finish: "flag.checkered"
        case .continue: "arrow.up"
        case .slightLeft: "arrow.up.left"
        case .slightRight: "arrow.up.right"
        case .turnLeft: "arrow.turn.up.left"
        case .turnRight: "arrow.turn.up.right"
        case .sharpLeft: "arrow.turn.left.up"
        case .sharpRight: "arrow.turn.right.up"
        case .uTurn: "arrow.uturn.up"
        }
    }

    static func shouldRotateCueSymbol(_ kind: RouteCueKind) -> Bool {
        switch kind {
        case .continue, .start, .finish:
            true
        default:
            false
        }
    }

    static func cueMarkerRotation(kind: RouteCueKind, bearing: Double) -> Double {
        if shouldRotateCueSymbol(kind) {
            return bearing
        }
        switch kind {
        case .slightLeft: return 315
        case .slightRight: return 45
        case .turnLeft: return 270
        case .turnRight: return 90
        case .sharpLeft: return 225
        case .sharpRight: return 135
        case .uTurn: return 180
        default: return bearing
        }
    }

    static func resolvedHeadingDegrees(courseDegrees: Double?, fallbackBearing: Double?) -> Double {
        if let course = courseDegrees, course >= 0 {
            return course
        }
        return fallbackBearing ?? 0
    }
}

struct UserHeadingMarker: View {
    /// Direction of travel; the wedge is hidden when unknown (standing still).
    let headingDegrees: Double?
    var size: CGFloat = 18

    private var dotSize: CGFloat { size * 0.55 }
    private var ringSize: CGFloat { size }
    private var wedgeLength: CGFloat { size * 0.38 }
    private var totalSize: CGFloat { ringSize + wedgeLength * 2 }

    var body: some View {
        ZStack {
            if let headingDegrees {
                HeadingWedgeShape()
                    .fill(.white)
                    .frame(width: wedgeLength * 1.1, height: wedgeLength)
                    .offset(y: -(ringSize / 2 + wedgeLength / 2))
                    .rotationEffect(.degrees(headingDegrees))
            }

            Circle()
                .stroke(.white, lineWidth: 2.5)
                .frame(width: ringSize, height: ringSize)

            Circle()
                .fill(.blue)
                .frame(width: dotSize, height: dotSize)
        }
        .frame(width: totalSize, height: totalSize)
    }
}

private struct HeadingWedgeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

struct CueSymbolMarker: View {
    let kind: RouteCueKind
    var bearing: Double = 0
    var symbolSize: CGFloat = 32
    var markerSize: CGFloat = 36
    var showsBackground: Bool = true
    var foregroundColor: Color = .white

    private var rotation: Double {
        ActiveRouteMapOverlay.shouldRotateCueSymbol(kind) ? bearing : 0
    }

    var body: some View {
        Group {
            if showsBackground {
                Image(systemName: ActiveRouteMapOverlay.cueSymbol(for: kind))
                    .font(.system(size: symbolSize, weight: .black))
                    .foregroundStyle(foregroundColor)
                    .padding(markerSize * 0.2)
                    .routeMapOverlayBackground(in: Circle())
                    .overlay {
                        Circle()
                            .stroke(.white, lineWidth: 2)
                    }
            } else {
                Image(systemName: ActiveRouteMapOverlay.cueSymbol(for: kind))
                    .font(.system(size: symbolSize, weight: .black))
                    .foregroundStyle(foregroundColor)
            }
        }
        .rotationEffect(.degrees(rotation))
    }
}

struct TurnArrowMarker: View {
    let kind: RouteCueKind
    let bearing: Double
    var size: CGFloat = 36

    var body: some View {
        CueSymbolMarker(
            kind: kind,
            bearing: bearing,
            symbolSize: size * 0.55,
            markerSize: size
        )
    }
}

struct NavigationGuidanceBar: View {
    let cue: RouteCue
    let distanceMeters: Double?
    let isOffRoute: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            CueSymbolMarker(
                kind: cue.kind,
                symbolSize: 32,
                markerSize: 36,
                showsBackground: false,
                foregroundColor: isOffRoute ? .orange : .primary
            )
            .frame(width: 36)

            VStack(alignment: .leading, spacing: 3) {
                if let distanceMeters {
                    Text(RouteFormatting.distance(distanceMeters))
                        .font(.headline.weight(.bold))
                        .lineLimit(1)
                }

                Text(cue.instruction)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .routeOverlayBackground(in: RoundedRectangle(cornerRadius: 14))
    }
}

struct OutlinedRoutePolyline: MapContent {
    let coordinates: [CLLocationCoordinate2D]
    let color: Color

    var body: some MapContent {
        if coordinates.count >= 2 {
            MapPolyline(coordinates: coordinates)
                .stroke(
                    RouteAppearance.routeOutlineColor,
                    style: StrokeStyle(lineWidth: RouteAppearance.routeOutlineWidth, lineCap: .round, lineJoin: .round)
                )
            MapPolyline(coordinates: coordinates)
                .stroke(
                    color,
                    style: StrokeStyle(lineWidth: RouteAppearance.routeStrokeWidth, lineCap: .round, lineJoin: .round)
                )
        }
    }
}

struct OutlinedRoutePolylines: MapContent {
    let traveled: [CLLocationCoordinate2D]
    let remaining: [CLLocationCoordinate2D]

    var body: some MapContent {
        OutlinedRoutePolyline(coordinates: traveled, color: .green)
        OutlinedRoutePolyline(coordinates: remaining, color: .blue)
    }
}

/// The recorded track with one outline underneath and each speed run in its own color.
struct SpeedColoredTrackPolylines: MapContent {
    let coordinates: [CLLocationCoordinate2D]
    let runs: [LiveSpeedColorRuns.Run]

    var body: some MapContent {
        if coordinates.count >= 2 {
            MapPolyline(coordinates: coordinates)
                .stroke(
                    RouteAppearance.routeOutlineColor,
                    style: StrokeStyle(lineWidth: RouteAppearance.routeOutlineWidth, lineCap: .round, lineJoin: .round)
                )
            ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                MapPolyline(coordinates: Array(coordinates[run.range]))
                    .stroke(
                        RouteAppearance.trackColor(speedLevel: run.level),
                        style: StrokeStyle(lineWidth: RouteAppearance.routeStrokeWidth, lineCap: .round, lineJoin: .round)
                    )
            }
        }
    }
}

/// A spot the user marked during the activity.
struct ActivityMarkerPin: View {
    var size: CGFloat = 14

    var body: some View {
        Circle()
            .fill(.blue)
            .frame(width: size, height: size)
            .overlay(Circle().stroke(.white, lineWidth: 1.5))
            .overlay(
                Image(systemName: "mappin")
                    .font(.system(size: size * 0.55, weight: .bold))
                    .foregroundStyle(.white)
            )
    }
}
