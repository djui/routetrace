import XCTest
@testable import RouteTraceShared

private enum RouteTraceTestSupport {
    static var fixturesBundle: Bundle {
        #if SWIFT_PACKAGE
        Bundle.module
        #else
        Bundle(for: RouteTraceSharedTests.self)
        #endif
    }
}

final class RouteTraceSharedTests: XCTestCase {
    func testParsesSimpleTrack() throws {
        let url = RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx")
            ?? RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx", subdirectory: "Fixtures")
        let resolvedURL = try XCTUnwrap(url)
        let data = try Data(contentsOf: resolvedURL)
        let parsed = try GPXParser().parse(data: data)
        XCTAssertEqual(parsed.usablePointCount, 5)
        XCTAssertEqual(parsed.metadataName, "Test Loop")
    }

    func testMultiTrackRouteConcatenatesAllSegments() throws {
        let url = RouteTraceTestSupport.fixturesBundle.url(forResource: "multi_track_route", withExtension: "gpx")
            ?? RouteTraceTestSupport.fixturesBundle.url(forResource: "multi_track_route", withExtension: "gpx", subdirectory: "Fixtures")
        let resolvedURL = try XCTUnwrap(url)
        let parsed = try GPXParser().parse(data: try Data(contentsOf: resolvedURL))

        XCTAssertEqual(parsed.usablePointCount, 9)
        XCTAssertEqual(parsed.tracks.count, 3)
        XCTAssertEqual(parsed.importName, "Alpha / Beta, Beta / Gamma, Gamma / Delta")

        let package = RouteProcessor().makeRoutePackage(
            from: parsed,
            sourceFileName: "multi_track_route.gpx",
            activityHint: .roadCycling
        )

        XCTAssertEqual(package.originalPointCount, 9)
        XCTAssertGreaterThan(package.distanceMeters, 500)

        let longestSegmentOnly = try XCTUnwrap(
            parsed.tracks.flatMap(\.segments).max(by: { $0.count < $1.count })
        )
        let longestOnlyDistance = segmentDistanceMeters(longestSegmentOnly)
        XCTAssertGreaterThan(package.distanceMeters, longestOnlyDistance)
    }

    func testImportNamePrefersMeaningfulMetadata() throws {
        let url = RouteTraceTestSupport.fixturesBundle.url(forResource: "multi_track_metadata", withExtension: "gpx")
            ?? RouteTraceTestSupport.fixturesBundle.url(forResource: "multi_track_metadata", withExtension: "gpx", subdirectory: "Fixtures")
        let resolvedURL = try XCTUnwrap(url)
        let parsed = try GPXParser().parse(data: try Data(contentsOf: resolvedURL))

        XCTAssertEqual(parsed.importName, "Coastal Tour")

        let package = RouteProcessor().makeRoutePackage(
            from: parsed,
            sourceFileName: "multi_track_metadata.gpx",
            activityHint: .running
        )
        XCTAssertEqual(package.name, "Coastal Tour")
    }

    func testImportNameFallsBackToFilenameWhenNoUsefulNames() throws {
        let url = RouteTraceTestSupport.fixturesBundle.url(forResource: "no_names_track", withExtension: "gpx")
            ?? RouteTraceTestSupport.fixturesBundle.url(forResource: "no_names_track", withExtension: "gpx", subdirectory: "Fixtures")
        let resolvedURL = try XCTUnwrap(url)
        let parsed = try GPXParser().parse(data: try Data(contentsOf: resolvedURL))

        XCTAssertNil(parsed.importName)

        let package = RouteProcessor().makeRoutePackage(
            from: parsed,
            sourceFileName: "my_unnamed_route.gpx",
            activityHint: .running
        )
        XCTAssertEqual(package.name, "my_unnamed_route")
    }

    private func segmentDistanceMeters(_ points: [ParsedGPXPoint]) -> Double {
        guard points.count >= 2 else { return 0 }
        var total = 0.0
        for index in 1..<points.count {
            total += MapMath.haversineMeters(
                from: GeoCoordinate(latitude: points[index - 1].latitude, longitude: points[index - 1].longitude),
                to: GeoCoordinate(latitude: points[index].latitude, longitude: points[index].longitude)
            )
        }
        return total
    }

    func testRouteProcessorComputesDistance() throws {
        let url = RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx")
            ?? RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx", subdirectory: "Fixtures")
        let resolvedURL = try XCTUnwrap(url)
        let parsed = try GPXParser().parse(data: try Data(contentsOf: resolvedURL))
        let package = RouteProcessor().makeRoutePackage(
            from: parsed,
            sourceFileName: "simple_track.gpx",
            activityHint: .running
        )
        XCTAssertGreaterThanOrEqual(package.route.count, 2)
        XCTAssertGreaterThan(package.distanceMeters, 0)
        XCTAssertNotNil(package.elevationGainMeters)
        XCTAssertFalse(package.cues.isEmpty)
    }

    func testSimpleTrackHasElevationData() throws {
        let url = RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx")
            ?? RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx", subdirectory: "Fixtures")
        let resolvedURL = try XCTUnwrap(url)
        let parsed = try GPXParser().parse(data: try Data(contentsOf: resolvedURL))
        let package = RouteProcessor().makeRoutePackage(
            from: parsed,
            sourceFileName: "simple_track.gpx",
            activityHint: .running
        )
        XCTAssertTrue(package.hasElevationData)
        XCTAssertNotNil(package.elevationGainMeters)
    }

    func testWatchMaterializedContentMatchesWhenElevationUnchanged() {
        let base = sampleRoutePackage(hasElevation: true, elevationGainMeters: 180)
        let incoming = sampleRoutePackage(hasElevation: true, elevationGainMeters: 180)
        XCTAssertTrue(base.hasSameWatchMaterializedContent(as: incoming))
    }

    func testWatchMaterializedContentDiffersWhenElevationAdded() {
        let existing = sampleRoutePackage(hasElevation: false, elevationGainMeters: nil)
        let incoming = sampleRoutePackage(hasElevation: true, elevationGainMeters: 180)
        XCTAssertFalse(existing.hasSameWatchMaterializedContent(as: incoming))
    }

    func testWatchMaterializedContentDiffersWhenEndpointsChange() {
        let base = sampleRoutePackage(hasElevation: true, elevationGainMeters: 180)
        var reversedRoute = base.route
        reversedRoute.reverse()
        let reversed = RoutePackage(
            id: base.id,
            name: base.name,
            sourceFileName: base.sourceFileName,
            importedAt: base.importedAt,
            activityHint: base.activityHint,
            distanceMeters: base.distanceMeters,
            elevationGainMeters: base.elevationGainMeters,
            elevationLossMeters: base.elevationLossMeters,
            boundingBox: base.boundingBox,
            originalPointCount: base.originalPointCount,
            simplifiedPointCount: base.simplifiedPointCount,
            route: reversedRoute,
            cues: base.cues,
            offlineMapManifest: base.offlineMapManifest
        )
        XCTAssertFalse(base.hasSameWatchMaterializedContent(as: reversed))
    }

    func testReverseDirectionSwapsEndpoints() throws {
        let url = RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx")
            ?? RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx", subdirectory: "Fixtures")
        let resolvedURL = try XCTUnwrap(url)
        let parsed = try GPXParser().parse(data: try Data(contentsOf: resolvedURL))
        let processor = RouteProcessor()

        let forward = processor.makeRoutePackage(
            from: parsed,
            sourceFileName: "simple_track.gpx",
            activityHint: .running
        )
        let reversed = processor.makeRoutePackage(
            from: parsed,
            sourceFileName: "simple_track.gpx",
            activityHint: .running,
            reverseDirection: true
        )

        XCTAssertEqual(forward.route.first?.coordinate, reversed.route.last?.coordinate)
        XCTAssertEqual(forward.route.last?.coordinate, reversed.route.first?.coordinate)
        XCTAssertEqual(forward.distanceMeters, reversed.distanceMeters, accuracy: 0.01)
    }

    func testReverseDirectionSwapsElevationGainAndLoss() throws {
        let url = RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx")
            ?? RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx", subdirectory: "Fixtures")
        let resolvedURL = try XCTUnwrap(url)
        let parsed = try GPXParser().parse(data: try Data(contentsOf: resolvedURL))
        let processor = RouteProcessor()

        let forward = processor.makeRoutePackage(
            from: parsed,
            sourceFileName: "simple_track.gpx",
            activityHint: .running
        )
        let reversed = processor.makeRoutePackage(
            from: parsed,
            sourceFileName: "simple_track.gpx",
            activityHint: .running,
            reverseDirection: true
        )

        XCTAssertGreaterThan(forward.elevationGainMeters ?? 0, 0)
        XCTAssertEqual(forward.elevationGainMeters ?? 0, reversed.elevationLossMeters ?? 0, accuracy: 0.01)
        XCTAssertEqual(forward.elevationLossMeters ?? 0, reversed.elevationGainMeters ?? 0, accuracy: 0.01)
    }

    func testReverseDirectionRegeneratesCues() throws {
        let url = RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx")
            ?? RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx", subdirectory: "Fixtures")
        let resolvedURL = try XCTUnwrap(url)
        let parsed = try GPXParser().parse(data: try Data(contentsOf: resolvedURL))
        let processor = RouteProcessor()

        let forward = processor.makeRoutePackage(
            from: parsed,
            sourceFileName: "simple_track.gpx",
            activityHint: .running
        )
        let reversed = processor.makeRoutePackage(
            from: parsed,
            sourceFileName: "simple_track.gpx",
            activityHint: .running,
            reverseDirection: true
        )

        XCTAssertFalse(forward.cues.isEmpty)
        XCTAssertFalse(reversed.cues.isEmpty)
        XCTAssertNotEqual(forward.cues.first?.coordinate, reversed.cues.first?.coordinate)
        XCTAssertNotEqual(forward.cues.last?.coordinate, reversed.cues.last?.coordinate)
    }

    func testReversePackageFromStoredGeometry() throws {
        let url = RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx")
            ?? RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx", subdirectory: "Fixtures")
        let resolvedURL = try XCTUnwrap(url)
        let parsed = try GPXParser().parse(data: try Data(contentsOf: resolvedURL))
        let processor = RouteProcessor()
        let forward = processor.makeRoutePackage(
            from: parsed,
            sourceFileName: "simple_track.gpx",
            activityHint: .running
        )

        let reversed = processor.reversePackage(forward)

        XCTAssertEqual(forward.route.first?.coordinate, reversed.route.last?.coordinate)
        XCTAssertEqual(forward.route.last?.coordinate, reversed.route.first?.coordinate)
        XCTAssertEqual(forward.id, reversed.id)
        XCTAssertEqual(forward.name, reversed.name)
    }

    func testExportTrackWritesReversedGPX() throws {
        let points = [
            ParsedGPXPoint(latitude: 48.8566, longitude: 2.3522, elevationMeters: 35, timestamp: nil),
            ParsedGPXPoint(latitude: 48.8585, longitude: 2.3570, elevationMeters: 42, timestamp: nil)
        ]
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("gpx")

        try GPXExporter.writeTrack(name: "Reversed", points: Array(points.reversed()), to: tempURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let parsed = try GPXParser().parse(data: try Data(contentsOf: tempURL))
        let first = try XCTUnwrap(parsed.primaryTrackPoints.first)
        let last = try XCTUnwrap(parsed.primaryTrackPoints.last)
        XCTAssertEqual(first.latitude, 48.8585, accuracy: 0.0001)
        XCTAssertEqual(last.latitude, 48.8566, accuracy: 0.0001)
    }

    func testRouteProgressEstimateSplitsDistanceAndClimbing() throws {
        // Due north, about 111 m per point: up 50 m, then down 20 m.
        let elevations: [Double] = [100, 150, 150, 130]
        let route = elevations.enumerated().map { index, elevation in
            RoutePoint(
                id: index,
                latitude: 48.0 + Double(index) * 0.001,
                longitude: 11.0,
                elevationMeters: elevation,
                distanceFromStartMeters: Double(index) * 111.2,
                bearingDegrees: 0
            )
        }
        // Halfway along the second segment, a little to the east.
        let location = GeoCoordinate(latitude: 48.0015, longitude: 11.0003)
        let estimate = try XCTUnwrap(RouteProgressEstimate.estimate(for: location, on: route))

        XCTAssertEqual(estimate.distanceAlongMeters, 166.8, accuracy: 3)
        XCTAssertEqual(estimate.distanceRemainingMeters, 166.8, accuracy: 3)
        XCTAssertEqual(estimate.distanceFromRouteMeters, 22, accuracy: 3)
        XCTAssertEqual(estimate.gainDoneMeters, 50, accuracy: 0.1)
        XCTAssertEqual(estimate.lossDoneMeters, 0, accuracy: 0.1)
        XCTAssertEqual(estimate.gainRemainingMeters, 0, accuracy: 0.1)
        XCTAssertEqual(estimate.lossRemainingMeters, 20, accuracy: 0.1)
    }

    func testCueGeneratorDetectsTurn() {
        let route = [
            RoutePoint(id: 0, latitude: 48.8566, longitude: 2.3522, elevationMeters: nil, distanceFromStartMeters: 0, bearingDegrees: 0),
            RoutePoint(id: 1, latitude: 48.8570, longitude: 2.3530, elevationMeters: nil, distanceFromStartMeters: 80, bearingDegrees: 45),
            RoutePoint(id: 2, latitude: 48.8575, longitude: 2.3540, elevationMeters: nil, distanceFromStartMeters: 160, bearingDegrees: 90),
            RoutePoint(id: 3, latitude: 48.8580, longitude: 2.3555, elevationMeters: nil, distanceFromStartMeters: 260, bearingDegrees: 90)
        ]
        let cues = RouteCueGenerator(minimumCueSpacingMeters: 10).generate(route: route)
        XCTAssertTrue(cues.contains { $0.kind == .turnRight || $0.kind == .slightRight })
    }

    func testNavigationEngineProgressesForward() throws {
        let url = RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx")
            ?? RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx", subdirectory: "Fixtures")
        let resolvedURL = try XCTUnwrap(url)
        let parsed = try GPXParser().parse(data: try Data(contentsOf: resolvedURL))
        let package = RouteProcessor().makeRoutePackage(
            from: parsed,
            sourceFileName: "simple_track.gpx",
            activityHint: .running
        )
        let engine = RouteNavigationEngine(routePackage: package)
        let first = package.route[0]
        let update = engine.update(
            latitude: first.latitude,
            longitude: first.longitude,
            horizontalAccuracyMeters: 5,
            speedMetersPerSecond: 2
        )
        XCTAssertNotNil(update)
        XCTAssertGreaterThanOrEqual(update!.progressDistanceMeters, 0)
        XCTAssertFalse(update!.isOffRoute)
    }

    func testNavigationEnginePreviewUpdateDoesNotMutateTrack() throws {
        let url = RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx")
            ?? RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx", subdirectory: "Fixtures")
        let resolvedURL = try XCTUnwrap(url)
        let parsed = try GPXParser().parse(data: try Data(contentsOf: resolvedURL))
        let package = RouteProcessor().makeRoutePackage(
            from: parsed,
            sourceFileName: "simple_track.gpx",
            activityHint: .running
        )
        let engine = RouteNavigationEngine(routePackage: package)
        let first = package.route[0]
        let second = package.route[min(1, package.route.count - 1)]

        let preview = engine.previewUpdate(
            latitude: second.latitude,
            longitude: second.longitude,
            horizontalAccuracyMeters: 5,
            speedMetersPerSecond: 2
        )
        XCTAssertNotNil(preview)
        XCTAssertTrue(engine.gpsTrack.isEmpty)
        XCTAssertTrue(engine.breadcrumb.isEmpty)

        let update = engine.update(
            latitude: first.latitude,
            longitude: first.longitude,
            horizontalAccuracyMeters: 5,
            speedMetersPerSecond: 2
        )
        XCTAssertNotNil(update)
        XCTAssertEqual(engine.gpsTrack.count, 1)
    }

    func testNavigationEngineInitialSnapshotAtRouteStart() throws {
        let url = RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx")
            ?? RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx", subdirectory: "Fixtures")
        let resolvedURL = try XCTUnwrap(url)
        let parsed = try GPXParser().parse(data: try Data(contentsOf: resolvedURL))
        let package = RouteProcessor().makeRoutePackage(
            from: parsed,
            sourceFileName: "simple_track.gpx",
            activityHint: .running
        )
        let engine = RouteNavigationEngine(routePackage: package)
        let snapshot = engine.makeInitialSnapshot(routeId: package.id)

        XCTAssertEqual(snapshot.progressDistanceMeters, 0, accuracy: 0.01)
        XCTAssertEqual(snapshot.distanceRemainingMeters, package.navigationDistanceMeters, accuracy: 0.01)
        XCTAssertNotNil(snapshot.nextCue)
    }

    func testMapMathBearingDelta() {
        let delta = MapMath.bearingDelta(from: 350, to: 10)
        XCTAssertEqual(delta, 20, accuracy: 0.1)
    }

    func testRoutePackArchiveRoundTripsTileFiles() throws {
        let fileManager = FileManager.default
        let sourceRoot = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let installRoot = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer {
            try? fileManager.removeItem(at: sourceRoot)
            try? fileManager.removeItem(at: installRoot)
        }

        let fixtureURL = RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx")
            ?? RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx", subdirectory: "Fixtures")
        let resolvedURL = try XCTUnwrap(fixtureURL)
        let parsed = try GPXParser().parse(data: try Data(contentsOf: resolvedURL))
        let package = RouteProcessor().makeRoutePackage(
            from: parsed,
            sourceFileName: "simple_track.gpx",
            activityHint: .running
        )

        let routeDirectory = try RoutePackaging.writeRoutePackage(package, to: sourceRoot)

        let manifest = OfflineMapManifest(
            minZoom: 13,
            maxZoom: 13,
            tileCount: 1,
            packSizeBytes: 4
        )
        let manifestURL = routeDirectory.appendingPathComponent("manifest.json")
        try RouteTracePayloadCoding.encode(manifest).write(to: manifestURL, options: .atomic)

        let tilesDirectory = routeDirectory.appendingPathComponent("tiles", isDirectory: true)
        try fileManager.createDirectory(at: tilesDirectory, withIntermediateDirectories: true)
        let tileFilename = "z13_x4192_y2938.png"
        let tileData = Data([0x89, 0x50, 0x4E, 0x47])
        try tileData.write(to: tilesDirectory.appendingPathComponent(tileFilename), options: .atomic)

        let archiveURL = RoutePackaging.makeArchiveURL(for: package, in: sourceRoot)
        try RoutePackaging.zipRouteDirectory(routeDirectory, to: archiveURL)

        let installedDirectory = try RoutePackaging.installArchive(at: archiveURL, to: installRoot)
        let installedTileURL = installedDirectory
            .appendingPathComponent("tiles", isDirectory: true)
            .appendingPathComponent(tileFilename)

        XCTAssertTrue(fileManager.fileExists(atPath: installedTileURL.path))
        XCTAssertEqual(try Data(contentsOf: installedTileURL), tileData)
    }

    func testWCSessionFileInboxCopySurvivesSourceDeletion() throws {
        let fileManager = FileManager.default
        let sourceURL = fileManager.temporaryDirectory.appendingPathComponent("wc-source-\(UUID().uuidString).bin")
        let sourceData = Data("route-pack-payload".utf8)
        try sourceData.write(to: sourceURL, options: .atomic)
        defer { try? fileManager.removeItem(at: sourceURL) }

        let copiedURL = try WCSessionFileInbox.copyToTemporaryURL(from: sourceURL, prefix: "watch-transfer")
        defer { try? fileManager.removeItem(at: copiedURL) }

        try fileManager.removeItem(at: sourceURL)

        XCTAssertEqual(try Data(contentsOf: copiedURL), sourceData)
    }

    func testActivityTrackStatisticsGPSDistance() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let points = [
            TrackPoint(timestamp: base, latitude: 48.8566, longitude: 2.3522, horizontalAccuracyMeters: 5),
            TrackPoint(timestamp: base.addingTimeInterval(10), latitude: 48.8570, longitude: 2.3530, horizontalAccuracyMeters: 5),
            TrackPoint(timestamp: base.addingTimeInterval(20), latitude: 48.8575, longitude: 2.3540, horizontalAccuracyMeters: 5)
        ]
        let distance = ActivityTrackStatistics.gpsDistanceMeters(from: points)
        XCTAssertGreaterThan(distance, 100)
        XCTAssertLessThan(distance, 500)
    }

    func testActivityTrackStatisticsElevationGain() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let points = [
            TrackPoint(timestamp: base, latitude: 48.8566, longitude: 2.3522, altitudeMeters: 100, horizontalAccuracyMeters: 5),
            TrackPoint(timestamp: base.addingTimeInterval(10), latitude: 48.8570, longitude: 2.3530, altitudeMeters: 110, horizontalAccuracyMeters: 5),
            TrackPoint(timestamp: base.addingTimeInterval(20), latitude: 48.8575, longitude: 2.3540, altitudeMeters: 105, horizontalAccuracyMeters: 5)
        ]
        let gain = ActivityTrackStatistics.elevationGainMeters(from: points, fallback: nil)
        XCTAssertEqual(gain ?? 0, 10, accuracy: 0.01)
    }

    func testTrackSegmentSplitterDetectsTimeGap() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let points = [
            TrackPoint(timestamp: base, latitude: 48.8566, longitude: 2.3522, horizontalAccuracyMeters: 5),
            TrackPoint(timestamp: base.addingTimeInterval(10), latitude: 48.8570, longitude: 2.3530, horizontalAccuracyMeters: 5),
            TrackPoint(timestamp: base.addingTimeInterval(130), latitude: 48.8600, longitude: 2.3600, horizontalAccuracyMeters: 5),
            TrackPoint(timestamp: base.addingTimeInterval(140), latitude: 48.8605, longitude: 2.3610, horizontalAccuracyMeters: 5)
        ]
        let segments = TrackSegmentSplitter.continuousSegments(from: points)
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].count, 2)
        XCTAssertEqual(segments[1].count, 2)

        let renderSegments = TrackSegmentSplitter.segments(from: points)
        XCTAssertEqual(renderSegments.filter { !$0.isGapConnector }.count, 2)
        XCTAssertEqual(renderSegments.filter(\.isGapConnector).count, 1)
    }

    func testTrackSegmentSplitterDetectsSpatialJump() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let points = [
            TrackPoint(timestamp: base, latitude: 48.8566, longitude: 2.3522, horizontalAccuracyMeters: 5),
            TrackPoint(timestamp: base.addingTimeInterval(5), latitude: 48.8570, longitude: 2.3530, horizontalAccuracyMeters: 5),
            TrackPoint(timestamp: base.addingTimeInterval(10), latitude: 48.8700, longitude: 2.3700, horizontalAccuracyMeters: 5)
        ]
        let segments = TrackSegmentSplitter.continuousSegments(from: points)
        XCTAssertEqual(segments.count, 2)
    }

    func testActivityNamingTitle() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let morning = calendar.date(from: DateComponents(year: 2026, month: 7, day: 5, hour: 8))!
        XCTAssertEqual(
            ActivityNaming.title(startedAt: morning, activityKind: .running, routeName: "Forest Loop", calendar: calendar),
            "Morning run (Forest Loop)"
        )

        let lateAfternoon = calendar.date(from: DateComponents(year: 2026, month: 7, day: 5, hour: 18))!
        XCTAssertEqual(
            ActivityNaming.title(startedAt: lateAfternoon, activityKind: .gravelCycling, routeName: "Gravel 40", calendar: calendar),
            "Late afternoon gravel biking (Gravel 40)"
        )
    }

    func testActivityRecordingDisplayTitleFallsBackToRouteName() {
        let recording = ActivityRecording(
            routeId: UUID(),
            routeName: "Loop",
            activityKind: .running
        )
        XCTAssertEqual(recording.displayTitle, "Loop")
    }

    func testRoutePackageRenamedPreservesRouteData() throws {
        let url = RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx")
            ?? RouteTraceTestSupport.fixturesBundle.url(forResource: "simple_track", withExtension: "gpx", subdirectory: "Fixtures")
        let resolvedURL = try XCTUnwrap(url)
        let parsed = try GPXParser().parse(data: try Data(contentsOf: resolvedURL))
        let package = RouteProcessor().makeRoutePackage(
            from: parsed,
            sourceFileName: "simple_track.gpx",
            activityHint: .running
        )

        let renamed = package.renamed(to: "Morning Loop")

        XCTAssertEqual(renamed.name, "Morning Loop")
        XCTAssertEqual(renamed.id, package.id)
        XCTAssertEqual(renamed.route, package.route)
        XCTAssertEqual(renamed.distanceMeters, package.distanceMeters)
    }

    func testActivityRecordingRenamedPreservesData() {
        let routeId = UUID()
        let activityId = UUID()
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let trackPoint = TrackPoint(
            timestamp: base,
            latitude: 48.8566,
            longitude: 2.3522,
            horizontalAccuracyMeters: 5
        )
        let recording = ActivityRecording(
            id: activityId,
            routeId: routeId,
            routeName: "Forest Loop",
            title: "Morning run (Forest Loop)",
            startedAt: base,
            endedAt: base.addingTimeInterval(3600),
            activityKind: .running,
            trackPoints: [trackPoint],
            totalDistanceMeters: 12_500,
            elapsedSeconds: 3_600,
            elevationGainMeters: 180
        )

        let renamed = recording.renamed(to: "PR attempt")

        XCTAssertEqual(renamed.title, "PR attempt")
        XCTAssertEqual(renamed.displayTitle, "PR attempt")
        XCTAssertEqual(renamed.id, activityId)
        XCTAssertEqual(renamed.routeId, routeId)
        XCTAssertEqual(renamed.routeName, "Forest Loop")
        XCTAssertEqual(renamed.trackPoints, [trackPoint])
        XCTAssertEqual(renamed.totalDistanceMeters, 12_500)
        XCTAssertEqual(renamed.elapsedSeconds, 3_600)
        XCTAssertEqual(renamed.elevationGainMeters, 180)
    }

    func testGPXExportActivityUsesDisplayTitle() {
        let activity = ActivityRecording(
            routeId: UUID(),
            routeName: "Forest Loop",
            title: "Rainy gravel ride",
            activityKind: .gravelCycling
        )
        let gpx = GPXExporter.exportActivity(activity, route: nil)
        XCTAssertTrue(gpx.contains("<name>Rainy gravel ride</name>"))
        XCTAssertFalse(gpx.contains("<name>Forest Loop</name>"))
    }

    func testGPXExportActivityEmitsSeparateTrackSegments() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let activity = ActivityRecording(
            routeId: UUID(),
            routeName: "Gap Test",
            startedAt: base,
            endedAt: base.addingTimeInterval(200),
            activityKind: .running,
            trackPoints: [
                TrackPoint(timestamp: base, latitude: 48.8566, longitude: 2.3522, horizontalAccuracyMeters: 5),
                TrackPoint(timestamp: base.addingTimeInterval(10), latitude: 48.8570, longitude: 2.3530, horizontalAccuracyMeters: 5),
                TrackPoint(timestamp: base.addingTimeInterval(130), latitude: 48.8600, longitude: 2.3600, horizontalAccuracyMeters: 5),
                TrackPoint(timestamp: base.addingTimeInterval(140), latitude: 48.8605, longitude: 2.3610, horizontalAccuracyMeters: 5)
            ]
        )
        let gpx = GPXExporter.exportActivity(activity, route: nil)
        let trksegCount = gpx.components(separatedBy: "<trkseg>").count - 1
        XCTAssertEqual(trksegCount, 2)
    }

    func testGPXExportActivityContinuousTrackHasSingleSegment() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let activity = ActivityRecording(
            routeId: UUID(),
            routeName: "Continuous",
            startedAt: base,
            activityKind: .running,
            trackPoints: [
                TrackPoint(timestamp: base, latitude: 48.8566, longitude: 2.3522, horizontalAccuracyMeters: 5),
                TrackPoint(timestamp: base.addingTimeInterval(10), latitude: 48.8570, longitude: 2.3530, horizontalAccuracyMeters: 5)
            ]
        )
        let gpx = GPXExporter.exportActivity(activity, route: nil)
        let trksegCount = gpx.components(separatedBy: "<trkseg>").count - 1
        XCTAssertEqual(trksegCount, 1)
    }

    func testGPXExportActivityWritesMarkersAsWaypointsBeforeTrack() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let activity = ActivityRecording(
            routeId: UUID(),
            routeName: "Markers",
            startedAt: base,
            activityKind: .hiking,
            trackPoints: [
                TrackPoint(timestamp: base, latitude: 48.8566, longitude: 2.3522, horizontalAccuracyMeters: 5)
            ],
            markers: [
                ActivityMarker(
                    timestamp: base.addingTimeInterval(60),
                    coordinate: GeoCoordinate(latitude: 48.857, longitude: 2.353),
                    altitudeMeters: 312,
                    distanceMeters: 450,
                    name: "Water & view"
                )
            ]
        )
        let gpx = GPXExporter.exportActivity(activity, route: nil)
        XCTAssertTrue(gpx.contains("<wpt lat=\"48.857\" lon=\"2.353\">"))
        XCTAssertTrue(gpx.contains("<ele>312.0</ele>"))
        XCTAssertTrue(gpx.contains("<name>Water &amp; view</name>"))
        XCTAssertTrue(gpx.contains("<type>marker</type>"))
        let wpt = gpx.range(of: "<wpt")!.lowerBound
        let trk = gpx.range(of: "<trk>")!.lowerBound
        XCTAssertLessThan(wpt, trk)
    }

    func testActivityRecordingWithoutMarkersDecodes() throws {
        let activity = ActivityRecording(routeId: UUID(), routeName: "Old", activityKind: .running)
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(activity)) as! [String: Any]
        object.removeValue(forKey: "markers")
        let decoded = try JSONDecoder().decode(
            ActivityRecording.self,
            from: JSONSerialization.data(withJSONObject: object)
        )
        XCTAssertNil(decoded.markers)
    }

    func testActivityRecordingPlannedRoutePointsRoundTrips() throws {
        let routePoints = [
            RoutePoint(id: 0, latitude: 48.8566, longitude: 2.3522, elevationMeters: nil, distanceFromStartMeters: 0, bearingDegrees: 0),
            RoutePoint(id: 1, latitude: 48.8570, longitude: 2.3530, elevationMeters: nil, distanceFromStartMeters: 80, bearingDegrees: 45)
        ]
        let recording = ActivityRecording(
            routeId: UUID(),
            routeName: "Loop",
            activityKind: .running,
            plannedRoutePoints: routePoints
        )

        let data = try RouteTracePayloadCoding.encode(recording)
        let decoded = try RouteTracePayloadCoding.decode(ActivityRecording.self, from: data)

        XCTAssertEqual(decoded.plannedRoutePoints, routePoints)
    }

    func testActivityRecordingDecodesWithoutPlannedRoutePoints() throws {
        let legacyJSON = """
        {"activityKind":"running","elapsedSeconds":0,"id":"\(UUID().uuidString)","offRouteEvents":[],"routeId":"\(UUID().uuidString)","routeName":"Loop","startedAt":"2026-07-05T12:00:00Z","totalDistanceMeters":0,"trackPoints":[]}
        """
        let data = try XCTUnwrap(legacyJSON.data(using: .utf8))
        let decoded = try RouteTracePayloadCoding.decode(ActivityRecording.self, from: data)
        XCTAssertNil(decoded.plannedRoutePoints)
    }

    func testResolvedPlannedRoutePointsPrefersLiveRoute() throws {
        let snapshotPoints = [
            RoutePoint(id: 0, latitude: 48.8566, longitude: 2.3522, elevationMeters: nil, distanceFromStartMeters: 0, bearingDegrees: 0)
        ]
        let livePoints = [
            RoutePoint(id: 0, latitude: 48.8600, longitude: 2.3600, elevationMeters: nil, distanceFromStartMeters: 0, bearingDegrees: 0),
            RoutePoint(id: 1, latitude: 48.8610, longitude: 2.3610, elevationMeters: nil, distanceFromStartMeters: 120, bearingDegrees: 45)
        ]
        let recording = ActivityRecording(
            routeId: UUID(),
            routeName: "Loop",
            activityKind: .running,
            plannedRoutePoints: snapshotPoints
        )
        let liveRoute = RoutePackage(
            id: recording.routeId,
            name: recording.routeName,
            sourceFileName: "loop.gpx",
            importedAt: Date(),
            activityHint: .running,
            distanceMeters: 120,
            elevationGainMeters: nil,
            elevationLossMeters: nil,
            boundingBox: GeoBoundingBox(minLatitude: 48.86, maxLatitude: 48.861, minLongitude: 2.36, maxLongitude: 2.361),
            originalPointCount: 2,
            simplifiedPointCount: 2,
            route: livePoints,
            cues: [],
            offlineMapManifest: nil
        )

        XCTAssertEqual(recording.resolvedPlannedRoutePoints(liveRoute: liveRoute), livePoints)
    }

    func testResolvedPlannedRoutePointsFallsBackToSnapshot() {
        let snapshotPoints = [
            RoutePoint(id: 0, latitude: 48.8566, longitude: 2.3522, elevationMeters: nil, distanceFromStartMeters: 0, bearingDegrees: 0)
        ]
        let recording = ActivityRecording(
            routeId: UUID(),
            routeName: "Loop",
            activityKind: .running,
            plannedRoutePoints: snapshotPoints
        )

        XCTAssertEqual(recording.resolvedPlannedRoutePoints(liveRoute: nil), snapshotPoints)
    }

    func testResolvedPlannedRoutePointsReturnsEmptyWhenMissing() {
        let recording = ActivityRecording(
            routeId: UUID(),
            routeName: "Loop",
            activityKind: .running
        )

        XCTAssertTrue(recording.resolvedPlannedRoutePoints(liveRoute: nil).isEmpty)
    }

    func testActivityTrackStatisticsAverageSpeed() {
        let speed = ActivityTrackStatistics.averageSpeedMetersPerSecond(
            gpsDistanceMeters: 5000,
            elapsedSeconds: 1000
        )
        XCTAssertEqual(speed ?? 0, 5, accuracy: 0.01)
    }

    func testLocationQualityFilterRejectsStaleFix() {
        var filter = LocationQualityFilter()
        let reference = Date(timeIntervalSince1970: 1_700_000_000)
        let input = LocationQualityInput(
            latitude: 48.8566,
            longitude: 2.3522,
            horizontalAccuracyMeters: 5,
            timestamp: reference.addingTimeInterval(-10)
        )

        let outcome = filter.evaluate(
            input: input,
            activityKind: .running,
            batteryMode: .normal,
            mode: .recording,
            referenceDate: reference
        )

        guard case .rejected(.staleFix) = outcome else {
            return XCTFail("Expected stale fix rejection, got \(outcome)")
        }
    }

    func testLocationQualityFilterRejectsPoorAccuracyDuringStabilization() {
        var filter = LocationQualityFilter()
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        let input = LocationQualityInput(
            latitude: 48.8566,
            longitude: 2.3522,
            horizontalAccuracyMeters: 80,
            timestamp: timestamp
        )

        let outcome = filter.evaluate(
            input: input,
            activityKind: .running,
            batteryMode: .normal,
            mode: .recording,
            referenceDate: timestamp
        )

        guard case .rejected(.poorAccuracy) = outcome else {
            return XCTFail("Expected poor accuracy rejection, got \(outcome)")
        }
    }

    func testLocationQualityFilterRequiresConsecutiveGoodFixes() {
        var filter = LocationQualityFilter()
        let base = Date(timeIntervalSince1970: 1_700_000_000)

        let first = LocationQualityInput(
            latitude: 48.8566,
            longitude: 2.3522,
            horizontalAccuracyMeters: 5,
            timestamp: base
        )
        let second = LocationQualityInput(
            latitude: 48.8567,
            longitude: 2.3523,
            horizontalAccuracyMeters: 5,
            timestamp: base.addingTimeInterval(2)
        )

        XCTAssertEqual(
            filter.evaluate(input: first, activityKind: .running, batteryMode: .normal, mode: .recording, referenceDate: base.addingTimeInterval(2)),
            .previewOnly
        )
        XCTAssertEqual(
            filter.evaluate(input: second, activityKind: .running, batteryMode: .normal, mode: .recording, referenceDate: base.addingTimeInterval(2)),
            .accepted
        )
        XCTAssertTrue(filter.hasStabilized)
    }

    func testLocationQualityFilterRejectsSpatialJumpOutlier() {
        var filter = LocationQualityFilter()
        let base = Date(timeIntervalSince1970: 1_700_000_000)

        _ = filter.evaluate(
            input: LocationQualityInput(
                latitude: 48.8566,
                longitude: 2.3522,
                horizontalAccuracyMeters: 5,
                timestamp: base
            ),
            activityKind: .running,
            batteryMode: .normal,
            mode: .recording,
            referenceDate: base
        )
        _ = filter.evaluate(
            input: LocationQualityInput(
                latitude: 48.8567,
                longitude: 2.3523,
                horizontalAccuracyMeters: 5,
                timestamp: base.addingTimeInterval(2)
            ),
            activityKind: .running,
            batteryMode: .normal,
            mode: .recording,
            referenceDate: base.addingTimeInterval(2)
        )

        let outlier = LocationQualityInput(
            latitude: 48.8700,
            longitude: 2.3700,
            horizontalAccuracyMeters: 5,
            timestamp: base.addingTimeInterval(7)
        )
        let outcome = filter.evaluate(
            input: outlier,
            activityKind: .running,
            batteryMode: .normal,
            mode: .recording,
            referenceDate: base.addingTimeInterval(7)
        )

        guard case .rejected(.excessiveSpeed) = outcome else {
            return XCTFail("Expected excessive speed rejection, got \(outcome)")
        }
    }

    func testLocationQualityFilterWarmupReadyUsesStabilizationAccuracy() {
        let filter = LocationQualityFilter()
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        let ready = LocationQualityInput(
            latitude: 48.8566,
            longitude: 2.3522,
            horizontalAccuracyMeters: 20,
            timestamp: timestamp
        )
        let weak = LocationQualityInput(
            latitude: 48.8566,
            longitude: 2.3522,
            horizontalAccuracyMeters: 40,
            timestamp: timestamp
        )

        XCTAssertTrue(filter.isWarmupReady(input: ready, activityKind: .running, referenceDate: timestamp))
        XCTAssertFalse(filter.isWarmupReady(input: weak, activityKind: .running, referenceDate: timestamp))
    }

    func testLocationQualityFilterRestoreStartsStabilized() {
        var filter = LocationQualityFilter()
        let seed = LocationQualityInput(
            latitude: 48.8566,
            longitude: 2.3522,
            horizontalAccuracyMeters: 5,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000)
        )
        filter.reset(startingStabilized: true, seed: seed)

        XCTAssertTrue(filter.hasStabilized)

        let next = LocationQualityInput(
            latitude: 48.8568,
            longitude: 2.3524,
            horizontalAccuracyMeters: 5,
            timestamp: Date(timeIntervalSince1970: 1_700_000_010)
        )
        XCTAssertEqual(
            filter.evaluate(
                input: next,
                activityKind: .running,
                batteryMode: .normal,
                mode: .recording,
                referenceDate: next.timestamp
            ),
            .accepted
        )
    }

    func testRouteProcessorDensifiesLongSegments() {
        let sparseRoute = [
            RoutePoint(id: 0, latitude: 48.8566, longitude: 2.3522, elevationMeters: nil, distanceFromStartMeters: 0, bearingDegrees: 0),
            RoutePoint(id: 1, latitude: 48.8600, longitude: 2.3600, elevationMeters: nil, distanceFromStartMeters: 900, bearingDegrees: 45)
        ]

        let densified = RouteProcessor().densify(route: sparseRoute, maxSegmentMeters: 50)
        XCTAssertGreaterThan(densified.count, sparseRoute.count)

        for index in 0 ..< (densified.count - 1) {
            let length = MapMath.haversineMeters(
                from: densified[index].coordinate,
                to: densified[index + 1].coordinate
            )
            XCTAssertLessThanOrEqual(length, 50.5)
        }
    }

    func testRouteNavigationQualityWarnsForSparseLongRoute() {
        let warning = RouteNavigationQuality.warning(
            distanceMeters: 6_000,
            originalPointCount: 8,
            simplifiedPointCount: 6
        )
        XCTAssertNotNil(warning)
        XCTAssertTrue(warning?.contains("6 navigation points") == true)
    }

    func testRouteNavigationQualityDoesNotWarnForDenseRoute() {
        let warning = RouteNavigationQuality.warning(
            distanceMeters: 6_000,
            originalPointCount: 500,
            simplifiedPointCount: 120
        )
        XCTAssertNil(warning)
    }

    func testDisplayCoordinateSmootherBlendsOnRoute() {
        var smoother = DisplayCoordinateSmoother()
        let raw = GeoCoordinate(latitude: 48.8566, longitude: 2.3522)
        let projected = GeoCoordinate(latitude: 48.8567, longitude: 2.3524)

        let smoothed = smoother.coordinate(
            raw: raw,
            projected: projected,
            horizontalAccuracyMeters: 10,
            isOffRoute: false,
            recordingAccuracyThresholdMeters: 50
        )

        XCTAssertNotEqual(smoothed.latitude, raw.latitude)
        XCTAssertNotEqual(smoothed.longitude, raw.longitude)
        XCTAssertNotEqual(smoothed.latitude, projected.latitude)
    }

    func testDisplayCoordinateSmootherReturnsRawWhenOffRoute() {
        var smoother = DisplayCoordinateSmoother()
        let raw = GeoCoordinate(latitude: 48.8566, longitude: 2.3522)
        let projected = GeoCoordinate(latitude: 48.8600, longitude: 2.3600)

        let smoothed = smoother.coordinate(
            raw: raw,
            projected: projected,
            horizontalAccuracyMeters: 10,
            isOffRoute: true,
            recordingAccuracyThresholdMeters: 50
        )

        XCTAssertEqual(smoothed.latitude, raw.latitude, accuracy: 0.000001)
        XCTAssertEqual(smoothed.longitude, raw.longitude, accuracy: 0.000001)
    }

    func testNavigationEngineWidensSearchAfterPersistentOffRoute() {
        let route = (0 ... 40).map { index in
            RoutePoint(
                id: index,
                latitude: 48.8566 + Double(index) * 0.0004,
                longitude: 2.3522 + Double(index) * 0.0004,
                elevationMeters: nil,
                distanceFromStartMeters: Double(index) * 60,
                bearingDegrees: 45
            )
        }
        let package = RoutePackage(
            id: UUID(),
            name: "Wide Search",
            sourceFileName: "wide.gpx",
            importedAt: Date(),
            activityHint: .running,
            distanceMeters: route.last?.distanceFromStartMeters ?? 0,
            elevationGainMeters: nil,
            elevationLossMeters: nil,
            boundingBox: GeoBoundingBox(minLatitude: 48.8566, maxLatitude: 48.8726, minLongitude: 2.3522, maxLongitude: 2.3682),
            originalPointCount: route.count,
            simplifiedPointCount: route.count,
            route: route,
            cues: [],
            offlineMapManifest: nil
        )

        let engine = RouteNavigationEngine(routePackage: package)

        _ = engine.update(latitude: 48.8566, longitude: 2.3522, horizontalAccuracyMeters: 5, speedMetersPerSecond: 2)
        for _ in 0 ..< 3 {
            _ = engine.update(
                latitude: 48.8700,
                longitude: 2.3700,
                horizontalAccuracyMeters: 5,
                speedMetersPerSecond: 2
            )
        }

        let rejoinUpdate = engine.update(
            latitude: route[30].latitude,
            longitude: route[30].longitude,
            horizontalAccuracyMeters: 5,
            speedMetersPerSecond: 2
        )

        XCTAssertNotNil(rejoinUpdate)
        XCTAssertGreaterThanOrEqual(rejoinUpdate?.segmentIndex ?? 0, 20)
    }

    func testBatteryModePolicyEffectiveLowPowerModeElevatesNormalToSaver() {
        XCTAssertEqual(
            BatteryModePolicy.effective(userMode: .normal, lowPowerModeEnabled: true),
            .saver
        )
        XCTAssertEqual(
            BatteryModePolicy.effective(userMode: .ultraSaver, lowPowerModeEnabled: true),
            .ultraSaver
        )
    }

    func testBatteryModePolicyIntervalsIncreaseWithSaverModes() {
        let normal = BatteryModePolicy(mode: .normal)
        let saver = BatteryModePolicy(mode: .saver)
        let ultra = BatteryModePolicy(mode: .ultraSaver)

        XCTAssertLessThan(normal.widgetReloadMinInterval, saver.widgetReloadMinInterval)
        XCTAssertLessThan(saver.widgetReloadMinInterval, ultra.widgetReloadMinInterval)
        XCTAssertLessThan(normal.persistenceMinInterval, saver.persistenceMinInterval)
        XCTAssertLessThan(saver.persistenceMinInterval, ultra.persistenceMinInterval)
    }

    @MainActor
    func testDisplayUpdateCoordinatorThrottlesRecenters() {
        let coordinator = DisplayUpdateCoordinator()
        let policy = BatteryModePolicy(mode: .saver).displayUpdatePolicy
        let first = GeoCoordinate(latitude: 48.8566, longitude: 2.3522)
        let nearby = GeoCoordinate(latitude: 48.8567, longitude: 2.3523)

        XCTAssertTrue(
            coordinator.shouldRecenter(
                policy: policy,
                coordinate: first,
                isMapVisible: true,
                followEnabled: true
            )
        )
        coordinator.recordRecenter(at: first)

        XCTAssertFalse(
            coordinator.shouldRecenter(
                policy: policy,
                coordinate: nearby,
                isMapVisible: true,
                followEnabled: true
            )
        )
    }

    func testSettingsSyncPayloadRoundTrip() {
        let payload = SettingsSyncPayload(batteryMode: .saver, unitSystem: .imperial)
        let restored = SettingsSyncPayload(dictionary: payload.dictionaryRepresentation)
        XCTAssertEqual(restored, payload)
    }

    func testSettingsSyncPayloadWithoutUnitsFollowsRegion() {
        let legacy: [String: Any] = [
            SettingsSyncKeys.type: SettingsSyncKeys.settingsSync,
            SettingsSyncKeys.batteryMode: BatteryMode.normal.rawValue
        ]
        XCTAssertEqual(SettingsSyncPayload(dictionary: legacy)?.unitSystem, .automatic)
    }

    private func sampleRoutePackage(hasElevation: Bool, elevationGainMeters: Double?) -> RoutePackage {
        let elevation: Double? = hasElevation ? 100 : nil
        let route = [
            RoutePoint(id: 0, latitude: 48.8566, longitude: 2.3522, elevationMeters: elevation, distanceFromStartMeters: 0, bearingDegrees: 0),
            RoutePoint(id: 1, latitude: 48.8570, longitude: 2.3530, elevationMeters: elevation.map { $0 + 20 }, distanceFromStartMeters: 80, bearingDegrees: 45)
        ]
        return RoutePackage(
            id: UUID(),
            name: "Sample",
            sourceFileName: "sample.gpx",
            importedAt: Date(timeIntervalSince1970: 1_700_000_000),
            activityHint: .running,
            distanceMeters: 80,
            elevationGainMeters: elevationGainMeters,
            elevationLossMeters: elevationGainMeters == nil ? nil : 0,
            boundingBox: GeoBoundingBox(minLatitude: 48.8566, maxLatitude: 48.857, minLongitude: 2.3522, maxLongitude: 2.353),
            originalPointCount: 2,
            simplifiedPointCount: 2,
            route: route,
            cues: [],
            offlineMapManifest: nil
        )
    }
}
