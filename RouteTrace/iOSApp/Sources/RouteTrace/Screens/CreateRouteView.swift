import MapKit
import SwiftUI
import RouteTraceShared

/// Draws a route on the map: tap to add points, drag a point to move it.
/// "Next" hands the drawing to the import screen as a GPX track, so a drawn route is saved,
/// mapped offline and sent to the Watch exactly like a downloaded one.
struct CreateRouteView: View {
    @Environment(\.dismiss) private var dismiss

    var onCreated: (RouteEntity) -> Void

    @State private var sketch = RouteSketch()
    @State private var undoStack: [RouteSketch] = []
    @State private var followsRoads = true
    @State private var routingLegs = 0
    @State private var cameraPosition: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var draggedWaypoint: Int?
    @State private var importItem: ImportItem?
    @State private var isPreparing = false
    @State private var errorMessage: String?
    @State private var locationManager = CLLocationManager()

    var body: some View {
        NavigationStack {
            map
                .safeAreaInset(edge: .bottom) { controls }
                .navigationTitle("New Route")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", role: .cancel) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if isPreparing {
                            ProgressView()
                        } else {
                            Button("Next") {
                                Task { await prepareImport() }
                            }
                            .fontWeight(.semibold)
                            .disabled(!sketch.canSave || routingLegs > 0)
                        }
                    }
                }
        }
        .sheet(item: $importItem) { item in
            ImportRouteView(candidate: item.candidate, isDrawnRoute: true) { entity in
                importItem = nil
                onCreated(entity)
                dismiss()
            }
        }
        .alert("Couldn’t Create Route", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .interactiveDismissDisabled(!sketch.isEmpty)
        .onAppear {
            if locationManager.authorizationStatus == .notDetermined {
                locationManager.requestWhenInUseAuthorization()
            }
        }
    }

    // MARK: Map

    private var map: some View {
        MapReader { proxy in
            Map(position: $cameraPosition) {
                UserAnnotation()

                let path = sketch.path.map(\.clLocationCoordinate)
                if path.count >= 2 {
                    MapPolyline(coordinates: path)
                        .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: path)
                        .stroke(RouteDesign.routeColor, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }

                ForEach(Array(sketch.waypoints.enumerated()), id: \.offset) { index, waypoint in
                    Annotation("", coordinate: waypoint.clLocationCoordinate, anchor: .center) {
                        WaypointHandle(role: role(for: index), isDragging: draggedWaypoint == index)
                            .gesture(dragGesture(for: index, proxy: proxy))
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
            .mapControls {
                MapUserLocationButton()
                MapCompass()
                MapScaleView()
            }
            .onTapGesture { location in
                guard let coordinate = proxy.convert(location, from: .local) else { return }
                addWaypoint(GeoCoordinate(coordinate))
            }
        }
        .overlay(alignment: .top) {
            if sketch.isEmpty {
                hint("Tap the map to place the start")
            } else if sketch.waypoints.count == 1 {
                hint("Tap again to draw the route")
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: Capsule())
            .padding(.top, 8)
            .allowsHitTesting(false)
    }

    private func role(for index: Int) -> WaypointHandle.Role {
        if index == 0 { return .start }
        if index == sketch.waypoints.count - 1 { return .end }
        return .via
    }

    private func dragGesture(for index: Int, proxy: MapProxy) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in
                if draggedWaypoint != index {
                    draggedWaypoint = index
                    pushUndo()
                }
                guard let coordinate = proxy.convert(value.location, from: .global) else { return }
                sketch.moveWaypoint(at: index, to: GeoCoordinate(coordinate))
            }
            .onEnded { _ in
                draggedWaypoint = nil
                routeLeg(at: index - 1)
                routeLeg(at: index)
            }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(RouteFormatting.distance(sketch.distanceMeters))
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if routingLegs > 0 {
                    ProgressView()
                }
            }

            Toggle(isOn: $followsRoads) {
                Label("Follow Roads and Paths", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
            }
            .onChange(of: followsRoads) { _, follows in
                if follows { routeAllLegs() }
            }

            HStack(spacing: 10) {
                controlButton("Undo", systemImage: "arrow.uturn.backward") { undo() }
                    .disabled(undoStack.isEmpty)
                controlButton("Loop", systemImage: "arrow.trianglehead.counterclockwise") { returnToStart() }
                    .disabled(sketch.waypoints.count < 2 || sketch.distanceToStartMeters < 5)
                controlButton("Clear", systemImage: "trash", role: .destructive) { clear() }
                    .disabled(sketch.isEmpty)
            }
        }
        .padding(16)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    private var statusText: String {
        switch sketch.waypoints.count {
        case 0: "No points yet"
        case 1: "1 point"
        default: "\(sketch.waypoints.count) points · drag a point to move it"
        }
    }

    private func controlButton(
        _ title: String,
        systemImage: String,
        role: ButtonRole? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
    }

    // MARK: Editing

    private func pushUndo() {
        undoStack.append(sketch)
        if undoStack.count > 100 { undoStack.removeFirst() }
    }

    private func addWaypoint(_ coordinate: GeoCoordinate) {
        pushUndo()
        sketch.append(coordinate)
        routeLeg(at: sketch.legs.count - 1)
    }

    private func returnToStart() {
        guard let start = sketch.waypoints.first else { return }
        addWaypoint(start)
    }

    private func undo() {
        guard let previous = undoStack.popLast() else { return }
        sketch = previous
    }

    private func clear() {
        pushUndo()
        sketch.removeAll()
    }

    // MARK: Routing

    private func routeAllLegs() {
        for index in sketch.legs.indices {
            routeLeg(at: index)
        }
    }

    /// Replaces a straight leg with a walking route between its two points.
    /// Without a route (no network, open water, too far) the leg stays straight.
    private func routeLeg(at index: Int) {
        guard followsRoads, sketch.legs.indices.contains(index) else { return }
        let start = sketch.waypoints[index]
        let end = sketch.waypoints[index + 1]
        guard start != end else { return }

        routingLegs += 1
        Task {
            defer { routingLegs -= 1 }
            guard let path = await Self.walkingPath(from: start, to: end) else { return }
            sketch.setLeg(at: index, path: path, from: start, to: end)
        }
    }

    private static func walkingPath(from start: GeoCoordinate, to end: GeoCoordinate) async -> [GeoCoordinate]? {
        let request = MKDirections.Request()
        request.source = MKMapItem(location: CLLocation(latitude: start.latitude, longitude: start.longitude), address: nil)
        request.destination = MKMapItem(location: CLLocation(latitude: end.latitude, longitude: end.longitude), address: nil)
        request.transportType = .walking
        guard let route = try? await MKDirections(request: request).calculate().routes.first else { return nil }
        let polyline = route.polyline
        var coordinates = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: polyline.pointCount)
        polyline.getCoordinates(&coordinates, range: NSRange(location: 0, length: polyline.pointCount))
        return coordinates.map(GeoCoordinate.init)
    }

    // MARK: Save

    /// Looks up ground heights first so the route gets ascent, descent and an altitude profile.
    /// Without a connection the route is still saved, just without elevation.
    private func prepareImport() async {
        isPreparing = true
        defer { isPreparing = false }
        let name = "Drawn Route \(Date.now.formatted(.dateTime.day().month()))"
        let drawn = sketch
        let elevations = await ElevationLookupService.elevations(along: drawn.path)
        let data = drawn.gpxData(name: name, elevations: elevations)
        do {
            let parsed = try GPXParser().parse(data: data)
            let candidate = GPXImportCandidate(data: data, fileName: "\(name).gpx", parsed: parsed)
            importItem = ImportItem(candidate: candidate)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct WaypointHandle: View {
    enum Role { case start, via, end }

    let role: Role
    let isDragging: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(.white)
                .frame(width: size + 6, height: size + 6)
                .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            Circle()
                .fill(fill)
                .frame(width: size, height: size)
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        // A larger invisible target so points are easy to grab.
        .frame(width: 44, height: 44)
        .contentShape(Circle())
        .scaleEffect(isDragging ? 1.3 : 1)
        .animation(.snappy(duration: 0.15), value: isDragging)
    }

    private var size: CGFloat {
        role == .via ? 12 : 22
    }

    private var fill: Color {
        switch role {
        case .start: .green
        case .via: RouteDesign.routeColor
        case .end: .red
        }
    }

    private var symbol: String? {
        switch role {
        case .start: "flag.fill"
        case .via: nil
        case .end: "flag.checkered"
        }
    }
}

private extension GeoCoordinate {
    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    var clLocationCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
