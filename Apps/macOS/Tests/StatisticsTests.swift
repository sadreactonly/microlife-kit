import Foundation
import MicrolifeKit
import XCTest

final class StatisticsTests: XCTestCase {
  private func readings() throws -> [MicrolifeKit.Measurement] {
    let input: [(String, String, UInt32)] = [
      ("2402290800", "0", 110 | (70 << 10) | (60 << 20)),
      ("2402291200", "1", 130 | (90 << 10) | (80 << 20)),
      ("2403010900", "2", 140 | (80 << 10) | (70 << 20)),
      ("2403011000", "9", 150 | (100 << 10) | (90 << 20)),
      ("2403020800", "\u{01}", 120 | (75 << 10) | (65 << 20)),
    ]
    let records = input.flatMap { stamp, marker, packed in
      Array((stamp + marker + "00000" + String(format: "%08X", packed) + "00000000").utf8)
    }
    let body = Array(("0005" + String(repeating: "0", count: 28)).utf8) + records
    let frame = [UInt8(6)] + body + Array(String(format: "%02X", body.reduce(UInt8(0), &+)).utf8)
    return try HistoryDecoder.decode(frame, capability: .afib)
  }

  @MainActor
  func testCalendarDaysAndFlagsExcludeTrashAndOmittedReadings() async throws {
    let store = try ProfileStore(inMemory: true)
    let device = UUID()
    let session = try store.commit(store.preview(readings(), deviceID: device), profileID: nil)
    let ids = session.snapshotIDs
    XCTAssertEqual(ids.count, 5)
    try store.apply(.exclude(true), to: [ids[1]], undoManager: nil)
    try store.apply(.trash, to: [ids[4]], undoManager: nil)
    let rows = try store.readings(deviceID: device)
    let snapshots = try rows.map { try $0.archiveReading() }
    XCTAssertEqual(Set(snapshots.map(\.id)), Set(ids))
    XCTAssertEqual(snapshots.filter(\.includedInStatistics).count, 3)
    XCTAssertTrue(snapshots.contains { $0.id == ids[1] && $0.isExcluded })
    XCTAssertTrue(
      snapshots.contains { $0.id == ids[4] && $0.isTrashed && $0.afibStatus == .detected })
    let stats = ReadingStatistics(rows: rows)
    XCTAssertEqual(
      stats.history.map(\.timestamp), ["2403011000", "2403010900", "2402291200", "2402290800"])
    XCTAssertEqual(stats.included.count, 3)
    XCTAssertEqual(
      stats.average, ReadingAverage(systolic: 400.0 / 3, diastolic: 250.0 / 3, pulse: 220.0 / 3))
    XCTAssertEqual(stats.days.map(\.count), [1, 2])
    XCTAssertEqual(stats.days.first?.date, ReadingStatistics.wallTime("2402290000"))
    XCTAssertEqual(stats.count(mode: .standard), 1)
    XCTAssertEqual(stats.count(mode: .mam), 1)
    XCTAssertEqual(stats.count(mode: .unknown), 1)
    XCTAssertEqual(stats.count(status: .notScreened), 1)
    XCTAssertEqual(stats.count(status: .noAlert), 1)
    XCTAssertEqual(stats.count(status: .unknown), 1)
    XCTAssertEqual(stats.count(status: .detected), 0)

    let start = try XCTUnwrap(ReadingStatistics.wallTime("2402292359"))
    let end = try XCTUnwrap(ReadingStatistics.wallTime("2403010000"))
    let filtered = ReadingStatistics(rows: rows, range: start...end)
    XCTAssertEqual(filtered.history.count, 4)
    XCTAssertEqual(filtered.included.count, 3)
    let lastDay = try XCTUnwrap(ReadingStatistics.wallTime("2403011200"))
    let oneDay = ReadingStatistics(rows: rows, range: lastDay...lastDay)
    XCTAssertEqual(oneDay.history.count, 2)
    XCTAssertEqual(oneDay.average, ReadingAverage(systolic: 145, diastolic: 90, pulse: 80))
    XCTAssertNil(ReadingStatistics(rows: []).average)
  }

  @MainActor
  func testProfileIsolationAndDeviceAlert() async throws {
    let store = try ProfileStore(inMemory: true)
    try store.create(name: "One", color: "blue")
    let owner = try XCTUnwrap(store.selected?.id)
    let device = UUID()
    let session = try store.commit(store.preview(readings(), deviceID: device), profileID: owner)
    let last = try XCTUnwrap(session.snapshotIDs.last)
    let rows = try store.readings(deviceID: device)
    try store.apply(.move(nil), to: [last], undoManager: nil)
    XCTAssertTrue(ReadingStatistics(rows: rows).hasMultipleOwners)
    let assigned = ReadingStatistics(rows: rows.filter(ArchiveScope.profile(owner).contains))
    XCTAssertEqual(assigned.included.count, 4)
    XCTAssertFalse(assigned.hasMultipleOwners)
    XCTAssertEqual(assigned.count(status: .detected), 0)
    let other = ReadingStatistics(rows: rows.filter(ArchiveScope.unassigned.contains))
    XCTAssertEqual(other.count(status: .detected), 1)
    XCTAssertEqual(other.count(mode: .mam), 1)
    try store.apply(.trash, to: [last], undoManager: nil)
    XCTAssertEqual(rows.filter(ArchiveScope.trash.contains).count, 1)
    XCTAssertEqual(rows.filter(ArchiveScope.all.contains).count, 4)
    XCTAssertFalse(ReadingStatistics(rows: rows).hasMultipleOwners)
  }

  func testLinesBreakAtMissingDays() throws {
    let days = try ["2402280000", "2402290000", "2403020000", "2403030000", "2406010000"].map {
      ReadingDay(
        date: try XCTUnwrap(ReadingStatistics.wallTime($0)),
        average: ReadingAverage(systolic: 115, diastolic: 75, pulse: 70), count: 1)
    }
    XCTAssertEqual(ReadingDay.segments(days), [0, 0, 1, 1, 2])
    XCTAssertEqual(ReadingDay.segments([]), [])
  }

  func testInvalidWallTimes() {
    for stamp in ["", "2402300000", "2413010000", "2402292400", "2402291260", "abcdefghij"] {
      XCTAssertNil(ReadingStatistics.wallTime(stamp))
    }
    XCTAssertNotNil(ReadingStatistics.wallTime("2402292359"))
  }
}
