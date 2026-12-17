import Foundation
import MicrolifeKit
import MicrolifeSync
import XCTest

final class ReviewTests: XCTestCase {
  private func readings(_ times: [String]) throws -> [MicrolifeKit.Measurement] {
    let records = times.flatMap { Array(($0 + "0000000481407800000000").utf8) }
    let header = String(format: "%04X", times.count) + String(repeating: "0", count: 28)
    let body = Array(header.utf8) + records
    let checksum = String(format: "%02X", body.reduce(UInt8(0), &+))
    return try HistoryDecoder.decode([6] + body + Array(checksum.utf8))
  }

  @MainActor
  func testMonitorDefaultsAndPerReadingAssignment() async throws {
    let store = try ProfileStore(inMemory: true)
    try store.create(name: "Alpha", color: "blue")
    let alpha = try XCTUnwrap(store.selected).id
    try store.create(name: "Beta", color: "teal")
    let beta = try XCTUnwrap(store.selected).id
    let monitor = try store.addMonitor(name: "  Home  ")
    XCTAssertEqual(monitor.name, "Home")
    XCTAssertThrowsError(try store.addMonitor(name: "home"))
    XCTAssertThrowsError(try store.addMonitor(name: " "))
    try store.setDefault(alpha, for: monitor)
    XCTAssertEqual(monitor.defaultProfileID, alpha)
    XCTAssertThrowsError(try store.setDefault(UUID(), for: monitor))

    let batch = try readings(["2612160930", "2612160931", "2612160932"])
    let preview = try store.preview(batch, deviceID: monitor.id)
    let assignments: [Int: UUID?] = [1: beta, 2: nil]
    _ = try store.commit(preview, profileID: alpha, assignments: assignments)
    let rows = try store.readings(deviceID: monitor.id).sorted { $0.position < $1.position }
    XCTAssertEqual(rows.map(\.profileID), [alpha, beta, nil])
    let replay = try store.preview(batch, deviceID: monitor.id)
    XCTAssertEqual(try store.existingOwners(for: replay, overlap: 3), [alpha, beta, nil])
    XCTAssertThrowsError(try store.commit(replay, profileID: alpha, assignments: [0: beta]))
    XCTAssertEqual(try store.sessions(deviceID: monitor.id).count, 1)
  }

  @MainActor
  func testReviewOverlapAndDeletedDefault() async throws {
    let store = try ProfileStore(inMemory: true)
    try store.create(name: "Alpha", color: "blue")
    let profile = try XCTUnwrap(store.selected)
    let monitor = try store.addMonitor(name: "Home")
    try store.setDefault(profile.id, for: monitor)
    let original = try readings(["2612160930", "2612160931"])
    _ = try store.commit(store.preview(original, deviceID: monitor.id), profileID: nil)
    let next = try readings(["2612160931"])
    let review = try store.preview(next, deviceID: monitor.id)
    XCTAssertEqual(try store.validOverlaps(for: review), [0, 1])
    XCTAssertEqual(try store.existingOwners(for: review, overlap: 1), [nil])
    try store.delete(profile)
    XCTAssertNil(monitor.defaultProfileID)
    XCTAssertThrowsError(try store.existingOwners(for: review, overlap: 2))
  }

  @MainActor
  func testInvalidAssignmentDoesNotSave() async throws {
    let store = try ProfileStore(inMemory: true)
    let monitor = try store.addMonitor(name: "Home")
    let preview = try store.preview(readings(["2612160930"]), deviceID: monitor.id)
    XCTAssertThrowsError(try store.commit(preview, profileID: nil, assignments: [0: UUID()]))
    XCTAssertThrowsError(try store.commit(preview, profileID: nil, assignments: [1: nil]))
    XCTAssertTrue(try store.readings(deviceID: monitor.id).isEmpty)
    XCTAssertTrue(try store.sessions(deviceID: monitor.id).isEmpty)
  }
  @MainActor
  func testReviewDefaultsOverrideAndReplay() async throws {
    let store = try ProfileStore(inMemory: true)
    try store.create(name: "Alpha", color: "blue")
    let alpha = try XCTUnwrap(store.selected?.id)
    try store.create(name: "Beta", color: "rose")
    let beta = try XCTUnwrap(store.selected?.id)
    let device = try store.addMonitor(name: "Home")
    try store.setDefault(alpha, for: device)
    let batch = try readings(["2612160930", "2612160931"])
    let review = try ImportReview(store: store, monitor: device, readings: batch)
    XCTAssertEqual(review.owners, [alpha, alpha])
    review.assignAll(beta)
    review.assign(nil, at: 1)
    XCTAssertTrue(try store.sessions(deviceID: device.id).isEmpty)
    XCTAssertEqual(try review.save().importedCount, 2)
    XCTAssertThrowsError(try review.save())
    let next = try ImportReview(store: store, monitor: device, readings: batch + [batch[1]])
    XCTAssertEqual(next.owners, [beta, nil, alpha])
    next.assign(nil, at: 0)
    next.assignAll(beta)
    XCTAssertEqual(next.owners, [beta, nil, beta])
    XCTAssertEqual(try next.save().importedCount, 1)
  }

  @MainActor
  func testReviewNeedsExplicitResolution() async throws {
    let store = try ProfileStore(inMemory: true)
    let device = try store.addMonitor(name: "Home")
    let first = try readings(["2612160930", "2612160931"])
    _ = try ImportReview(store: store, monitor: device, readings: first).save()
    let next = try ImportReview(store: store, monitor: device, readings: [first[1]])
    XCTAssertNil(next.newCount)
    XCTAssertThrowsError(try next.save())
    XCTAssertThrowsError(try next.resolve(2))
    try next.resolve(1)
    XCTAssertEqual(next.newCount, 0)
    XCTAssertTrue(try next.save().reviewed)
    XCTAssertEqual(try store.readings(deviceID: device.id).count, 2)
  }
  @MainActor
  func testRememberedMonitorAndOwnerSurviveRelaunch() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("Review.store")
    let store = try ProfileStore(url: url)
    try store.create(name: "Alpha", color: "teal")
    let owner = try XCTUnwrap(store.selected?.id)
    let monitor = try store.addMonitor(name: "Home")
    try store.setDefault(owner, for: monitor)
    let batch = try readings(["2612160930", "2612160931"])
    let first = try ImportReview(store: store, monitor: monitor, readings: batch)
    first.assign(nil, at: 1)
    _ = try first.save()
    let reopened = try ProfileStore(url: url)
    let saved = try XCTUnwrap(reopened.monitors.first)
    XCTAssertEqual(saved.id, monitor.id)
    XCTAssertEqual(saved.defaultProfileID, owner)
    let preview = try ImportReview(store: reopened, monitor: saved, readings: batch)
    XCTAssertEqual(preview.newCount, 0)
    XCTAssertEqual(preview.owners, [owner, nil])
  }
}
