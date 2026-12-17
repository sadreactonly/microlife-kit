import Foundation
import XCTest

final class ArchiveFilterTests: XCTestCase {
  func testInclusivePresetsAndLocalCalendar() throws {
    let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2024-03-01T00:30:00Z"))
    let today = ArchivePeriod.today(
      now: instant, zone: try XCTUnwrap(TimeZone(secondsFromGMT: -3600)))
    XCTAssertEqual(today, ReadingStatistics.wallTime("2402290000"))
    let custom = today...today
    XCTAssertNil(ArchivePeriod.all.range(today: today, custom: custom))
    XCTAssertEqual(ArchivePeriod.custom.range(today: today, custom: custom), custom)
    for (period, n) in [(ArchivePeriod.week, 7), (.month, 30), (.quarter, 90)] {
      let range = try XCTUnwrap(period.range(today: today, custom: custom))
      XCTAssertEqual(range.upperBound, today)
      XCTAssertEqual(range.upperBound.timeIntervalSince(range.lowerBound), Double(n - 1) * 86400)
    }
  }
}
