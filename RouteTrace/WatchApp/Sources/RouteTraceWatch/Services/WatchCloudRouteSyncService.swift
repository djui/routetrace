import Foundation
import Observation
import RouteTraceShared

@MainActor
@Observable
final class WatchCloudRouteSyncService {
    static let shared = WatchCloudRouteSyncService()

    private(set) var isSyncing = false
    private(set) var lastSyncError: String?
    private(set) var lastSyncedAt: Date?

    private init() {}

    func applyCloudRoutes(_ entities: [RouteEntity]) async {
        isSyncing = true
        defer { isSyncing = false }

        let store = WatchRouteStore.shared
        let routesRoot = store.routesRootURL
        // Only the raw payloads are read here; decoding and writing routes happens off the main
        // thread, which a watch can't spare for it without freezing the UI.
        let payloads = entities
            .filter { !store.isDeletedOnWatch($0.id) }
            .map { (id: $0.id, data: $0.routePackageData) }

        do {
            try await Task.detached(priority: .utility) {
                try RouteTracePaths.ensureDirectoriesExist()
                for payload in payloads {
                    guard let package = try RouteEntity.decodePackage(from: payload.data) else { continue }
                    try Self.materializeRouteIfNeeded(routeID: payload.id, package: package, routesRoot: routesRoot)
                }
            }.value

            await store.reload()
            lastSyncedAt = Date()
            lastSyncError = nil
        } catch {
            lastSyncError = error.localizedDescription
        }
    }

    private nonisolated static func materializeRouteIfNeeded(routeID: UUID, package: RoutePackage, routesRoot: URL) throws {
        let routeDirectory = routesRoot.appendingPathComponent(routeID.uuidString, isDirectory: true)
        let routeJSON = routeDirectory.appendingPathComponent("route.json")

        if FileManager.default.fileExists(atPath: routeJSON.path),
           let existing = try? RoutePackaging.loadRoutePackage(from: routeDirectory) {
            // A route delivered from the iPhone with its offline map stays as delivered; the iPhone
            // re-sends it (tiles included) whenever it changes.
            let hasLocalTiles = FileManager.default.fileExists(
                atPath: routeDirectory.appendingPathComponent("tiles", isDirectory: true).path
            )
            if hasLocalTiles || existing.hasSameWatchMaterializedContent(as: package) {
                return
            }
        }

        _ = try RoutePackaging.writeRoutePackage(package, to: routesRoot)
    }
}
