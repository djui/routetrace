import RouteTraceShared
import SwiftUI

struct WatchActivityRowView: View {
    let activity: ActivityRecording

    @Environment(WatchActivityStore.self) private var activityStore
    @Environment(WatchRouteStore.self) private var routeStore

    var body: some View {
        let summary = activityStore.summary(for: activity)
        HStack(spacing: 10) {
            MapRouteThumbnail(
                coordinates: summary.thumbnail,
                tileStore: routeStore.tileStore(for: activity.routeId),
                cacheKey: "activity-\(activity.id.uuidString)",
                color: RouteAppearance.trackColor
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(activity.displayTitle)
                    .font(.headline)
                    .lineLimit(2)

                StatsWithProfile(profile: summary.elevationProfile, color: RouteAppearance.trackColor) {
                    HStack(spacing: 6) {
                        ListDistance(meters: summary.distanceMeters, isLoop: summary.isLoop)
                        Text(RouteFormatting.duration(activity.elapsedSeconds))
                    }
                } compactStats: {
                    ListDistance(meters: summary.distanceMeters, isLoop: summary.isLoop)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .monospacedDigit()

                Text(activity.startedAt.formatted(.relative(presentation: .named)))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }
}
