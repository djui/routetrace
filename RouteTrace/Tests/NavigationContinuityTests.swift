import XCTest
@testable import RouteTraceShared

/// Progress matching where a route passes the same place twice.
final class NavigationContinuityTests: XCTestCase {
    private static let metersPerDegreeLongitude = 111_320 * cos(45 * Double.pi / 180)

    private func coordinate(east: Double, north: Double) -> (latitude: Double, longitude: Double) {
        (45 + north / 111_320, 7 + east / Self.metersPerDegreeLongitude)
    }

    /// A route through the given points (in metres east/north of a local origin), one point every ~10 m.
    private func package(through corners: [(east: Double, north: Double)]) -> RoutePackage {
        var local: [(east: Double, north: Double)] = [corners[0]]
        for (a, b) in zip(corners, corners.dropFirst()) {
            let length = hypot(b.east - a.east, b.north - a.north)
            let steps = max(1, Int((length / 10).rounded()))
            for step in 1...steps {
                let t = Double(step) / Double(steps)
                local.append((a.east + (b.east - a.east) * t, a.north + (b.north - a.north) * t))
            }
        }
        var distance = 0.0
        let route = local.enumerated().map { index, point in
            if index > 0 {
                let previous = local[index - 1]
                distance += hypot(point.east - previous.east, point.north - previous.north)
            }
            let geo = coordinate(east: point.east, north: point.north)
            return RoutePoint(
                id: index,
                latitude: geo.latitude,
                longitude: geo.longitude,
                elevationMeters: nil,
                distanceFromStartMeters: distance,
                bearingDegrees: 0
            )
        }
        return RoutePackage(
            id: UUID(),
            name: "Test",
            sourceFileName: "test.gpx",
            importedAt: Date(),
            activityHint: .hiking,
            distanceMeters: distance,
            elevationGainMeters: nil,
            elevationLossMeters: nil,
            boundingBox: GeoBoundingBox(
                minLatitude: route.map(\.latitude).min() ?? 0,
                maxLatitude: route.map(\.latitude).max() ?? 0,
                minLongitude: route.map(\.longitude).min() ?? 0,
                maxLongitude: route.map(\.longitude).max() ?? 0
            ),
            originalPointCount: route.count,
            simplifiedPointCount: route.count,
            route: route,
            cues: [],
            offlineMapManifest: nil
        )
    }

    @discardableResult
    private func fix(_ engine: RouteNavigationEngine, east: Double, north: Double) -> RouteNavigationUpdate? {
        let geo = coordinate(east: east, north: north)
        return engine.update(latitude: geo.latitude, longitude: geo.longitude, horizontalAccuracyMeters: 5, speedMetersPerSecond: 1.2)
    }

    /// Out 1 km east, back 40 m further north.
    private var outAndBack: RoutePackage {
        package(through: [(0, 0), (1000, 0), (1000, 40), (0, 40)])
    }

    func testOutAndBackDoesNotJumpToTheReturnLegOnOneDriftingFix() throws {
        let engine = RouteNavigationEngine(routePackage: outAndBack)
        for east in stride(from: 0.0, through: 300, by: 10) {
            fix(engine, east: east, north: 0)
        }

        // GPS drifts towards the return leg for one fix.
        let drifted = try XCTUnwrap(fix(engine, east: 310, north: 33))
        XCTAssertLessThan(drifted.progressDistanceMeters, 400)

        let back = try XCTUnwrap(fix(engine, east: 320, north: 0))
        XCTAssertEqual(back.progressDistanceMeters, 320, accuracy: 15)
    }

    func testOutAndBackFollowsTheReturnLegAfterTheTurn() throws {
        let engine = RouteNavigationEngine(routePackage: outAndBack)
        for east in stride(from: 0.0, through: 1000, by: 10) {
            fix(engine, east: east, north: 0)
        }
        for north in stride(from: 10.0, through: 40, by: 10) {
            fix(engine, east: 1000, north: north)
        }
        for east in stride(from: 990.0, through: 700, by: -10) {
            fix(engine, east: east, north: 40)
        }
        let update = try XCTUnwrap(fix(engine, east: 690, north: 40))
        XCTAssertEqual(update.progressDistanceMeters, 1000 + 40 + 310, accuracy: 15)
    }

    func testFarAheadMatchIsTakenOnceItHolds() throws {
        let engine = RouteNavigationEngine(routePackage: outAndBack)
        fix(engine, east: 0, north: 0)
        // Joined the route 600 m in, e.g. after a shortcut the GPS didn't see.
        var update: RouteNavigationUpdate?
        for east in [600.0, 605, 610, 615] {
            update = fix(engine, east: east, north: 0)
        }
        XCTAssertEqual(try XCTUnwrap(update).progressDistanceMeters, 615, accuracy: 15)
    }

    /// A 500 m square loop whose last leg ends 15 m north of the start.
    private var loop: RoutePackage {
        package(through: [(0, 0), (500, 0), (500, 500), (0, 500), (0, 15)])
    }

    func testLoopStartingOnTheFinishingLegStillCountsFromTheStart() throws {
        let engine = RouteNavigationEngine(routePackage: loop)
        // Standing on the finishing leg, 40 m from the start segment.
        fix(engine, east: 0, north: 40)
        fix(engine, east: 0, north: 40)
        var update: RouteNavigationUpdate?
        for east in stride(from: 0.0, through: 150, by: 10) {
            update = fix(engine, east: east, north: 0)
        }
        let result = try XCTUnwrap(update)
        XCTAssertEqual(result.progressDistanceMeters, 150, accuracy: 20)
        XCTAssertGreaterThan(result.distanceRemainingMeters, 1500)
    }

    func testProgressStuckAtTheFinishRecoversWhenFollowingTheRouteFromTheStart() throws {
        let route = loop
        let engine = RouteNavigationEngine(routePackage: route)
        let lastSegment = route.route.count - 2
        engine.restoreState(PersistedNavigationEngineState(
            lastSegmentIndex: lastSegment,
            lastProgressMeters: route.navigationDistanceMeters - 20,
            completedTrack: [],
            actualTrack: []
        ))

        var update: RouteNavigationUpdate?
        for east in stride(from: 100.0, through: 300, by: 10) {
            update = fix(engine, east: east, north: 0)
        }
        let result = try XCTUnwrap(update)
        XCTAssertEqual(result.progressDistanceMeters, 300, accuracy: 20)
        XCTAssertFalse(result.isOffRoute)
    }

    // MARK: - Color runs

    func testColorRunsIgnoreShortFlickers() {
        var levels: [Int?] = Array(repeating: 3, count: 40)
        for index in stride(from: 5, to: 40, by: 4) {
            levels[index] = 6
        }
        let runs = LiveSpeedColorRuns(levels: levels, minimumRunPoints: 5).runs
        XCTAssertEqual(runs, [LiveSpeedColorRuns.Run(range: 0...39, level: 3)])
    }

    func testColorRunsSplitWhereASustainedChangeBegan() {
        let levels: [Int?] = Array(repeating: 2, count: 20) + Array(repeating: 5, count: 10)
        let runs = LiveSpeedColorRuns(levels: levels, minimumRunPoints: 5).runs
        XCTAssertEqual(runs, [
            LiveSpeedColorRuns.Run(range: 0...19, level: 2),
            LiveSpeedColorRuns.Run(range: 19...29, level: 5)
        ])
    }

    func testColorRunsCoverEveryPointIncrementally() {
        var builder = LiveSpeedColorRuns(minimumRunPoints: 3)
        let levels: [Int?] = [nil, nil, 1, 1, 1, 1, 4, 4, 4, 4, 0, 4, 4]
        for level in levels {
            builder.append(level: level)
        }
        XCTAssertEqual(builder.pointCount, levels.count)
        XCTAssertEqual(builder.runs.first?.range.lowerBound, 0)
        XCTAssertEqual(builder.runs.last?.range.upperBound, levels.count - 1)
        for (a, b) in zip(builder.runs, builder.runs.dropFirst()) {
            XCTAssertEqual(a.range.upperBound, b.range.lowerBound)
        }
    }
}
