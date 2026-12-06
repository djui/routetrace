import Foundation

/// What a recorded track can be colored by on the map.
public enum TrackColorMetric: String, CaseIterable, Codable, Sendable, Identifiable {
    case heartRateZones
    case speed
    case elevation
    case plain

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .heartRateZones: "Heart Rate"
        case .speed: "Speed"
        case .elevation: "Elevation"
        case .plain: "Plain"
        }
    }

    public var systemImage: String {
        switch self {
        case .heartRateZones: "heart.fill"
        case .speed: "speedometer"
        case .elevation: "mountain.2.fill"
        case .plain: "line.diagonal"
        }
    }
}

/// A run of track points that share one color level, or a dashed connector across a gap.
public struct LeveledTrackSegment: Sendable, Hashable {
    public let coordinates: [GeoCoordinate]
    /// 0 (lowest) up to `levelCount - 1` (highest); nil for gap connectors.
    public let level: Int?

    public var isGapConnector: Bool { level == nil }
}

/// The track split into color levels, and the value range the levels span.
public struct LeveledTrack: Sendable {
    public let segments: [LeveledTrackSegment]
    public let levelCount: Int
    /// The value at level 0 and at the top level, in base units (m/s or metres).
    public let range: ClosedRange<Double>
}

/// Colors a track by speed or elevation, the way workout apps paint pace onto a route.
///
/// Values are smoothed so GPS noise doesn't flicker the line, and the scale spans the 5th to
/// 95th percentile so a single spike (a car ride, a bad altitude fix) doesn't flatten the rest.
public enum MetricTrackSegmenter {
    public static let defaultLevelCount = 8

    public static func track(
        from trackPoints: [TrackPoint],
        metric: TrackColorMetric,
        levelCount: Int = defaultLevelCount,
        smoothingWindow: Int = 9
    ) -> LeveledTrack? {
        guard metric == .speed || metric == .elevation, trackPoints.count >= 2, levelCount >= 2 else { return nil }

        let runs = TrackSegmentSplitter.continuousSegments(from: trackPoints).filter { $0.count >= 2 }
        let valuesPerRun = runs.map { smoothed(values(for: $0, metric: metric), window: smoothingWindow) }
        let all = valuesPerRun.flatMap { $0.compactMap { $0 } }.sorted()
        guard all.count >= 2 else { return nil }

        let low = all[Int(Double(all.count - 1) * 0.05)]
        let high = all[Int(Double(all.count - 1) * 0.95)]
        let minimumSpan = metric == .speed ? 0.3 : 5
        guard high - low >= minimumSpan else { return nil }

        func level(_ value: Double?) -> Int? {
            guard let value else { return nil }
            let fraction = min(1, max(0, (value - low) / (high - low)))
            return min(levelCount - 1, Int(fraction * Double(levelCount)))
        }

        var segments: [LeveledTrackSegment] = []
        for (runIndex, run) in runs.enumerated() {
            let levels = valuesPerRun[runIndex].map(level)
            // Points without a value take the nearest known level.
            let filled = forwardBackwardFilled(levels) ?? Array(repeating: 0, count: run.count)

            var current: [GeoCoordinate] = [run[0].coordinate]
            var currentLevel = filled[0]
            for index in 1..<run.count {
                // Each step takes the color of the point it ends at.
                if filled[index] != currentLevel, current.count >= 2 {
                    segments.append(LeveledTrackSegment(coordinates: current, level: currentLevel))
                    current = [current[current.count - 1]]
                }
                currentLevel = filled[index]
                current.append(run[index].coordinate)
            }
            if current.count >= 2 {
                segments.append(LeveledTrackSegment(coordinates: current, level: currentLevel))
            }

            if runIndex < runs.count - 1, let last = run.last, let next = runs[runIndex + 1].first {
                segments.append(LeveledTrackSegment(coordinates: [last.coordinate, next.coordinate], level: nil))
            }
        }
        return LeveledTrack(segments: segments, levelCount: levelCount, range: low...high)
    }

    private static func values(for run: [TrackPoint], metric: TrackColorMetric) -> [Double?] {
        switch metric {
        case .elevation:
            return run.map(\.altitudeMeters)
        case .speed:
            return run.indices.map { index in
                if let reported = run[index].speedMetersPerSecond, reported >= 0, reported.isFinite {
                    return reported
                }
                guard index > 0 else { return nil }
                let dt = run[index].timestamp.timeIntervalSince(run[index - 1].timestamp)
                guard dt > 0 else { return nil }
                return MapMath.haversineMeters(from: run[index - 1].coordinate, to: run[index].coordinate) / dt
            }
        case .heartRateZones, .plain:
            return run.map { _ in nil }
        }
    }

    /// Centered moving average over the known values.
    static func smoothed(_ values: [Double?], window: Int) -> [Double?] {
        guard window > 1 else { return values }
        let half = window / 2
        return values.indices.map { index in
            guard values[index] != nil else { return nil }
            let lower = max(0, index - half)
            let upper = min(values.count - 1, index + half)
            let known = values[lower...upper].compactMap { $0 }
            return known.isEmpty ? nil : known.reduce(0, +) / Double(known.count)
        }
    }

    private static func forwardBackwardFilled(_ levels: [Int?]) -> [Int]? {
        guard let firstKnown = levels.first(where: { $0 != nil }) ?? nil else { return nil }
        var last = firstKnown
        return levels.map { level in
            if let level { last = level }
            return last
        }
    }
}

/// Speed colors for the live track on the Watch, relative to the runner's own average.
///
/// A fixed scale can't suit both a 4 min/km runner and a 16 min/km trail climb, and percentiles
/// would recolor old parts of the track as the run goes on. Relative to the average moving
/// speed, red means well below your usual pace and green well above it.
public enum LiveSpeedColoring {
    public static let levelCount = MetricTrackSegmenter.defaultLevelCount
    /// Speeds at or below this share of the average get the lowest level.
    public static let slowRatio = 0.6
    /// Speeds at or above this share of the average get the highest level.
    public static let fastRatio = 1.4
    /// Below this the average is too uncertain (start, standing) to color by.
    public static let minimumAverageSpeed = 0.3

    public static func level(speed: Double?, averageSpeed: Double?) -> Int? {
        guard let speed, speed.isFinite,
              let averageSpeed, averageSpeed >= minimumAverageSpeed else { return nil }
        let fraction = min(1, max(0, (speed / averageSpeed - slowRatio) / (fastRatio - slowRatio)))
        return min(levelCount - 1, Int(fraction * Double(levelCount)))
    }

    /// Consecutive point ranges with the same level; neighbouring runs share their boundary point
    /// so the line has no gaps. A nil level means "no color yet".
    public static func runs(levels: [Int?]) -> [(range: ClosedRange<Int>, level: Int?)] {
        guard levels.count >= 2 else { return [] }
        var result: [(range: ClosedRange<Int>, level: Int?)] = []
        var start = 0
        var current = levels[1]
        for index in 2..<levels.count where levels[index] != current {
            result.append((start...(index - 1), current))
            start = index - 1
            current = levels[index]
        }
        result.append((start...(levels.count - 1), current))
        return result
    }
}

/// Color runs of the live track, built one point at a time.
///
/// A level change only starts a new run once it has held for `minimumRunPoints` points, so speed
/// noise doesn't chop a long track into thousands of tiny differently-colored pieces, each of
/// which the Watch has to draw separately. Neighbouring runs share their boundary point.
public struct LiveSpeedColorRuns: Sendable, Equatable {
    public struct Run: Sendable, Equatable {
        public var range: ClosedRange<Int>
        public var level: Int?

        public init(range: ClosedRange<Int>, level: Int?) {
            self.range = range
            self.level = level
        }
    }

    /// About 50 m of track at the Watch's 4 m display spacing.
    public static let defaultMinimumRunPoints = 12

    public private(set) var runs: [Run] = []
    public private(set) var pointCount = 0

    private let minimumRunPoints: Int
    private var pendingStart = 0
    private var pendingCount = 0
    private var pendingLevelSum = 0
    private var pendingKnownCount = 0

    public init(minimumRunPoints: Int = defaultMinimumRunPoints) {
        self.minimumRunPoints = max(1, minimumRunPoints)
    }

    public init(levels: [Int?], minimumRunPoints: Int = defaultMinimumRunPoints) {
        self.init(minimumRunPoints: minimumRunPoints)
        for level in levels {
            append(level: level)
        }
    }

    /// Adds the next point. Like `LiveSpeedColoring.runs`, a step takes the level of the point it ends at.
    public mutating func append(level: Int?) {
        let index = pointCount
        pointCount += 1
        guard index > 0 else { return }
        guard var last = runs.last else {
            runs = [Run(range: 0...1, level: level)]
            return
        }

        last.range = last.range.lowerBound...index
        runs[runs.count - 1] = last

        if level == last.level {
            pendingCount = 0
            return
        }
        if pendingCount == 0 {
            pendingStart = index
            pendingLevelSum = 0
            pendingKnownCount = 0
        }
        pendingCount += 1
        if let level {
            pendingLevelSum += level
            pendingKnownCount += 1
        }
        guard pendingCount >= minimumRunPoints else { return }

        // The new level has held long enough: it starts where the change began.
        let newLevel: Int? = pendingKnownCount > 0
            ? Int((Double(pendingLevelSum) / Double(pendingKnownCount)).rounded())
            : nil
        pendingCount = 0
        let splitPoint = pendingStart - 1
        if splitPoint <= last.range.lowerBound {
            runs[runs.count - 1].level = newLevel
            if runs.count >= 2, runs[runs.count - 2].level == newLevel {
                let merged = runs.removeLast()
                runs[runs.count - 1].range = runs[runs.count - 1].range.lowerBound...merged.range.upperBound
            }
        } else {
            runs[runs.count - 1].range = last.range.lowerBound...splitPoint
            runs.append(Run(range: splitPoint...index, level: newLevel))
        }
    }
}
