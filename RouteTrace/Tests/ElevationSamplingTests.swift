import XCTest
@testable import RouteTraceShared

final class ElevationSamplingTests: XCTestCase {
    /// A straight line north of roughly `meters` metres, with a point every 10 m.
    private func line(meters: Double) -> [GeoCoordinate] {
        let step = 10.0 / 111_195
        let count = Int(meters / 10) + 1
        return (0..<count).map { GeoCoordinate(latitude: 52 + Double($0) * step, longitude: 13) }
    }

    func testSamplesIncludeBothEndsAndRespectMinimumSpacing() {
        let path = line(meters: 1_000)
        let samples = ElevationSampling.samples(along: path)

        XCTAssertEqual(samples.first?.coordinate, path.first)
        XCTAssertEqual(samples.last!.coordinate.latitude, path.last!.latitude, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(samples.count, 30)
        XCTAssertLessThanOrEqual(samples.count, 36)
        for (a, b) in zip(samples, samples.dropFirst()) {
            XCTAssertGreaterThan(b.distanceMeters, a.distanceMeters)
        }
    }

    func testLongRoutesAreCapped() {
        let path = line(meters: 100_000)
        XCTAssertLessThanOrEqual(ElevationSampling.samples(along: path).count, ElevationSampling.maximumSamples)
    }

    func testHeightsAreInterpolatedForEveryPoint() throws {
        let path = line(meters: 300)
        let samples = ElevationSampling.samples(along: path)
        // A steady 10 % climb.
        let heights = samples.map { 100 + $0.distanceMeters * 0.1 }

        let elevations = try XCTUnwrap(ElevationSampling.elevations(along: path, samples: samples, heights: heights))
        XCTAssertEqual(elevations.count, path.count)
        XCTAssertEqual(elevations.first!, 100, accuracy: 0.01)
        XCTAssertEqual(elevations.last!, heights.last!, accuracy: 0.01)
        XCTAssertEqual(elevations[15], 100 + 15, accuracy: 0.5)
    }

    func testMismatchedHeightsAreRejected() {
        let path = line(meters: 200)
        let samples = ElevationSampling.samples(along: path)
        XCTAssertNil(ElevationSampling.elevations(along: path, samples: samples, heights: [1, 2]))
        XCTAssertNil(ElevationSampling.elevations(along: path, samples: samples, heights: samples.map { _ in .nan }))
    }

    func testDrawnRouteWithElevationGetsAscent() throws {
        var sketch = RouteSketch()
        sketch.append(GeoCoordinate(latitude: 52.5200, longitude: 13.4050))
        sketch.append(GeoCoordinate(latitude: 52.5300, longitude: 13.4050))
        let path = sketch.path
        let samples = ElevationSampling.samples(along: path)
        let heights = samples.map { 50 + $0.distanceMeters * 0.05 }
        let elevations = ElevationSampling.elevations(along: path, samples: samples, heights: heights)

        let parsed = try GPXParser().parse(data: sketch.gpxData(name: "Hill", elevations: elevations))
        XCTAssertEqual(parsed.primaryTrackPoints.first?.elevationMeters ?? 0, 50, accuracy: 0.01)

        let package = RouteProcessor().makeRoutePackage(
            from: parsed,
            sourceFileName: "Hill.gpx",
            activityHint: .running,
            reverseDirection: false
        )
        XCTAssertEqual(package.elevationGainMeters ?? 0, 55, accuracy: 10)
    }

    func testElevationsOfWrongLengthAreDropped() {
        var sketch = RouteSketch()
        sketch.append(GeoCoordinate(latitude: 52.52, longitude: 13.40))
        sketch.append(GeoCoordinate(latitude: 52.53, longitude: 13.40))
        XCTAssertTrue(sketch.gpxPoints(elevations: [1, 2, 3]).allSatisfy { $0.elevationMeters == nil })
    }
}
