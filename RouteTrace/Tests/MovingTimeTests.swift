import XCTest
@testable import RouteTraceShared

final class MovingTimeTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func point(_ seconds: TimeInterval, northMeters: Double, speed: Double? = nil) -> TrackPoint {
        TrackPoint(
            timestamp: start.addingTimeInterval(seconds),
            latitude: 45 + northMeters / 111_320,
            longitude: 7,
            horizontalAccuracyMeters: 5,
            speedMetersPerSecond: speed
        )
    }

    func testCountsMovingIntervalsOnly() {
        let points = [
            point(0, northMeters: 0),
            point(10, northMeters: 20),   // 2 m/s: moving
            point(20, northMeters: 40),   // moving
            point(50, northMeters: 41),   // standing still
            point(60, northMeters: 61),   // moving
            point(300, northMeters: 80)   // after a pause: gap too long
        ]
        XCTAssertEqual(MovingTime.seconds(in: points, activity: .running), 30, accuracy: 0.001)
    }

    func testPrefersReportedSpeedOverJitter() {
        let points = [
            point(0, northMeters: 0, speed: 0),
            point(2, northMeters: 8, speed: 0.1)  // 4 m/s of GPS jitter while standing
        ]
        XCTAssertEqual(MovingTime.seconds(in: points, activity: .running), 0)
    }

    func testHikingCountsSlowClimbing() {
        let points = [point(0, northMeters: 0), point(20, northMeters: 8)] // 0.4 m/s
        XCTAssertEqual(MovingTime.seconds(in: points, activity: .hiking), 20, accuracy: 0.001)
        XCTAssertEqual(MovingTime.seconds(in: points, activity: .running), 0)
    }

    func testLiveStatisticsMatchBatch() {
        let points = [point(0, northMeters: 0), point(10, northMeters: 20), point(40, northMeters: 21), point(50, northMeters: 41)]
        let live = LiveTrackStatistics(rebuildingFrom: points, activity: .running)
        XCTAssertEqual(live.movingSeconds, MovingTime.seconds(in: points, activity: .running), accuracy: 0.001)
    }

    func testHikingIsSelectable() {
        XCTAssertTrue(ActivityKind.allCases.contains(.hiking))
        XCTAssertEqual(ActivityKind(rawValue: "hiking"), .hiking)
    }
}
