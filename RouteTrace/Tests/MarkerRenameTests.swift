import Foundation
import Testing
@testable import RouteTraceShared

struct MarkerRenameTests {
    private func marker(_ name: String) -> ActivityMarker {
        ActivityMarker(timestamp: Date(), coordinate: GeoCoordinate(latitude: 59.3, longitude: 18.0), distanceMeters: 100, name: name)
    }

    @Test func renamesOnlyTheChosenMarker() {
        let first = marker("Marker 1")
        let second = marker("Marker 2")
        let recording = ActivityRecording(routeId: UUID(), routeName: "Loop", activityKind: .running, markers: [first, second])

        let renamed = recording.renamingMarker(second.id, to: "Waterfall")

        #expect(renamed.markers?.map(\.name) == ["Marker 1", "Waterfall"])
        #expect(renamed.markers?.map(\.id) == [first.id, second.id])
    }

    @Test func unknownMarkerChangesNothing() {
        let recording = ActivityRecording(routeId: UUID(), routeName: "Loop", activityKind: .running, markers: [marker("Marker 1")])
        #expect(recording.renamingMarker(UUID(), to: "X").markers == recording.markers)
    }

    @Test func deletesOnlyTheChosenMarker() {
        let first = marker("Marker 1")
        let second = marker("Marker 2")
        let recording = ActivityRecording(routeId: UUID(), routeName: "Loop", activityKind: .running, markers: [first, second])

        #expect(recording.deletingMarker(first.id).markers?.map(\.id) == [second.id])
        #expect(recording.deletingMarker(UUID()).markers == recording.markers)
    }
}
