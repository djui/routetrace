import ActivityKit
import AppIntents
import RouteTraceShared
import SwiftUI
import WidgetKit

private enum Palette {
    static let time = Color(red: 1.0, green: 0.84, blue: 0.04)
    static let elevation = Color(red: 0.65, green: 1.0, blue: 0.10)
    static let speed = Color(red: 0.36, green: 0.95, blue: 0.90)
    static let route = Color.blue
    static let recording = Color.green
    static let offRoute = Color(red: 1.0, green: 0.42, blue: 0.47)
}

struct RouteLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RouteLiveActivityAttributes.self) { context in
            LockScreenView(attributes: context.attributes, status: context.state, isStale: context.isStale)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let status = context.state
            let attributes = context.attributes
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ElapsedText(status: status)
                        .font(.title2.weight(.bold).monospacedDigit())
                        .foregroundStyle(Palette.time)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(RouteFormatting.distance(status.distanceMeters))
                        .font(.title2.weight(.bold).monospacedDigit())
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        ProgressRow(status: status)
                        HStack(spacing: 8) {
                            if attributes.recordingDevice == .iPhone {
                                Button(intent: ToggleRecordingIntent(pause: !status.isPaused)) {
                                    Label(status.isPaused ? "Resume" : "Pause", systemImage: status.isPaused ? "play.fill" : "pause.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .tint(status.isPaused ? Palette.recording : .gray)
                            } else {
                                Label("Recording on Apple Watch", systemImage: "applewatch")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Image(systemName: attributes.activityKind.systemImage)
                        .foregroundStyle(status.isOffRoute ? Palette.offRoute : Palette.recording)
                    ElapsedText(status: status, compact: true)
                        .foregroundStyle(Palette.time)
                        .frame(maxWidth: 52)
                }
            } compactTrailing: {
                Text(RouteFormatting.distance(status.distanceMeters))
                    .monospacedDigit()
            } minimal: {
                Image(systemName: status.isPaused ? "pause.fill" : attributes.activityKind.systemImage)
                    .foregroundStyle(status.isOffRoute ? Palette.offRoute : Palette.recording)
            }
            .keylineTint(Palette.recording)
        }
    }
}

/// Lock Screen variant A: header, three metrics, route progress.
private struct LockScreenView: View {
    let attributes: RouteLiveActivityAttributes
    let status: RouteLiveActivityStatus
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: attributes.activityKind.systemImage)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.black)
                    .frame(width: 26, height: 26)
                    .background(stateColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(attributes.routeName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(stateLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(stateColor)
            }

            HStack(alignment: .firstTextBaseline) {
                metric(title: "Elapsed", tint: Palette.time) {
                    ElapsedText(status: status)
                }
                metric(title: "Distance", tint: .white) {
                    Text(RouteFormatting.distance(status.distanceMeters))
                }
                if attributes.activityKind.showsElevation {
                    metric(title: "Climbed", tint: Palette.elevation) {
                        Text("↑" + RouteFormatting.elevation(status.elevationGainMeters ?? 0))
                    }
                } else {
                    metric(title: "Speed", tint: Palette.speed) {
                        Text(RouteFormatting.speed(status.elapsedSeconds > 0 ? status.distanceMeters / status.elapsedSeconds : nil))
                    }
                }
            }

            ProgressRow(status: status)
        }
        .padding(16)
        .foregroundStyle(.white)
    }

    private var stateLabel: String {
        if isStale { return "No update" }
        if status.isOffRoute { return "Off route · \(RouteFormatting.distance(status.offRouteDistanceMeters))" }
        if status.isPaused { return "Paused" }
        return attributes.recordingDevice == .watch ? "● On Watch" : "● Recording"
    }

    private var stateColor: Color {
        if status.isOffRoute { return Palette.offRoute }
        if status.isPaused || isStale { return .gray }
        return Palette.recording
    }

    private func metric<Content: View>(title: String, tint: Color, @ViewBuilder value: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            value()
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ProgressRow: View {
    let status: RouteLiveActivityStatus

    var body: some View {
        if let fraction = status.progressFraction, let remaining = status.distanceRemainingMeters {
            VStack(spacing: 6) {
                ProgressView(value: min(1, max(0, fraction)))
                    .tint(status.isOffRoute ? Palette.offRoute : Palette.route)
                HStack {
                    Text("\(Int((fraction * 100).rounded()))%")
                    Spacer()
                    Text("\(RouteFormatting.distance(remaining)) to finish")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }
}

/// Ticks on its own while running; frozen while paused.
private struct ElapsedText: View {
    let status: RouteLiveActivityStatus
    var compact = false

    var body: some View {
        if let start = status.timerStartDate, !status.isPaused {
            Text(timerInterval: start...Date.distantFuture, countsDown: false)
                .multilineTextAlignment(compact ? .trailing : .leading)
        } else {
            Text(RouteFormatting.duration(status.elapsedSeconds))
        }
    }
}
