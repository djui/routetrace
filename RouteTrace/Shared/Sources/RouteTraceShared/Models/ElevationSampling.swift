import Foundation

/// Gives a drawn line heights from a handful of looked-up samples.
///
/// A routed line can have thousands of points, so heights are fetched only at evenly spaced
/// samples along it and every point gets a height interpolated by distance between them.
public enum ElevationSampling {
    public struct Sample: Sendable, Equatable {
        public let distanceMeters: Double
        public let coordinate: GeoCoordinate
    }

    /// Spacing never drops below this; DEM data is no finer than ~30 m anyway.
    public static let minimumSpacingMeters: Double = 30
    /// Caps the lookups for long routes.
    public static let maximumSamples = 500

    /// Points along the path to look heights up for, always including both ends.
    public static func samples(along path: [GeoCoordinate]) -> [Sample] {
        guard let first = path.first else { return [] }
        let cumulative = cumulativeDistances(path)
        let total = cumulative.last ?? 0
        guard path.count >= 2, total > 0 else {
            return [Sample(distanceMeters: 0, coordinate: first)]
        }

        let spacing = max(minimumSpacingMeters, total / Double(maximumSamples - 1))
        let count = Int((total / spacing).rounded(.up)) + 1
        var result: [Sample] = []
        result.reserveCapacity(count)

        var segment = 0
        for step in 0..<count {
            let target = min(total, Double(step) * total / Double(count - 1))
            while segment < path.count - 2, cumulative[segment + 1] < target {
                segment += 1
            }
            let start = cumulative[segment]
            let length = cumulative[segment + 1] - start
            let fraction = length > 0 ? (target - start) / length : 0
            result.append(Sample(distanceMeters: target, coordinate: interpolate(path[segment], path[segment + 1], fraction)))
        }
        return result
    }

    /// A height for every point of the path, interpolated by distance from the sampled heights.
    /// Returns nil when the heights don't match the samples.
    public static func elevations(
        along path: [GeoCoordinate],
        samples: [Sample],
        heights: [Double]
    ) -> [Double]? {
        guard !path.isEmpty, !samples.isEmpty, samples.count == heights.count,
              heights.allSatisfy(\.isFinite) else { return nil }
        if samples.count == 1 {
            return Array(repeating: heights[0], count: path.count)
        }

        let cumulative = cumulativeDistances(path)
        var sampleIndex = 0
        return cumulative.map { distance in
            while sampleIndex < samples.count - 2, samples[sampleIndex + 1].distanceMeters < distance {
                sampleIndex += 1
            }
            let lower = samples[sampleIndex]
            let upper = samples[sampleIndex + 1]
            let span = upper.distanceMeters - lower.distanceMeters
            let fraction = span > 0 ? min(1, max(0, (distance - lower.distanceMeters) / span)) : 0
            return heights[sampleIndex] + (heights[sampleIndex + 1] - heights[sampleIndex]) * fraction
        }
    }

    static func cumulativeDistances(_ path: [GeoCoordinate]) -> [Double] {
        var total = 0.0
        var result = [0.0]
        result.reserveCapacity(path.count)
        for (previous, next) in zip(path, path.dropFirst()) {
            total += MapMath.haversineMeters(from: previous, to: next)
            result.append(total)
        }
        return result
    }

    private static func interpolate(_ a: GeoCoordinate, _ b: GeoCoordinate, _ fraction: Double) -> GeoCoordinate {
        GeoCoordinate(
            latitude: a.latitude + (b.latitude - a.latitude) * fraction,
            longitude: a.longitude + (b.longitude - a.longitude) * fraction
        )
    }
}
