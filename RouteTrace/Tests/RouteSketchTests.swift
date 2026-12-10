import XCTest
@testable import RouteTraceShared

final class RouteSketchTests: XCTestCase {
    private let a = GeoCoordinate(latitude: 52.5200, longitude: 13.4050)
    private let b = GeoCoordinate(latitude: 52.5210, longitude: 13.4050)
    private let c = GeoCoordinate(latitude: 52.5210, longitude: 13.4070)

    func testAppendBuildsStraightLegs() {
        var sketch = RouteSketch()
        sketch.append(a)
        XCTAssertFalse(sketch.canSave)
        XCTAssertTrue(sketch.legs.isEmpty)

        sketch.append(b)
        sketch.append(c)
        XCTAssertTrue(sketch.canSave)
        XCTAssertEqual(sketch.legs, [[a, b], [b, c]])
        XCTAssertEqual(sketch.path, [a, b, c])
    }

    func testDistanceSumsLegs() {
        var sketch = RouteSketch()
        sketch.append(a)
        sketch.append(b)
        sketch.append(c)
        let expected = MapMath.haversineMeters(from: a, to: b) + MapMath.haversineMeters(from: b, to: c)
        XCTAssertEqual(sketch.distanceMeters, expected, accuracy: 0.001)
    }

    func testRoutedLegJoinsWithoutDuplicatePoints() {
        var sketch = RouteSketch()
        sketch.append(a)
        sketch.append(b)
        sketch.append(c)
        let mid = GeoCoordinate(latitude: 52.5205, longitude: 13.4055)
        // The routed path starts and ends a little off the tapped points; the ends get pinned.
        let routed = [GeoCoordinate(latitude: 52.52001, longitude: 13.40501), mid, GeoCoordinate(latitude: 52.52099, longitude: 13.40499)]

        XCTAssertTrue(sketch.setLeg(at: 0, path: routed, from: a, to: b))
        XCTAssertEqual(sketch.path, [a, mid, b, c])
    }

    func testStaleRoutedLegIsIgnored() {
        var sketch = RouteSketch()
        sketch.append(a)
        sketch.append(b)
        sketch.moveWaypoint(at: 1, to: c)

        XCTAssertFalse(sketch.setLeg(at: 0, path: [a, b], from: a, to: b))
        XCTAssertEqual(sketch.path, [a, c])
    }

    func testMoveWaypointStraightensBothNeighbouringLegs() {
        var sketch = RouteSketch()
        sketch.append(a)
        sketch.append(b)
        sketch.append(c)
        let moved = GeoCoordinate(latitude: 52.5215, longitude: 13.4040)
        sketch.moveWaypoint(at: 1, to: moved)
        XCTAssertEqual(sketch.legs, [[a, moved], [moved, c]])
    }

    func testRemoveLastDropsPointAndLeg() {
        var sketch = RouteSketch()
        sketch.append(a)
        sketch.append(b)
        sketch.removeLast()
        XCTAssertEqual(sketch.waypoints, [a])
        XCTAssertTrue(sketch.legs.isEmpty)
        sketch.removeLast()
        XCTAssertTrue(sketch.isEmpty)
        sketch.removeLast()
        XCTAssertTrue(sketch.isEmpty)
    }

    func testGPXRoundTripsThroughImport() throws {
        var sketch = RouteSketch()
        sketch.append(a)
        sketch.append(b)
        sketch.append(c)

        let parsed = try GPXParser().parse(data: sketch.gpxData(name: "Park <Loop> & Back"))
        XCTAssertEqual(parsed.importName, "Park <Loop> & Back")
        XCTAssertEqual(parsed.primaryTrackPoints.map { GeoCoordinate(latitude: $0.latitude, longitude: $0.longitude) }, [a, b, c])

        let package = RouteProcessor().makeRoutePackage(
            from: parsed,
            sourceFileName: "Drawn.gpx",
            activityHint: .running,
            reverseDirection: false
        )
        XCTAssertEqual(package.distanceMeters, sketch.distanceMeters, accuracy: 1)
    }
}
