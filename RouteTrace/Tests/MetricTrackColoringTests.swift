import XCTest
@testable import RouteTraceShared

final class MetricTrackColoringTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    /// A straight track north, one point every 5 s, at the given speeds and altitudes.
    private func track(speeds: [Double], altitudes: [Double]? = nil) -> [TrackPoint] {
        var north = 0.0
        return speeds.enumerated().map { index, speed in
            if index > 0 { north += speed * 5 }
            return TrackPoint(
                timestamp: start.addingTimeInterval(Double(index) * 5),
                latitude: 45 + north / 111_320,
                longitude: 7,
                altitudeMeters: altitudes?[index],
                horizontalAccuracyMeters: 5,
                speedMetersPerSecond: speed
            )
        }
    }

    func testSlowAndFastPartsGetLowAndHighLevels() throws {
        let points = track(speeds: Array(repeating: 1.0, count: 30) + Array(repeating: 4.0, count: 30))
        let result = try XCTUnwrap(MetricTrackSegmenter.track(from: points, metric: .speed, smoothingWindow: 1))
        let levels = result.segments.compactMap(\.level)
        XCTAssertEqual(levels.first, 0)
        XCTAssertEqual(levels.last, result.levelCount - 1)
        XCTAssertEqual(result.range.lowerBound, 1, accuracy: 0.001)
        XCTAssertEqual(result.range.upperBound, 4, accuracy: 0.001)
    }

    func testSegmentsJoinWithoutGaps() throws {
        let points = track(speeds: (0..<40).map { 1 + Double($0) * 0.1 })
        let result = try XCTUnwrap(MetricTrackSegmenter.track(from: points, metric: .speed, smoothingWindow: 1))
        for (previous, next) in zip(result.segments, result.segments.dropFirst()) {
            XCTAssertEqual(previous.coordinates.last, next.coordinates.first)
        }
    }

    func testElevationUsesAltitude() throws {
        let points = track(speeds: Array(repeating: 2, count: 20), altitudes: (0..<20).map { 1000 + Double($0) * 10 })
        let result = try XCTUnwrap(MetricTrackSegmenter.track(from: points, metric: .elevation, smoothingWindow: 1))
        XCTAssertEqual(result.segments.first?.level, 0)
        XCTAssertEqual(result.segments.last?.level, result.levelCount - 1)
    }

    func testFlatDataHasNoScale() {
        let points = track(speeds: Array(repeating: 2, count: 20), altitudes: Array(repeating: 500, count: 20))
        XCTAssertNil(MetricTrackSegmenter.track(from: points, metric: .elevation))
        XCTAssertNil(MetricTrackSegmenter.track(from: points, metric: .speed))
    }
}

final class LiveSpeedColoringTests: XCTestCase {
    func testLevelsAreRelativeToAverage() {
        XCTAssertEqual(LiveSpeedColoring.level(speed: 0.5, averageSpeed: 1), 0)
        XCTAssertEqual(LiveSpeedColoring.level(speed: 2, averageSpeed: 1), LiveSpeedColoring.levelCount - 1)
        XCTAssertEqual(LiveSpeedColoring.level(speed: 4, averageSpeed: 4), LiveSpeedColoring.level(speed: 1, averageSpeed: 1))
        XCTAssertNil(LiveSpeedColoring.level(speed: 1, averageSpeed: 0.1))
        XCTAssertNil(LiveSpeedColoring.level(speed: nil, averageSpeed: 1))
    }

    func testRunsShareBoundaryPoints() {
        let runs = LiveSpeedColoring.runs(levels: [nil, 0, 0, 3, 3, 3, 7])
        XCTAssertEqual(runs.map(\.range), [0...2, 2...5, 5...6])
        XCTAssertEqual(runs.map(\.level), [0, 3, 7])
    }

    func testRunsNeedTwoPoints() {
        XCTAssertTrue(LiveSpeedColoring.runs(levels: [1]).isEmpty)
    }
}
