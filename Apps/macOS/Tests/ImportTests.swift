import Foundation
import MicrolifeKit
import MicrolifeSync
import SwiftData
import XCTest

final class ImportTests: XCTestCase {
  private func record(_ time: String) -> [UInt8] {
    let packed = UInt32(120) | (UInt32(80) << 10) | (UInt32(72) << 20)
    return Array((time + "000000" + String(format: "%08X", packed) + "00000000").utf8)
  }

  private func readings(_ records: [[UInt8]]) throws -> [MicrolifeKit.Measurement] {
    let header = String(format: "%04X", records.count) + String(repeating: "0", count: 28)
    let body = Array(header.utf8) + records.flatMap { $0 }
    let checksum = body.reduce(UInt8(0), &+)
    let frame = [UInt8(6)] + body + Array(String(format: "%02X", checksum).utf8)
    return try HistoryDecoder.decode(frame, capability: .afib)
  }

  @MainActor
  private func withStore(_ body: (ProfileStore, URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("Test.store")
    try body(ProfileStore(url: url), url)
  }

  @MainActor
  func testCancelledImportRollsBackStagedChanges() async throws {
    let task = Task { @MainActor in
      try self.withStore { store, url in
        let device = UUID()
        let batch = try self.readings([self.record("2612160930"), self.record("2612160931")])
        let preview = try store.preview(batch, deviceID: device)
        withUnsafeCurrentTask { $0?.cancel() }
        XCTAssertThrowsError(try store.commit(preview, profileID: nil)) {
          XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertFalse(store.context.hasChanges)
        XCTAssertTrue(try store.sessions(deviceID: device).isEmpty)
        XCTAssertTrue(try store.readings(deviceID: device).isEmpty)
        let reopened = try ProfileStore(url: url)
        XCTAssertEqual(try reopened.preview(batch, deviceID: device).plan, .merge(overlap: 0))
      }
    }
    try await task.value
  }

  @MainActor
  func testRepeatPreservesOwnershipAndDistinctOccurrencesAcrossRelaunch() async throws {
    try withStore { store, url in
      try store.create(name: "Alpha", color: "blue")
      let alpha = try XCTUnwrap(store.selected).id
      try store.create(name: "Beta", color: "teal")
      let beta = try XCTUnwrap(store.selected).id
      let device = UUID()
      let a = record("2612160930")
      let b = record("2612160931")
      let original = try readings([a, a, b])
      let preview = try store.preview(original, deviceID: device)
      XCTAssertEqual(preview.plan, .merge(overlap: 0))
      XCTAssertEqual(try store.commit(preview, profileID: alpha).importedCount, 3)
      let before = try store.readings(deviceID: device)
      XCTAssertEqual(before.count, 3)
      XCTAssertEqual(Set(before.map(\.id)).count, 3)

      let reopened = try ProfileStore(url: url)
      let repeatPreview = try reopened.preview(original, deviceID: device)
      XCTAssertEqual(repeatPreview.plan, .merge(overlap: 3))
      XCTAssertEqual(try reopened.commit(repeatPreview, profileID: beta).importedCount, 0)
      let after = try reopened.readings(deviceID: device)
      XCTAssertEqual(Set(after.map(\.id)), Set(before.map(\.id)))
      XCTAssertTrue(after.allSatisfy { $0.profileID == alpha })
      XCTAssertEqual(after.filter { $0.rawRecord == Data(a) }.count, 2)
      XCTAssertEqual(try reopened.sessions(deviceID: device).count, 2)
    }
  }

  @MainActor
  func testRepeated21RecordImportThenOneNewOccurrence() async throws {
    try withStore { store, url in
      let device = UUID()
      try store.create(name: "Alpha", color: "blue")
      let alpha = try XCTUnwrap(store.selected?.id)
      try store.create(name: "Beta", color: "teal")
      let beta = try XCTUnwrap(store.selected?.id)
      var records = (0..<21).map { record(String(format: "24020110%02d", $0)) }
      records[3][10] = 0x32
      let initial = try readings(records)
      let first = try store.commit(store.preview(initial, deviceID: device), profileID: alpha)
      let again = try store.commit(store.preview(initial, deviceID: device), profileID: beta)
      XCTAssertEqual(again.snapshotIDs, first.snapshotIDs)
      records.append(records[20])
      let appended = try store.preview(readings(records), deviceID: device)
      let third = try store.commit(appended, profileID: beta)
      XCTAssertEqual(Array(third.snapshotIDs.prefix(21)), first.snapshotIDs)
      let reopened = try ProfileStore(url: url)
      XCTAssertEqual(try reopened.sessions(deviceID: device).map(\.importedCount), [21, 0, 1])
      let archive = try reopened.readings(deviceID: device)
      XCTAssertEqual(archive.filter { $0.profileID == alpha }.count, 21)
      XCTAssertEqual(archive.filter { $0.profileID == beta }.count, 1)
      let mam = try XCTUnwrap(archive.first { $0.mode == "mam" })
      XCTAssertEqual(mam.afibStatus, "noAlert")
      XCTAssertEqual(mam.rawRecord, Data(records[3]))
    }
  }

  @MainActor
  func testSeparateDevicesAndUnassignedReadings() async throws {
    try withStore { store, _ in
      let first = UUID()
      let second = UUID()
      let data = try readings([record("2612160930")])
      XCTAssertEqual(
        try store.commit(store.preview(data, deviceID: first), profileID: nil).importedCount, 1)
      XCTAssertEqual(
        try store.commit(store.preview(data, deviceID: second), profileID: nil).importedCount, 1)
      let a = try XCTUnwrap(store.readings(deviceID: first).first)
      let b = try XCTUnwrap(store.readings(deviceID: second).first)
      XCTAssertNotEqual(a.id, b.id)
      XCTAssertNil(a.profileID)
      XCTAssertNil(b.profileID)
    }
  }

  @MainActor
  func testStalePreviewAndMissingProfileCannotWrite() async throws {
    try withStore { store, _ in
      let device = UUID()
      let data = try readings([record("2612160930")])
      let stale = try store.preview(data, deviceID: device)
      XCTAssertThrowsError(try store.commit(stale, profileID: UUID()))
      XCTAssertTrue(try store.readings(deviceID: device).isEmpty)
      XCTAssertTrue(try store.sessions(deviceID: device).isEmpty)
      let current = try store.preview(data, deviceID: device)
      _ = try store.commit(current, profileID: nil)
      XCTAssertThrowsError(try store.commit(stale, profileID: nil))
      XCTAssertEqual(try store.readings(deviceID: device).count, 1)
      XCTAssertEqual(try store.sessions(deviceID: device).count, 1)
    }
  }

  @MainActor
  func testReviewAndProfileDeletionProtectExistingReadings() async throws {
    try withStore { store, url in
      try store.create(name: "Alpha", color: "blue")
      let profile = try XCTUnwrap(store.selected)
      let device = UUID()
      let original = try readings([record("2612160930"), record("2612160931")])
      _ = try store.commit(store.preview(original, deviceID: device), profileID: profile.id)
      XCTAssertThrowsError(try store.delete(profile))
      let shrunk = try readings([record("2612160930")])
      let preview = try store.preview(shrunk, deviceID: device)
      if case .review = preview.plan {} else { XCTFail("Shrunk history requires review") }
      XCTAssertThrowsError(try store.commit(preview, profileID: profile.id))
      let reopened = try ProfileStore(url: url)
      XCTAssertEqual(reopened.profiles.count, 1)
      XCTAssertEqual(try reopened.readings(deviceID: device).count, 2)
      XCTAssertEqual(try reopened.sessions(deviceID: device).count, 1)
    }
  }
  @MainActor
  func testFullRolloverPreservesArchiveAndOverlappingIDs() async throws {
    try withStore { store, url in
      let device = UUID()
      let all = try (0..<203).map { index in
        try XCTUnwrap(
          readings([record(String(format: "261216%02d%02d", index / 60, index % 60))]).first)
      }
      let first = try store.commit(
        store.preview(Array(all.prefix(200)), deviceID: device), profileID: nil)
      let reopened = try ProfileStore(url: url)
      let incoming = Array(all.suffix(200))
      let next = try reopened.commit(reopened.preview(incoming, deviceID: device), profileID: nil)
      XCTAssertEqual(next.importedCount, 3)
      XCTAssertEqual(next.snapshotIDs.prefix(197), first.snapshotIDs.suffix(197))
      XCTAssertEqual(try reopened.readings(deviceID: device).count, 203)
      let replay = try reopened.commit(reopened.preview(incoming, deviceID: device), profileID: nil)
      XCTAssertEqual(replay.snapshotIDs, next.snapshotIDs)
      XCTAssertEqual(replay.importedCount, 0)
    }
  }

  @MainActor
  func testConfirmedClearDoesNotEraseArchive() async throws {
    try withStore { store, _ in
      let device = UUID()
      let original = try readings([record("2612160930")])
      let first = try store.commit(store.preview(original, deviceID: device), profileID: nil)
      let empty = try store.preview([], deviceID: device)
      XCTAssertEqual(empty.plan, .review(.historyShrank))
      XCTAssertThrowsError(try store.commit(empty, profileID: nil))
      let reset = try store.commit(empty, profileID: nil, reviewedOverlap: 0)
      XCTAssertTrue(reset.reviewed)
      XCTAssertEqual(reset.snapshotIDs, [])
      let fresh = try store.commit(store.preview(original, deviceID: device), profileID: nil)
      XCTAssertNotEqual(first.snapshotIDs, fresh.snapshotIDs)
      XCTAssertEqual(try store.readings(deviceID: device).count, 2)
    }
  }

  @MainActor
  func testReviewReusesOnlyVerifiedOccurrencesAndKeepsOwners() async throws {
    try withStore { store, _ in
      let device = UUID()
      try store.create(name: "Alpha", color: "blue")
      let owner = try XCTUnwrap(store.selected?.id)
      let a = record("2612160930")
      let b = record("2612160929")
      let first = try store.commit(store.preview(readings([a]), deviceID: device), profileID: owner)
      let incoming = try readings([a, b])
      let preview = try store.preview(incoming, deviceID: device)
      XCTAssertEqual(preview.plan, .review(.clockMovedBackward))
      XCTAssertThrowsError(try store.commit(preview, profileID: nil, reviewedOverlap: 2))
      let reviewed = try store.commit(preview, profileID: nil, reviewedOverlap: 1)
      XCTAssertEqual(reviewed.importedCount, 1)
      XCTAssertEqual(reviewed.snapshotIDs.first, first.snapshotIDs.first)
      let rows = try store.readings(deviceID: device)
      XCTAssertEqual(rows.first { $0.position == 0 }?.profileID, owner)
      XCTAssertNil(rows.first { $0.position == 1 }?.profileID)
      XCTAssertEqual(try store.preview(incoming, deviceID: device).plan, .merge(overlap: 2))
      let different = try store.preview(readings([b, a]), deviceID: device)
      XCTAssertThrowsError(try store.commit(different, profileID: nil, reviewedOverlap: 2))
      XCTAssertEqual(try store.sessions(deviceID: device).count, 2)
    }
  }

  @MainActor
  func testUpgradeFromProfileOnlySchema() async throws {
    try withStore { _, url in
      let legacyURL = url.deletingLastPathComponent().appendingPathComponent("Legacy.store")
      let profileID: UUID
      do {
        let schema = Schema([Profile.self, ProfileSelection.self])
        let config = ModelConfiguration(
          "Profiles", schema: schema, url: legacyURL, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = ModelContext(container)
        let profile = Profile(name: "Beta", color: "blue")
        profileID = profile.id
        context.insert(profile)
        context.insert(Profile(name: "Alpha", color: "rose"))
        context.insert(ProfileSelection(profileID: profile.id))
        try context.save()
      }
      let migrated = try ProfileStore(url: legacyURL)
      XCTAssertEqual(migrated.selected?.id, profileID)
      XCTAssertEqual(migrated.profiles.count, 2)
      let preview = try migrated.preview(readings([record("2612160930")]), deviceID: UUID())
      XCTAssertEqual(try migrated.commit(preview, profileID: profileID).importedCount, 1)
    }
  }
}
