import CryptoKit
import Foundation
import MicrolifeKit
import MicrolifeSync
import XCTest

final class PhoneDeliveryTests: XCTestCase {
  private func measurements() throws -> [MicrolifeKit.Measurement] {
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

  private func receipt(_ data: Data) throws -> SyncReceipt {
    let batch = try TransferBatch.decode(data)
    return SyncReceipt(
      sourceID: batch.sourceID, profileID: batch.profileID,
      revision: batch.revision, digest: Data(SHA256.hash(data: data)))
  }

  @MainActor
  func testDiskRecoveryAndReassignment() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("archive.store")
    let peer = Data(repeating: 1, count: 32)
    let store = try ProfileStore(url: url)
    try store.create(name: "Alpha", color: "blue")
    let owner = try XCTUnwrap(store.selected?.id)
    try store.create(name: "Beta", color: "teal")
    let other = try XCTUnwrap(store.selected?.id)
    let ids = try store.commit(store.preview(measurements(), deviceID: UUID()), profileID: owner)
      .snapshotIDs
    XCTAssertEqual(ids.count, 21)
    let preview = try store.deliveryPreview(peer: peer, profileID: owner)
    XCTAssertEqual(preview.inserts, 21)
    let bytes = try XCTUnwrap(store.prepareDelivery(preview, peer: peer, cursor: nil))
    let first = try receipt(bytes)
    XCTAssertEqual(first.revision, 1)
    let reopened = try ProfileStore(url: url)
    XCTAssertEqual(try reopened.deliveryProfile(peer: peer), owner)
    // The phone committed before the Mac received the acknowledgment.
    try reopened.apply(.move(other), to: Set(ids.prefix(7)), undoManager: nil)
    try reopened.apply(.exclude(true), to: Set(ids.dropFirst(7).prefix(3)), undoManager: nil)
    try reopened.apply(.trash, to: Set(ids.suffix(2)), undoManager: nil)
    let changed = try reopened.deliveryPreview(peer: peer, profileID: owner)
    XCTAssertTrue(changed.retry)
    XCTAssertThrowsError(try reopened.prepareDelivery(changed, peer: peer, cursor: first)) {
      XCTAssertEqual($0 as? PhoneDeliveryError, .changed)
    }
    let reviewed = try reopened.deliveryPreview(peer: peer, profileID: owner)
    XCTAssertFalse(reviewed.retry)
    XCTAssertEqual(reviewed.removals, 7)
    let deltaBytes = try XCTUnwrap(reopened.prepareDelivery(reviewed, peer: peer, cursor: first))
    let delta = try TransferBatch.decode(deltaBytes)
    XCTAssertEqual(delta.revision, 2)
    XCTAssertEqual(Set(delta.removals), Set(ids.prefix(7)))
    XCTAssertEqual(delta.upserts.count, 5)
    XCTAssertFalse(String(decoding: deltaBytes, as: UTF8.self).contains(other.uuidString))
    let second = try receipt(deltaBytes)
    try reopened.acknowledgeDelivery(peer: peer, receipt: second)
    try reopened.acknowledgeDelivery(peer: peer, receipt: second)
    let unchanged = try reopened.deliveryPreview(peer: peer, profileID: owner)
    XCTAssertNil(try reopened.prepareDelivery(unchanged, peer: peer, cursor: second))
    XCTAssertNotNil(unchanged.lastSync)
    try reopened.apply(.move(owner), to: Set(ids.prefix(7)), undoManager: nil)
    let restored = try reopened.deliveryPreview(peer: peer, profileID: owner)
    let third = try XCTUnwrap(reopened.prepareDelivery(restored, peer: peer, cursor: second))
    XCTAssertEqual(try TransferBatch.decode(third).upserts.count, 7)
    XCTAssertThrowsError(try reopened.deliveryPreview(peer: peer, profileID: other))
  }

  @MainActor
  func testChangedReviewAndUncommittedRetry() throws {
    let store = try ProfileStore(inMemory: true)
    let peer = Data(repeating: 2, count: 32)
    try store.create(name: "Alpha", color: "blue")
    let owner = try XCTUnwrap(store.selected?.id)
    let ids = try store.commit(store.preview(measurements(), deviceID: UUID()), profileID: owner)
      .snapshotIDs
    let original = try store.deliveryPreview(peer: peer, profileID: owner)
    let first = try XCTUnwrap(store.prepareDelivery(original, peer: peer, cursor: nil))
    try store.apply(.exclude(true), to: [ids[0]], undoManager: nil)
    XCTAssertThrowsError(try store.prepareDelivery(original, peer: peer, cursor: nil))
    let updated = try store.deliveryPreview(peer: peer, profileID: owner)
    let replacement = try XCTUnwrap(store.prepareDelivery(updated, peer: peer, cursor: nil))
    XCTAssertNotEqual(first, replacement)
    XCTAssertEqual(try TransferBatch.decode(replacement).revision, 1)
    XCTAssertThrowsError(try store.acknowledgeDelivery(peer: peer, receipt: receipt(first)))
    try store.acknowledgeDelivery(peer: peer, receipt: receipt(replacement))
    XCTAssertThrowsError(try store.prepareDelivery(updated, peer: peer, cursor: nil))
    XCTAssertThrowsError(try store.deliveryProfile(peer: Data()))
  }

  @MainActor
  func testEncryptedRecoveryAndRepeat() async throws {
    let store = try ProfileStore(inMemory: true)
    try store.create(name: "Synthetic", color: "blue")
    let owner = try XCTUnwrap(store.selected?.id)
    let device = UUID()
    _ = try store.commit(store.preview(measurements(), deviceID: device), profileID: owner)
    let rows = try store.readings(deviceID: device)
    let transport = try EncryptedDelivery(store: store, owner: owner)
    defer { transport.close() }
    try await transport.pair()
    try await transport.sync(expected: [], changes: true, interrupt: .beforeSave)
    try await transport.sync(expected: rows, changes: true, interrupt: .afterSave)
    try await transport.sync(expected: rows, changes: false, interrupt: .recover)
    try await transport.sync(expected: rows, changes: false)
    let id = try XCTUnwrap(rows.first?.id)
    try store.apply(.exclude(true), to: [id], undoManager: nil)
    try await transport.sync(expected: rows, changes: true)
    try store.apply(.trash, to: [id], undoManager: nil)
    try await transport.sync(expected: rows.filter { $0.id != id }, changes: true)
    try store.apply(.restore, to: [id], undoManager: nil)
    try await transport.sync(expected: rows, changes: true)
  }

  @MainActor
  func testSharingRequiresConsentAndSurvivesReopen() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("archive.store")
    let peer = Data(repeating: 1, count: 32)
    let store = try ProfileStore(url: url)
    try store.create(name: "Synthetic", color: "teal")
    let id = try XCTUnwrap(store.selected?.id)
    XCTAssertNil(try store.sharedProfile(peer: peer))
    try store.setSharing(true, peer: peer, profileID: id)
    let reopened = try ProfileStore(url: url)
    XCTAssertEqual(try reopened.sharedProfile(peer: peer), id)
    XCTAssertNil(try reopened.sharedProfile(peer: Data(repeating: 2, count: 32)))
    XCTAssertThrowsError(try reopened.setSharing(true, peer: peer, profileID: UUID()))
    try reopened.setSharing(false, peer: peer, profileID: id)
    XCTAssertNil(try reopened.sharedProfile(peer: peer))
    XCTAssertEqual(try reopened.deliveryProfile(peer: peer), id)
  }
}
