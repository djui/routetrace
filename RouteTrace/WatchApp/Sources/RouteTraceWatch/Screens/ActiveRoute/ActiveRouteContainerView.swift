import RouteTraceShared
import SwiftUI
import WatchKit

struct ActiveRouteContainerView: View {
    @Bindable var viewModel: ActiveRouteViewModel

    @Environment(WatchPreferences.self) private var preferences
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    @State private var uiState = ActiveRouteUIState()
    @FocusState private var carouselCrownFocus: CarouselCrownFocus?

    private var usesTransparentBackground: Bool {
        !viewModel.isShowingSummary && uiState.selectedPage == .liveMap && !isLuminanceReduced
    }

    var body: some View {
        Group {
            if viewModel.isShowingSummary {
                NavigationStack {
                    ActivitySummaryView(viewModel: viewModel)
                }
            } else if uiState.isMapFocus {
                focusedMapPage
            } else {
                carousel
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .conditionalRouteScreenBackground(isOpaque: !usesTransparentBackground)
        .onReceive(NotificationCenter.default.publisher(for: RouteTraceIntentNotifications.toggleMapDirections)) { _ in
            handleToggleMapDirections()
        }
        .onChange(of: viewModel.preferredStartPage) { _, page in
            applyPreferredStartPage(page)
        }
        .onChange(of: preferences.batteryMode) { _, _ in
            viewModel.applyBatterySettings(from: preferences)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            viewModel.applyBatterySettings(from: preferences)
        }
    }

    private var availablePages: [RoutePage] {
        RoutePage.allCases.filter { page in
            page != .altitude || viewModel.activityKind.showsElevation
        }
    }

    private var scrollPage: Binding<RoutePage?> {
        Binding(
            get: { uiState.selectedPage },
            set: { page in
                if let page { uiState.selectedPage = page }
            }
        )
    }

    @ViewBuilder
    private func pageView(for page: RoutePage) -> some View {
        switch page {
        case .controls:
            RouteControlsView(viewModel: viewModel)
                .extendingToScreenBottom()
        case .liveMap:
            LiveMapView(viewModel: viewModel, uiState: uiState)
                .overlay {
                    if !isLuminanceReduced {
                        LiveMapBrowseOverlay(viewModel: viewModel)
                    }
                }
                .extendingToScreenBottom()
        case .directions:
            DirectionsView(viewModel: viewModel)
        case .altitude:
            AltitudeProfileView(viewModel: viewModel, uiState: uiState)
        case .metrics:
            MetricsView(
                viewModel: viewModel,
                uiState: uiState,
                carouselCrownFocus: $carouselCrownFocus
            )
        }
    }

    private var carousel: some View {
        ActiveRouteChrome(uiState: uiState, viewModel: viewModel, pages: availablePages) {
            // A paging scroll view rather than a page-style TabView: the TabView sometimes
            // stops writing swipes back to its selection, which froze the page dots while
            // the pages kept moving. The scroll position follows what is actually on screen.
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(availablePages) { page in
                            pageView(for: page)
                                // Width only: sizing pages to the container's height too never
                                // settled on Apple Watch Ultra's screen, so the watch froze on
                                // "Starting…" or at launch with a route in progress (0x8BADF00D).
                                // The scroll view already offers its full height.
                                .containerRelativeFrame(.horizontal)
                                .frame(maxHeight: .infinity)
                                .id(page)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollIndicators(.hidden)
                // The live map reaches past the scroll view's safe-area bounds to the screen edge.
                .scrollClipDisabled()
                .scrollPosition(id: scrollPage)
                .scrollDisabled(uiState.isMapFocus)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task {
                    // The scroll view ignores the position it is given before its first layout and
                    // opens on the first page (the controls) while the dots, the crown and the
                    // map overlays all act as if the live map were showing. Scroll there once laid out.
                    await Task.yield()
                    proxy.scrollTo(uiState.selectedPage, anchor: .leading)
                }
            }
        }
        .onChange(of: uiState.selectedPage) { _, page in
            assignCrownFocus(for: page)
            if page != .altitude {
                uiState.clearAltitudeInspect()
                uiState.altitudeCrownMeters = viewModel.navigationSnapshot?.progressDistanceMeters ?? 0
            }
        }
        .onChange(of: uiState.isMapFocus) { _, _ in
            assignCrownFocus(for: uiState.selectedPage)
        }
        .onAppear {
            applyPreferredStartPage(viewModel.preferredStartPage)
            assignCrownFocus(for: uiState.selectedPage)
        }
    }

    @ViewBuilder
    private var focusedMapPage: some View {
        ActiveRouteChrome(uiState: uiState, viewModel: viewModel, pages: availablePages) {
            LiveMapView(viewModel: viewModel, uiState: uiState)
        }
    }

    private func handleToggleMapDirections() {
        if preferences.mapDisplayMode == .routeOnly {
            uiState.selectedPage = .directions
        } else {
            uiState.selectedPage = .liveMap
        }
    }

    private func applyPreferredStartPage(_ page: BatteryPreferredStartPage?) {
        guard let page else { return }
        switch page {
        case .directions:
            uiState.selectedPage = .directions
        }
        viewModel.clearPreferredStartPage()
    }

    private func assignCrownFocus(for page: RoutePage) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            switch page {
            case .metrics where !uiState.isMapFocus:
                carouselCrownFocus = .metrics
            default:
                carouselCrownFocus = nil
            }
        }
    }
}

/// Pages in the paging scroll view get the safe-area box and no bottom inset to ignore, so the
/// live map stopped short of the bottom edge, leaving a black band, and the controls left the
/// space above the page dots unused. Grows the view down to the bottom of the screen.
private struct ExtendToScreenBottom: ViewModifier {
    @State private var gap: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .padding(.bottom, -gap)
            .background {
                // Measured on a background so the measurement doesn't include the extension.
                Color.clear.onGeometryChange(for: CGFloat.self) { proxy in
                    WKInterfaceDevice.current().screenBounds.height - proxy.frame(in: .global).maxY
                } action: { gap = max(0, $0) }
            }
    }
}

private extension View {
    func extendingToScreenBottom() -> some View {
        modifier(ExtendToScreenBottom())
    }
}
