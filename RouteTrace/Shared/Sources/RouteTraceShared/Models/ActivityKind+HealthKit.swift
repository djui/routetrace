#if canImport(HealthKit)
import HealthKit

extension ActivityKind {
    public var healthKitActivityType: HKWorkoutActivityType {
        switch self {
        case .running, .trailRunning: .running
        case .hiking: .hiking
        case .walking: .walking
        case .roadCycling, .gravelCycling, .mountainBiking: .cycling
        case .kayaking: .paddleSports
        case .crossCountrySkiing: .crossCountrySkiing
        }
    }

    /// The distance type Health files this activity's distance under.
    public var healthKitDistanceIdentifier: HKQuantityTypeIdentifier {
        switch self {
        case .running, .trailRunning, .hiking, .walking: .distanceWalkingRunning
        case .roadCycling, .gravelCycling, .mountainBiking: .distanceCycling
        case .kayaking: .distancePaddleSports
        case .crossCountrySkiing: .distanceCrossCountrySkiing
        }
    }
}
#endif
