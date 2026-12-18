import Foundation
import HealthKit

struct WatchBeat: Identifiable {
  let id: UUID
  let time: Date
  let bpm: Double
}

struct Training: Identifiable {
  let id: UUID
  let name: String
  let start: Date
  let walking: Bool
  let active: [DateInterval]
  var seconds: Double { active.reduce(0) { $0 + $1.duration } }
}

struct WatchActivity {
  let steps: Int?
  let meters: Double?
  let beats: [WatchBeat]
  let workouts: [Training]

  var walks: [DateInterval] {
    WalkMath.merged(workouts.filter(\.walking).flatMap(\.active))
  }

  var walkingSeconds: Double { walks.reduce(0) { $0 + $1.duration } }

  func samples(during intervals: [DateInterval]) -> [WatchBeat] {
    beats.filter { beat in
      intervals.contains { $0.start <= beat.time && beat.time < $0.end }
    }
  }

  static func pauses(_ events: [HKWorkoutEvent], end: Date) -> [DateInterval] {
    var start: Date?
    var result: [DateInterval] = []
    for event in events.sorted(by: { $0.dateInterval.start < $1.dateInterval.start }) {
      let time = event.dateInterval.start
      switch event.type {
      case .pause, .motionPaused: start = start ?? time
      case .resume, .motionResumed:
        if let start, time > start { result.append(DateInterval(start: start, end: time)) }
        start = nil
      default: break
      }
    }
    if let start, end > start { result.append(DateInterval(start: start, end: end)) }
    return result
  }
}

@MainActor
enum ActivityReader {
  private static let health = HKHealthStore()
  private static let heart = HKQuantityType(.heartRate)
  private static let steps = HKQuantityType(.stepCount)
  private static let distance = HKQuantityType(.distanceWalkingRunning)

  static func authorize() async throws {
    guard HKHealthStore.isHealthDataAvailable() else { throw HKError(.errorHealthDataUnavailable) }
    try await health.requestAuthorization(
      toShare: [], read: [heart, steps, distance, HKObjectType.workoutType()])
  }

  static func load(day: Date, now: Date = Date()) async throws -> WatchActivity {
    let window = Calendar.current.dateInterval(of: .day, for: day)!
    let end = min(window.end, now)
    guard end > window.start else {
      return WatchActivity(steps: nil, meters: nil, beats: [], workouts: [])
    }
    let period = HKQuery.predicateForSamples(
      withStart: window.start, end: end, options: .strictStartDate)
    func total(_ type: HKQuantityType, _ unit: HKUnit) async throws -> Double? {
      let request = HKStatisticsQueryDescriptor(
        predicate: .quantitySample(type: type, predicate: period), options: .cumulativeSum)
      do {
        return try await request.result(for: health)?.sumQuantity()?.doubleValue(for: unit)
      } catch let error as HKError where error.code == .errorNoData {
        return nil
      }
    }
    let count = try await total(steps, .count())
    let meters = try await total(distance, .meter())
    let heartQuery = HKSampleQueryDescriptor(
      predicates: [.quantitySample(type: heart, predicate: period)],
      sortDescriptors: [SortDescriptor(\HKQuantitySample.startDate)])
    let beats = try await heartQuery.result(for: health).compactMap { sample -> WatchBeat? in
      guard sample.sourceRevision.source.bundleIdentifier != Bundle.main.bundleIdentifier,
        sample.metadata?[HKMetadataKeyWasUserEntered] as? Bool != true,
        WalkMath.isWatch(
          product: sample.sourceRevision.productType, model: sample.device?.model,
          manufacturer: sample.device?.manufacturer)
      else { return nil }
      return WatchBeat(
        id: sample.uuid, time: sample.startDate,
        bpm: sample.quantity.doubleValue(for: .count().unitDivided(by: .minute())))
    }
    let overlap = HKQuery.predicateForSamples(withStart: window.start, end: end)
    let workouts = HKSampleQueryDescriptor(
      predicates: [.workout(overlap)],
      sortDescriptors: [SortDescriptor(\HKWorkout.startDate, order: .reverse)])
    let sessions = try await workouts.result(for: health).compactMap { workout -> Training? in
      let active = WalkMath.active(
        start: workout.startDate, end: workout.endDate,
        pauses: WatchActivity.pauses(workout.workoutEvents ?? [], end: workout.endDate),
        duration: workout.duration, window: DateInterval(start: window.start, end: end))
      guard !active.isEmpty else { return nil }
      let type = workout.workoutActivityType
      let name: String =
        switch type {
        case .walking: "Walking"
        case .running: "Running"
        case .cycling: "Cycling"
        case .swimming: "Swimming"
        case .hiking: "Hiking"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "Strength training"
        case .yoga: "Yoga"
        case .highIntensityIntervalTraining: "HIIT"
        case .elliptical: "Elliptical"
        case .rowing: "Rowing"
        default: "Workout"
        }
      return Training(
        id: workout.uuid, name: name, start: max(workout.startDate, window.start),
        walking: type == .walking, active: active)
    }
    return WatchActivity(
      steps: count.map { Int($0.rounded()) }, meters: meters, beats: beats, workouts: sessions)
  }
}
