import AppIntents
import Foundation

enum RecordingCommand: Sendable {
    case pause
    case resume
}

/// Connects Live Activity buttons to the iPhone recorder. Set by the app; the intent always runs
/// in the app's process, so the widget extension never needs it.
@MainActor
enum RecordingControl {
    static var handler: ((RecordingCommand) -> Void)?
}

/// Pauses or resumes an activity recorded on this iPhone, from the Lock Screen or Dynamic Island.
struct ToggleRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or Resume Activity"
    static let isDiscoverable = false

    @Parameter(title: "Pause")
    var pause: Bool

    init() {
        pause = true
    }

    init(pause: Bool) {
        self.pause = pause
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        RecordingControl.handler?(pause ? .pause : .resume)
        return .result()
    }
}
