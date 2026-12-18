import Foundation
import XCTest

final class HealthTimeTests: XCTestCase {
  func testUTCAndLeapDay() {
    let utc = TimeZone(secondsFromGMT: 0)!
    XCTAssertEqual(
      HealthTime.resolve("2402291234", zone: utc), Date(timeIntervalSince1970: 1_709_210_040))
    XCTAssertNotNil(HealthTime.resolve("9912312359", zone: utc))
    XCTAssertNil(HealthTime.resolve("2302291234", zone: utc))
    XCTAssertNil(HealthTime.resolve("2413322460", zone: utc))
    XCTAssertNil(HealthTime.resolve("24022912", zone: utc))
    XCTAssertNil(HealthTime.resolve("２４０２２９１２３４", zone: utc))
    XCTAssertNil(HealthTime.resolve("24022912x4", zone: utc))
  }

  func testDaylightSavingGapAndOverlap() {
    let zone = TimeZone(identifier: "Europe/Belgrade")!
    XCTAssertNil(HealthTime.resolve("2603290230", zone: zone))
    XCTAssertNil(HealthTime.resolve("2610250230", zone: zone))
    XCTAssertNotNil(HealthTime.resolve("2603290130", zone: zone))
    XCTAssertNotNil(HealthTime.resolve("2603290330", zone: zone))
    XCTAssertNotNil(HealthTime.resolve("2610250130", zone: zone))
    XCTAssertNotNil(HealthTime.resolve("2610250330", zone: zone))
  }

  func testFixedHalfHourOffset() {
    let zone = TimeZone(secondsFromGMT: 19_800)!
    let utc = TimeZone(secondsFromGMT: 0)!
    let local = HealthTime.resolve("2606171200", zone: zone)
    let reference = HealthTime.resolve("2606171200", zone: utc)
    XCTAssertEqual(reference?.timeIntervalSince(local!), 19_800)
  }
}
