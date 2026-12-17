import Foundation
import XCTest

@testable import MicrolifeKit

final class ClockTests: XCTestCase {
  func testFragmentedClock() throws {
    let body = Array("02292420040506".utf8) + Array(repeating: UInt8(48), count: 70)
    let checksum = String(format: "%02X", body.reduce(UInt8(0), &+))
    let frame = [6] + body + Array(checksum.utf8)
    var receiver = ClockReceiver()
    for byte in frame.dropLast() {
      XCTAssertNil(try receiver.append(report: [1, byte]))
    }
    let time = try receiver.append(report: [1, frame.last!])
    XCTAssertEqual(
      time, DateComponents(year: 2024, month: 2, day: 29, hour: 4, minute: 5, second: 6))
    var bad = ClockReceiver()
    XCTAssertNil(try bad.append(report: [40] + frame.prefix(40)))
    XCTAssertThrowsError(try bad.append(report: [47] + frame.dropFirst(40).dropLast() + [0]))
  }

  func testInvalidClock() {
    for invalid in ["02292320040506", "01012420240000", "01012419000000", "0101242000000X"] {
      XCTAssertThrowsError(try ClockCodec.decode(Array(invalid.utf8)))
    }
  }

  func testOfflineVendorPayloads() throws {
    let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2024-02-28T23:05:06Z"))
    let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 18000))
    XCTAssertEqual(
      try ClockCodec.payloads(for: date, in: zone),
      ["0229242", "0040506", "000F8"].map { Array($0.utf8) })
    XCTAssertThrowsError(
      try ClockCodec.payloads(for: Date(timeIntervalSince1970: 0), in: .gmt))
  }

  func testSyncHandshakeAndReports() throws {
    let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2024-02-29T04:05:06Z"))
    XCTAssertEqual(ClockSync.request, [4, 18, 22, 24, 39])
    for ack in [[], [6], [1, 21], [2, 6, 6]] as [[UInt8]] {
      XCTAssertThrowsError(try ClockSync.reports(after: ack, at: date, in: .gmt))
    }
    XCTAssertEqual(
      try ClockSync.reports(after: [1, 6], at: date, in: .gmt),
      [[7] + Array("0229242".utf8), [7] + Array("0040506".utf8), [5] + Array("000F8".utf8)])
  }

  func testVerificationAcrossMidnight() throws {
    let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2025-01-01T00:00:02Z"))
    let time = try ClockCodec.decode(Array("12312420235959".utf8))
    XCTAssertNoThrow(try ClockSync.verify(time, at: date, in: .gmt))
    XCTAssertThrowsError(try ClockSync.verify(time, at: date.addingTimeInterval(1), in: .gmt))
    XCTAssertThrowsError(try ClockSync.verify(time, at: date, in: TimeZone(secondsFromGMT: 3600)!))
  }

  func testMeasuredLeadRequiresSeparateCorrection() throws {
    let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2024-02-29T23:59:55Z"))
    for lead in [3, 4, 9, 15, 16] {
      var utc = Calendar(identifier: .gregorian)
      utc.timeZone = .gmt
      let clock = utc.dateComponents(
        [.year, .month, .day, .hour, .minute, .second], from: now.addingTimeInterval(Double(lead)))
      if lead == 3 {
        XCTAssertNoThrow(try ClockSync.verify(clock, at: now, in: .gmt))
      } else {
        XCTAssertThrowsError(try ClockSync.verify(clock, at: now, in: .gmt)) {
          XCTAssertEqual(
            $0 as? MonitorClockError, lead <= 15 ? .ahead(seconds: lead) : .unverifiedWrite)
        }
      }
    }
  }
}
