import MapKit
import RouteTraceShared
import SwiftUI

/// The small map on the route's start screen.
///
/// With an offline map on the watch it draws those tiles, so the preview works without a
/// connection; otherwise it falls back to Apple Maps, which needs one.
struct RoutePreviewMap: View {
    let route: RoutePackage

    @Environment(WatchRouteStore.self) private var routeStore

    private var offlineTileStore: OfflineTileStore? {
        guard route.offlineStatus != .missing else { return nil }
        return routeStore.tileStore(for: route.id)
    }

    var body: some View {
        if let offlineTileStore {
            OfflineRoutePreviewMap(route: route, tileStore: offlineTileStore)
        } else {
            OnlineRoutePreviewMap(route: route)
        }
    }
}

private struct OnlineRoutePreviewMap: View {
    let route: RoutePackage

    @State private var cameraPosition: MapCameraPosition = .automatic

    var body: some View {
        Map(position: $cameraPosition, interactionModes: []) {
            MapPolyline(coordinates: ActiveRouteMapOverlay.routeCoordinates(route))
                .stroke(
                    .blue,
                    style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
                )
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted))
        .onAppear { fitRoute() }
    }

    private func fitRoute() {
        let box = route.boundingBox
        let span = max(0.005, max(box.maxLatitude - box.minLatitude, box.maxLongitude - box.minLongitude) * 1.4)
        cameraPosition = .region(
            MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: box.center.latitude, longitude: box.center.longitude),
                span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)
            )
        )
    }
}

/// The whole route fitted onto the offline tiles, drawn in Web Mercator like `WatchMapCanvas`.
private struct OfflineRoutePreviewMap: View {
    let route: RoutePackage
    let tileStore: OfflineTileStore

    @Environment(\.colorScheme) private var colorScheme
    @State private var tiles = TileImageCache()
    /// The route projected and thinned once, rather than again each time a tile arrives.
    @State private var projection = RouteProjection()

    private static let tileSide: Double = 256
    /// Room around the route so it doesn't touch the edges.
    private static let padding: Double = 1.25

    private struct Frame: Hashable {
        let tileZoom: Int
        /// Points per tile at `tileZoom`.
        let pointsPerTile: Double
        /// The view's center, in tile units at `tileZoom`.
        let centerX: Double
        let centerY: Double
        let tiles: [TileCoordinate]
    }

    var body: some View {
        GeometryReader { proxy in
            let units = projection.units(for: route)
            let frame = frame(for: units, size: proxy.size)
            Canvas(opaque: true) { context, size in
                draw(units: units, frame: frame, in: &context, size: size)
            }
            .task(id: frame) {
                await tiles.load(frame.tiles, from: tileStore)
            }
        }
    }

    private func frame(for units: [SIMD2<Double>], size: CGSize) -> Frame {
        let minX = units.map(\.x).min() ?? 0
        let maxX = units.map(\.x).max() ?? 0
        let minY = units.map(\.y).min() ?? 0
        let maxY = units.map(\.y).max() ?? 0
        let spanX = max(maxX - minX, 1e-7) * Self.padding
        let spanY = max(maxY - minY, 1e-7) * Self.padding

        // Zoom at which the padded route just fits: a unit is tileSide * 2^zoom points wide.
        let fit = min(Double(max(size.width, 1)) / spanX, Double(max(size.height, 1)) / spanY) / Self.tileSide
        let manifest = tiles.manifest(for: tileStore)
        let minZoom = manifest?.minZoom ?? 0
        let maxZoom = manifest?.maxZoom ?? 18
        let zoom = min(Double(maxZoom) + 1, max(Double(minZoom), log2(max(fit, 1))))
        let tileZoom = min(maxZoom, max(minZoom, Int(zoom.rounded(.down))))
        let factor = pow(2, Double(tileZoom))
        let pointsPerTile = Self.tileSide * pow(2, zoom - Double(tileZoom))

        let centerX = (minX + maxX) / 2 * factor
        let centerY = (minY + maxY) / 2 * factor
        let halfWidth = Double(size.width) / 2 / pointsPerTile + 0.5
        let halfHeight = Double(size.height) / 2 / pointsPerTile + 0.5

        var wanted: [TileCoordinate] = []
        for layer in [tileZoom - 1, tileZoom] where layer >= minZoom {
            let scale = pow(2, Double(layer - tileZoom))
            let layerMax = Int(pow(2, Double(layer))) - 1
            let xs = max(0, Int(floor((centerX - halfWidth) * scale)))...min(layerMax, Int(floor((centerX + halfWidth) * scale)))
            let ys = max(0, Int(floor((centerY - halfHeight) * scale)))...min(layerMax, Int(floor((centerY + halfHeight) * scale)))
            for x in xs {
                for y in ys {
                    wanted.append(TileCoordinate(zoom: layer, x: x, y: y))
                }
            }
        }

        return Frame(tileZoom: tileZoom, pointsPerTile: pointsPerTile, centerX: centerX, centerY: centerY, tiles: wanted)
    }

    private func draw(units: [SIMD2<Double>], frame: Frame, in context: inout GraphicsContext, size: CGSize) {
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(RouteAppearance.offlineMapCanvas(for: colorScheme)))
        let midX = Double(size.width) / 2
        let midY = Double(size.height) / 2

        func screenPoint(tileX: Double, tileY: Double) -> CGPoint {
            CGPoint(x: midX + (tileX - frame.centerX) * frame.pointsPerTile, y: midY + (tileY - frame.centerY) * frame.pointsPerTile)
        }

        // Parent layer first as a fallback, the wanted zoom on top.
        for tile in frame.tiles {
            guard let image = tiles.images[tile] else { continue }
            let factor = pow(2, Double(frame.tileZoom - tile.zoom))
            let origin = screenPoint(tileX: Double(tile.x) * factor, tileY: Double(tile.y) * factor)
            let side = frame.pointsPerTile * factor
            context.draw(
                Image(decorative: image, scale: 1),
                in: CGRect(x: origin.x - 0.25, y: origin.y - 0.25, width: side + 0.5, height: side + 0.5)
            )
        }

        let zoomFactor = pow(2, Double(frame.tileZoom))
        let points = units.map { screenPoint(tileX: $0.x * zoomFactor, tileY: $0.y * zoomFactor) }
        guard let first = points.first else { return }
        var path = Path()
        path.move(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        context.stroke(path, with: .color(RouteAppearance.routeOutlineColor), style: StrokeStyle(lineWidth: RouteAppearance.routeOutlineWidth, lineCap: .round, lineJoin: .round))
        context.stroke(path, with: .color(RouteAppearance.routeColor), style: StrokeStyle(lineWidth: RouteAppearance.routeStrokeWidth, lineCap: .round, lineJoin: .round))

        let dot = CGRect(x: first.x - 4, y: first.y - 4, width: 8, height: 8)
        context.fill(Path(ellipseIn: dot.insetBy(dx: -1.5, dy: -1.5)), with: .color(.white))
        context.fill(Path(ellipseIn: dot), with: .color(.green))
    }
}

/// The route in Web Mercator units, thinned to what a watch-sized preview can show.
/// A plain class: filled on first use and not observed, so reading it doesn't redraw anything.
private final class RouteProjection {
    private var key: (id: UUID, count: Int, first: GeoCoordinate?)?
    private var cached: [SIMD2<Double>] = []

    /// The preview is a few hundred points across; more vertices than this are invisible.
    private static let maxPoints = 400

    func units(for route: RoutePackage) -> [SIMD2<Double>] {
        let first = route.route.first?.coordinate
        if let key, key.id == route.id, key.count == route.route.count, key.first == first {
            return cached
        }
        let thinned = ProfileDownsampler.downsample(route.route, maxCount: Self.maxPoints)
        cached = thinned.map { GeometryUnits.unit(for: $0.coordinate) }
        key = (route.id, route.route.count, first)
        return cached
    }
}
