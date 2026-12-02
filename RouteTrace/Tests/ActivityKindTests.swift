import XCTest
@testable import RouteTraceShared

final class ActivityKindTests: XCTestCase {
    func testEveryKindBelongsToExactlyOneMode() {
        let grouped = ActivityMode.allCases.flatMap(\.kinds)
        XCTAssertEqual(Set(grouped), Set(ActivityKind.allCases))
        XCTAssertEqual(grouped.count, ActivityKind.allCases.count)
    }

    func testNewKindsRoundTripByRawValue() {
        for kind in [ActivityKind.walking, .mountainBiking, .kayaking, .crossCountrySkiing] {
            XCTAssertEqual(ActivityKind(rawValue: kind.rawValue), kind)
        }
    }

    func testKayakingSkipsTurnsAndElevationAndShowsSpeed() {
        XCTAssertFalse(ActivityKind.kayaking.announcesTurns)
        XCTAssertFalse(ActivityKind.kayaking.showsElevation)
        XCTAssertEqual(ActivityKind.kayaking.defaultSpeedDisplayMode, .speed)
        XCTAssertFalse(ActivityKind.kayaking.isCycling)
        XCTAssertGreaterThan(ActivityKind.kayaking.offRouteWarningMeters, ActivityKind.hiking.offRouteWarningMeters)
    }

    func testPowerZonesOnlyForBikes() {
        XCTAssertEqual(WorkoutZoneMetric.metrics(for: .mountainBiking), [.heartRate, .cyclingPower])
        XCTAssertEqual(WorkoutZoneMetric.metrics(for: .kayaking), [.heartRate])
        XCTAssertEqual(WorkoutZoneMetric.metrics(for: .crossCountrySkiing), [.heartRate])
    }

    func testNoTurnAlertsWhileKayaking() {
        let cue = RouteCue(
            id: UUID(),
            distanceFromStartMeters: 100,
            coordinate: GeoCoordinate(latitude: 0, longitude: 0),
            kind: .turnLeft,
            instruction: "Turn left",
            bearingBefore: 0,
            bearingAfter: 270
        )
        let snapshot = NavigationSnapshot(
            routeId: UUID(),
            progressDistanceMeters: 80,
            distanceRemainingMeters: 1000,
            offRouteDistanceMeters: 0,
            isOffRoute: false,
            isCriticallyOffRoute: false,
            nextCue: cue,
            distanceToNextCueMeters: 20,
            currentSpeedMetersPerSecond: 2,
            currentCoordinate: nil,
            completedTrack: [],
            actualTrack: [],
            updatedAt: Date()
        )
        var kayak = NavigationAlertTracker()
        XCTAssertTrue(kayak.alerts(for: snapshot, activity: .kayaking, speedMetersPerSecond: 2).isEmpty)
        var hike = NavigationAlertTracker()
        XCTAssertEqual(hike.alerts(for: snapshot, activity: .hiking, speedMetersPerSecond: 2).count, 1)
    }

    func testLiveStatusSkipsInvisibleChanges() {
        let start = Date()
        let base = RouteLiveActivityStatus(
            timerStartDate: start,
            elapsedSeconds: 60,
            distanceMeters: 1000,
            distanceRemainingMeters: 4000,
            progressFraction: 0.2,
            elevationGainMeters: 50,
            isPaused: false,
            isOffRoute: false,
            offRouteDistanceMeters: 0
        )
        var tiny = base
        tiny.distanceMeters = 1003
        tiny.elapsedSeconds = 61
        XCTAssertTrue(base.isVisuallyEquivalent(to: tiny))

        var paused = base
        paused.isPaused = true
        XCTAssertFalse(base.isVisuallyEquivalent(to: paused))
    }

    func testWatchLiveStatusMessageRoundTrips() throws {
        let status = RouteLiveActivityStatus(
            timerStartDate: nil,
            elapsedSeconds: 10,
            distanceMeters: 20,
            distanceRemainingMeters: nil,
            progressFraction: nil,
            elevationGainMeters: nil,
            isPaused: true,
            isOffRoute: false,
            offRouteDistanceMeters: 0,
            // The payload coding stores whole seconds.
            updatedAt: Date(timeIntervalSince1970: 1_000_000)
        )
        let message = WatchLiveStatusMessage(activityId: UUID(), routeName: "Loop", activityKind: .kayaking, status: status)
        let decoded = try XCTUnwrap(WatchLiveStatusMessage(dictionary: message.dictionaryRepresentation))
        XCTAssertEqual(decoded.activityId, message.activityId)
        XCTAssertEqual(decoded.activityKind, .kayaking)
        XCTAssertEqual(decoded.status, status)
    }
}
