import RouteTraceShared
import SwiftData
import SwiftUI

/// Brings activities saved in iCloud (recorded on this watch and synced by the iPhone) back onto
/// the watch, for example after the app was reinstalled.
struct CloudActivitySyncView: View {
    @Query(Self.recentActivities) private var cloudActivities: [ActivityEntity]

    private static var recentActivities: FetchDescriptor<ActivityEntity> {
        var descriptor = FetchDescriptor<ActivityEntity>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        descriptor.fetchLimit = WatchActivityStore.maxStoredActivities
        return descriptor
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .task(id: syncToken) {
                let store = WatchActivityStore.shared
                // Read payloads only for activities the watch lacks; they can be large.
                let payloads = cloudActivities
                    .filter { store.activity(with: $0.id) == nil }
                    .compactMap { entity -> (id: UUID, data: Data)? in
                        let data = entity.activityPayloadData.isEmpty
                            ? (try? RouteTracePayloadCoding.encode(entity.recording))
                            : entity.activityPayloadData
                        guard let data, !data.isEmpty else { return nil }
                        return (entity.id, data)
                    }
                await store.applyCloudActivities(payloads)
            }
    }

    private var syncToken: String {
        cloudActivities.map(\.id.uuidString).joined(separator: "|")
    }
}
