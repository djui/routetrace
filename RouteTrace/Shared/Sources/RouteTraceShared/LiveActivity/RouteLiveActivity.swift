import Foundation
#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif

/// Which device records the activity a Live Activity shows.
public enum RecordingDevice: String, Codable, Sendable, Hashable {
    case iPhone
    case watch
}

/// What the iPhone Live Activity shows. Kept small: ActivityKit caps an update at 4 KB.
public struct RouteLiveActivityStatus: Codable, Sendable, Hashable {
    /// When running, the moment elapsed time was zero, so the timer ticks without updates.
    public var timerStartDate: Date?
    public var elapsedSeconds: TimeInterval
    public var distanceMeters: Double
    /// Nil when tracking without a route.
    public var distanceRemainingMeters: Double?
    public var progressFraction: Double?
    public var elevationGainMeters: Double?
    public var isPaused: Bool
    public var isOffRoute: Bool
    public var offRouteDistanceMeters: Double
    public var updatedAt: Date

    public init(
        timerStartDate: Date?,
        elapsedSeconds: TimeInterval,
        distanceMeters: Double,
        distanceRemainingMeters: Double?,
        progressFraction: Double?,
        elevationGainMeters: Double?,
        isPaused: Bool,
        isOffRoute: Bool,
        offRouteDistanceMeters: Double,
        updatedAt: Date = Date()
    ) {
        self.timerStartDate = timerStartDate
        self.elapsedSeconds = elapsedSeconds
        self.distanceMeters = distanceMeters
        self.distanceRemainingMeters = distanceRemainingMeters
        self.progressFraction = progressFraction
        self.elevationGainMeters = elevationGainMeters
        self.isPaused = isPaused
        self.isOffRoute = isOffRoute
        self.offRouteDistanceMeters = offRouteDistanceMeters
        self.updatedAt = updatedAt
    }

    /// Updates are budgeted; skip ones that wouldn't change what the Live Activity shows.
    /// The timer renders itself from `timerStartDate`.
    public func isVisuallyEquivalent(to other: RouteLiveActivityStatus) -> Bool {
        Int(distanceMeters / 10) == Int(other.distanceMeters / 10)
            && Int((progressFraction ?? 0) * 100) == Int((other.progressFraction ?? 0) * 100)
            && Int((distanceRemainingMeters ?? 0) / 10) == Int((other.distanceRemainingMeters ?? 0) / 10)
            && Int(elevationGainMeters ?? 0) == Int(other.elevationGainMeters ?? 0)
            && isPaused == other.isPaused
            && isOffRoute == other.isOffRoute
            && Int(offRouteDistanceMeters / 10) == Int(other.offRouteDistanceMeters / 10)
            && abs((timerStartDate ?? .distantPast).timeIntervalSince(other.timerStartDate ?? .distantPast)) < 1
    }
}

/// Watch → iPhone envelope for `RouteLiveActivityStatus`.
public struct WatchLiveStatusMessage: Codable, Sendable {
    public let activityId: UUID
    public let routeName: String
    public let activityKind: ActivityKind
    public let status: RouteLiveActivityStatus

    public init(activityId: UUID, routeName: String, activityKind: ActivityKind, status: RouteLiveActivityStatus) {
        self.activityId = activityId
        self.routeName = routeName
        self.activityKind = activityKind
        self.status = status
    }

    public var dictionaryRepresentation: [String: Any] {
        var dictionary: [String: Any] = ["type": WatchMessageType.liveStatus]
        if let data = try? RouteTracePayloadCoding.encode(self) {
            dictionary["status"] = data
        }
        return dictionary
    }

    public init?(dictionary: [String: Any]) {
        guard dictionary["type"] as? String == WatchMessageType.liveStatus,
              let data = dictionary["status"] as? Data,
              let message = try? RouteTracePayloadCoding.decode(WatchLiveStatusMessage.self, from: data)
        else { return nil }
        self = message
    }
}

#if canImport(ActivityKit) && os(iOS)
public struct RouteLiveActivityAttributes: ActivityAttributes {
    public typealias ContentState = RouteLiveActivityStatus

    public let activityId: UUID
    public let routeName: String
    public let activityKind: ActivityKind
    public let recordingDevice: RecordingDevice

    public init(activityId: UUID, routeName: String, activityKind: ActivityKind, recordingDevice: RecordingDevice) {
        self.activityId = activityId
        self.routeName = routeName
        self.activityKind = activityKind
        self.recordingDevice = recordingDevice
    }
}
#endif
