import CoreLocation
import Foundation
import HealthKit
import os
import RouteTraceShared

/// Saves an iPhone-recorded activity to Health as a workout with its route.
enum PhoneWorkoutSaver {
    private static let healthStore = HKHealthStore()
    private static let logger = Logger(subsystem: "com.routetrace.app", category: "PhoneWorkout")

    static func requestAuthorization(for activityKind: ActivityKind) async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        var share: Set<HKSampleType> = [HKObjectType.workoutType(), HKSeriesType.workoutRoute()]
        if let distance = HKQuantityType.quantityType(forIdentifier: activityKind.healthKitDistanceIdentifier) {
            share.insert(distance)
        }
        do {
            try await healthStore.requestAuthorization(toShare: share, read: [])
        } catch {
            logger.error("Health authorization failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func save(_ recording: ActivityRecording, distanceMeters: Double, locations: [CLLocation]) async {
        guard HKHealthStore.isHealthDataAvailable(),
              healthStore.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized,
              let endDate = recording.endedAt else { return }

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = recording.activityKind.healthKitActivityType
        configuration.locationType = .outdoor
        let builder = HKWorkoutBuilder(healthStore: healthStore, configuration: configuration, device: .local())

        do {
            try await builder.beginCollection(at: recording.startedAt)
            if distanceMeters > 0,
               let type = HKQuantityType.quantityType(forIdentifier: recording.activityKind.healthKitDistanceIdentifier) {
                let sample = HKQuantitySample(
                    type: type,
                    quantity: HKQuantity(unit: .meter(), doubleValue: distanceMeters),
                    start: recording.startedAt,
                    end: endDate
                )
                try await builder.addSamples([sample])
            }
            try await builder.addMetadata([HKMetadataKeyWorkoutBrandName: "RouteTrace"])
            try await builder.endCollection(at: endDate)
            guard let workout = try await builder.finishWorkout() else { return }

            guard !locations.isEmpty else { return }
            let routeBuilder = HKWorkoutRouteBuilder(healthStore: healthStore, device: .local())
            try await routeBuilder.insertRouteData(locations)
            _ = try await routeBuilder.finishRoute(with: workout, metadata: nil)
        } catch {
            logger.error("Saving workout failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
