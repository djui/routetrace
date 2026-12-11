import Foundation
import MapKit
import RouteTraceShared

/// Everything `RouteMapPreview` draws, prepared once off the main thread.
///
/// The map used to split, color and convert the whole track in its initializer and convert every
/// segment again on each redraw, so opening a map, scrubbing the profile or any change in the
/// screen around it re-did all of that work on the main thread. Lines are also thinned to what
/// can be seen: a GPS track has a point every few metres, far more than the map can show.
struct RouteMapGeometry: @unchecked Sendable {
    enum LineStyle: Hashable {
        /// The plain track color.
        case track
        /// A dashed connector across a gap in the recording.
        case gap
        /// A speed or elevation level, 0 up to `levelCount - 1`.
        case level(Int)
        /// A heart-rate zone; nil when the zone is unknown.
        case zone(Int?)
    }

    struct Line {
        let coordinates: [CLLocationCoordinate2D]
        let style: LineStyle
    }

    let route: [CLLocationCoordinate2D]
    /// The track's continuous runs, for the light casing under multi-colored tracks.
    let trackCasing: [[CLLocationCoordinate2D]]
    let trackLines: [Line]
    /// Whether the track lines are colored (levels or zones) and need the casing.
    let isTrackColored: Bool
    let levelCount: Int
    let start: CLLocationCoordinate2D?
    let finish: CLLocationCoordinate2D?
    let isLoop: Bool
    /// The bounds of everything drawn; nil without coordinates.
    let bounds: MKMapRect?
    /// The only coordinate, when there is just one.
    let singleCoordinate: CLLocationCoordinate2D?

    /// Thinning tolerance. Below what can be told apart even zoomed in to street level.
    static let simplificationToleranceMeters: Double = 1.5

    static func make(
        routePoints: [RoutePoint],
        trackPoints: [TrackPoint],
        trackZones: WorkoutZones?,
        trackColoring: TrackColorMetric
    ) -> RouteMapGeometry {
        let routeCoordinates = routePoints.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        let route = simplified(routeCoordinates)

        var lines: [Line] = []
        var casing: [[CLLocationCoordinate2D]] = []
        var isColored = false
        var levelCount = 0

        if trackPoints.count >= 2 {
            let segments = TrackSegmentSplitter.segments(from: trackPoints)
            if let leveled = MetricTrackSegmenter.track(from: trackPoints, metric: trackColoring) {
                isColored = true
                levelCount = leveled.levelCount
                lines = leveled.segments.map { segment in
                    Line(
                        coordinates: simplified(segment.coordinates.map(coordinate)),
                        style: segment.level.map(LineStyle.level) ?? .gap
                    )
                }
            } else if trackColoring == .heartRateZones, let trackZones {
                let zoned = ZonedTrackSegmenter.segments(from: trackPoints, zones: trackZones)
                if !zoned.isEmpty {
                    isColored = true
                    lines = zoned.map { segment in
                        Line(
                            coordinates: simplified(segment.coordinates.map(coordinate)),
                            style: segment.isGapConnector ? .gap : .zone(segment.zoneIndex)
                        )
                    }
                }
            }
            if !isColored {
                lines = segments.map { segment in
                    Line(
                        coordinates: simplified(segment.coordinates.map(coordinate)),
                        style: segment.isGapConnector ? .gap : .track
                    )
                }
            } else {
                casing = segments.filter { !$0.isGapConnector }.map { simplified($0.coordinates.map(coordinate)) }
            }
        }

        // An activity's markers show where it really started and stopped.
        let ends: (GeoCoordinate, GeoCoordinate)? = if trackPoints.count >= 2, let first = trackPoints.first, let last = trackPoints.last {
            (first.coordinate, last.coordinate)
        } else if routePoints.count >= 2, let first = routePoints.first, let last = routePoints.last {
            (first.coordinate, last.coordinate)
        } else {
            nil
        }
        let start: CLLocationCoordinate2D?
        let finish: CLLocationCoordinate2D?
        let isLoop: Bool
        if let (first, last) = ends {
            isLoop = MapMath.haversineMeters(from: first, to: last) < 60
            start = coordinate(first)
            finish = coordinate(last)
        } else {
            isLoop = false
            start = routeCoordinates.first
            finish = nil
        }

        var rect = MKMapRect.null
        var count = 0
        var single: CLLocationCoordinate2D?
        func include(_ coordinate: CLLocationCoordinate2D) {
            let point = MKMapPoint(coordinate)
            rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 0.1, height: 0.1))
            count += 1
            single = coordinate
        }
        // The bounds of the thinned lines equal those of the full ones: thinning keeps extremes
        // within the tolerance.
        route.forEach(include)
        for line in lines { line.coordinates.forEach(include) }

        return RouteMapGeometry(
            route: route,
            trackCasing: casing,
            trackLines: lines,
            isTrackColored: isColored,
            levelCount: levelCount,
            start: start,
            finish: finish,
            isLoop: isLoop,
            bounds: count > 1 ? rect : nil,
            singleCoordinate: count == 1 ? single : nil
        )
    }

    private static func coordinate(_ geo: GeoCoordinate) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: geo.latitude, longitude: geo.longitude)
    }

    /// Ramer–Douglas–Peucker in map points, iterative so long tracks can't overflow the stack.
    static func simplified(
        _ coordinates: [CLLocationCoordinate2D],
        toleranceMeters: Double = simplificationToleranceMeters
    ) -> [CLLocationCoordinate2D] {
        guard coordinates.count > 2 else { return coordinates }
        let points = coordinates.map(MKMapPoint.init)
        let latitude = coordinates[coordinates.count / 2].latitude
        let tolerance = toleranceMeters * MKMapPointsPerMeterAtLatitude(latitude)
        let toleranceSquared = tolerance * tolerance

        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var stack: [(Int, Int)] = [(0, points.count - 1)]

        while let (first, last) = stack.popLast() {
            guard last > first + 1 else { continue }
            let a = points[first], b = points[last]
            let dx = b.x - a.x, dy = b.y - a.y
            let lengthSquared = dx * dx + dy * dy
            var maxDistance = 0.0
            var maxIndex = first
            for index in (first + 1) ..< last {
                let p = points[index]
                let distanceSquared: Double
                if lengthSquared == 0 {
                    distanceSquared = (p.x - a.x) * (p.x - a.x) + (p.y - a.y) * (p.y - a.y)
                } else {
                    let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
                    let px = a.x + t * dx - p.x, py = a.y + t * dy - p.y
                    distanceSquared = px * px + py * py
                }
                if distanceSquared > maxDistance {
                    maxDistance = distanceSquared
                    maxIndex = index
                }
            }
            if maxDistance > toleranceSquared {
                keep[maxIndex] = true
                stack.append((first, maxIndex))
                stack.append((maxIndex, last))
            }
        }

        var result: [CLLocationCoordinate2D] = []
        result.reserveCapacity(points.count / 2)
        for index in coordinates.indices where keep[index] {
            result.append(coordinates[index])
        }
        return result
    }
}

extension RouteMapGeometry {
    /// Identifies the inputs cheaply: counts, a sample of points spread over each series, and
    /// the coloring. Two different series with the same samples are not a practical concern.
    struct Key: Hashable, Sendable {
        let routeCount: Int
        let trackCount: Int
        let fingerprint: Int
        let coloring: TrackColorMetric
        let zones: WorkoutZones?

        init(routePoints: [RoutePoint], trackPoints: [TrackPoint], trackZones: WorkoutZones?, trackColoring: TrackColorMetric) {
            routeCount = routePoints.count
            trackCount = trackPoints.count
            var hasher = Hasher()
            Self.sample(routePoints.count) { index in
                hasher.combine(routePoints[index].latitude)
                hasher.combine(routePoints[index].longitude)
            }
            Self.sample(trackPoints.count) { index in
                hasher.combine(trackPoints[index].latitude)
                hasher.combine(trackPoints[index].longitude)
                hasher.combine(trackPoints[index].timestamp)
            }
            fingerprint = hasher.finalize()
            coloring = trackPoints.count >= 2 ? trackColoring : .plain
            zones = trackPoints.count >= 2 && trackColoring == .heartRateZones ? trackZones : nil
        }

        private static func sample(_ count: Int, _ body: (Int) -> Void) {
            guard count > 0 else { return }
            let samples = min(count, 48)
            for step in 0 ..< samples {
                body(samples == 1 ? 0 : step * (count - 1) / (samples - 1))
            }
        }
    }
}

/// Recently drawn maps, so the full-screen map opens with what the small one already prepared.
final class RouteMapGeometryCache: @unchecked Sendable {
    static let shared = RouteMapGeometryCache()

    private let lock = NSLock()
    private var entries: [RouteMapGeometry.Key: RouteMapGeometry] = [:]
    private var order: [RouteMapGeometry.Key] = []
    private let limit = 16

    func geometry(for key: RouteMapGeometry.Key) -> RouteMapGeometry? {
        lock.withLock { entries[key] }
    }

    func store(_ geometry: RouteMapGeometry, for key: RouteMapGeometry.Key) {
        lock.withLock {
            if entries.updateValue(geometry, forKey: key) == nil {
                order.append(key)
                if order.count > limit {
                    entries[order.removeFirst()] = nil
                }
            }
        }
    }

    /// Prepares and caches the geometry off the main thread.
    func prepare(
        routePoints: [RoutePoint],
        trackPoints: [TrackPoint] = [],
        trackZones: WorkoutZones? = nil,
        trackColoring: TrackColorMetric = .heartRateZones
    ) async -> RouteMapGeometry {
        let key = RouteMapGeometry.Key(
            routePoints: routePoints,
            trackPoints: trackPoints,
            trackZones: trackZones,
            trackColoring: trackColoring
        )
        if let cached = geometry(for: key) { return cached }
        let geometry = await Task.detached(priority: .userInitiated) {
            RouteMapGeometry.make(
                routePoints: routePoints,
                trackPoints: trackPoints,
                trackZones: trackZones,
                trackColoring: trackColoring
            )
        }.value
        store(geometry, for: key)
        return geometry
    }
}
