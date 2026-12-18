import Foundation
import HealthKit
import MicrolifeKit
import MicrolifeSync
import XCTest

final class HealthWriterTests: XCTestCase {
  @MainActor func testSampleMappingAndStableIdentifiers() throws {
    let row = try ArchiveReading(
      id: UUID(), profileID: UUID(), timestamp: "2612170815", systolic: 123,
      diastolic: 81, pulse: 67, mode: .standard, afibStatus: .notScreened,
      isExcluded: false, isTrashed: false)
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let pressure = try XCTUnwrap(
      HealthWriter.sample(row, date: date, role: .pressure) as? HKCorrelation)
    XCTAssertEqual(pressure.objects.count, 2)
    XCTAssertEqual(pressure.startDate, date)
    XCTAssertEqual(pressure.endDate, date)
    let quantities = pressure.objects.compactMap { $0 as? HKQuantitySample }
    let values = Dictionary(
      uniqueKeysWithValues: quantities.map {
        ($0.quantityType.identifier, $0.quantity.doubleValue(for: .millimeterOfMercury()))
      })
    XCTAssertEqual(values[HKQuantityTypeIdentifier.bloodPressureSystolic.rawValue], 123)
    XCTAssertEqual(values[HKQuantityTypeIdentifier.bloodPressureDiastolic.rawValue], 81)
    let pulse = try XCTUnwrap(
      HealthWriter.sample(row, date: date, role: .pulse) as? HKQuantitySample)
    XCTAssertEqual(pulse.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())), 67)
    let samples: [HKSample] = [pressure, pulse] + quantities
    let ids = samples.compactMap { $0.metadata?[HKMetadataKeySyncIdentifier] as? String }
    XCTAssertEqual(Set(ids).count, 4)
    XCTAssertTrue(samples.allSatisfy { ($0.metadata?[HKMetadataKeySyncVersion] as? Int) == 1 })
    let retry = HealthWriter.sample(row, date: date, role: .pressure)
    XCTAssertEqual(retry.metadata?[HKMetadataKeySyncIdentifier] as? String, ids.first)
  }
}

@MainActor
private final class RecordingWriter: HealthWriting {
  var available = true
  var pressure = true
  var pulse = false
  var failNext = false
  var existing = Set<String>()
  var limited = false
  var queryFailure = false
  func overlaps(_ row: ArchiveReading, date: Date, role: HealthRole) async throws -> Bool {
    if limited { throw HealthAccessError.limitedHistory }
    if queryFailure { throw CocoaError(.fileReadUnknown) }
    return existing.contains(HealthJournal.key(row, role))
  }
  var writes = [HealthRole]()
  func authorize(pulse: Bool) async throws {}
  func allowed(_ role: HealthRole) -> Bool { role == .pressure ? pressure : pulse }
  func save(_ row: ArchiveReading, date: Date, role: HealthRole) async throws {
    if failNext {
      failNext = false
      throw CocoaError(.fileWriteUnknown)
    }
    writes.append(role)
  }
}

extension HealthWriterTests {
  @MainActor func testReviewedExportAndPartialRetry() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try PhoneStore(directory: directory)
    let profile = UUID()
    let source = UUID()
    let monitor = UUID()
    let rows = try (0..<22).map { n in
      try ArchiveReading(
        id: UUID(), profileID: profile, timestamp: String(format: "24022912%02d", n), systolic: 120,
        diastolic: 80, pulse: 70, mode: .standard, afibStatus: .notScreened,
        isExcluded: n == 21, isTrashed: false)
    }
    let peer = Data(repeating: 1, count: 32)
    let first = try TransferBatch(
      sourceID: source, profileID: profile, revision: 1,
      upserts: rows.map { TransferRecord(monitorID: monitor, reading: $0) }, removals: [])
    let writer = RecordingWriter()
    let export = HealthExport(writer: writer)
    XCTAssertThrowsError(try store.healthState())
    _ = try store.acceptDelivery(first.encoded(), peer: peer)
    await export.automatic(store)
    XCTAssertTrue(writer.writes.isEmpty)
    var state = try store.healthState()
    state.pulse = true
    writer.failNext = true
    await export.run(store, settings: state, reviewed: rows)
    XCTAssertEqual(writer.writes.count, 20)
    XCTAssertEqual(try store.healthState().saved.count, 20)
    writer.pulse = true
    let reopened = try PhoneStore(directory: directory)
    await export.run(reopened, settings: state, reviewed: rows)
    XCTAssertEqual(writer.writes.filter { $0 == .pressure }.count, 21)
    XCTAssertEqual(writer.writes.filter { $0 == .pulse }.count, 21)
    await export.run(reopened, settings: state, reviewed: rows)
    XCTAssertEqual(writer.writes.count, 42)
    let removal = try TransferBatch(
      sourceID: source, profileID: profile, revision: 2,
      upserts: [], removals: [rows[0].id])
    _ = try reopened.acceptDelivery(removal.encoded(), peer: peer)
    XCTAssertEqual(try reopened.healthState().changedCount(reopened.load()), 2)
    try reopened.resetSyncedCopy()
    XCTAssertThrowsError(try reopened.healthState())
  }

  @MainActor func testExistingHealthEntriesAndMinuteCollisions() async throws {
    let profile = UUID()
    let rows = try ["2402291234", "2402291234", "2402291235"].map { stamp in
      try ArchiveReading(
        id: UUID(), profileID: profile, timestamp: stamp, systolic: 120,
        diastolic: 80, pulse: 70, mode: .standard, afibStatus: .notScreened,
        isExcluded: false, isTrashed: false)
    }
    let store = try PhoneStore(inMemory: true)
    let first = try TransferBatch(
      sourceID: UUID(), profileID: profile, revision: 1,
      upserts: rows.map { TransferRecord(monitorID: UUID(), reading: $0) }, removals: [])
    _ = try store.acceptDelivery(first.encoded(), peer: Data(repeating: 1, count: 32))
    let writer = RecordingWriter()
    writer.pulse = true
    let export = HealthExport(writer: writer)
    var state = try store.healthState()
    state.pulse = true
    writer.queryFailure = true
    await export.run(store, settings: state, reviewed: rows)
    XCTAssertTrue(writer.writes.isEmpty)
    XCTAssertTrue(try store.healthState().skipped.isEmpty)
    writer.queryFailure = false
    writer.limited = true
    await export.run(store, settings: state, reviewed: rows)
    XCTAssertTrue(writer.writes.isEmpty)
    XCTAssertTrue(export.message?.contains("read window") == true)
    writer.limited = false
    writer.existing.insert(HealthJournal.key(rows[2], .pressure))
    await export.run(store, settings: state, reviewed: rows)
    XCTAssertEqual(writer.writes, [.pressure, .pulse, .pulse])
    XCTAssertEqual(try store.healthState().skipped.count, 3)
    writer.existing.removeAll()
    await export.run(store, settings: state, reviewed: rows)
    XCTAssertEqual(writer.writes.count, 3)
  }

  func testAutomaticScopeAndTimeCutoff() throws {
    let owner = UUID()
    var state = HealthJournal(profile: owner)
    state.zone = "Europe/Belgrade"
    let zone = try XCTUnwrap(TimeZone(identifier: state.zone))
    let now = try XCTUnwrap(HealthTime.resolve("2612181100", zone: zone))
    func reading(_ stamp: String, _ profile: UUID) throws -> ArchiveReading {
      try ArchiveReading(
        id: UUID(), profileID: profile, timestamp: stamp, systolic: 120,
        diastolic: 80, pulse: 70, mode: .standard, afibStatus: .notScreened,
        isExcluded: false, isTrashed: false)
    }
    let rows = try [
      reading("2612170800", owner), reading("2612180800", owner),
      reading("2612180800", UUID()), reading("2612190800", owner), reading("2610250230", owner),
    ]
    XCTAssertTrue(HealthPlan(rows: rows, state: state, automatic: true, now: now).entries.isEmpty)
    state.automaticSince = HealthTime.resolve("2612171200", zone: zone)
    let plan = HealthPlan(rows: rows, state: state, automatic: true, now: now)
    XCTAssertEqual(plan.entries.map(\.id), [rows[1].id])
    XCTAssertEqual(plan.entries.first?.roles, [.pressure])
    XCTAssertEqual(plan.invalid, 2)
    state.existingAtActivation.insert(rows[1].id)
    XCTAssertTrue(HealthPlan(rows: rows, state: state, automatic: true, now: now).entries.isEmpty)
    XCTAssertEqual(
      HealthPlan(rows: rows, state: state, automatic: false, now: now).entries.count, 2)
  }
}
