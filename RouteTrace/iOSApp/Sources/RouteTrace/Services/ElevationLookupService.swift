import Foundation
import os
import RouteTraceShared

/// Looks up ground heights for drawn routes from the Open-Meteo elevation API
/// (Copernicus DEM, ~90 m resolution). Only the sampled coordinates are sent; no key is needed.
enum ElevationLookupService {
    private static let logger = Logger(subsystem: "com.routetrace.app", category: "Elevation")
    private static let endpoint = URL(string: "https://api.open-meteo.com/v1/elevation")!
    /// The API takes at most 100 coordinates per request.
    private static let batchSize = 100

    enum LookupError: Error {
        case badResponse
    }

    /// One height per point of `path`, or nil when the lookup fails (offline, rate limited, …).
    static func elevations(along path: [GeoCoordinate]) async -> [Double]? {
        let samples = ElevationSampling.samples(along: path)
        guard !samples.isEmpty else { return nil }
        do {
            var heights: [Double] = []
            heights.reserveCapacity(samples.count)
            for start in stride(from: 0, to: samples.count, by: batchSize) {
                let batch = samples[start..<min(start + batchSize, samples.count)].map(\.coordinate)
                heights += try await fetch(batch)
            }
            return ElevationSampling.elevations(along: path, samples: samples, heights: heights)
        } catch {
            logger.error("Elevation lookup failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private struct Response: Decodable {
        let elevation: [Double]
    }

    private static func fetch(_ coordinates: [GeoCoordinate]) async throws -> [Double] {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: coordinates.map { format($0.latitude) }.joined(separator: ",")),
            URLQueryItem(name: "longitude", value: coordinates.map { format($0.longitude) }.joined(separator: ","))
        ]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw LookupError.badResponse }
        let heights = try JSONDecoder().decode(Response.self, from: data).elevation
        guard heights.count == coordinates.count else { throw LookupError.badResponse }
        return heights
    }

    /// Five decimals is about a metre, plenty for a 90 m grid, and keeps URLs short.
    private static func format(_ value: Double) -> String {
        String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
