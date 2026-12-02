import CoreLocation
import Foundation
import Observation
import os
import RouteTraceShared
import UIKit

/// Records and navigates a route on the iPhone, without a watch.
///
/// Uses the same shared pieces as the watch (quality filter, navigation engine, track statistics,
/// alert tracker), so distances and cues match whichever device recorded.
@MainActor
@Observable
final class PhoneActivityRecorder {
    static let shared = PhoneActivityRecorder()

    enum Phase: Equatable {
        case idle
        case active
        case paused
    }

    private(set) var phase: Phase = .idle
    private(set) var route: RoutePackage?
    private(set) var activityKind: ActivityKind = .running
    private(set) var snapshot: NavigationSnapshot?
    private(set) var elapsedSeconds: TimeInterval = 0
    private(set) var distanceMeters: Double = 0
    private(set) var elevationGainMeters: Double?
    private(set) var currentSpeedMetersPerSecond: Double?
    private(set) var currentCoordinate: GeoCoordinate?
    private(set) var courseDegrees: Double?
    private(set) var track: [GeoCoordinate] = []
    private(set) var gpsState: GPSAcquisitionState = .idle
    private(set) var lastError: String?

    var isRecording: Bool { phase != .idle }

    var progressFraction: Double {
        guard let snapshot else { return 0 }
        let total = snapshot.progressDistanceMeters + snapshot.distanceRemainingMeters
        return total > 0 ? min(1, max(0, snapshot.progressDistanceMeters / total)) : 0
    }

    var averageSpeedMetersPerSecond: Double? {
        elapsedSeconds > 0 && distanceMeters > 0 ? distanceMeters / elapsedSeconds : nil
    }

    private static let logger = Logger(subsystem: "com.routetrace.app", category: "PhoneRecorder")
    private static let displayTrackSpacingMeters = 5.0

    private var recording: ActivityRecording?
    private var engine: RouteNavigationEngine?
    private var clock = ActivityClock()
    private var liveStats = LiveTrackStatistics()
    private var speedEstimator = SpeedEstimator()
    private var qualityFilter = LocationQualityFilter()
    private var alertTracker = NavigationAlertTracker()
    private var activeOffRouteEvent: OffRouteEvent?
    private var routeLocations: [CLLocation] = []

    private var updatesTask: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?
    private var backgroundSession: CLBackgroundActivitySession?
    private var serviceSession: CLServiceSession?

    private let liveActivity = LiveActivityController.shared

    private init() {
        RecordingControl.handler = { [weak self] command in
            switch command {
            case .pause: self?.pause()
            case .resume: self?.resume()
            }
        }
    }

    // MARK: - Lifecycle

    func start(route: RoutePackage, activityKind: ActivityKind, isReversed: Bool) {
        guard phase == .idle else { return }

        // Health access is only needed when saving at the end; never hold up the start on it.
        Task { await PhoneWorkoutSaver.requestAuthorization(for: activityKind) }

        self.route = route
        self.activityKind = activityKind
        engine = RouteNavigationEngine(routePackage: route)
        snapshot = engine?.makeInitialSnapshot(routeId: route.id)
        let recording = ActivityRecording(
            routeId: route.id,
            routeName: route.name,
            activityKind: activityKind,
            plannedRoutePoints: route.route,
            isReversed: isReversed ? true : nil
        )
        self.recording = recording
        clock = ActivityClock()
        liveStats = LiveTrackStatistics(activity: activityKind)
        speedEstimator.reset()
        qualityFilter.reset()
        alertTracker.reset()
        activeOffRouteEvent = nil
        routeLocations = []
        track = []
        elapsedSeconds = 0
        distanceMeters = 0
        elevationGainMeters = nil
        currentSpeedMetersPerSecond = nil
        lastError = nil
        gpsState = .acquiring

        clock.start(at: recording.startedAt)
        phase = .active
        UIApplication.shared.isIdleTimerDisabled = true
        startLocationUpdates()
        startTimer()

        liveActivity.start(
            activityId: recording.id,
            routeName: route.name,
            activityKind: activityKind,
            recordingDevice: .iPhone,
            status: liveStatus()
        )
    }

    func pause() {
        guard phase == .active else { return }
        phase = .paused
        clock.pause()
        elapsedSeconds = clock.elapsed()
        currentSpeedMetersPerSecond = nil
        stopLocationUpdates()
        publishLiveActivity(force: true)
    }

    func resume() {
        guard phase == .paused else { return }
        phase = .active
        clock.start()
        speedEstimator.reset()
        gpsState = qualityFilter.hasStabilized ? .ready : .acquiring
        startLocationUpdates()
        publishLiveActivity(force: true)
    }

    /// Ends the activity, saves it to the library and Health, and returns it for the result view.
    func finish(routeStore: RouteStore) async -> ActivityRecording? {
        guard phase != .idle else { return nil }
        clock.pause()
        let endDate = Date()
        closeOffRouteEvent(at: endDate)
        guard var finished = recording else { return nil }
        finished.endedAt = endDate
        finished.elapsedSeconds = clock.elapsed(at: endDate)
        finished.elevationGainMeters = liveStats.elevationGainMeters
        finished.title = ActivityNaming.title(
            startedAt: finished.startedAt,
            activityKind: activityKind,
            routeName: finished.routeName
        )
        let locations = routeLocations
        let gpsDistance = liveStats.distanceMeters
        tearDown()

        do {
            _ = try routeStore.saveActivity(finished)
        } catch {
            Self.logger.error("Saving activity failed: \(error.localizedDescription, privacy: .public)")
            lastError = error.localizedDescription
        }
        await PhoneWorkoutSaver.save(finished, distanceMeters: gpsDistance, locations: locations)
        return finished
    }

    func discard() {
        guard phase != .idle else { return }
        tearDown()
    }

    private func tearDown() {
        stopLocationUpdates()
        timerTask?.cancel()
        timerTask = nil
        UIApplication.shared.isIdleTimerDisabled = false
        liveActivity.end()
        phase = .idle
        route = nil
        engine = nil
        snapshot = nil
        recording = nil
        track = []
        currentCoordinate = nil
        gpsState = .idle
    }

    // MARK: - Location

    private func startLocationUpdates() {
        updatesTask?.cancel()
        // Keeps updates coming with the screen locked; shows the blue location pill.
        backgroundSession = CLBackgroundActivitySession()
        serviceSession = CLServiceSession(authorization: .whenInUse)
        updatesTask = Task { [weak self] in
            do {
                for try await update in CLLocationUpdate.liveUpdates(.fitness) {
                    guard !Task.isCancelled else { return }
                    if update.authorizationDenied || update.authorizationDeniedGlobally {
                        self?.lastError = "Location access is off. Allow it in Settings to record on iPhone."
                    }
                    if let location = update.location {
                        self?.handle(location)
                    }
                }
            } catch {
                self?.lastError = error.localizedDescription
            }
        }
    }

    private func stopLocationUpdates() {
        updatesTask?.cancel()
        updatesTask = nil
        backgroundSession?.invalidate()
        backgroundSession = nil
        serviceSession?.invalidate()
        serviceSession = nil
    }

    private func handle(_ location: CLLocation) {
        guard phase == .active, let route, let engine else { return }

        let input = LocationQualityInput(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            horizontalAccuracyMeters: location.horizontalAccuracy,
            speedMetersPerSecond: location.speed >= 0 ? location.speed : nil,
            timestamp: location.timestamp
        )
        let coordinate = GeoCoordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)

        switch qualityFilter.evaluate(input: input, activityKind: activityKind, batteryMode: .normal, mode: .recording) {
        case .rejected:
            gpsState = qualityFilter.hasStabilized ? .ready : .acquiring
            return
        case .previewOnly:
            currentCoordinate = coordinate
            gpsState = .acquiring
            return
        case .accepted:
            currentCoordinate = coordinate
            gpsState = .ready
        }
        if location.course >= 0 { courseDegrees = location.course }

        guard let update = engine.update(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            horizontalAccuracyMeters: location.horizontalAccuracy,
            speedMetersPerSecond: input.speedMetersPerSecond
        ) else { return }

        let point = TrackPoint(
            timestamp: location.timestamp,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            altitudeMeters: location.verticalAccuracy >= 0 ? location.altitude : nil,
            horizontalAccuracyMeters: location.horizontalAccuracy,
            speedMetersPerSecond: input.speedMetersPerSecond,
            snappedDistanceFromStartMeters: update.progressDistanceMeters,
            offRouteDistanceMeters: update.offRouteDistanceMeters
        )
        let previous = recording?.trackPoints.last
        recording?.trackPoints.append(point)
        routeLocations.append(location)
        liveStats.add(point)
        distanceMeters = liveStats.distanceMeters
        elevationGainMeters = liveStats.elevationGainMeters
        recording?.totalDistanceMeters = update.progressDistanceMeters
        if let last = track.last, MapMath.haversineMeters(from: last, to: coordinate) < Self.displayTrackSpacingMeters {
            // Too close to the last drawn point.
        } else {
            track.append(coordinate)
        }

        if let speed = input.speedMetersPerSecond {
            speedEstimator.add(speedMetersPerSecond: speed, at: location.timestamp)
        } else if let previous {
            let dt = location.timestamp.timeIntervalSince(previous.timestamp)
            if dt > 0 {
                speedEstimator.add(
                    speedMetersPerSecond: MapMath.haversineMeters(from: previous.coordinate, to: coordinate) / dt,
                    at: location.timestamp
                )
            }
        }
        currentSpeedMetersPerSecond = speedEstimator.current(at: location.timestamp)

        let newSnapshot = engine.makeSnapshot(
            routeId: route.id,
            coordinate: update.isOffRoute ? coordinate : update.projectedCoordinate,
            speed: currentSpeedMetersPerSecond,
            update: update
        )
        snapshot = newSnapshot
        updateOffRouteEvents(update: update, coordinate: coordinate)

        let alerts = alertTracker.alerts(for: newSnapshot, activity: activityKind, speedMetersPerSecond: currentSpeedMetersPerSecond)
        publishLiveActivity(alert: alerts.first)
    }

    private func updateOffRouteEvents(update: RouteNavigationUpdate, coordinate: GeoCoordinate) {
        if update.isOffRoute {
            if let event = activeOffRouteEvent {
                let updated = OffRouteEvent(
                    id: event.id,
                    startedAt: event.startedAt,
                    endedAt: nil,
                    maxDistanceMeters: max(event.maxDistanceMeters, update.offRouteDistanceMeters),
                    coordinate: coordinate
                )
                activeOffRouteEvent = updated
                if let index = recording?.offRouteEvents.firstIndex(where: { $0.id == event.id }) {
                    recording?.offRouteEvents[index] = updated
                }
            } else {
                let event = OffRouteEvent(
                    startedAt: Date(),
                    maxDistanceMeters: update.offRouteDistanceMeters,
                    coordinate: coordinate
                )
                activeOffRouteEvent = event
                recording?.offRouteEvents.append(event)
            }
        } else {
            closeOffRouteEvent(at: Date())
        }
    }

    private func closeOffRouteEvent(at date: Date) {
        guard let event = activeOffRouteEvent else { return }
        let closed = OffRouteEvent(
            id: event.id,
            startedAt: event.startedAt,
            endedAt: date,
            maxDistanceMeters: event.maxDistanceMeters,
            coordinate: event.coordinate
        )
        if let index = recording?.offRouteEvents.firstIndex(where: { $0.id == event.id }) {
            recording?.offRouteEvents[index] = closed
        }
        activeOffRouteEvent = nil
    }

    // MARK: - Timer and Live Activity

    private func startTimer() {
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.tick()
            }
        }
    }

    private func tick() {
        let now = Date()
        elapsedSeconds = clock.elapsed(at: now)
        if phase == .active {
            recording?.elapsedSeconds = elapsedSeconds
            currentSpeedMetersPerSecond = speedEstimator.current(at: now)
        }
    }

    private func liveStatus() -> RouteLiveActivityStatus {
        RouteLiveActivityStatus(
            timerStartDate: phase == .active ? Date().addingTimeInterval(-clock.elapsed()) : nil,
            elapsedSeconds: clock.elapsed(),
            distanceMeters: distanceMeters,
            distanceRemainingMeters: snapshot?.distanceRemainingMeters,
            progressFraction: snapshot == nil ? nil : progressFraction,
            elevationGainMeters: activityKind.showsElevation ? elevationGainMeters : nil,
            isPaused: phase == .paused,
            isOffRoute: snapshot?.isOffRoute ?? false,
            offRouteDistanceMeters: snapshot?.offRouteDistanceMeters ?? 0
        )
    }

    private func publishLiveActivity(force: Bool = false, alert: NavigationAlert? = nil) {
        liveActivity.update(liveStatus(), force: force, alert: alert.flatMap(Self.alertText))
    }

    private static func alertText(_ alert: NavigationAlert) -> LiveActivityAlert? {
        switch alert {
        case .approachingTurn(let cue, let distance):
            LiveActivityAlert(title: cue.instruction, body: "In \(RouteFormatting.distance(distance))")
        case .offRoute(let distance), .farOffRoute(let distance):
            LiveActivityAlert(title: "Off route", body: "\(RouteFormatting.distance(distance)) from the route")
        case .backOnRoute:
            nil
        case .arrived:
            LiveActivityAlert(title: "Arrived", body: "You reached the end of the route")
        }
    }
}
