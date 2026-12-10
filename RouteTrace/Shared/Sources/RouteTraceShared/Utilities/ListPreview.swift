import Foundation

/// Figures for the small route and activity previews in list rows.
public enum ListPreview {
    /// Whether a path ends close enough to where it started to count as a loop.
    ///
    /// The allowed gap grows with the length of the path, so a long loop that finishes on the
    /// other side of a park still counts, while a short out-and-back does not.
    public static func isLoop(_ coordinates: [GeoCoordinate], lengthMeters: Double) -> Bool {
        guard coordinates.count >= 3, let first = coordinates.first, let last = coordinates.last,
              lengthMeters > 0 else { return false }
        let gap = MapMath.haversineMeters(from: first, to: last)
        let tolerance = min(max(lengthMeters * 0.05, 50), 250)
        return gap <= tolerance && lengthMeters > gap * 4
    }

    /// Elevations evenly thinned to at most `maxCount` values, or nil when there are too few
    /// known heights to draw a profile.
    public static func elevationProfile(_ elevations: [Double?], maxCount: Int = 48) -> [Double]? {
        let known = elevations.compactMap { $0 }
        guard known.count >= 2, known.count * 2 >= elevations.count else { return nil }
        return ProfileDownsampler.downsample(known, maxCount: maxCount)
    }
}
