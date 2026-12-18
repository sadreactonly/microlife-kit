import Foundation
import MicrolifeKit
import MicrolifeSync
import SwiftData
import XCTest

final class PhoneStoreTests: XCTestCase {
  func testOverviewWindowsAndGaps() throws {
    let today = Calendar(identifier: .gregorian).date(
      from: DateComponents(year: 2026, month: 12, day: 17))!
    let rows = try [
      reading(owner: nil, timestamp: "2612102359"),
      reading(owner: nil, timestamp: "2612110000", systolic: 150),
      reading(owner: nil), reading(owner: nil),
      reading(owner: nil, excluded: true), reading(owner: nil, trashed: true),
      reading(owner: nil, timestamp: "2612180000"),
    ]
    let week = OverviewSeries(rows, range: .week, today: today)
    XCTAssertEqual(week.points.map(\.minute), [720, 9360])
    XCTAssertEqual(week.average?.systolic, 130)
    XCTAssertEqual(
      OverviewSeries(rows, range: .day, today: today).points.map(\.minute), [600, 600])
    XCTAssertEqual(week.groups.map(\.count), [1, 2])
    XCTAssertEqual(OverviewSeries(rows, range: .month, today: today).points.count, 3)
    XCTAssertEqual(
      OverviewSeries(rows, range: .halfYear, today: today).groups.map(\.count), [2, 2])
    XCTAssertEqual(OverviewSeries(rows, range: .year, today: today).points.count, 1)
    XCTAssertNil(OverviewSeries([], range: .week, today: today).average)
  }

  func testTrendPreservesMinutesAndSelectsNearestReading() throws {
    let today = Calendar(identifier: .gregorian).date(
      from: DateComponents(year: 2026, month: 12, day: 17))!
    let rows = try ["2612171305", "2612171119", "2612171102"].map {
      try reading(owner: nil, timestamp: $0)
    }
    for range in OverviewRange.allCases {
      let series = OverviewSeries(rows, range: range, today: today, individual: true)
      let start = series.duration - 1440
      XCTAssertEqual(series.points.map(\.minute), [start + 662, start + 679, start + 785])
      XCTAssertEqual(series.nearest(to: start + 675), 1)
      XCTAssertEqual(series.nearest(to: start + 750), 2)
      XCTAssertEqual(series.rows.map(\.id), rows.reversed().map(\.id))
      XCTAssertEqual(Set(series.fullLabels).count, 3)
    }
  }

  func testPeriodNavigationAndComparison() throws {
    let today = Calendar(identifier: .gregorian).date(
      from: DateComponents(year: 2024, month: 3, day: 1))!
    let rows = try [
      reading(owner: nil, timestamp: "2402292359", systolic: 111),
      reading(owner: nil, timestamp: "2403010000"),
      reading(owner: nil, timestamp: "2402232359", systolic: 140),
      reading(owner: nil, timestamp: "2402232358", excluded: true),
    ]
    let week = OverviewSeries(rows, range: .week, today: today)
    XCTAssertEqual(week.previous?.systolic, 140)
    XCTAssertEqual(week.rows.first?.systolic, 111)
    XCTAssertEqual(week.fullLabels.count, 2)
    XCTAssertTrue(week.hasEarlier)
    let earlier = OverviewSeries(rows, range: .week, today: today, offset: 1)
    XCTAssertEqual(earlier.rows.count, 1)
    XCTAssertFalse(earlier.hasEarlier)
    XCTAssertEqual(earlier.average?.systolic, week.previous?.systolic)
    let yesterday = OverviewSeries(rows, range: .day, today: today, offset: 1)
    XCTAssertEqual(yesterday.points.first?.minute, 1439)
    XCTAssertEqual(yesterday.rows.count, 1)
  }

  private func reading(
    id: UUID = UUID(), owner: UUID?, timestamp: String = "2612171000",
    systolic: Int = 120, excluded: Bool = false, trashed: Bool = false
  ) throws -> ArchiveReading {
    try ArchiveReading(
      id: id, profileID: owner, timestamp: timestamp, systolic: systolic,
      diastolic: 80, pulse: 65, mode: .mam, afibStatus: .detected,
      isExcluded: excluded, isTrashed: trashed)
  }

  @MainActor
  func testUpsertOrderingAndTrashRestoration() throws {
    let store = try PhoneStore(inMemory: true)
    let owner = UUID()
    let id = UUID()
    let earlier = try reading(owner: owner, timestamp: "2612161000", excluded: true)
    let latest = try reading(id: id, owner: owner)
    try store.save([earlier, latest, latest])
    try store.save([latest])
    XCTAssertEqual(try store.load(), [latest, earlier])

    let trashed = try reading(id: id, owner: owner, systolic: 125, trashed: true)
    try store.save([trashed])
    XCTAssertEqual(try store.load(), [earlier])
    let restored = try reading(id: id, owner: owner, systolic: 125, excluded: true)
    try store.save([restored])
    XCTAssertEqual(try store.load(), [restored, earlier])
  }

  @MainActor
  func testRejectsInvalidOwnershipAndConflictsWithoutPartialWrites() throws {
    let store = try PhoneStore(inMemory: true)
    let owner = UUID()
    let other = UUID()
    let original = try reading(owner: owner, trashed: true)
    try store.save([original])
    let valid = try reading(owner: owner)
    let foreign = try reading(owner: other)
    let unowned = try reading(owner: nil)
    XCTAssertThrowsError(try store.save([valid, foreign])) {
      XCTAssertEqual($0 as? PhoneStoreError, .missingOrMixedProfile)
    }
    XCTAssertThrowsError(try store.save([unowned]))
    XCTAssertThrowsError(try store.save([foreign])) {
      XCTAssertEqual($0 as? PhoneStoreError, .differentProfile)
    }
    let conflict = try reading(id: valid.id, owner: owner, systolic: 130)
    XCTAssertThrowsError(try store.save([valid, conflict])) {
      XCTAssertEqual($0 as? PhoneStoreError, .conflictingReading)
    }
    XCTAssertEqual(try store.load(), [])
    let restored = try reading(id: original.id, owner: owner)
    try store.save([restored])
    XCTAssertEqual(try store.load(), [restored])
  }

  @MainActor
  func testDiskStoreReopensAndExcludesDirectoryFromBackup() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("MicrolifePhoneStoreTests-" + UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let item = try reading(owner: UUID(), excluded: true)
    do {
      let store = try PhoneStore(directory: directory)
      try store.save([item])
    }
    let reopened = try PhoneStore(directory: directory)
    XCTAssertEqual(try reopened.load(), [item])
    let values = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
    XCTAssertEqual(values.isExcludedFromBackup, true)
  }

  @MainActor
  func testRepeatedValuesRemainDistinctAndDemoIsIsolated() throws {
    let archive = try PhoneStore(inMemory: true)
    let owner = UUID()
    let batch = try (0..<21).map { _ in try reading(owner: owner) }
    try archive.save(batch)
    try archive.save(batch.reversed())
    let demo = try PhoneStore(inMemory: true)
    try demo.save(SampleReadings.make())
    let preview = try demo.load()
    XCTAssertEqual(preview.count, 5)
    XCTAssertEqual(preview.filter(\.includedInStatistics).count, 4)
    XCTAssertEqual(try archive.load(), batch.sorted { $0.id.uuidString < $1.id.uuidString })
  }

  @MainActor
  func testVersionedTransferReopensAndReplaysWithoutDuplicates() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("MicrolifeTransferTests-" + UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = UUID()
    let owner = UUID()
    let monitor = UUID()
    let readings = try (0..<21).map { _ in try reading(owner: owner) }
    let initial = try TransferBatch(
      sourceID: source, profileID: owner, revision: 1,
      upserts: readings.map { TransferRecord(monitorID: monitor, reading: $0) }, removals: [])
    let bytes = try initial.encoded()
    do {
      let store = try PhoneStore(directory: directory)
      XCTAssertTrue(try store.apply(bytes, sourceID: source, profileID: owner))
      XCTAssertFalse(try store.apply(bytes, sourceID: source, profileID: owner))
      XCTAssertThrowsError(try store.save(readings)) {
        XCTAssertEqual($0 as? PhoneStoreError, .syncBound)
      }
    }
    let reopened = try PhoneStore(directory: directory)
    XCTAssertFalse(try reopened.apply(bytes, sourceID: source, profileID: owner))
    XCTAssertEqual(Set(try reopened.load().map(\.id)), Set(readings.map(\.id)))
    let updated = try reading(id: readings[0].id, owner: owner, systolic: 125, excluded: true)
    let delta = try TransferBatch(
      sourceID: source, profileID: owner, revision: 2,
      upserts: [TransferRecord(monitorID: monitor, reading: updated)], removals: [readings[1].id])
    let deltaBytes = try delta.encoded()
    XCTAssertThrowsError(
      try reopened.apply(Data(deltaBytes.dropLast()), sourceID: source, profileID: owner))
    XCTAssertEqual(try reopened.load().count, 21)
    XCTAssertFalse(try reopened.apply(bytes, sourceID: source, profileID: owner))
    XCTAssertTrue(try reopened.apply(deltaBytes, sourceID: source, profileID: owner))
    XCTAssertFalse(try reopened.apply(deltaBytes, sourceID: source, profileID: owner))
    let saved = try reopened.load()
    XCTAssertEqual(saved.count, 20)
    XCTAssertTrue(saved.contains(updated))
    XCTAssertFalse(saved.contains { $0.id == readings[1].id })
    XCTAssertThrowsError(try reopened.apply(bytes, sourceID: source, profileID: owner)) {
      XCTAssertEqual($0 as? PhoneStoreError, .invalidRevision)
    }
  }

  @MainActor
  func testTransferRejectsUnauthorizedGapsAndConflictingRetriesAtomically() throws {
    let store = try PhoneStore(inMemory: true)
    let source = UUID()
    let owner = UUID()
    let monitor = UUID()
    let item = try reading(owner: owner)
    func bytes(_ revision: Int, _ records: [ArchiveReading]) throws -> Data {
      try TransferBatch(
        sourceID: source, profileID: owner, revision: revision,
        upserts: records.map { TransferRecord(monitorID: monitor, reading: $0) }, removals: []
      ).encoded()
    }
    let initial = try bytes(1, [item])
    XCTAssertThrowsError(try store.apply(initial, sourceID: UUID(), profileID: owner))
    XCTAssertThrowsError(try store.apply(initial, sourceID: source, profileID: UUID()))
    XCTAssertThrowsError(try store.apply(bytes(2, [item]), sourceID: source, profileID: owner))
    XCTAssertTrue(try store.load().isEmpty)
    XCTAssertTrue(try store.apply(initial, sourceID: source, profileID: owner))
    XCTAssertThrowsError(try store.apply(initial + Data([32]), sourceID: source, profileID: owner))
    let conflicting = try bytes(1, [reading(id: item.id, owner: owner, systolic: 130)])
    XCTAssertThrowsError(try store.apply(conflicting, sourceID: source, profileID: owner)) {
      XCTAssertEqual($0 as? PhoneStoreError, .conflictingRetry)
    }
    XCTAssertThrowsError(try store.apply(bytes(3, []), sourceID: source, profileID: owner))
    XCTAssertThrowsError(try store.apply(Data("invalid".utf8), sourceID: source, profileID: owner))
    XCTAssertEqual(try store.load(), [item])
    XCTAssertTrue(try store.apply(bytes(2, []), sourceID: source, profileID: owner))
  }

  @MainActor
  func testEmptyArchiveRetainsBindingAfterLastRemoval() throws {
    let store = try PhoneStore(inMemory: true)
    let source = UUID()
    let owner = UUID()
    let row = TransferRecord(monitorID: UUID(), reading: try reading(owner: owner))
    let first = try TransferBatch(
      sourceID: source, profileID: owner, revision: 1,
      upserts: [row], removals: [])
    try store.apply(first.encoded(), sourceID: source, profileID: owner)
    let removed = try TransferBatch(
      sourceID: source, profileID: owner, revision: 2,
      upserts: [], removals: [row.reading.id])
    try store.apply(removed.encoded(), sourceID: source, profileID: owner)
    XCTAssertTrue(try store.load().isEmpty)
    for (mac, profile) in [(UUID(), owner), (source, UUID())] {
      let foreign = try TransferBatch(
        sourceID: mac, profileID: profile, revision: 3,
        upserts: [], removals: [])
      XCTAssertThrowsError(try store.apply(foreign.encoded(), sourceID: mac, profileID: profile))
    }
    XCTAssertThrowsError(try store.apply(first.encoded(), sourceID: source, profileID: owner))
    XCTAssertTrue(try store.load().isEmpty)
  }

  @MainActor
  func testAuthenticatedDeliveryPersistsReceiptAndRejectsOtherMac() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let peer = Data(repeating: 1, count: 32)
    let stranger = Data(repeating: 2, count: 32)
    let owner = UUID()
    let source = UUID()
    let monitor = UUID()
    let readings = try (0..<21).map { _ in try reading(owner: owner) }
    let first = try TransferBatch(
      sourceID: source, profileID: owner, revision: 1,
      upserts: readings.map { TransferRecord(monitorID: monitor, reading: $0) }, removals: [])
    let bytes = try first.encoded()
    var receipt: SyncReceipt?
    do {
      let store = try PhoneStore(directory: directory)
      XCTAssertNil(try store.syncReceipt(peer: peer))
      XCTAssertThrowsError(try store.syncReceipt(peer: Data()))
      receipt = try store.acceptDelivery(bytes, peer: peer)
      XCTAssertNotNil(try store.lastSync())
      XCTAssertEqual(try store.acceptDelivery(bytes, peer: peer), receipt)
      XCTAssertThrowsError(try store.syncReceipt(peer: stranger)) {
        XCTAssertEqual($0 as? PhoneStoreError, .differentPeer)
      }
      XCTAssertThrowsError(try store.acceptDelivery(bytes, peer: stranger)) {
        XCTAssertEqual($0 as? PhoneStoreError, .differentPeer)
      }
    }
    let reopened = try PhoneStore(directory: directory)
    XCTAssertEqual(try reopened.syncReceipt(peer: peer), receipt)
    XCTAssertNotNil(try reopened.lastSync())
    XCTAssertEqual(Set(try reopened.load().map(\.id)), Set(readings.map(\.id)))
    let removal = try TransferBatch(
      sourceID: source, profileID: owner, revision: 2,
      upserts: [], removals: readings.map(\.id))
    let second = try reopened.acceptDelivery(removal.encoded(), peer: peer)
    XCTAssertEqual(second.revision, 2)
    XCTAssertTrue(try reopened.load().isEmpty)
    XCTAssertThrowsError(try reopened.syncReceipt(peer: stranger))
    XCTAssertThrowsError(try reopened.acceptDelivery(bytes, peer: peer))
    XCTAssertEqual(try reopened.syncReceipt(peer: peer), second)
  }

  @MainActor
  func testResetRemovesOnlyBoundLocalCopy() throws {
    let store = try PhoneStore(inMemory: true)
    let owner = UUID()
    let source = UUID()
    let peer = Data(repeating: 1, count: 32)
    let item = try reading(owner: owner)
    XCTAssertFalse(try store.hasSyncedCopy())
    XCTAssertThrowsError(try store.resetSyncedCopy()) {
      XCTAssertEqual($0 as? PhoneStoreError, .noSyncedCopy)
    }
    let batch = try TransferBatch(
      sourceID: source, profileID: owner, revision: 1,
      upserts: [TransferRecord(monitorID: UUID(), reading: item)], removals: [])
    _ = try store.acceptDelivery(batch.encoded(), peer: peer)
    XCTAssertTrue(try store.hasSyncedCopy())
    try store.resetSyncedCopy()
    XCTAssertFalse(try store.hasSyncedCopy())
    XCTAssertNil(try store.lastSync())
    XCTAssertNil(try store.syncReceipt(peer: peer))
    XCTAssertTrue(try store.load().isEmpty)
    _ = try store.acceptDelivery(batch.encoded(), peer: Data(repeating: 2, count: 32))
    XCTAssertEqual(try store.load(), [item])
  }

  @MainActor
  func testResetPreservesUnboundLegacyArchive() throws {
    let store = try PhoneStore(inMemory: true)
    let item = try reading(owner: UUID())
    try store.save([item])
    XCTAssertFalse(try store.hasSyncedCopy())
    XCTAssertThrowsError(try store.resetSyncedCopy())
    XCTAssertEqual(try store.load(), [item])
  }

  @MainActor
  func testCannotBindAnExistingUnversionedArchive() throws {
    let store = try PhoneStore(inMemory: true)
    let owner = UUID()
    let item = try reading(owner: owner)
    try store.save([item])
    let source = UUID()
    let batch = try TransferBatch(
      sourceID: source, profileID: owner, revision: 1, upserts: [], removals: [])
    XCTAssertThrowsError(try store.apply(batch.encoded(), sourceID: source, profileID: owner)) {
      XCTAssertEqual($0 as? PhoneStoreError, .existingUnboundArchive)
    }
    XCTAssertEqual(try store.load(), [item])
  }

  @MainActor
  func testPhaseOneStoreMigratesWithoutLosingRows() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let owner = UUID()
    let item = try reading(owner: owner, excluded: true)
    do {
      let schema = Schema([PhaseOne.PhoneStoredReading.self])
      let config = ModelConfiguration(
        "Phone", schema: schema,
        url: directory.appendingPathComponent("Phone.store"), cloudKitDatabase: .none)
      let container = try ModelContainer(for: schema, configurations: [config])
      let context = ModelContext(container)
      context.insert(PhaseOne.PhoneStoredReading(item, profileID: owner))
      try context.save()
    }
    let migrated = try PhoneStore(directory: directory)
    XCTAssertEqual(try migrated.load(), [item])
  }
}

// Frozen schema from the first iPhone build.
private enum PhaseOne {
  @Model
  final class PhoneStoredReading {
    @Attribute(.unique) var id: UUID
    var profileID: UUID
    var timestamp: String
    var systolic: Int
    var diastolic: Int
    var pulse: Int
    var mode: String
    var afibStatus: String
    var isExcluded: Bool
    var isTrashed: Bool

    init(_ reading: ArchiveReading, profileID: UUID) {
      id = reading.id
      self.profileID = profileID
      timestamp = reading.timestamp
      systolic = reading.systolic
      diastolic = reading.diastolic
      pulse = reading.pulse
      mode = reading.mode.rawValue
      afibStatus = reading.afibStatus.rawValue
      isExcluded = reading.isExcluded
      isTrashed = reading.isTrashed
    }

  }
}
