import ActivityKit
import Foundation
import os
import RouteTraceShared

struct LiveActivityAlert {
    let title: String
    let body: String
}

/// Owns the one RouteTrace Live Activity, whichever device records.
@MainActor
final class LiveActivityController {
    static let shared = LiveActivityController()

    private static let logger = Logger(subsystem: "com.routetrace.app", category: "LiveActivity")
    /// The system budgets updates; between state changes, a few per minute is plenty.
    private static let minimumUpdateInterval: TimeInterval = 15

    private var activity: Activity<RouteLiveActivityAttributes>?
    private var lastStatus: RouteLiveActivityStatus?
    private var lastUpdateAt: Date = .distantPast

    private init() {
        // Adopt one left running by a previous launch.
        activity = Activity<RouteLiveActivityAttributes>.activities.first
    }

    var currentActivityId: UUID? { activity?.attributes.activityId }

    var recordingDevice: RecordingDevice? { activity?.attributes.recordingDevice }

    /// Starting needs the app in the foreground; later updates work from the background.
    func start(
        activityId: UUID,
        routeName: String,
        activityKind: ActivityKind,
        recordingDevice: RecordingDevice,
        status: RouteLiveActivityStatus
    ) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        if let activity, activity.attributes.activityId == activityId {
            update(status, force: true)
            return
        }
        endAll()

        let attributes = RouteLiveActivityAttributes(
            activityId: activityId,
            routeName: routeName,
            activityKind: activityKind,
            recordingDevice: recordingDevice
        )
        do {
            activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: status, staleDate: staleDate(for: recordingDevice))
            )
            lastStatus = status
            lastUpdateAt = Date()
        } catch {
            Self.logger.error("Live Activity request failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func update(_ status: RouteLiveActivityStatus, force: Bool = false, alert: LiveActivityAlert? = nil) {
        guard let activity else { return }
        let now = Date()
        if !force, alert == nil {
            if let lastStatus, lastStatus.isVisuallyEquivalent(to: status) { return }
            let stateChanged = lastStatus.map { $0.isPaused != status.isPaused || $0.isOffRoute != status.isOffRoute } ?? true
            if !stateChanged, now.timeIntervalSince(lastUpdateAt) < Self.minimumUpdateInterval { return }
        }
        lastStatus = status
        lastUpdateAt = now
        let id = activity.id
        let staleDate = staleDate(for: activity.attributes.recordingDevice)
        let alertTitle = alert?.title
        let alertBody = alert?.body
        // `Activity` isn't Sendable; look it up again off the main actor.
        Task.detached {
            let content = ActivityContent(state: status, staleDate: staleDate)
            let alertConfiguration = alertTitle.map {
                AlertConfiguration(
                    title: LocalizedStringResource(stringLiteral: $0),
                    body: LocalizedStringResource(stringLiteral: alertBody ?? ""),
                    sound: .default
                )
            }
            await Self.activity(id: id)?.update(content, alertConfiguration: alertConfiguration)
        }
    }

    func end() {
        guard let activity else { return }
        let final = lastStatus
        let id = activity.id
        self.activity = nil
        lastStatus = nil
        Task.detached {
            await Self.activity(id: id)?.end(final.map { ActivityContent(state: $0, staleDate: nil) }, dismissalPolicy: .immediate)
        }
    }

    private func endAll() {
        activity = nil
        // Only the ones running now, not the one about to be requested.
        let ids = Activity<RouteLiveActivityAttributes>.activities.map(\.id)
        Task.detached {
            for id in ids {
                await Self.activity(id: id)?.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    private nonisolated static func activity(id: String) -> Activity<RouteLiveActivityAttributes>? {
        Activity<RouteLiveActivityAttributes>.activities.first { $0.id == id }
    }

    /// A Watch-recorded activity goes stale when its messages stop arriving.
    private func staleDate(for device: RecordingDevice) -> Date? {
        device == .watch ? Date().addingTimeInterval(5 * 60) : nil
    }
}

// MARK: - Mirroring a Watch recording

extension LiveActivityController {
    /// Applies a status message from the watch. Starts the Live Activity only while the app is in
    /// the foreground (ActivityKit's rule); otherwise just updates one that is already showing.
    func applyWatchStatus(_ message: WatchLiveStatusMessage, appIsActive: Bool) {
        if let activity, activity.attributes.activityId == message.activityId {
            update(message.status, force: message.status.isPaused != lastStatus?.isPaused)
            return
        }
        guard appIsActive else { return }
        // Never replace an activity this iPhone is recording itself.
        if activity?.attributes.recordingDevice == .iPhone { return }
        start(
            activityId: message.activityId,
            routeName: message.routeName,
            activityKind: message.activityKind,
            recordingDevice: .watch,
            status: message.status
        )
    }

    func endWatchActivity() {
        guard activity?.attributes.recordingDevice == .watch else { return }
        end()
    }
}
