import Foundation

public enum ActivityKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case trailRunning
    case running
    case gravelCycling
    case roadCycling
    case hiking

    public var id: String { rawValue }

    public static var allCases: [ActivityKind] {
        [.trailRunning, .running, .hiking, .gravelCycling, .roadCycling]
    }

    public var displayName: String {
        switch self {
        case .running: "Running"
        case .roadCycling: "Road Cycling"
        case .gravelCycling: "Gravel Cycling"
        case .trailRunning: "Trail Running"
        case .hiking: "Hiking"
        }
    }

    public var informalName: String {
        switch self {
        case .running: "run"
        case .trailRunning: "trail run"
        case .gravelCycling: "gravel biking"
        case .roadCycling: "road biking"
        case .hiking: "hike"
        }
    }

    public var systemImage: String {
        switch self {
        case .trailRunning, .running: "figure.run"
        case .hiking: "figure.hiking"
        case .gravelCycling, .roadCycling: "bicycle"
        }
    }

    public var simplificationToleranceMeters: Double {
        switch self {
        case .running, .trailRunning, .hiking: 4
        case .gravelCycling: 6
        case .roadCycling: 12
        }
    }

    public var navigationDensifyMaxSegmentMeters: Double {
        switch self {
        case .running, .trailRunning, .hiking: 25
        case .gravelCycling: 35
        case .roadCycling: 50
        }
    }

    public var corridorBufferMeters: Double {
        switch self {
        case .running, .trailRunning, .hiking: 400
        case .roadCycling: 1500
        case .gravelCycling: 3500
        }
    }

    public var offRouteWarningMeters: Double {
        switch self {
        case .running, .trailRunning, .hiking: 25
        case .roadCycling: 40
        case .gravelCycling: 50
        }
    }

    public var offRouteCriticalMeters: Double {
        switch self {
        case .running, .trailRunning, .hiking: 50
        case .roadCycling: 80
        case .gravelCycling: 100
        }
    }

    public var speedCategory: SpeedCategory {
        switch self {
        case .running, .trailRunning, .hiking: .running
        case .gravelCycling, .roadCycling: .cycling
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
