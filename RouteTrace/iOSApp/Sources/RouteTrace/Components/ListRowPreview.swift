import MapKit
import SwiftUI
import UIKit
import os
import RouteTraceShared

/// What a route or activity row shows besides its name and figures.
struct ListRowPreviewData: Sendable {
    let coordinates: [GeoCoordinate]
    let elevationProfile: [Double]?
    let isLoop: Bool

    static let empty = ListRowPreviewData(coordinates: [], elevationProfile: nil, isLoop: false)
}

private let logger = Logger(subsystem: "com.routetrace.app", category: "ListRowPreview")

// MARK: - Map thumbnail

/// A square map snapshot with the path drawn on it. Shows the plain shape until the snapshot
/// is ready, and keeps it if no snapshot can be made (offline, for example).
struct MapRouteThumbnail: View {
    /// Identifies the path's current geometry; a new value makes a new snapshot.
    let cacheKey: String
    let coordinates: [GeoCoordinate]
    var color: Color = RouteDesign.routeColor
    var size: CGFloat = 72
    var placeholderSymbol = "point.bottomleft.forward.to.point.topright.scurvepath"

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .transition(.opacity)
            } else {
                RouteShapeThumbnail(
                    coordinates: coordinates,
                    color: color,
                    size: size,
                    placeholderSymbol: placeholderSymbol
                )
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: RouteDesign.thumbnailCornerRadius, style: .continuous))
        .accessibilityHidden(true)
        .task(id: taskKey) {
            guard coordinates.count >= 2 else { return }
            let request = MapThumbnailRenderer.Request(
                key: taskKey,
                coordinates: coordinates,
                color: UIColor(color),
                size: size,
                scale: displayScale,
                isDark: colorScheme == .dark
            )
            let rendered = await MapThumbnailRenderer.shared.image(for: request)
            withAnimation(.easeOut(duration: 0.2)) { image = rendered }
        }
    }

    private var taskKey: String {
        "\(cacheKey)-\(Int(size))-\(colorScheme == .dark ? "d" : "l")-\(Int(displayScale))"
    }
}

/// Makes and caches map snapshots with a path drawn on top, in memory and on disk.
@MainActor
final class MapThumbnailRenderer {
    static let shared = MapThumbnailRenderer()

    struct Request {
        let key: String
        let coordinates: [GeoCoordinate]
        let color: UIColor
        let size: CGFloat
        let scale: CGFloat
        let isDark: Bool
    }

    private let memory = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private let directory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("ListThumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    func image(for request: Request) async -> UIImage? {
        let key = request.key as NSString
        if let cached = memory.object(forKey: key) { return cached }

        let fileURL = directory.appendingPathComponent(Self.fileName(for: request.key))
        if let data = try? Data(contentsOf: fileURL), let image = UIImage(data: data, scale: request.scale) {
            memory.setObject(image, forKey: key)
            return image
        }

        if let running = inFlight[request.key] { return await running.value }
        let task = Task { await Self.render(request) }
        inFlight[request.key] = task
        let image = await task.value
        inFlight[request.key] = nil

        if let image {
            memory.setObject(image, forKey: key)
            if let data = image.pngData() { try? data.write(to: fileURL, options: .atomic) }
        }
        return image
    }

    private static func fileName(for key: String) -> String {
        key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }.reduce(into: "") { $0.append($1) } + ".png"
    }

    private static func render(_ request: Request) async -> UIImage? {
        guard let box = MapMath.boundingBox(for: request.coordinates) else { return nil }

        // Square region around the path, padded so the line clears the rounded corners.
        let center = CLLocationCoordinate2D(latitude: box.center.latitude, longitude: box.center.longitude)
        let longitudeScale = max(cos(box.center.latitude * .pi / 180), 0.01)
        let heightMeters = (box.maxLatitude - box.minLatitude) * 111_320
        let widthMeters = (box.maxLongitude - box.minLongitude) * 111_320 * longitudeScale
        let span = max(heightMeters, widthMeters, 150) * 1.45

        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: center, latitudinalMeters: span, longitudinalMeters: span)
        options.size = CGSize(width: request.size, height: request.size)
        options.scale = request.scale
        options.pointOfInterestFilter = .excludingAll
        options.showsBuildings = false
        options.traitCollection = UITraitCollection(userInterfaceStyle: request.isDark ? .dark : .light)
        let configuration = MKStandardMapConfiguration(emphasisStyle: .muted)
        configuration.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = configuration

        let snapshot: MKMapSnapshotter.Snapshot
        do {
            snapshot = try await MKMapSnapshotter(options: options).start()
        } catch {
            logger.notice("Map thumbnail failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }

        let points = request.coordinates.map {
            snapshot.point(for: CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = request.scale
        return UIGraphicsImageRenderer(size: options.size, format: format).image { context in
            snapshot.image.draw(at: .zero)
            let cg = context.cgContext
            let path = CGMutablePath()
            path.addLines(between: points)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)

            cg.addPath(path)
            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.9).cgColor)
            cg.setLineWidth(5.5)
            cg.strokePath()

            cg.addPath(path)
            cg.setStrokeColor(request.color.cgColor)
            cg.setLineWidth(3)
            cg.strokePath()

            if let start = points.first {
                let dot = CGRect(x: start.x - 4, y: start.y - 4, width: 8, height: 8)
                cg.setFillColor(UIColor.systemGreen.cgColor)
                cg.fillEllipse(in: dot)
                cg.setStrokeColor(UIColor.white.cgColor)
                cg.setLineWidth(1.5)
                cg.strokeEllipse(in: dot)
            }
        }
    }
}

// MARK: - Place names

/// Looks up short place names (a street or area) for coordinates, one request at a time,
/// and remembers them across launches. Geocoding is rate-limited, so rows ask lazily.
@MainActor
final class PlaceNameResolver {
    static let shared = PlaceNameResolver()

    private static let defaultsKey = "ListPlaceNames.v2"
    private var names: [String: String]
    private var misses: Set<String> = []
    private var queue: Task<Void, Never>?

    private init() {
        names = UserDefaults.standard.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:]
    }

    /// The cached name, without looking anything up.
    func cachedName(for coordinate: GeoCoordinate) -> String? {
        names[Self.key(for: coordinate)]
    }

    func name(for coordinate: GeoCoordinate) async -> String? {
        let key = Self.key(for: coordinate)
        if let name = names[key] { return name }
        if misses.contains(key) { return nil }

        // Chain lookups so rows appearing together don't fire a burst of requests.
        let previous = queue
        let lookup = Task { () -> String? in
            await previous?.value
            if let name = self.names[key] { return name }
            return await Self.lookUp(coordinate)
        }
        queue = Task { _ = await lookup.value }
        guard let name = await lookup.value else {
            misses.insert(key)
            return nil
        }
        names[key] = name
        UserDefaults.standard.set(names, forKey: Self.defaultsKey)
        return name
    }

    /// Rounded to about 100 m, so nearby starts share one lookup.
    private static func key(for coordinate: GeoCoordinate) -> String {
        String(format: "%.3f,%.3f", coordinate.latitude, coordinate.longitude)
    }

    private static func lookUp(_ coordinate: GeoCoordinate) async -> String? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let request = MKReverseGeocodingRequest(location: location) else { return nil }
        let item: MKMapItem
        do {
            guard let first = try await request.mapItems.first else { return nil }
            item = first
        } catch {
            logger.notice("Place lookup failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        if let short = item.address?.shortAddress ?? item.name {
            return shortPlaceName(short)
        }
        return item.addressRepresentations?.cityName
    }

    /// "Hornsgatan 12, 118 20 Stockholm" → "Hornsgatan";
    /// "20 Place de l'Église, 74400 Chamonix" → "Place de l'Église".
    static func shortPlaceName(_ address: String) -> String? {
        for part in address.split(separator: ",") {
            let name = String(part)
                .replacing(#/^\s*[\d\s-]+[A-Za-z]?\s+(?=\p{L})/#, with: "")
                .replacing(#/\s+\d+[A-Za-z]?(-\d+)?\s*$/#, with: "")
                .trimmingCharacters(in: .whitespaces)
            if name.contains(where: \.isLetter) { return name }
        }
        return nil
    }
}

/// "Hornsgatan" for a loop or a route that starts and ends on the same street,
/// "Hornsgatan → Strandvägen" otherwise. Shows only `prefix` until names are known.
struct PlaceLine: View {
    let coordinates: [GeoCoordinate]
    let isLoop: Bool
    var prefix: String?

    @State private var start: String?
    @State private var end: String?

    var body: some View {
        Group {
            if let text {
                Text(text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                // An empty Group has no lifetime, so its task would never run.
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .task(id: taskKey) { await load() }
    }

    private var places: String? {
        guard let start else { return nil }
        guard !isLoop, let end, end != start else { return start }
        return "\(start) → \(end)"
    }

    private var text: String? {
        switch (prefix, places) {
        case let (prefix?, places?): "\(prefix) · \(places)"
        case let (prefix, places): prefix ?? places
        }
    }

    private var taskKey: String {
        guard let first = coordinates.first, let last = coordinates.last else { return "" }
        return "\(first.latitude),\(first.longitude),\(last.latitude),\(last.longitude)"
    }

    private func load() async {
        guard let first = coordinates.first, let last = coordinates.last else { return }
        let resolver = PlaceNameResolver.shared
        start = resolver.cachedName(for: first)
        if !isLoop { end = resolver.cachedName(for: last) }
        if start == nil { start = await resolver.name(for: first) }
        if !isLoop, end == nil { end = await resolver.name(for: last) }
    }
}

/// Distance icon for list rows: a loop arrow for loops, the plain two-way arrow otherwise.
enum DistanceSymbol {
    static func name(isLoop: Bool) -> String {
        isLoop ? "arrow.trianglehead.counterclockwise" : "arrow.left.and.right"
    }
}

// MARK: - Elevation profile

/// A small filled elevation profile. Heights are scaled against at least 40 m, so flat paths
/// look flat and hilly ones stand out.
struct ElevationSparkline: View {
    let elevations: [Double]
    var color: Color = RouteDesign.routeColor

    var body: some View {
        Canvas { context, size in
            guard elevations.count >= 2,
                  let low = elevations.min(), let high = elevations.max() else { return }
            let span = max(high - low, 40)
            let base = low - (span - (high - low)) / 2
            let step = size.width / CGFloat(elevations.count - 1)
            let points = elevations.enumerated().map { index, value in
                CGPoint(
                    x: CGFloat(index) * step,
                    y: size.height - 1 - CGFloat((value - base) / span) * (size.height - 2)
                )
            }
            var line = Path()
            line.addLines(points)
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .color(color.opacity(0.18)))
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

/// A row's figures with the elevation profile filling the space after them. When the
/// figures and the profile don't fit, `compactStats` (fewer figures) is tried next, and the
/// profile is left out last, so the figures never wrap.
struct StatsWithProfile<Stats: View, CompactStats: View>: View {
    let profile: [Double]?
    var color: Color = RouteDesign.routeColor
    @ViewBuilder let stats: Stats
    @ViewBuilder let compactStats: CompactStats

    var body: some View {
        if let profile {
            ViewThatFits(in: .horizontal) {
                row(stats, profile)
                row(compactStats, profile)
                stats.fixedSize()
            }
        } else {
            stats.fixedSize()
        }
    }

    private func row(_ figures: some View, _ profile: [Double]) -> some View {
        HStack(spacing: 10) {
            figures.fixedSize()
            ElevationSparkline(elevations: profile, color: color)
                .frame(minWidth: 40, maxWidth: .infinity)
                .frame(height: 18)
        }
    }
}

extension StatsWithProfile where CompactStats == Stats {
    init(profile: [Double]?, color: Color = RouteDesign.routeColor, @ViewBuilder stats: () -> Stats) {
        let built = stats()
        self.init(profile: profile, color: color, stats: { built }, compactStats: { built })
    }
}
