import Foundation

/// Distance and climbing done and left along a planned route for a position, as route apps show
/// it next to an elevation profile while you look at the map.
public struct RouteProgressEstimate: Sendable, Equatable {
    /// How far along the route the position projects, in metres.
    public let distanceAlongMeters: Double
    /// How far the position is from the route, in metres.
    public let distanceFromRouteMeters: Double
    public let distanceRemainingMeters: Double
    public let gainDoneMeters: Double
    public let lossDoneMeters: Double
    public let gainRemainingMeters: Double
    public let lossRemainingMeters: Double

    /// Projects `location` onto the whole route (no navigation history to keep it continuous, so
    /// where the route passes a spot twice the earlier pass wins).
    public static func estimate(for location: GeoCoordinate, on route: [RoutePoint]) -> RouteProgressEstimate? {
        guard route.count >= 2,
              let nearest = MapMath.nearestPointOnPolyline(
                  to: location,
                  route: route,
                  searchStartIndex: 0,
                  searchWindow: route.count,
                  preferEarliestWithinMeters: 15
              )
        else { return nil }

        let total = route.last?.distanceFromStartMeters ?? 0
        let along = min(max(nearest.distanceAlongRouteMeters, 0), total)
        let split = min(nearest.segmentIndex + 1, route.count)
        let done = ElevationStatistics.gainAndLoss(
            of: route[..<split].compactMap(\.elevationMeters),
            thresholdMeters: ElevationStatistics.routeThresholdMeters
        )
        let remaining = ElevationStatistics.gainAndLoss(
            of: route[nearest.segmentIndex...].compactMap(\.elevationMeters),
            thresholdMeters: ElevationStatistics.routeThresholdMeters
        )
        return RouteProgressEstimate(
            distanceAlongMeters: along,
            distanceFromRouteMeters: nearest.distanceMeters,
            distanceRemainingMeters: max(total - along, 0),
            gainDoneMeters: done.gain,
            lossDoneMeters: done.loss,
            gainRemainingMeters: remaining.gain,
            lossRemainingMeters: remaining.loss
        )
    }
}
