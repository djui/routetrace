import Testing
@testable import RouteTraceShared

struct ListPreviewTests {
    private func point(_ latitude: Double, _ longitude: Double) -> GeoCoordinate {
        GeoCoordinate(latitude: latitude, longitude: longitude)
    }

    @Test func closedPathIsALoop() {
        let path = [point(59.3, 18.0), point(59.31, 18.0), point(59.31, 18.02), point(59.3001, 18.0)]
        #expect(ListPreview.isLoop(path, lengthMeters: 4_500))
    }

    @Test func oneWayPathIsNotALoop() {
        let path = [point(59.3, 18.0), point(59.31, 18.0), point(59.32, 18.02)]
        #expect(!ListPreview.isLoop(path, lengthMeters: 3_000))
    }

    @Test func tinyPathIsNotALoop() {
        let path = [point(59.3, 18.0), point(59.30005, 18.0), point(59.3001, 18.0)]
        #expect(!ListPreview.isLoop(path, lengthMeters: 20))
    }

    @Test func profileNeedsMostHeightsKnown() {
        #expect(ListPreview.elevationProfile([nil, nil, 3, nil]) == nil)
        #expect(ListPreview.elevationProfile([1, nil, 3, 4]) == [1, 3, 4])
    }

    @Test func profileIsThinned() {
        let profile = ListPreview.elevationProfile((0..<500).map { Double($0) }, maxCount: 10)
        #expect(profile?.count == 10)
        #expect(profile?.first == 0)
        #expect(profile?.last == 499)
    }
}
