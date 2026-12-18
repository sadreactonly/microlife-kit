import Foundation
import MicrolifeKit
import XCTest

final class ArchiveReadingTests: XCTestCase {
  private func row(_ stamp: String, value: Int = 120, excluded: Bool = false, trash: Bool = false)
    throws -> ArchiveReading
  {
    try ArchiveReading(
      id: UUID(), profileID: nil, timestamp: stamp, systolic: value,
      diastolic: 80, pulse: 70, mode: .standard, afibStatus: .notScreened,
      isExcluded: excluded, isTrashed: trash)
  }

  func testWallTimeAndValueBounds() throws {
    for stamp in ["", "240229235", "24022923590", "2302292359", "2402292400", "24022923٠٠"] {
      XCTAssertThrowsError(try row(stamp))
    }
    XCTAssertEqual(ArchiveReading.monitorTime(try row("2402292359").timestamp), "2024-02-29  23:59")
    for value in [-1, 1024] { XCTAssertThrowsError(try row("2402292359", value: value)) }
    XCTAssertNoThrow(try row("2402292359", value: 1023))
  }

  func testOccurrenceIdentityAndVisibility() throws {
    let stamp = "2402292359"
    XCTAssertNotEqual(try row(stamp), try row(stamp))
    XCTAssertTrue(try row(stamp).includedInStatistics)
    XCTAssertFalse(try row(stamp, excluded: true).includedInStatistics)
    XCTAssertFalse(try row(stamp, trash: true).includedInStatistics)
  }
}
