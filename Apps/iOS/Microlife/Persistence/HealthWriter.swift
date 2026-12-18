import Foundation
import HealthKit
import MicrolifeKit

@MainActor
final class HealthWriter {
  private let store = HKHealthStore()

  var available: Bool { HKHealthStore.isHealthDataAvailable() }

  func authorize(pulse: Bool) async throws {
    var types: Set<HKSampleType> = [
      Self.quantity(.bloodPressureSystolic), Self.quantity(.bloodPressureDiastolic),
    ]
    if pulse { types.insert(Self.quantity(.heartRate)) }
    try await store.requestAuthorization(
      toShare: types, read: Set(types.map { $0 as HKObjectType }))
  }

  /// HealthKit exposes sharing authorization independently for each quantity type.
  func allowed(_ role: HealthRole) -> Bool {
    guard available else { return false }
    let types: [HKQuantityType] =
      role == .pressure
      ? [Self.quantity(.bloodPressureSystolic), Self.quantity(.bloodPressureDiastolic)]
      : [Self.quantity(.heartRate)]
    return types.allSatisfy { store.authorizationStatus(for: $0) == .sharingAuthorized }
  }

  /// A device time has minute precision. A single BP component is enough to avoid
  /// writing another pair. Query errors must stop that write, not imply an empty minute.
  func overlaps(_ row: ArchiveReading, date: Date, role: HealthRole) async throws -> Bool {
    let checks: [(HKQuantityTypeIdentifier, String)] =
      role == .pressure
      ? [(.bloodPressureSystolic, "systolic"), (.bloodPressureDiastolic, "diastolic")]
      : [(.heartRate, "pulse")]
    if #available(iOS 27.0, *) {
      let types = Set<HKObjectType>(checks.map { Self.quantity($0.0) })
      let earliest = try await store.earliestAuthorizedSampleDate(for: types)
      guard !earliest.values.contains(where: { date < $0 }) else {
        throw HealthAccessError.limitedHistory
      }
    }
    let minute = HKQuery.predicateForSamples(
      withStart: date, end: date.addingTimeInterval(60),
      options: .strictStartDate)
    for (identifier, part) in checks {
      let identity = HKQuery.predicateForObjects(
        withMetadataKey: HKMetadataKeySyncIdentifier,
        allowedValues: [Self.syncID(row, part)])
      let predicate = NSCompoundPredicate(orPredicateWithSubpredicates: [minute, identity])
      let request = HKSampleQueryDescriptor(
        predicates: [.quantitySample(type: Self.quantity(identifier), predicate: predicate)],
        sortDescriptors: [], limit: 1)
      let matches = try await request.result(for: store)
      if !matches.isEmpty { return true }
    }
    return false
  }

  private static func syncID(_ row: ArchiveReading, _ part: String) -> String {
    "microlife.\(row.id.uuidString).\(part)"
  }

  func save(_ row: ArchiveReading, date: Date, role: HealthRole) async throws {
    let sample = Self.sample(row, date: date, role: role)
    try await store.save(sample)
  }

  private static func quantity(_ identifier: HKQuantityTypeIdentifier) -> HKQuantityType {
    HKQuantityType.quantityType(forIdentifier: identifier)!
  }

  /// Stable IDs let HealthKit recognize retries of the same archived occurrence.
  private static func metadata(_ row: ArchiveReading, _ part: String) -> [String: Any] {
    [
      HKMetadataKeySyncIdentifier: syncID(row, part),
      HKMetadataKeySyncVersion: 1,
    ]
  }

  static func sample(_ row: ArchiveReading, date: Date, role: HealthRole) -> HKSample {
    func value(_ type: HKQuantityTypeIdentifier, _ unit: HKUnit, _ number: Int, _ part: String)
      -> HKQuantitySample
    {
      HKQuantitySample(
        type: quantity(type), quantity: HKQuantity(unit: unit, doubleValue: Double(number)),
        start: date, end: date, metadata: metadata(row, part))
    }
    if role == .pulse {
      return value(.heartRate, HKUnit.count().unitDivided(by: .minute()), row.pulse, "pulse")
    }
    let systolic = value(.bloodPressureSystolic, .millimeterOfMercury(), row.systolic, "systolic")
    let diastolic = value(
      .bloodPressureDiastolic, .millimeterOfMercury(), row.diastolic, "diastolic")
    return HKCorrelation(
      type: HKCorrelationType.correlationType(forIdentifier: .bloodPressure)!,
      start: date, end: date, objects: [systolic, diastolic], metadata: metadata(row, "pressure"))
  }
}
