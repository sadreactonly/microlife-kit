import Foundation
import MicrolifeKit
import XCTest

final class CSVExportTests: XCTestCase {
  private func readings() throws -> [MicrolifeKit.Measurement] {
    let records = ["2402290800", "2402291200", "2403010900", "2403021000"].flatMap { stamp in
      Array((stamp + "000000" + "04614078" + "00000000").utf8)
    }
    let body = Array(("0004" + String(repeating: "0", count: 28)).utf8) + records
    let frame = [UInt8(6)] + body + Array(String(format: "%02X", body.reduce(UInt8(0), &+)).utf8)
    return try HistoryDecoder.decode(frame, capability: .afib)
  }

  @MainActor
  func testSelectionDatesExclusionsAndNames() async throws {
    let store = try ProfileStore(inMemory: true)
    try store.create(name: "=SUM(1,2)", color: "blue")
    let owner = try XCTUnwrap(store.selected?.id)
    try store.create(name: "Other", color: "teal")
    let other = try XCTUnwrap(store.selected?.id)
    let device = UUID()
    let session = try store.commit(store.preview(readings(), deviceID: device), profileID: owner)
    let ids = session.snapshotIDs
    try store.apply(.exclude(true), to: [ids[1]], undoManager: nil)
    try store.apply(.move(other), to: [ids[2]], undoManager: nil)
    try store.apply(.trash, to: [ids[3]], undoManager: nil)
    let rows = try store.readings(deviceID: device)
    let start = try XCTUnwrap(ReadingStatistics.wallTime("2402290000"))
    let end = try XCTUnwrap(ReadingStatistics.wallTime("2403010000"))
    let range = start...end
    let export = CSVExport(
      rows: rows, profiles: store.profiles, owners: [owner], range: range,
      includeExcluded: true, includeNames: true)
    let csv = try XCTUnwrap(String(data: export.data, encoding: .utf8))
    XCTAssertEqual(export.count, 2)
    XCTAssertTrue(csv.contains("\"'=SUM(1,2)\""))
    XCTAssertTrue(csv.contains("2024-02-29 08:00"))
    XCTAssertTrue(csv.contains(",true\r\n"))
    XCTAssertTrue(csv.hasSuffix("\r\n"))
    XCTAssertFalse(csv.contains(owner.uuidString))
    XCTAssertFalse(csv.contains("Other"))

    let anonymous = CSVExport(
      rows: rows, profiles: store.profiles, owners: [owner, other], range: range,
      includeExcluded: false, includeNames: false)
    let anonymousCSV = try XCTUnwrap(String(data: anonymous.data, encoding: .utf8))
    XCTAssertEqual(anonymous.count, 2)
    XCTAssertTrue(anonymousCSV.contains("Profile 1"))
    XCTAssertTrue(anonymousCSV.contains("Profile 2"))
    XCTAssertFalse(anonymousCSV.contains("SUM"))
    XCTAssertFalse(anonymousCSV.contains("Other"))
    XCTAssertFalse(anonymousCSV.contains(",true\r\n"))
  }

  @MainActor
  func testUnassignedStaleOwnerAndEscaping() async throws {
    let store = try ProfileStore(inMemory: true)
    try store.create(name: "A,\"B\"", color: "blue")
    let owner = try XCTUnwrap(store.selected?.id)
    let device = UUID()
    let session = try store.commit(store.preview(readings(), deviceID: device), profileID: owner)
    try store.apply(.move(nil), to: [session.snapshotIDs[0]], undoManager: nil)
    let rows = try store.readings(deviceID: device)
    let start = try XCTUnwrap(ReadingStatistics.wallTime("2402290000"))
    let end = try XCTUnwrap(ReadingStatistics.wallTime("2403020000"))
    let export = CSVExport(
      rows: rows, profiles: store.profiles, owners: [nil, owner, UUID()], range: start...end,
      includeExcluded: false, includeNames: true)
    let csv = try XCTUnwrap(String(data: export.data, encoding: .utf8))
    XCTAssertEqual(export.count, 4)
    XCTAssertTrue(csv.contains("\"A,\"\"B\"\"\""))
    XCTAssertTrue(csv.contains(",Unassigned,"))
    let stale = CSVExport(
      rows: rows, profiles: [], owners: [nil, owner], range: start...end,
      includeExcluded: false, includeNames: false)
    XCTAssertEqual(stale.count, 1)
    let empty = CSVExport(
      rows: rows, profiles: store.profiles, owners: [], range: start...end,
      includeExcluded: true, includeNames: false)
    XCTAssertEqual(empty.count, 0)
  }

  @MainActor
  func testSyntheticFileRoundTrip() async throws {
    let store = try ProfileStore(inMemory: true)
    try store.create(name: "Željko", color: "blue")
    let owner = try XCTUnwrap(store.selected?.id)
    let device = UUID()
    let session = try store.commit(store.preview(readings(), deviceID: device), profileID: owner)
    try store.apply(.trash, to: [session.snapshotIDs[3]], undoManager: nil)
    let rows = try store.readings(deviceID: device)
    let export = CSVExport(
      rows: rows.reversed(), profiles: store.profiles, owners: [owner],
      range: Date.distantPast...Date.distantFuture, includeExcluded: true, includeNames: true)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".csv")
    defer { try? FileManager.default.removeItem(at: url) }
    try export.data.write(to: url, options: .atomic)
    let text = try String(contentsOf: url, encoding: .utf8)
    let lines = text.components(separatedBy: "\r\n")
    XCTAssertEqual(lines.count, 5)
    XCTAssertEqual(
      lines.first,
      "Monitor time,Profile,Systolic (mmHg),Diastolic (mmHg),Pulse (BPM),Mode,AFIB status,Excluded")
    XCTAssertEqual(lines[1], "2024-02-29 08:00,Željko,120,80,70,standard,notScreened,false")
    XCTAssertTrue(lines[3].hasPrefix("2024-03-01 09:00,"))
    XCTAssertEqual(lines.last, "")
    XCTAssertFalse(text.contains(device.uuidString))
  }
}
