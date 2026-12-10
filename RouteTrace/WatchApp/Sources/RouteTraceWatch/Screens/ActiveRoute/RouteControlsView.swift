import RouteTraceShared
import SwiftUI
import WatchKit

struct RouteControlsView: View {
    @Bindable var viewModel: ActiveRouteViewModel

    @Environment(WatchPreferences.self) private var preferences
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @State private var markerConfirmation: String?
    @State private var markerConfirmationTask: Task<Void, Never>?

    var body: some View {
        if isLuminanceReduced {
            ActiveRouteDimmedSummary(viewModel: viewModel)
        } else {
            // No timer here: the buttons get the whole page, and the paused state already shows
            // by the clock and on the Resume button.
            VStack(spacing: 0) {
                // Wide buttons with the label underneath, so no label is ever squeezed or wrapped.
                Grid(horizontalSpacing: 10, verticalSpacing: 8) {
                    GridRow {
                        controlButton("Finish", systemImage: "flag.checkered", tint: .red) {
                            viewModel.prepareSummary(preferences: preferences)
                        }

                        controlButton(
                            viewModel.isPaused ? "Resume" : "Pause",
                            systemImage: viewModel.isPaused ? "play.fill" : "pause.fill",
                            tint: .yellow
                        ) {
                            viewModel.togglePauseResume(preferences: preferences)
                        }
                    }

                    GridRow {
                        controlButton(
                            markerConfirmation ?? "Mark",
                            systemImage: markerConfirmation == nil ? "mappin.and.ellipse" : "checkmark",
                            tint: .blue
                        ) {
                            addMarker()
                        }
                        .disabled(viewModel.phase != .active && viewModel.phase != .paused)

                        controlButton("Lock", systemImage: "drop.fill", tint: .cyan) {
                            // Ignores taps from rain and sweat; turn the crown to unlock.
                            WKInterfaceDevice.current().enableWaterLock()
                        }
                        .disabled(!viewModel.workoutService.isSessionActive)
                    }
                }
            }
            .padding(.top, 4)
            // Clear of the page dots, which sit at the bottom edge of the screen.
            .padding(.bottom, 18)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .routeScreenBackground()
        }
    }

    private func addMarker() {
        guard let marker = viewModel.addMarker() else {
            WKInterfaceDevice.current().play(.failure)
            return
        }
        WKInterfaceDevice.current().play(.success)
        markerConfirmation = marker.name.replacingOccurrences(of: "Marker ", with: "#")
        markerConfirmationTask?.cancel()
        markerConfirmationTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            markerConfirmation = nil
        }
    }

    private func controlButton(
        _ title: String,
        systemImage: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title2.weight(.semibold))
        }
        .buttonStyle(WorkoutControlButtonStyle(title: title, tint: tint))
    }
}

/// A Workout-app style control: a tinted capsule holding the symbol, with the label below it.
private struct WorkoutControlButtonStyle: ButtonStyle {
    let title: String
    let tint: Color

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 3) {
            configuration.label
                .foregroundStyle(isEnabled ? tint : .gray)
                .frame(maxWidth: .infinity, minHeight: 40, maxHeight: .infinity)
                .background(
                    (isEnabled ? tint : .gray).opacity(0.25),
                    in: RoundedRectangle(cornerRadius: 26, style: .continuous)
                )
                .scaleEffect(configuration.isPressed ? 0.94 : 1)
                .animation(.snappy(duration: 0.15), value: configuration.isPressed)

            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(isEnabled ? .white : .gray)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.opacity)
        }
        .contentShape(Rectangle())
    }
}
