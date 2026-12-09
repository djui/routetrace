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
            VStack(spacing: 8) {
                Text(RouteFormatting.duration(viewModel.elapsedSeconds))
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                    .foregroundStyle(viewModel.isPaused ? .orange : .yellow)
                    .monospacedDigit()
                    .padding(.top, 14)

                // Two per row: three abreast squeezed the labels too narrow to read.
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow {
                        controlButton(
                            viewModel.isPaused ? "Resume" : "Pause",
                            systemImage: viewModel.isPaused ? "play.fill" : "pause.fill",
                            tint: viewModel.isPaused ? .green : .orange
                        ) {
                            viewModel.togglePauseResume(preferences: preferences)
                        }

                        controlButton(
                            markerConfirmation ?? "Mark",
                            systemImage: markerConfirmation == nil ? "mappin.and.ellipse" : "checkmark",
                            tint: .blue
                        ) {
                            addMarker()
                        }
                        .disabled(viewModel.phase != .active && viewModel.phase != .paused)
                    }

                    GridRow {
                        controlButton("Lock", systemImage: "drop.fill", tint: .cyan) {
                            // Ignores taps from rain and sweat; turn the crown to unlock.
                            WKInterfaceDevice.current().enableWaterLock()
                        }
                        .disabled(!viewModel.workoutService.isSessionActive)

                        controlButton("Finish", systemImage: "flag.checkered", tint: .red, prominent: true) {
                            viewModel.prepareSummary(preferences: preferences)
                        }
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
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
        prominent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.title3.weight(.semibold))
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
        }
        .routeGlassButton(prominent: prominent, tint: tint)
        .buttonBorderShape(.roundedRectangle(radius: 16))
    }
}
