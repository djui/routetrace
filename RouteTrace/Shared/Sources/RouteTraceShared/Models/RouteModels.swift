import Foundation

/// How an activity moves; groups the activity type picker.
public enum ActivityMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case foot
    case wheels
    case water
    case snow

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .foot: "Foot"
        case .wheels: "Bike"
        case .water: "Water"
        case .snow: "Snow"
        }
    }

    public var systemImage: String {
        switch self {
        case .foot: "figure.walk"
        case .wheels: "bicycle"
        case .water: "figure.outdoor.rowing"
        case .snow: "snowflake"
        }
    }

    public var kinds: [ActivityKind] {
        ActivityKind.allCases.filter { $0.mode == self }
    }
}

public enum ActivityKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case trailRunning
    case running
    case gravelCycling
    case roadCycling
    case hiking
    case walking
    case mountainBiking
    case kayaking
    case crossCountrySkiing

    public var id: String { rawValue }

    public static var allCases: [ActivityKind] {
        [
            .walking, .hiking, .running, .trailRunning,
            .roadCycling, .gravelCycling, .mountainBiking,
            .kayaking,
            .crossCountrySkiing
        ]
    }

    public var mode: ActivityMode {
        switch self {
        case .walking, .hiking, .running, .trailRunning: .foot
        case .roadCycling, .gravelCycling, .mountainBiking: .wheels
        case .kayaking: .water
        case .crossCountrySkiing: .snow
        }
    }

    public var displayName: String {
        switch self {
        case .running: "Running"
        case .roadCycling: "Road Cycling"
        case .gravelCycling: "Gravel Cycling"
        case .trailRunning: "Trail Running"
        case .hiking: "Hiking"
        case .walking: "Walking"
        case .mountainBiking: "Mountain Biking"
        case .kayaking: "Kayaking"
        case .crossCountrySkiing: "Cross-country Skiing"
        }
    }

    /// Short label for chips and compact pickers.
    public var shortName: String {
        switch self {
        case .running: "Run"
        case .roadCycling: "Road"
        case .gravelCycling: "Gravel"
        case .trailRunning: "Trail Run"
        case .hiking: "Hike"
        case .walking: "Walk"
        case .mountainBiking: "MTB"
        case .kayaking: "Kayak"
        case .crossCountrySkiing: "XC Ski"
        }
    }

    public var informalName: String {
        switch self {
        case .running: "run"
        case .trailRunning: "trail run"
        case .gravelCycling: "gravel biking"
        case .roadCycling: "road biking"
        case .hiking: "hike"
        case .walking: "walk"
        case .mountainBiking: "mountain biking"
        case .kayaking: "kayaking"
        case .crossCountrySkiing: "cross-country skiing"
        }
    }

    public var systemImage: String {
        switch self {
        case .trailRunning, .running: "figure.run"
        case .hiking: "figure.hiking"
        case .walking: "figure.walk"
        case .gravelCycling, .roadCycling: "bicycle"
        case .mountainBiking: "figure.outdoor.cycle"
        case .kayaking: "figure.outdoor.rowing"
        case .crossCountrySkiing: "figure.skiing.crosscountry"
        }
    }

    /// Bikes record cycling distance and can use power zones.
    public var isCycling: Bool {
        mode == .wheels
    }

    /// Water routes are waypoint lines, not paths: turn prompts would only be noise.
    public var announcesTurns: Bool {
        self != .kayaking
    }

    /// Climb and the elevation profile mean nothing on a lake.
    public var showsElevation: Bool {
        self != .kayaking
    }

    /// What the activity picker lists as changing for this type; empty when nothing notable does.
    public var behaviourSummary: [String] {
        switch self {
        case .kayaking:
            ["Shows speed, not pace", "Hides climb and elevation", "No turn prompts; off-route alerts only past 60 m", "Saved to Health as Paddle Sports"]
        case .crossCountrySkiing:
            ["Shows speed, not pace", "Saved to Health as Cross-country Skiing"]
        case .mountainBiking:
            ["Shows speed", "Slightly wider off-route tolerance for trails"]
        case .walking:
            ["Shows pace", "Saved to Health as Walking"]
        default:
            []
        }
    }

    public var simplificationToleranceMeters: Double {
        switch self {
        case .running, .trailRunning, .hiking, .walking: 4
        case .gravelCycling, .mountainBiking, .crossCountrySkiing: 6
        case .roadCycling: 12
        case .kayaking: 10
        }
    }

    public var navigationDensifyMaxSegmentMeters: Double {
        switch self {
        case .running, .trailRunning, .hiking, .walking: 25
        case .gravelCycling, .mountainBiking, .crossCountrySkiing: 35
        case .roadCycling, .kayaking: 50
        }
    }

    public var corridorBufferMeters: Double {
        switch self {
        case .running, .trailRunning, .hiking, .walking: 400
        case .roadCycling: 1500
        case .gravelCycling: 3500
        case .mountainBiking, .crossCountrySkiing: 1500
        case .kayaking: 2000
        }
    }

    public var offRouteWarningMeters: Double {
        switch self {
        case .running, .trailRunning, .hiking, .walking: 25
        case .mountainBiking, .crossCountrySkiing: 30
        case .roadCycling: 40
        case .gravelCycling: 50
        case .kayaking: 60
        }
    }

    public var offRouteCriticalMeters: Double {
        switch self {
        case .running, .trailRunning, .hiking, .walking: 50
        case .mountainBiking, .crossCountrySkiing: 60
        case .roadCycling: 80
        case .gravelCycling: 100
        case .kayaking: 150
        }
    }

    /// Pace-style (minutes per km) versus speed-style (km/h) activities.
    public var speedCategory: SpeedCategory {
        switch self {
        case .running, .trailRunning, .hiking, .walking: .running
        case .gravelCycling, .roadCycling, .mountainBiking, .kayaking, .crossCountrySkiing: .cycling
        }
    }

    public var defaultSpeedDisplayMode: SpeedDisplayMode {
        switch speedCategory {
        case .running: .pace
        case .cycling: .speed
        }
    }
}

public struct GeoCoordinate: Codable, Sendable, Hashable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct GeoBoundingBox: Codable, Sendable, Hashable {
    public let minLatitude: Double
    public let maxLatitude: Double
    public let minLongitude: Double
    public let maxLongitude: Double

    public init(minLatitude: Double, maxLatitude: Double, minLongitude: Double, maxLongitude: Double) {
        self.minLatitude = minLatitude
        self.maxLatitude = maxLatitude
        self.minLongitude = minLongitude
        self.maxLongitude = maxLongitude
    }

    public var center: GeoCoordinate {
        GeoCoordinate(
            latitude: (minLatitude + maxLatitude) / 2,
            longitude: (minLongitude + maxLongitude) / 2
        )
    }
}

public struct RoutePoint: Codable, Sendable, Identifiable, Hashable {
    public let id: Int
    public let latitude: Double
    public let longitude: Double
    public let elevationMeters: Double?
    public let distanceFromStartMeters: Double
    public let bearingDegrees: Double?

    public var coordinate: GeoCoordinate {
        GeoCoordinate(latitude: latitude, longitude: longitude)
    }
}

public enum RouteCueKind: String, Codable, Sendable {
    case start
    case finish
    case `continue`
    case slightLeft
    case slightRight
    case turnLeft
    case turnRight
    case sharpLeft
    case sharpRight
    case uTurn
}

extension RouteCueKind {
    public var systemImage: String {
        switch self {
        case .start: "flag.fill"
        case .finish: "flag.checkered"
        case .continue: "arrow.up"
        case .slightLeft: "arrow.up.left"
        case .slightRight: "arrow.up.right"
        case .turnLeft: "arrow.turn.up.left"
        case .turnRight: "arrow.turn.up.right"
        case .sharpLeft: "arrow.turn.left.up"
        case .sharpRight: "arrow.turn.right.up"
        case .uTurn: "arrow.uturn.up"
        }
    }
}

public struct RouteCue: Codable, Sendable, Identifiable, Hashable {
    public let id: UUID
    public let distanceFromStartMeters: Double
    public let coordinate: GeoCoordinate
    public let kind: RouteCueKind
    public let instruction: String
    public let bearingBefore: Double
    public let bearingAfter: Double
}

public enum OfflinePackStatus: String, Codable, Sendable {
    case missing
    case partial
    case ready
}

public struct OfflineMapManifest: Codable, Sendable {
    public let packBuiltAt: Date
    public let minZoom: Int
    public let maxZoom: Int
    public let tileCount: Int
    public let packSizeBytes: Int64
    public let tileFormat: String
    public let tileSizePixels: Int

    public init(
        packBuiltAt: Date = Date(),
        minZoom: Int,
        maxZoom: Int,
        tileCount: Int,
        packSizeBytes: Int64,
        tileFormat: String = "png",
        tileSizePixels: Int = 256
    ) {
        self.packBuiltAt = packBuiltAt
        self.minZoom = minZoom
        self.maxZoom = maxZoom
        self.tileCount = tileCount
        self.packSizeBytes = packSizeBytes
        self.tileFormat = tileFormat
        self.tileSizePixels = tileSizePixels
    }
}

public struct RoutePackage: Codable, Sendable, Identifiable {
    public let id: UUID
    public let name: String
    public let sourceFileName: String
    public let importedAt: Date
    public let activityHint: ActivityKind
    public let distanceMeters: Double
    public let elevationGainMeters: Double?
    public let elevationLossMeters: Double?
    public let boundingBox: GeoBoundingBox
    public let originalPointCount: Int
    public let simplifiedPointCount: Int
    public let route: [RoutePoint]
    public let cues: [RouteCue]
    public let offlineMapManifest: OfflineMapManifest?
    public let navigationWarning: String?

    public init(
        id: UUID,
        name: String,
        sourceFileName: String,
        importedAt: Date,
        activityHint: ActivityKind,
        distanceMeters: Double,
        elevationGainMeters: Double?,
        elevationLossMeters: Double?,
        boundingBox: GeoBoundingBox,
        originalPointCount: Int,
        simplifiedPointCount: Int,
        route: [RoutePoint],
        cues: [RouteCue],
        offlineMapManifest: OfflineMapManifest?,
        navigationWarning: String? = nil
    ) {
        self.id = id
        self.name = name
        self.sourceFileName = sourceFileName
        self.importedAt = importedAt
        self.activityHint = activityHint
        self.distanceMeters = distanceMeters
        self.elevationGainMeters = elevationGainMeters
        self.elevationLossMeters = elevationLossMeters
        self.boundingBox = boundingBox
        self.originalPointCount = originalPointCount
        self.simplifiedPointCount = simplifiedPointCount
        self.route = route
        self.cues = cues
        self.offlineMapManifest = offlineMapManifest
        self.navigationWarning = navigationWarning
    }

    public var hasElevationData: Bool {
        route.contains { $0.elevationMeters != nil }
    }

    /// Length of the simplified navigation polyline that progress is measured along.
    ///
    /// Slightly shorter than `distanceMeters` (measured on the full-resolution GPX), so remaining
    /// distance must use this value to reach zero at the finish.
    public var navigationDistanceMeters: Double {
        route.last?.distanceFromStartMeters ?? distanceMeters
    }

    /// Returns true when an on-disk copy can be skipped during Watch route materialization.
    public func hasSameWatchMaterializedContent(as other: RoutePackage) -> Bool {
        importedAt == other.importedAt
            && name == other.name
            && simplifiedPointCount == other.simplifiedPointCount
            && offlineStatus == other.offlineStatus
            && hasElevationData == other.hasElevationData
            && elevationGainMeters == other.elevationGainMeters
            && routeEndpointsMatch(other)
    }

    private func routeEndpointsMatch(_ other: RoutePackage) -> Bool {
        guard let first, let last, let otherFirst = other.route.first, let otherLast = other.route.last else {
            return route.isEmpty && other.route.isEmpty
        }
        return first.coordinate == otherFirst.coordinate && last.coordinate == otherLast.coordinate
    }

    private var first: RoutePoint? { route.first }
    private var last: RoutePoint? { route.last }

    public var offlineStatus: OfflinePackStatus {
        guard let manifest = offlineMapManifest else { return .missing }
        if manifest.tileCount == 0 { return .missing }
        if manifest.tileCount < 3 { return .partial }
        return .ready
    }

    public func renamed(to newName: String) -> RoutePackage {
        RoutePackage(
            id: id,
            name: newName,
            sourceFileName: sourceFileName,
            importedAt: importedAt,
            activityHint: activityHint,
            distanceMeters: distanceMeters,
            elevationGainMeters: elevationGainMeters,
            elevationLossMeters: elevationLossMeters,
            boundingBox: boundingBox,
            originalPointCount: originalPointCount,
            simplifiedPointCount: simplifiedPointCount,
            route: route,
            cues: cues,
            offlineMapManifest: offlineMapManifest,
            navigationWarning: navigationWarning
        )
    }
}

public enum TransferState: String, Codable, Sendable {
    case notSent
    case queued
    case transferring
    case installed
    case failed
    /// Deleted on the watch by the user; not re-sent automatically.
    case removedFromWatch
}

public struct RouteTransferMetadata: Codable, Sendable {
    public static let schemaVersion = 1

    public let type: String
    public let routeId: UUID
    public let name: String
    public let distanceMeters: Double
    public let hasOfflineMap: Bool
    public let activityHint: ActivityKind
    public let schemaVersion: Int

    public init(routePackage: RoutePackage) {
        self.type = WatchMessageType.routePackage
        self.routeId = routePackage.id
        self.name = routePackage.name
        self.distanceMeters = routePackage.distanceMeters
        self.hasOfflineMap = routePackage.offlineMapManifest != nil
        self.activityHint = routePackage.activityHint
        self.schemaVersion = Self.schemaVersion
    }

    public var dictionaryRepresentation: [String: Any] {
        [
            "type": type,
            "routeId": routeId.uuidString,
            "name": name,
            "distanceMeters": distanceMeters,
            "hasOfflineMap": hasOfflineMap,
            "activityHint": activityHint.rawValue,
            "schemaVersion": schemaVersion
        ]
    }
}
