import Charts
import RouteTraceShared
import SwiftUI

/// One sample of a distance-based profile, in base units: metres along the route, and metres
/// for elevation (other series, such as heart rate, use their own unit).
struct ProfilePoint: Identifiable, Hashable {
    let id: Int
    let distanceMeters: Double
    let value: Double
}

/// What a profile's values measure, which decides their unit on screen.
enum ProfileValueUnit {
    /// Metres, shown in metres or feet.
    case elevation
    /// Shown as-is with this label, for example "bpm".
    case fixed(String)
}

/// Distance-based profile (elevation, heart rate, …) with drag-to-inspect.
///
/// Series are downsampled and the axis domains computed once up front; the previous charts
/// recomputed every sample for every mark, which made long activities take seconds to render.
/// Distances and elevations follow the unit setting.
struct ProfileChart: View {
    let color: Color
    let seriesName: String
    var height: CGFloat = 190
    var fillsArea = true
    /// Where you are along the route, in metres, drawn as a red line and dot.
    private let markerDistance: Double?
    /// Told the inspected distance, in metres, while you drag across the chart, and nil after.
    private let onSelectionChange: ((Double?) -> Void)?

    /// Samples converted to display units: kilometres or miles, and metres or feet.
    private let points: [PlotPoint]
    private let units: DisplayUnits
    private let valueLabel: String
    private let valueDomain: ClosedRange<Double>
    private let distanceDomain: ClosedRange<Double>

    /// Explicit, because the default trailing-axis labels were barely legible in Dark Mode.
    private static let axisLabelColor = Color(uiColor: .secondaryLabel)

    @State private var selectedDistance: Double?

    init(
        points: [ProfilePoint],
        color: Color,
        seriesName: String,
        valueUnit: ProfileValueUnit,
        height: CGFloat = 190,
        fillsArea: Bool = true,
        maxPoints: Int = 300,
        markerDistanceMeters: Double? = nil,
        onSelectionChange: ((Double?) -> Void)? = nil
    ) {
        let units = UnitPreference.shared.units
        let perValueUnit: Double
        switch valueUnit {
        case .elevation:
            perValueUnit = units.metersPerElevationUnit
            valueLabel = RouteFormatting.elevationSymbol(units: units)
        case .fixed(let label):
            perValueUnit = 1
            valueLabel = label
        }

        let thinned = ProfileDownsampler.downsample(points, maxCount: maxPoints).map { point in
            PlotPoint(
                id: point.id,
                distance: point.distanceMeters / units.metersPerDistanceUnit,
                value: point.value / perValueUnit
            )
        }
        self.points = thinned
        self.units = units
        self.color = color
        self.seriesName = seriesName
        self.height = height
        self.fillsArea = fillsArea

        let values = thinned.map(\.value)
        let minValue = values.min() ?? 0
        let maxValue = values.max() ?? 1
        let padding = max(maxValue - minValue, 10) * 0.12
        valueDomain = (minValue - padding)...(maxValue + padding)
        distanceDomain = 0...max(thinned.last?.distance ?? 1, 0.01)
        markerDistance = markerDistanceMeters.map { $0 / units.metersPerDistanceUnit }
        self.onSelectionChange = onSelectionChange
    }

    /// The profile at the marker, interpolated between the two samples around it.
    private var markerPoint: (distance: Double, value: Double)? {
        guard let markerDistance, let first = points.first, let last = points.last else { return nil }
        let distance = min(max(markerDistance, first.distance), last.distance)
        guard let upper = points.firstIndex(where: { $0.distance >= distance }) else { return nil }
        guard upper > 0 else { return (distance, points[upper].value) }
        let a = points[upper - 1], b = points[upper]
        let span = b.distance - a.distance
        let t = span > 0 ? (distance - a.distance) / span : 0
        return (distance, a.value + (b.value - a.value) * t)
    }

    private var selectedPoint: PlotPoint? {
        guard let selectedDistance else { return nil }
        return points.min { abs($0.distance - selectedDistance) < abs($1.distance - selectedDistance) }
    }

    var body: some View {
        Chart {
            ForEach(points) { point in
                if fillsArea {
                    AreaMark(
                        x: .value("Distance", point.distance),
                        yStart: .value("Baseline", valueDomain.lowerBound),
                        yEnd: .value(seriesName, point.value)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [color.opacity(0.32), color.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.monotone)
                }

                LineMark(
                    x: .value("Distance", point.distance),
                    y: .value(seriesName, point.value)
                )
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.monotone)
            }

            if let markerPoint {
                RuleMark(x: .value("You", markerPoint.distance))
                    .foregroundStyle(Color.red.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1.5))

                PointMark(
                    x: .value("Distance", markerPoint.distance),
                    y: .value(seriesName, markerPoint.value)
                )
                .foregroundStyle(.red)
                .symbolSize(90)
                .accessibilityLabel("Your position")
            }

            if let selectedPoint {
                RuleMark(x: .value("Selected", selectedPoint.distance))
                    .foregroundStyle(Color.secondary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(
                        position: .top,
                        spacing: 4,
                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                    ) {
                        selectionCallout(for: selectedPoint)
                    }

                PointMark(
                    x: .value("Distance", selectedPoint.distance),
                    y: .value(seriesName, selectedPoint.value)
                )
                .foregroundStyle(color)
                .symbolSize(70)
            }
        }
        .chartXScale(domain: distanceDomain)
        .chartYScale(domain: valueDomain)
        .chartXSelection(value: $selectedDistance)
        .onChange(of: selectedPoint?.id) { _, _ in
            // The sample the dot sits on, so the map shows the same spot.
            onSelectionChange?(selectedPoint.map { $0.distance * units.metersPerDistanceUnit })
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                AxisValueLabel {
                    if let distance = value.as(Double.self) {
                        Text("\(distance.formatted(.number.precision(.fractionLength(0...1)))) \(RouteFormatting.distanceSymbol(units: units))")
                    }
                }
                .foregroundStyle(Self.axisLabelColor)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text("\(Int(number.rounded())) \(valueLabel)")
                    }
                }
                .foregroundStyle(Self.axisLabelColor)
            }
        }
        .frame(height: height)
        .accessibilityLabel(seriesName)
        .accessibilityValue(accessibilitySummary)
    }

    private func selectionCallout(for point: PlotPoint) -> some View {
        VStack(spacing: 1) {
            Text("\(Int(point.value.rounded())) \(valueLabel)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(uiColor: .label))
                .monospacedDigit()
            Text(RouteFormatting.distance(point.distance * units.metersPerDistanceUnit, units: units))
                .font(.caption2)
                .foregroundStyle(Color(uiColor: .secondaryLabel))
                .monospacedDigit()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        // Solid fill: materials inside chart annotations have no backdrop to blur and render black.
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(uiColor: .tertiarySystemBackground))
                .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(color.opacity(0.35), lineWidth: 0.5)
        )
    }

    private var accessibilitySummary: String {
        let values = points.map(\.value)
        guard let low = values.min(), let high = values.max() else { return "" }
        let length = RouteFormatting.distance((points.last?.distance ?? 0) * units.metersPerDistanceUnit, units: units)
        return "From \(Int(low.rounded())) to \(Int(high.rounded())) \(valueLabel) over \(length)"
    }

    private struct PlotPoint: Identifiable {
        let id: Int
        let distance: Double
        let value: Double
    }
}

extension ProfilePoint {
    static func elevation(from route: [RoutePoint]) -> [ProfilePoint] {
        route.compactMap { point in
            guard let elevation = point.elevationMeters else { return nil }
            return ProfilePoint(id: point.id, distanceMeters: point.distanceFromStartMeters, value: elevation)
        }
    }

    static func series(
        from samples: [ActivityProfileSample],
        value: (ActivityProfileSample) -> Double?
    ) -> [ProfilePoint] {
        samples.enumerated().compactMap { index, sample in
            guard let number = value(sample), number.isFinite else { return nil }
            return ProfilePoint(id: index, distanceMeters: sample.distanceMeters, value: number)
        }
    }
}

extension Array where Element == ProfilePoint {
    /// Centered moving average; sensor series such as heart rate jitter sample to sample.
    func smoothed(window: Int) -> [ProfilePoint] {
        guard window > 1, count > window else { return self }
        let half = window / 2
        var prefix = [0.0]
        prefix.reserveCapacity(count + 1)
        for point in self {
            prefix.append(prefix[prefix.count - 1] + point.value)
        }
        return indices.map { index in
            let lower = Swift.max(0, index - half)
            let upper = Swift.min(count - 1, index + half)
            let mean = (prefix[upper + 1] - prefix[lower]) / Double(upper - lower + 1)
            return ProfilePoint(id: self[index].id, distanceMeters: self[index].distanceMeters, value: mean)
        }
    }
}
