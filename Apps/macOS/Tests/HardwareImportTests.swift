import Foundation
import MicrolifeKit
import MicrolifeSync
import MicrolifeUSB
import XCTest

/// Explicitly opt in only after identifying the connected A200 AFIB.
/// No raw measurements, timestamps or names should appear in test output.
final class HardwareImportTests: XCTestCase {
  @MainActor
  func testConnectedMonitorRoundTrip() async throws {
    let environment = ProcessInfo.processInfo.environment
    try XCTSkipUnless(
      environment["MICROLIFE_LIVE"] == "1", "Requires an identified Prolific A200 AFIB")
    let observer = MonitorDiscovery()
    var state: MonitorConnection?
    observer.start { state = $0 }
    defer { observer.stop() }
    guard state == .connected else { return XCTFail("Connect exactly one supported monitor") }

    let clock = try await Task.detached { try MonitorReader.readClock() }.value
    XCTAssertNotNil(clock.second)
    XCTAssertNil(clock.timeZone)

    let store = try ProfileStore(inMemory: true)
    try store.create(name: "Hardware test", color: "teal")
    let owner = try XCTUnwrap(store.selected?.id)
    let monitor = try store.addMonitor(name: "Test monitor")
    let first = try await ImportReview.download(store: store, monitor: monitor)
    let count = first.preview.readings.count
    if let expected = environment["MICROLIFE_EXPECTED_COUNT"] {
      XCTAssertEqual(count, try XCTUnwrap(Int(expected)))
    }
    XCTAssertGreaterThan(count, 0)
    XCTAssertEqual(first.newCount, count)
    XCTAssertTrue(try store.readings(deviceID: monitor.id).isEmpty)
    first.assignAll(owner)
    let session = try first.save()
    XCTAssertEqual(session.importedCount, count)
    let rows = try store.readings(deviceID: monitor.id).sorted { $0.position < $1.position }
    XCTAssertEqual(rows.count, count)
    XCTAssertEqual(Set(rows.map(\.id)).count, count)
    for (saved, source) in zip(rows, first.preview.readings) {
      XCTAssertTrue(
        saved.rawRecord == Data(source.rawRecord) && saved.timestamp == source.timestamp
          && saved.systolic == source.systolic && saved.diastolic == source.diastolic
          && saved.pulse == source.pulse && saved.mode == source.mode.rawValue
          && saved.afibStatus == source.afibStatus.rawValue && saved.profileID == owner)
    }
    // Exercise the phone receiver without creating a file or logging any payload.
    let source = UUID()
    let phone = try PhoneStore(inMemory: true)
    let snapshot = try store.transferSnapshot(sourceID: source, profileID: owner)
    let batch = try XCTUnwrap(snapshot.changes(since: nil, revision: 1))
    let payload = try batch.encoded()
    XCTAssertTrue(try TransferBatch.decode(payload) == batch)
    XCTAssertTrue(try phone.apply(payload, sourceID: source, profileID: owner))
    XCTAssertFalse(try phone.apply(payload, sourceID: source, profileID: owner))
    let expectedRows = try rows.map { try $0.archiveReading() }.sorted {
      $0.id.uuidString < $1.id.uuidString
    }
    XCTAssertTrue(try phone.load().sorted { $0.id.uuidString < $1.id.uuidString } == expectedRows)
    XCTAssertTrue(batch.upserts.allSatisfy { $0.monitorID == monitor.id })
    XCTAssertTrue(try snapshot.changes(since: snapshot, revision: 2) == nil)
    let transport = try EncryptedDelivery(store: store, owner: owner)
    defer { transport.close() }
    try await transport.pair()
    try await transport.sync(expected: rows, changes: true)
    try await transport.sync(expected: rows, changes: false)
    try verifyStatistics(rows, against: first.preview.readings)
    // Never write hardware CSV data to disk or include it in assertion output.
    let csv = CSVExport(
      rows: rows, profiles: store.profiles, owners: [owner],
      range: Date.distantPast...Date.distantFuture, includeExcluded: false, includeNames: false)
    XCTAssertEqual(csv.count, count)
    let lines = String(decoding: csv.data, as: UTF8.self).split(whereSeparator: { $0.isNewline })
      .dropFirst()
    XCTAssertEqual(lines.count, count)
    let ordered = rows.sorted {
      if $0.timestamp == $1.timestamp { return $0.position < $1.position }
      return $0.timestamp < $1.timestamp
    }
    for (line, row) in zip(lines, ordered) {
      let fields = line.split(separator: ",").map(String.init)
      guard fields.count == 8 else { return XCTFail("Invalid CSV field count") }
      XCTAssertTrue(String(fields[0].filter(\.isNumber).dropFirst(2)) == row.timestamp)
      XCTAssertTrue(
        fields[1] == "Profile 1" && Int(fields[2]) == row.systolic
          && Int(fields[3]) == row.diastolic && Int(fields[4]) == row.pulse
          && fields[5] == row.mode && fields[6] == row.afibStatus && fields[7] == "false")
    }

    // Exercise real imported occurrences inside the isolated in-memory archive.
    try store.create(name: "Second test profile", color: "blue")
    let other = try XCTUnwrap(store.selected?.id)
    let ids = Set(rows.map(\.id))
    let undo = UndoManager()
    undo.groupsByEvent = false

    func apply(_ action: ReadingAction, to selection: Set<UUID>) throws {
      undo.beginUndoGrouping()
      defer { undo.endUndoGrouping() }
      try store.apply(action, to: selection, undoManager: undo)
    }
    func current() throws -> [StoredReading] {
      try store.readings(deviceID: monitor.id).sorted { $0.position < $1.position }
    }

    try apply(.move(other), to: ids)
    try await transport.sync(expected: [], changes: true)
    let moved = try store.transferSnapshot(sourceID: source, profileID: owner)
    let removal = try XCTUnwrap(moved.changes(since: snapshot, revision: 2))
    XCTAssertTrue(removal.upserts.isEmpty && Set(removal.removals) == ids)
    XCTAssertTrue(try phone.apply(removal.encoded(), sourceID: source, profileID: owner))
    XCTAssertTrue(try phone.load().isEmpty)
    XCTAssertTrue(try current().allSatisfy { $0.profileID == other })
    XCTAssertTrue(
      ReadingStatistics(rows: try current().filter { $0.profileID == owner }).history.isEmpty)
    XCTAssertEqual(
      ReadingStatistics(rows: try current().filter { $0.profileID == other }).included.count, count)
    try verifyStatistics(try current(), against: first.preview.readings)
    try apply(.move(nil), to: ids)
    XCTAssertTrue(try current().allSatisfy { $0.profileID == nil })
    try apply(.exclude(true), to: ids)
    XCTAssertTrue(try current().allSatisfy { $0.isExcluded })
    let excludedStats = ReadingStatistics(rows: try current())
    XCTAssertEqual(excludedStats.history.count, count)
    XCTAssertTrue(excludedStats.included.isEmpty)
    XCTAssertNil(excludedStats.average)
    XCTAssertTrue(excludedStats.days.isEmpty)
    try apply(.trash, to: ids)
    XCTAssertTrue(try current().allSatisfy { $0.trashedAt != nil })
    XCTAssertTrue(ReadingStatistics(rows: try current()).history.isEmpty)

    // Read while all entries are in Trash. They must not be recreated or reassigned.
    let second = try await ImportReview.download(store: store, monitor: monitor)
    XCTAssertTrue(second.preview.readings == first.preview.readings)
    XCTAssertEqual(second.newCount, 0)
    XCTAssertEqual(second.savedStatus, Array(repeating: "In Trash", count: count))
    XCTAssertTrue(second.owners.allSatisfy { $0 == nil })
    XCTAssertEqual(try second.save().importedCount, 0)
    XCTAssertEqual(Set(try current().map(\.id)), ids)
    XCTAssertTrue(
      try current().allSatisfy { $0.trashedAt != nil && $0.isExcluded && $0.profileID == nil })

    try apply(.restore, to: ids)
    XCTAssertTrue(try current().allSatisfy { $0.trashedAt == nil && $0.isExcluded })
    XCTAssertEqual(ReadingStatistics(rows: try current()).history.count, count)
    XCTAssertTrue(ReadingStatistics(rows: try current()).included.isEmpty)
    undo.undo()
    XCTAssertTrue(try current().allSatisfy { $0.trashedAt != nil && $0.isExcluded })
    undo.undo()
    XCTAssertTrue(try current().allSatisfy { $0.trashedAt == nil && $0.isExcluded })
    undo.undo()
    XCTAssertTrue(try current().allSatisfy { $0.trashedAt == nil && !$0.isExcluded })
    undo.undo()
    XCTAssertTrue(try current().allSatisfy { $0.profileID == other })
    undo.undo()
    XCTAssertTrue(try current().allSatisfy { $0.profileID == owner })
    for _ in 0..<5 { undo.redo() }
    XCTAssertTrue(
      try current().allSatisfy { $0.profileID == nil && $0.trashedAt == nil && $0.isExcluded })
    XCTAssertEqual(Set(try current().map(\.id)), ids)
    XCTAssertEqual(try current().count, count)
  }

  // Derive expected statistics directly from the downloaded records. Avoid printing health data.
  @MainActor
  private func verifyStatistics(_ rows: [StoredReading], against source: [MicrolifeKit.Measurement])
    throws
  {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    func day(_ stamp: String) throws -> Date {
      let digits = Array(stamp.utf8)
      guard digits.count == 10, digits.allSatisfy({ (48...57).contains($0) }) else {
        throw HistoryError.invalidTimestamp(record: 0)
      }
      func pair(_ i: Int) -> Int { Int(digits[i] - 48) * 10 + Int(digits[i + 1] - 48) }
      let parts = DateComponents(year: 2000 + pair(0), month: pair(2), day: pair(4))
      return try XCTUnwrap(calendar.date(from: parts))
    }
    let stats = ReadingStatistics(rows: rows)
    XCTAssertEqual(stats.history.count, source.count)
    XCTAssertEqual(stats.included.count, source.count)
    XCTAssertTrue(stats.history.map(\.timestamp) == source.map(\.timestamp).sorted(by: >))
    let n = Double(source.count)
    let average = try XCTUnwrap(stats.average)
    XCTAssertTrue(
      abs(average.systolic - Double(source.reduce(0) { $0 + $1.systolic }) / n) < 0.000001)
    XCTAssertTrue(
      abs(average.diastolic - Double(source.reduce(0) { $0 + $1.diastolic }) / n) < 0.000001)
    XCTAssertTrue(abs(average.pulse - Double(source.reduce(0) { $0 + $1.pulse }) / n) < 0.000001)
    for mode in [MeasurementMode.standard, .mam, .unknown] {
      XCTAssertEqual(stats.count(mode: mode), source.filter { $0.mode == mode }.count)
    }
    for status in [AFIBStatus.notScreened, .noAlert, .detected, .unknown] {
      XCTAssertEqual(stats.count(status: status), source.filter { $0.afibStatus == status }.count)
    }
    let grouped = try Dictionary(grouping: source, by: { try day($0.timestamp) })
    XCTAssertTrue(stats.days.map(\.date) == grouped.keys.sorted())
    for entry in stats.days {
      let records = try XCTUnwrap(grouped[entry.date])
      XCTAssertEqual(entry.count, records.count)
      let count = Double(records.count)
      XCTAssertTrue(
        abs(entry.average.systolic - Double(records.reduce(0) { $0 + $1.systolic }) / count)
          < 0.000001)
      XCTAssertTrue(
        abs(entry.average.diastolic - Double(records.reduce(0) { $0 + $1.diastolic }) / count)
          < 0.000001)
      XCTAssertTrue(
        abs(entry.average.pulse - Double(records.reduce(0) { $0 + $1.pulse }) / count) < 0.000001)
    }
    let firstDay = try XCTUnwrap(grouped.keys.sorted().first)
    let nextDay = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: firstDay))
    let range = firstDay...nextDay.addingTimeInterval(-1)
    let filtered = ReadingStatistics(rows: rows, range: range)
    XCTAssertEqual(filtered.included.count, grouped[firstDay]?.count)
    XCTAssertEqual(filtered.days.count, 1)
  }

  /// Separate opt-in because this test changes the connected monitor's clock.
  func testExplicitClockSync() throws {
    let environment = ProcessInfo.processInfo.environment
    try XCTSkipUnless(environment["MICROLIFE_CLOCK_WRITE"] == "A200_AFIB")
    let expected = try XCTUnwrap(environment["MICROLIFE_EXPECTED_COUNT"].flatMap(Int.init))
    let lead = try XCTUnwrap(Int(environment["MICROLIFE_MEASURED_LEAD"] ?? "0"))
    let before = try MonitorReader.readHistory()
    guard expected > 0, before.count == expected else {
      return XCTFail("Unexpected baseline count")
    }
    let original = try MonitorReader.readClock()
    print(
      "Baseline records:", before.count, "clock:", original, "Mac:",
      Date().description(with: .current))
    do {
      let verified = try MonitorReader.syncClock(compensatingLead: lead)
      print("Verified clock:", verified)
    } catch {
      XCTFail("Sync failed: \(error)")
    }
    let after = try MonitorReader.readHistory()
    XCTAssertEqual(after.count, before.count)
    let matches = zip(before, after).filter { $0.rawRecord == $1.rawRecord }.count
    print("Identical ordered raw records:", matches)
    XCTAssertEqual(matches, before.count)
    XCTAssertTrue(before == after)
    let readback = try MonitorReader.readClock()
    print("Independent readback:", readback, "Mac:", Date().description(with: .current))
    try ClockSync.verify(readback, at: Date(), in: .current)
  }
}
