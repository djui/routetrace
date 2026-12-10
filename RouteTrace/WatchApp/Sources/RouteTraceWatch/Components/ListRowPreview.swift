import ImageIO
import RouteTraceShared
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Map thumbnail

/// A small map of the path drawn on the route's offline tiles. Shows the plain shape when the
/// route has no offline map, or until the thumbnail is ready.
struct MapRouteThumbnail: View {
    let coordinates: [GeoCoordinate]
    /// The offline map to draw on, if the watch has one for this route.
    let tileStore: OfflineTileStore?
    /// Changes whenever the path or the map changes; part of the cached file's name.
    let cacheKey: String
    var color: Color = RouteAppearance.routeColor
    var size: CGFloat = 38

    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: displayScale)
                    .resizable()
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
            } else {
                RouteShapeThumbnail(coordinates: coordinates, color: color, size: size)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: cacheKey) {
            guard let tileStore, coordinates.count >= 2 else { return }
            let request = MapThumbnailRenderer.Request(
                coordinates: coordinates,
                tileStore: tileStore,
                cacheKey: cacheKey,
                pixelSize: Int((size * displayScale).rounded()),
                color: UIColor(color).cgColor
            )
            image = await MapThumbnailRenderer.image(for: request)
        }
    }
}

/// Draws list thumbnails from a route's offline tiles once and keeps them as small PNGs next to
/// the tiles. Tiles are decoded at thumbnail size, so a row never holds full tiles in memory.
enum MapThumbnailRenderer {
    struct Request: @unchecked Sendable {
        let coordinates: [GeoCoordinate]
        let tileStore: OfflineTileStore
        let cacheKey: String
        let pixelSize: Int
        let color: CGColor
    }

    /// Thumbnails needing more tiles than this show the plain shape instead.
    private static let maxTiles = 49

    static func image(for request: Request) async -> CGImage? {
        await Task.detached(priority: .utility) { render(request) }.value
    }

    private static func render(_ request: Request) -> CGImage? {
        let fileURL = request.tileStore.routeDirectory
            .appendingPathComponent("list-thumbnail-\(sanitized(request.cacheKey))-\(request.pixelSize).png")
        if let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
           let cached = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            return cached
        }
        guard let manifest = try? request.tileStore.manifest(),
              let image = draw(request, zoom: manifest.minZoom) else { return nil }
        if let destination = CGImageDestinationCreateWithURL(fileURL as CFURL, UTType.png.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
        }
        return image
    }

    private static func draw(_ request: Request, zoom: Int) -> CGImage? {
        let units = request.coordinates.map { MapMath.tileUnits(for: $0, zoom: 0) }
        guard let minX = units.map(\.x).min(), let maxX = units.map(\.x).max(),
              let minY = units.map(\.y).min(), let maxY = units.map(\.y).max() else { return nil }

        // A square around the path with some room, in tile units at `zoom`.
        let factor = pow(2, Double(zoom))
        let side = max(maxX - minX, maxY - minY, 1e-6) * 1.35 * factor
        let originX = (minX + maxX) / 2 * factor - side / 2
        let originY = (minY + maxY) / 2 * factor - side / 2
        let pixels = Double(request.pixelSize)
        let pixelsPerTile = pixels / side

        let layerMax = Int(factor) - 1
        let xs = max(0, Int(floor(originX)))...min(layerMax, Int(floor(originX + side)))
        let ys = max(0, Int(floor(originY)))...min(layerMax, Int(floor(originY + side)))
        guard xs.count * ys.count <= maxTiles else { return nil }

        guard let context = CGContext(
            data: nil,
            width: request.pixelSize,
            height: request.pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        // Draw with a top-left origin, like the tiles.
        context.translateBy(x: 0, y: pixels)
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(gray: 0.12, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: pixels, height: pixels))

        var drewTile = false
        let tilePixels = Int(ceil(pixelsPerTile)) + 2
        for x in xs {
            for y in ys {
                let url = request.tileStore.tileURL(for: TileCoordinate(zoom: zoom, x: x, y: y))
                guard let tile = decode(url, maxPixelSize: tilePixels) else { continue }
                let rect = CGRect(
                    x: (Double(x) - originX) * pixelsPerTile,
                    y: (Double(y) - originY) * pixelsPerTile,
                    width: pixelsPerTile,
                    height: pixelsPerTile
                ).insetBy(dx: -0.25, dy: -0.25)
                // Flip each tile back upright inside the flipped context.
                context.saveGState()
                context.translateBy(x: rect.minX, y: rect.maxY)
                context.scaleBy(x: 1, y: -1)
                context.draw(tile, in: CGRect(origin: .zero, size: rect.size))
                context.restoreGState()
                drewTile = true
            }
        }
        guard drewTile else { return nil }

        let points = units.map {
            CGPoint(x: ($0.x * factor - originX) * pixelsPerTile, y: ($0.y * factor - originY) * pixelsPerTile)
        }
        let scale = pixels / 38
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addLines(between: points)
        context.setStrokeColor(gray: 0, alpha: 0.6)
        context.setLineWidth(4 * scale)
        context.strokePath()
        context.addLines(between: points)
        context.setStrokeColor(request.color)
        context.setLineWidth(2.2 * scale)
        context.strokePath()

        if let start = points.first {
            let radius = 2.4 * scale
            context.setFillColor(gray: 0, alpha: 1)
            context.fillEllipse(in: CGRect(x: start.x - radius - scale, y: start.y - radius - scale, width: (radius + scale) * 2, height: (radius + scale) * 2))
            context.setFillColor(UIColor.green.cgColor)
            context.fillEllipse(in: CGRect(x: start.x - radius, y: start.y - radius, width: radius * 2, height: radius * 2))
        }
        return context.makeImage()
    }

    private static func decode(_ url: URL, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func sanitized(_ key: String) -> String {
        String(key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
    }
}

// MARK: - Figures

/// Distance with a loop arrow in front for paths that end where they started.
struct ListDistance: View {
    let meters: Double
    let isLoop: Bool

    var body: some View {
        HStack(spacing: 2) {
            if isLoop {
                Image(systemName: "arrow.trianglehead.counterclockwise")
                    .imageScale(.small)
            }
            Text(RouteFormatting.distance(meters))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isLoop ? "Loop, \(RouteFormatting.distance(meters))" : RouteFormatting.distance(meters))
    }
}

/// A small filled elevation profile, scaled against at least 40 m so flat paths look flat.
struct ElevationSparkline: View {
    let elevations: [Double]
    var color: Color = RouteAppearance.routeColor

    var body: some View {
        Canvas { context, size in
            guard elevations.count >= 2, let low = elevations.min(), let high = elevations.max() else { return }
            let span = max(high - low, 40)
            let base = low - (span - (high - low)) / 2
            let step = size.width / CGFloat(elevations.count - 1)
            let points = elevations.enumerated().map { index, value in
                CGPoint(x: CGFloat(index) * step, y: size.height - 1 - CGFloat((value - base) / span) * (size.height - 2))
            }
            var line = Path()
            line.addLines(points)
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .color(color.opacity(0.3)))
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

/// Figures followed by the elevation profile. Tries `stats`, then `compactStats`, with the
/// profile; leaves the profile out last.
struct StatsWithProfile<Stats: View, CompactStats: View>: View {
    let profile: [Double]?
    var color: Color = RouteAppearance.routeColor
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
        HStack(spacing: 5) {
            figures.fixedSize()
            ElevationSparkline(elevations: profile, color: color)
                .frame(minWidth: 26, maxWidth: .infinity)
                .frame(height: 12)
        }
    }
}
