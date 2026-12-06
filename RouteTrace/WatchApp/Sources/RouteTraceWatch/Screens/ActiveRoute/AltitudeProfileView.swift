import RouteTraceShared
import SwiftUI

struct AltitudeProfileView: View {
    @Bindable var viewModel: ActiveRouteViewModel
    @Bindable var uiState: ActiveRouteUIState

    @FocusState private var crownFocused: Bool
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @State private var idleResetTask: Task<Void, Never>?
    /// The crown's own value. Bound to progress, it moved under the crown on every GPS fix,
    /// which made turns snap back or get ignored.
    @State private var crownValue: Double = 0

    /// The closest zoom shows this much of the route.
    private static let minimumVisibleMeters = 500.0
    /// Share of the zoomed window behind the runner; the rest looks ahead.
    private static let zoomBehindShare = 1.0 / 3

    private var progressMeters: Double {
        viewModel.navigationSnapshot?.progressDistanceMeters ?? 0
    }

    private var profile: RouteElevationProfile? {
        viewModel.elevationProfile
    }

    private var crownEnabled: Bool {
        uiState.selectedPage == .altitude && !uiState.isMapFocus && profile != nil
    }

    private var totalMeters: Double {
        max(profile?.totalDistanceMeters ?? 1, 1)
    }

    /// The part of the route the chart shows: all of it, or a window around the runner.
    private var visibleRange: ClosedRange<Double> {
        let total = totalMeters
        let minimum = min(total, Self.minimumVisibleMeters)
        let span = total * pow(minimum / total, uiState.altitudeZoomLevel)
        guard span < total else { return 0...total }
        let lower = min(max(0, progressMeters - span * Self.zoomBehindShare), total - span)
        return lower...(lower + span)
    }

    /// The inspected distance: the crown position while scrubbing, otherwise the runner.
    private var markerMeters: Double {
        uiState.isAltitudeScrubbing ? uiState.altitudeCrownMeters : progressMeters
    }

    var body: some View {
        Group {
            if let profile {
                content(profile)
            } else {
                ContentUnavailableView {
                    Label("No Elevation", systemImage: "mountain.2")
                } description: {
                    Text("This route’s GPX file has no elevation data.")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .routeScreenBackground()
        .contentShape(Rectangle())
        .onTapGesture { toggleZoomMode() }
        .focusable(crownEnabled)
        .focused($crownFocused)
        .digitalCrownRotation(
            crownBinding,
            from: crownRange.lowerBound,
            through: crownRange.upperBound,
            by: crownStep,
            sensitivity: uiState.isAltitudeZoomMode ? .medium : .low,
            isContinuous: false,
            isHapticFeedbackEnabled: true
        )
        .onAppear {
            syncCrownToState()
            requestCrownFocus()
        }
        .onChange(of: uiState.selectedPage) { _, _ in requestCrownFocus() }
        .onChange(of: isLuminanceReduced) { _, _ in requestCrownFocus() }
        .onChange(of: uiState.isAltitudeScrubbing) { _, scrubbing in
            if !scrubbing { syncCrownToState() }
        }
        .onDisappear {
            idleResetTask?.cancel()
            uiState.clearAltitudeInspect()
            uiState.isAltitudeZoomMode = false
        }
    }

    private var crownRange: ClosedRange<Double> {
        uiState.isAltitudeZoomMode ? 0...1 : visibleRange
    }

    private var crownStep: Double {
        uiState.isAltitudeZoomMode ? 0.05 : max(5, (visibleRange.upperBound - visibleRange.lowerBound) / 100)
    }

    private var crownBinding: Binding<Double> {
        Binding(
            get: { crownValue },
            set: { value in
                let delta = value - crownValue
                crownValue = value
                guard crownEnabled else { return }
                if uiState.isAltitudeZoomMode {
                    uiState.altitudeZoomLevel = min(1, max(0, value))
                } else {
                    // The first turn starts from the runner, wherever the crown was left.
                    let range = visibleRange
                    let base = uiState.isAltitudeScrubbing ? value : progressMeters + delta
                    let meters = min(range.upperBound, max(range.lowerBound, base))
                    crownValue = meters
                    uiState.altitudeCrownMeters = meters
                    uiState.isAltitudeScrubbing = true
                }
                scheduleIdleReset()
            }
        )
    }

    /// Puts the crown where the current mode starts from, without that counting as a turn.
    private func syncCrownToState() {
        if uiState.isAltitudeZoomMode {
            crownValue = uiState.altitudeZoomLevel
        } else {
            let range = visibleRange
            crownValue = min(range.upperBound, max(range.lowerBound, markerMeters))
        }
    }

    private func toggleZoomMode() {
        guard crownEnabled else { return }
        withAnimation(.snappy) {
            uiState.isAltitudeZoomMode.toggle()
            uiState.clearAltitudeInspect()
        }
        syncCrownToState()
        requestCrownFocus()
        if uiState.isAltitudeZoomMode {
            scheduleIdleReset()
        } else {
            idleResetTask?.cancel()
        }
    }

    private func content(_ profile: RouteElevationProfile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header(profile)

            AltitudeChart(
                profile: profile,
                visibleRange: visibleRange,
                progressMeters: progressMeters,
                markerMeters: markerMeters,
                isScrubbing: uiState.isAltitudeScrubbing,
                isDimmed: isLuminanceReduced
            )
            .frame(minHeight: 72, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) {
                if uiState.isAltitudeZoomMode {
                    Image(systemName: "plus.magnifyingglass")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(4)
                        .background(.cyan, in: Circle())
                        .accessibilityLabel("Crown zooms")
                }
            }

            HStack(alignment: .firstTextBaseline) {
                stat("To climb", RouteFormatting.elevation(profile.remainingAscent(after: progressMeters)))
                Spacer(minLength: 4)
                stat("Climbed", RouteFormatting.elevation(viewModel.elevationGainMeters ?? 0), alignment: .trailing)
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 30)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func header(_ profile: RouteElevationProfile) -> some View {
        let elevation = RouteFormatting.elevation(profile.elevation(at: markerMeters))
        if uiState.isAltitudeZoomMode {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(elevation)
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                Text("\(RouteFormatting.distance(visibleRange.upperBound - visibleRange.lowerBound)) shown")
                    .font(.caption2)
                    .foregroundStyle(.cyan)
            }
            .monospacedDigit()
        } else if uiState.isAltitudeScrubbing {
            let ahead = uiState.altitudeCrownMeters - progressMeters
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(elevation)
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                    .foregroundStyle(.cyan)
                Text(ahead >= 0 ? "in \(RouteFormatting.distance(ahead))" : "\(RouteFormatting.distance(-ahead)) ago")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(elevation)
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                Text("now")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
    }

    private func stat(_ title: String, _ value: String, alignment: HorizontalAlignment = .leading) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.body, design: .rounded, weight: .semibold))
                .monospacedDigit()
        }
    }

    private func requestCrownFocus() {
        guard crownEnabled else {
            crownFocused = false
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            if crownEnabled { crownFocused = true }
        }
    }

    /// Scrubbing is a quick look ahead and zooming a quick adjustment: after a pause the marker
    /// returns to the runner and the crown goes back to scrubbing, keeping the chosen zoom.
    private func scheduleIdleReset() {
        idleResetTask?.cancel()
        idleResetTask = Task {
            try? await Task.sleep(for: .seconds(uiState.isAltitudeZoomMode ? 6 : 4))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) {
                uiState.clearAltitudeInspect()
                uiState.isAltitudeZoomMode = false
            }
            syncCrownToState()
        }
    }
}

/// Elevation profile colored by gradient, with the part already run dimmed.
private struct AltitudeChart: View {
    let profile: RouteElevationProfile
    let visibleRange: ClosedRange<Double>
    let progressMeters: Double
    let markerMeters: Double
    let isScrubbing: Bool
    let isDimmed: Bool

    var body: some View {
        Canvas { context, size in
            let lowerX = visibleRange.lowerBound
            let span = max(visibleRange.upperBound - visibleRange.lowerBound, 1)
            let isZoomed = span < profile.totalDistanceMeters * 0.6
            let source = isZoomed ? profile.detailSamples : profile.samples

            // The visible samples plus one either side, so the line runs to the edges.
            let firstVisible = source.firstIndex { $0.distanceMeters >= visibleRange.lowerBound } ?? 0
            let lastVisible = source.lastIndex { $0.distanceMeters <= visibleRange.upperBound } ?? (source.count - 1)
            let lowerIndex = max(0, firstVisible - 1)
            let upperIndex = min(source.count - 1, max(lastVisible + 1, lowerIndex))
            let samples = source[lowerIndex...upperIndex]

            // Fit the height to what is shown, so a zoomed-in climb doesn't look flat.
            let minElevation = isZoomed ? (samples.map(\.elevationMeters).min() ?? profile.minElevation) : profile.minElevation
            let maxElevation = isZoomed ? (samples.map(\.elevationMeters).max() ?? profile.maxElevation) : profile.maxElevation
            let range = max(maxElevation - minElevation, 20)
            let floor = minElevation - range * 0.08
            let ceiling = minElevation + range * 1.08

            func x(_ distance: Double) -> CGFloat {
                size.width * (distance - lowerX) / span
            }
            func y(_ elevation: Double) -> CGFloat {
                size.height * (1 - (elevation - floor) / (ceiling - floor))
            }
            func point(_ sample: RouteElevationProfile.Sample) -> CGPoint {
                CGPoint(x: x(sample.distanceMeters), y: y(sample.elevationMeters))
            }

            context.clip(to: Path(CGRect(origin: .zero, size: size)))

            // Area under the profile.
            if let first = samples.first, let last = samples.last {
                var area = Path()
                area.move(to: CGPoint(x: x(first.distanceMeters), y: size.height))
                for sample in samples {
                    area.addLine(to: point(sample))
                }
                area.addLine(to: CGPoint(x: x(last.distanceMeters), y: size.height))
                area.closeSubpath()
                context.fill(area, with: .linearGradient(
                    Gradient(colors: [Color.cyan.opacity(isDimmed ? 0.15 : 0.35), Color.cyan.opacity(0.02)]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: size.height)
                ))
            }

            // Line segments tinted by steepness.
            for (a, b) in zip(samples, samples.dropFirst()) {
                var segment = Path()
                segment.move(to: point(a))
                segment.addLine(to: point(b))
                let run = b.distanceMeters - a.distanceMeters
                let grade = run > 0 ? (b.elevationMeters - a.elevationMeters) / run : 0
                context.stroke(
                    segment,
                    with: .color(isDimmed ? .gray : Self.color(forGrade: grade)),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                )
            }

            // Already covered: dim it.
            let progressX = min(size.width, max(0, x(progressMeters)))
            context.fill(
                Path(CGRect(x: 0, y: 0, width: progressX, height: size.height)),
                with: .color(.black.opacity(0.45))
            )

            // Marker.
            let markerX = min(size.width, max(0, x(markerMeters)))
            let elevation = profile.elevation(at: markerMeters) ?? minElevation
            let markerY = y(elevation)
            context.stroke(
                Path { $0.move(to: CGPoint(x: markerX, y: 0)); $0.addLine(to: CGPoint(x: markerX, y: size.height)) },
                with: .color(isScrubbing ? .cyan : .white.opacity(0.7)),
                style: StrokeStyle(lineWidth: 1.5, dash: isScrubbing ? [3, 3] : [])
            )
            let dot = CGRect(x: markerX - 5, y: markerY - 5, width: 10, height: 10)
            context.fill(Path(ellipseIn: dot), with: .color(isScrubbing ? .cyan : RouteAppearance.routeColor))
            context.stroke(Path(ellipseIn: dot), with: .color(.white), lineWidth: 2)
        }
        .accessibilityLabel("Elevation profile")
    }

    /// Flat is green, steep climbs turn orange and red, descents stay neutral.
    static func color(forGrade grade: Double) -> Color {
        switch grade {
        case ..<(-0.02): Color.white.opacity(0.75)
        case ..<0.03: .green
        case ..<0.07: .yellow
        case ..<0.12: .orange
        default: .red
        }
    }
}
