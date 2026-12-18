import Foundation
import MicrolifeKit
import MicrolifeSync
import XCTest

final class TransferBatchTests: XCTestCase {
  private let owner = UUID()
  private let source = UUID()
  private let monitor = UUID()

  private func record() throws -> TransferRecord {
    TransferRecord(
      monitorID: monitor,
      reading: try ArchiveReading(
        id: UUID(), profileID: owner, timestamp: "2402291300", systolic: 120, diastolic: 78,
        pulse: 72, mode: .mam, afibStatus: .detected, isExcluded: true, isTrashed: true))
  }

  private func snapshot(_ records: [TransferRecord]) throws -> TransferSnapshot {
    try TransferSnapshot(sourceID: source, profileID: owner, records: records)
  }

  func testStableEncodingAndIdenticalOccurrences() throws {
    let records = try (0..<21).map { _ in try record() }
    let first = try snapshot(records)
    let replay = try snapshot(records.reversed())
    let batch = try XCTUnwrap(first.changes(since: nil, revision: 1))
    let bytes = try batch.encoded()
    XCTAssertEqual(try TransferBatch.decode(bytes), batch)
    XCTAssertEqual(try replay.changes(since: nil, revision: 1)?.encoded(), bytes)
    XCTAssertEqual(batch.upserts.count, 21)
    XCTAssertNil(try replay.changes(since: first, revision: 2))
    let empty = try snapshot([])
    XCTAssertEqual(try empty.changes(since: first, revision: 2)?.removals.count, 21)
    XCTAssertNotNil(try empty.changes(since: nil, revision: 1))
  }

  func testRejectsInvalidIdentityAndRevision() throws {
    let row = try record()
    let view = try snapshot([row])
    XCTAssertThrowsError(try snapshot([row, row]))
    XCTAssertThrowsError(try view.changes(since: nil, revision: 2))
    XCTAssertThrowsError(try view.changes(since: view, revision: 1))
    XCTAssertThrowsError(try TransferSnapshot(sourceID: source, profileID: UUID(), records: [row]))
    let other = try TransferSnapshot(sourceID: UUID(), profileID: owner, records: [])
    XCTAssertThrowsError(try view.changes(since: other, revision: 2))
    XCTAssertThrowsError(
      try TransferBatch(
        sourceID: source, profileID: owner, revision: 1,
        upserts: [row], removals: [row.reading.id]))
    XCTAssertThrowsError(
      try TransferBatch(
        sourceID: source, profileID: owner, revision: 1,
        upserts: [], removals: Array(repeating: UUID(), count: 10001)))
  }

  func testRejectsInvalidWireValuesAndTruncation() throws {
    let batch = try XCTUnwrap(snapshot([record()]).changes(since: nil, revision: 1))
    let bytes = try batch.encoded()
    let json = String(decoding: bytes, as: UTF8.self)
    for (key, replacement) in [
      (#""version":1"#, #""version":2"#), (#""revision":1"#, #""revision":0"#),
      ("2402291300", "2302291300"), ("unknown", "UTC"), ("mam", "invalid"),
      ("detected", "invalid"), (#""pulse":72"#, #""pulse":1024"#),
    ] {
      let changed = json.replacingOccurrences(of: key, with: replacement)
      XCTAssertNotEqual(changed, json)
      XCTAssertThrowsError(try TransferBatch.decode(Data(changed.utf8)))
    }
    XCTAssertThrowsError(try TransferBatch.decode(Data(bytes.dropLast())))
    XCTAssertThrowsError(try TransferBatch.decode(Data(count: 4 * 1024 * 1024 + 1)))
  }
}
