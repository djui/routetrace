import Foundation

/// A route drawn by hand: the points the user placed, and the path between each pair of them.
///
/// Each leg runs from one waypoint to the next and includes both ends. A leg starts as a
/// straight line and can be replaced by a path that follows roads once one is known.
public struct RouteSketch: Sendable, Equatable {
    public private(set) var waypoints: [GeoCoordinate] = []
    /// `legs[i]` joins `waypoints[i]` to `waypoints[i + 1]`.
    public private(set) var legs: [[GeoCoordinate]] = []

    public init() {}

    public var isEmpty: Bool { waypoints.isEmpty }

    /// At least two points are needed for a route.
    public var canSave: Bool { waypoints.count >= 2 }

    /// Adds a point at the end, joined to the previous one by a straight leg.
    public mutating func append(_ coordinate: GeoCoordinate) {
        if let last = waypoints.last {
            legs.append([last, coordinate])
        }
        waypoints.append(coordinate)
    }

    /// Removes the last point and the leg leading to it.
    public mutating func removeLast() {
        guard !waypoints.isEmpty else { return }
        waypoints.removeLast()
        if !legs.isEmpty { legs.removeLast() }
    }

    public mutating func removeAll() {
        waypoints.removeAll()
        legs.removeAll()
    }

    /// Moves a point. The legs on either side become straight until they are routed again.
    public mutating func moveWaypoint(at index: Int, to coordinate: GeoCoordinate) {
        guard waypoints.indices.contains(index) else { return }
        waypoints[index] = coordinate
        if index > 0 {
            legs[index - 1] = [waypoints[index - 1], coordinate]
        }
        if index < legs.count {
            legs[index] = [coordinate, waypoints[index + 1]]
        }
    }

    /// Swaps in a path for one leg, as long as that leg still joins the same two points.
    /// Returns false when the points moved in the meantime and the path no longer applies.
    @discardableResult
    public mutating func setLeg(at index: Int, path: [GeoCoordinate], from start: GeoCoordinate, to end: GeoCoordinate) -> Bool {
        guard legs.indices.contains(index),
              waypoints[index] == start,
              waypoints[index + 1] == end,
              path.count >= 2 else { return false }
        // Pin the ends to the user's points so legs meet exactly.
        var pinned = path
        pinned[0] = start
        pinned[pinned.count - 1] = end
        legs[index] = pinned
        return true
    }

    /// The whole line, with the shared point between two legs listed once.
    public var path: [GeoCoordinate] {
        guard let first = waypoints.first else { return [] }
        var result = [first]
        for leg in legs {
            result.append(contentsOf: leg.dropFirst())
        }
        return result
    }

    public var distanceMeters: Double {
        let points = path
        guard points.count >= 2 else { return 0 }
        return zip(points, points.dropFirst()).reduce(0) { total, pair in
            total + MapMath.haversineMeters(from: pair.0, to: pair.1)
        }
    }

    /// The straight-line distance from the last point back to the first.
    public var distanceToStartMeters: Double {
        guard let first = waypoints.first, let last = waypoints.last else { return 0 }
        return MapMath.haversineMeters(from: last, to: first)
    }

    public func gpxPoints() -> [ParsedGPXPoint] {
        path.map { ParsedGPXPoint(latitude: $0.latitude, longitude: $0.longitude, elevationMeters: nil, timestamp: nil) }
    }

    /// The route as a GPX track, ready for the same import as a downloaded file.
    public func gpxData(name: String) -> Data {
        Data(GPXExporter.exportTrack(name: name, points: gpxPoints()).utf8)
    }
}
