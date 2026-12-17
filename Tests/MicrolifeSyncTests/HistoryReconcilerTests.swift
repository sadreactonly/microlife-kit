import Foundation
import MicrolifeSync
import XCTest

final class HistoryReconcilerTests: XCTestCase {
  /// Synthetic records with ascending device times and a fixed packed pressure word.
  private func record(_ index: Int, marker: UInt8 = 0x30, metadata: UInt8 = 0x30) -> [UInt8] {
    let stamp = String(format: "2601%02d%02d%02d", 1 + index / 1440, index / 60 % 24, index % 60)
    return Array(stamp.utf8) + [marker] + Array(repeating: metadata, count: 5)
      + Array("04814078".utf8) + Array(repeating: metadata, count: 8)
  }

  private func records(_ range: Range<Int>) -> [[UInt8]] {
    range.map { record($0) }
  }

  private func assertReview(
    _ previous: [[UInt8]], _ incoming: [[UInt8]],
    file: StaticString = #filePath, line: UInt = #line
  ) throws {
    let plan = try HistoryReconciler.plan(previous: previous, incoming: incoming)
    guard case .review = plan else {
      XCTFail("Expected review, got \(plan)", file: file, line: line)
      return
    }
  }

  func testFirstImportAndEmptySnapshot() throws {
    XCTAssertEqual(try HistoryReconciler.plan(previous: [], incoming: []), .merge(overlap: 0))
    XCTAssertEqual(
      try HistoryReconciler.plan(previous: [], incoming: records(0..<3)), .merge(overlap: 0))
  }

  func testRepeatedSnapshotAndMetadataChanges() throws {
    let previous = records(0..<4)
    XCTAssertEqual(
      try HistoryReconciler.plan(previous: previous, incoming: previous), .merge(overlap: 4))
    let updated = (0..<4).map { record($0, metadata: 0x31) }
    XCTAssertEqual(
      try HistoryReconciler.plan(previous: previous, incoming: updated), .merge(overlap: 4))
  }

  func testIdenticalNewTailIsPreserved() throws {
    let first = record(0)
    let second = record(1)
    XCTAssertEqual(
      try HistoryReconciler.plan(previous: [first, second], incoming: [first, second, second]),
      .merge(overlap: 2))
  }

  func testModeAndPressureArePartOfIdentity() throws {
    let first = record(0)
    let second = record(1)
    var changed = second
    changed[10] = 0x32
    try assertReview([first, second], [first, changed])
    changed = second
    changed[23] = 0x39
    try assertReview([first, second], [first, changed])
  }

  func testReservedHighBitsDoNotChangeIdentity() throws {
    var changed = record(0)
    changed[16] = 0x43
    XCTAssertEqual(
      try HistoryReconciler.plan(previous: [record(0)], incoming: [changed]),
      .merge(overlap: 1))
  }

  func testConfirmedOverlapMustMatchInOrder() throws {
    let old = records(0..<5)
    let new = records(2..<7)
    XCTAssertTrue(try HistoryReconciler.matches(previous: old, incoming: new, overlap: 3))
    for count in [-1, 1, 2, 4, 5, 6] {
      XCTAssertFalse(try HistoryReconciler.matches(previous: old, incoming: new, overlap: count))
    }
  }

  func testRolloverAndGrowingToCapacity() throws {
    XCTAssertEqual(
      try HistoryReconciler.plan(previous: records(0..<200), incoming: records(3..<203)),
      .merge(overlap: 197))
    XCTAssertEqual(
      try HistoryReconciler.plan(previous: records(0..<180), incoming: records(0..<200)),
      .merge(overlap: 180))
  }

  func testClearedShrunkAndDisconnectedSnapshotsRequireReview() throws {
    try assertReview(records(0..<4), [])
    try assertReview(records(0..<4), records(2..<4))
    try assertReview(records(0..<4), records(10..<14))
  }

  func testBackwardClockInAppendedRecordsRequiresReview() throws {
    try assertReview(records(5..<8), records(5..<8) + [record(2)])
  }

  func testFullUniformHistoryRequiresReview() throws {
    let uniform = Array(repeating: record(0), count: 200)
    try assertReview(uniform, uniform)
  }

  func testAmbiguousRolloverOverlapRequiresReview() throws {
    let first = record(0)
    let second = record(1)
    let alternating = (0..<200).map { $0 % 2 == 0 ? first : second }
    try assertReview(alternating, Array(alternating.dropFirst(2)) + [first, second])
  }

  func testRejectsOversizedAndMalformedRecords() {
    XCTAssertThrowsError(try HistoryReconciler.plan(previous: [], incoming: records(0..<201)))
    XCTAssertThrowsError(try HistoryReconciler.plan(previous: records(0..<201), incoming: []))
    XCTAssertThrowsError(try HistoryReconciler.plan(previous: [], incoming: [[0]]))
    XCTAssertThrowsError(
      try HistoryReconciler.plan(previous: [Array(repeating: 0, count: 33)], incoming: []))
  }
}
