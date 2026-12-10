import RouteTraceShared
import SwiftUI

enum RoutePage: Int, CaseIterable, Identifiable {
    case controls
    case liveMap
    case directions
    case altitude
    case metrics

    var id: Int { rawValue }

    var supportsMapFocus: Bool {
        self == .liveMap
    }
}

enum ActiveInteractionMode: Equatable {
    case browse
    case mapFocus
}

enum CarouselCrownFocus: Hashable {
    case metrics
}

@MainActor
@Observable
final class ActiveRouteUIState {
    var selectedPage: RoutePage = .liveMap
    var interactionMode: ActiveInteractionMode = .browse
    var mapSpan: Double = 0.012
    var altitudeCrownMeters: Double = 0
    var isAltitudeScrubbing: Bool = false
    /// While on, the crown zooms the altitude chart instead of scrubbing it.
    var isAltitudeZoomMode: Bool = false
    /// 0 shows the whole route; 1 the closest zoom around the runner.
    var altitudeZoomLevel: Double = 0

    var isMapFocus: Bool { interactionMode == .mapFocus }

    func enterMapFocus() {
        guard selectedPage.supportsMapFocus else { return }
        interactionMode = .mapFocus
    }

    func exitMapFocus() {
        interactionMode = .browse
    }

    func clearAltitudeInspect() {
        isAltitudeScrubbing = false
    }
}

struct ActiveRoutePageDots: View {
    let pages: [RoutePage]
    let selectedPage: RoutePage

    var body: some View {
        HStack(spacing: 7) {
            ForEach(pages) { page in
                Circle()
                    .fill(page == selectedPage ? RouteAppearance.pageDotActive : RouteAppearance.pageDotInactive)
                    .frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 2)
        .allowsHitTesting(false)
    }
}

struct ActiveRouteStatusBar: View {
    let showActivityIcon: Bool
    let activityKind: ActivityKind
    let isPaused: Bool
    let animateActivityIcon: Bool

    var body: some View {
        HStack(spacing: 4) {
            if isPaused {
                Image(systemName: "pause.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            } else if showActivityIcon {
                Group {
                    Image(systemName: activityKind.systemImage)
                        .foregroundStyle(.green)
                        .font(.caption2)
                }
                .modifier(ConditionalPulseEffect(isEnabled: animateActivityIcon))
            }
        }
    }
}

private struct ConditionalPulseEffect: ViewModifier {
    let isEnabled: Bool

    func body(content: Content) -> some View {
        if isEnabled {
            content.symbolEffect(.pulse, options: .repeating)
        } else {
            content
        }
    }
}

struct ActiveRouteChrome<Content: View>: View {
    @Bindable var uiState: ActiveRouteUIState
    @Bindable var viewModel: ActiveRouteViewModel
    let pages: [RoutePage]

    @Environment(WatchPreferences.self) private var preferences
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    @ViewBuilder let content: () -> Content

    private var usesTransparentBackground: Bool {
        uiState.selectedPage == .liveMap && !isLuminanceReduced
    }

    private var showsLiveMapBrowseChrome: Bool {
        uiState.selectedPage == .liveMap && !uiState.isMapFocus && !isLuminanceReduced
    }

    private var animatesActivityIcon: Bool {
        uiState.selectedPage == .liveMap && !isLuminanceReduced
    }

    var body: some View {
        chromeContent
            .conditionalRouteScreenBackground(isOpaque: !usesTransparentBackground)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toolbar(.hidden, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
    }

    private var chromeContent: some View {
        ZStack {
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()

            if showsLiveMapBrowseChrome {
                liveMapBrowseOverlays
            } else if !uiState.isMapFocus && !isLuminanceReduced {
                standardChromeOverlay
            }

            if uiState.isMapFocus {
                mapFocusExitOverlay
            }
        }
    }

    private var mapFocusExitOverlay: some View {
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
            .overlay(alignment: .topLeading) {
                RouteMapIconButton(systemName: "xmark") {
                    uiState.exitMapFocus()
                }
                .watchTopLeadingMapControl()
            }
            .ignoresSafeArea(edges: .vertical)
    }

    private var liveMapBrowseOverlays: some View {
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
            .overlay(alignment: .topTrailing) {
                ActiveRouteStatusBar(
                    showActivityIcon: !showsSystemWorkoutIndicator,
                    activityKind: viewModel.activityKind,
                    isPaused: viewModel.isPaused,
                    animateActivityIcon: animatesActivityIcon
                )
                .padding(.trailing, RouteAppearance.watchCornerClearance)
                .padding(.top, RouteAppearance.watchEdgeInset)
            }
            .overlay(alignment: .bottom) {
                // The distance bubble and turn guidance belong to the map page itself
                // (`LiveMapBrowseOverlay`), so they slide away with it instead of lingering
                // over the next page until the selection catches up.
                ActiveRoutePageDots(pages: pages, selectedPage: uiState.selectedPage)
                    .padding(.bottom, RouteAppearance.watchEdgeInset)
            }
            .ignoresSafeArea(edges: .vertical)
    }

    private var standardChromeOverlay: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                Spacer(minLength: 0)

                // The controls fill their page up to the clock, and their Resume button already
                // shows the paused state.
                if uiState.selectedPage != .controls {
                    statusBar
                }
            }
            .padding(.horizontal, 4)

            Spacer(minLength: 0)

            ActiveRoutePageDots(pages: pages, selectedPage: uiState.selectedPage)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 4)
        .ignoresSafeArea(edges: .bottom)
    }

    private var statusBar: some View {
        ActiveRouteStatusBar(
            showActivityIcon: !showsSystemWorkoutIndicator,
            activityKind: viewModel.activityKind,
            isPaused: viewModel.isPaused,
            animateActivityIcon: animatesActivityIcon
        )
    }

    private var showsSystemWorkoutIndicator: Bool {
        guard preferences.useHealthKitWorkouts else { return false }
        switch viewModel.workoutService.status {
        case .running, .paused:
            return true
        default:
            return false
        }
    }
}

/// The live map's own overlays: distance done and left on top, turn guidance and GPS state at
/// the bottom, clear of the page dots the chrome draws.
struct LiveMapBrowseOverlay: View {
    @Bindable var viewModel: ActiveRouteViewModel

    /// Room for the page dots under the guidance bar.
    private static let pageDotsClearance: CGFloat = 12

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
            .overlay(alignment: .top) {
                RouteDistanceBubble(
                    covered: RouteFormatting.distance(viewModel.navigationSnapshot?.progressDistanceMeters ?? 0),
                    remaining: RouteFormatting.distance(viewModel.navigationSnapshot?.distanceRemainingMeters ?? 0)
                )
                .padding(.top, RouteAppearance.watchMapDistanceTopInset)
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 2) {
                    if let display = viewModel.upcomingCueDisplay {
                        NavigationGuidanceBar(
                            cue: display.cue,
                            distanceMeters: display.distanceMeters,
                            isOffRoute: display.isOffRoute
                        )
                    }

                    if viewModel.showsWeakGPSIndicator, let label = viewModel.gpsStatusLabel {
                        GPSStatusPill(label: label)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, RouteAppearance.watchOverlayHorizontalInset)
                .padding(.bottom, RouteAppearance.watchEdgeInset + Self.pageDotsClearance)
            }
            .ignoresSafeArea(edges: .vertical)
    }
}

struct GPSStatusPill: View {
    let label: String

    var body: some View {
        Label(label, systemImage: "location.slash")
            .font(.caption2)
            .foregroundStyle(.orange)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .routeMapOverlayBackground(in: Capsule())
    }
}

struct OfflineStatusPill: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "icloud.slash")
            .font(.caption2)
            .foregroundStyle(RouteAppearance.overlayText)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .routeMapOverlayBackground(in: Capsule())
    }
}

struct RouteDistanceBubble: View {
    let covered: String
    let remaining: String

    var body: some View {
        HStack(spacing: 10) {
            // The same flags as the start and finish markers on the map: done since the start, left to the finish.
            metricRow(symbol: "flag.fill", tint: .green, value: covered)
            metricRow(symbol: "flag.checkered", tint: .red, value: remaining)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .routeMapOverlayBackground(in: Capsule())
    }

    private func metricRow(symbol: String, tint: Color, value: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.caption2)
                .foregroundStyle(tint)
            Text(value)
                .font(.caption.weight(.semibold))
                .foregroundStyle(RouteAppearance.overlayText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

struct RouteMetricInline: View {
    let symbol: String
    let value: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold))
                .foregroundStyle(RouteAppearance.overlayText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .routeMapOverlayBackground(in: Capsule())
    }
}
