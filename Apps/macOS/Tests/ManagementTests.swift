import Foundation
import MicrolifeKit
import MicrolifeSync
import XCTest

final class ManagementTests: XCTestCase {
  @MainActor
  private func withStore(_ body: (ProfileStore, URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("Test.store")
    try body(ProfileStore(url: url), url)
  }

  private func readings() throws -> [MicrolifeKit.Measurement] {
    let packed = UInt32(120) | (UInt32(80) << 10) | (UInt32(72) << 20)
    let records = (0..<21).flatMap { index in
      Array(
        (String(format: "26121610%02d", index) + "000000"
          + String(format: "%08X", packed) + "00000000").utf8)
    }
    let body = Array(("0015" + String(repeating: "0", count: 28)).utf8) + records
    let checksum = body.reduce(UInt8(0), &+)
    let frame = [UInt8(6)] + body + Array(String(format: "%02X", checksum).utf8)
    return try HistoryDecoder.decode(frame, capability: .afib)
  }

  @MainActor
  func testProfileDeltaWithTrashExclusionAndReturn() throws {
    let store = try ProfileStore(inMemory: true)
    try store.create(name: "Alpha", color: "blue")
    let owner = try XCTUnwrap(store.selected?.id)
    try store.create(name: "Beta", color: "teal")
    let other = try XCTUnwrap(store.selected?.id)
    let source = UUID()
    let ids = try store.commit(store.preview(readings(), deviceID: UUID()), profileID: owner)
      .snapshotIDs
    let phone = try PhoneStore(inMemory: true)
    func snapshot() throws -> TransferSnapshot {
      try store.transferSnapshot(sourceID: source, profileID: owner)
    }
    let initial = try snapshot()
    let first = try XCTUnwrap(initial.changes(since: nil, revision: 1))
    try phone.apply(first.encoded(), sourceID: source, profileID: owner)
    XCTAssertEqual(try phone.load().count, 21)
    try store.apply(.move(other), to: [ids[0]], undoManager: nil)
    try store.apply(.trash, to: [ids[1]], undoManager: nil)
    try store.apply(.exclude(true), to: [ids[2]], undoManager: nil)
    let changed = try snapshot()
    let delta = try XCTUnwrap(changed.changes(since: initial, revision: 2))
    XCTAssertEqual(delta.removals, [ids[0]])
    XCTAssertEqual(delta.upserts.count, 2)
    XCTAssertFalse(String(decoding: try delta.encoded(), as: UTF8.self).contains(other.uuidString))
    try phone.apply(delta.encoded(), sourceID: source, profileID: owner)
    XCTAssertEqual(try phone.load().count, 19)
    XCTAssertEqual(try phone.load().filter(\.includedInStatistics).count, 18)
    try store.apply(.move(owner), to: [ids[0]], undoManager: nil)
    try store.apply(.restore, to: [ids[1]], undoManager: nil)
    let restored = try XCTUnwrap(snapshot().changes(since: changed, revision: 3))
    try phone.apply(restored.encoded(), sourceID: source, profileID: owner)
    XCTAssertEqual(Set(try phone.load().map(\.id)), Set(ids))
  }

  @MainActor
  func testManagementPersistsAndRepeatedImportDoesNotResurrectTrash() async throws {
    try withStore { store, url in
      try store.create(name: "Alpha", color: "blue")
      let alpha = try XCTUnwrap(store.selected?.id)
      try store.create(name: "Beta", color: "teal")
      let beta = try XCTUnwrap(store.selected?.id)
      let device = UUID()
      let data = try readings()
      let session = try store.commit(store.preview(data, deviceID: device), profileID: alpha)
      let ids = session.snapshotIDs
      XCTAssertEqual(ids.count, 21)
      try store.apply(.move(beta), to: Set(ids.prefix(7)), undoManager: nil)
      try store.apply(.exclude(true), to: Set(ids.prefix(3)), undoManager: nil)
      try store.apply(.trash, to: Set(ids.suffix(5)), undoManager: nil)
      let reopened = try ProfileStore(url: url)
      let replay = try reopened.commit(reopened.preview(data, deviceID: device), profileID: beta)
      XCTAssertEqual(replay.importedCount, 0)
      XCTAssertEqual(replay.snapshotIDs, ids)
      let rows = try reopened.readings(deviceID: device)
      XCTAssertEqual(rows.count, 21)
      XCTAssertEqual(rows.filter { $0.profileID == beta }.count, 7)
      XCTAssertEqual(rows.filter { $0.isExcluded }.count, 3)
      XCTAssertEqual(rows.filter { $0.trashedAt != nil }.count, 5)
      try reopened.apply(.restore, to: Set(ids.suffix(5)), undoManager: nil)
      XCTAssertTrue(try reopened.readings(deviceID: device).allSatisfy { $0.trashedAt == nil })
    }
  }

  @MainActor
  func testUndoRedoRestoresMixedOwnersAndFlags() async throws {
    try withStore { store, _ in
      try store.create(name: "Alpha", color: "blue")
      let alpha = try XCTUnwrap(store.selected?.id)
      try store.create(name: "Beta", color: "teal")
      let beta = try XCTUnwrap(store.selected?.id)
      let device = UUID()
      let session = try store.commit(store.preview(readings(), deviceID: device), profileID: alpha)
      let ids = session.snapshotIDs
      try store.apply(.move(beta), to: Set(ids.prefix(10)), undoManager: nil)
      let manager = UndoManager()
      manager.groupsByEvent = false
      manager.beginUndoGrouping()
      try store.apply(.move(nil), to: Set(ids), undoManager: manager)
      manager.endUndoGrouping()
      XCTAssertTrue(try store.readings(deviceID: device).allSatisfy { $0.profileID == nil })
      XCTAssertTrue(manager.canUndo)
      manager.undo()
      let restored = try store.readings(deviceID: device)
      XCTAssertEqual(restored.filter { $0.profileID == beta }.count, 10)
      XCTAssertEqual(restored.filter { $0.profileID == alpha }.count, 11)
      XCTAssertTrue(manager.canRedo)
      manager.redo()
      XCTAssertTrue(try store.readings(deviceID: device).allSatisfy { $0.profileID == nil })
      manager.beginUndoGrouping()
      try store.apply(.trash, to: Set(ids), undoManager: manager)
      manager.endUndoGrouping()
      manager.undo()
      XCTAssertTrue(try store.readings(deviceID: device).allSatisfy { $0.trashedAt == nil })
      manager.redo()
      XCTAssertTrue(try store.readings(deviceID: device).allSatisfy { $0.trashedAt != nil })
      manager.beginUndoGrouping()
      try store.apply(.restore, to: Set(ids), undoManager: manager)
      manager.endUndoGrouping()
      manager.undo()
      XCTAssertTrue(try store.readings(deviceID: device).allSatisfy { $0.trashedAt != nil })
      manager.redo()
      manager.beginUndoGrouping()
      try store.apply(.exclude(true), to: Set(ids), undoManager: manager)
      manager.endUndoGrouping()
      manager.undo()
      XCTAssertTrue(try store.readings(deviceID: device).allSatisfy { !$0.isExcluded })
      manager.redo()
      XCTAssertTrue(try store.readings(deviceID: device).allSatisfy { $0.isExcluded })
      manager.removeAllActions()
    }
  }

  @MainActor
  func testInvalidTargetsAndProfileDeletion() async throws {
    try withStore { store, url in
      try store.create(name: "Alpha", color: "blue")
      let alpha = try XCTUnwrap(store.selected)
      try store.create(name: "Beta", color: "teal")
      let beta = try XCTUnwrap(store.selected)
      let device = UUID()
      let session = try store.commit(
        store.preview(readings(), deviceID: device), profileID: alpha.id)
      let ids = session.snapshotIDs
      XCTAssertThrowsError(try store.apply(.move(UUID()), to: Set(ids), undoManager: nil))
      XCTAssertThrowsError(try store.apply(.trash, to: Set([ids[0], UUID()]), undoManager: nil))
      XCTAssertTrue(
        try store.readings(deviceID: device).allSatisfy {
          $0.profileID == alpha.id && $0.trashedAt == nil
        })
      try store.apply(.trash, to: Set(ids.prefix(2)), undoManager: nil)
      XCTAssertThrowsError(try store.delete(alpha, disposition: .move(alpha.id)))
      XCTAssertThrowsError(try store.delete(alpha, disposition: .move(UUID())))
      try store.delete(alpha, disposition: .move(beta.id))
      let reopened = try ProfileStore(url: url)
      XCTAssertEqual(reopened.profiles.map(\.id), [beta.id])
      let rows = try reopened.readings(deviceID: device)
      XCTAssertEqual(rows.count, 21)
      XCTAssertTrue(rows.allSatisfy { $0.profileID == beta.id })
      XCTAssertEqual(rows.filter { $0.trashedAt != nil }.count, 2)
      try reopened.delete(XCTUnwrap(reopened.profiles.first), disposition: .trash)
      let final = try ProfileStore(url: url)
      XCTAssertTrue(final.profiles.isEmpty)
      XCTAssertTrue(
        try final.readings(deviceID: device).allSatisfy {
          $0.profileID == nil && $0.trashedAt != nil
        })
      XCTAssertEqual(
        try final.commit(final.preview(readings(), deviceID: device), profileID: nil).importedCount,
        0)
    }
  }
}
