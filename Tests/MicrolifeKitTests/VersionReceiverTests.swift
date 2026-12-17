import MicrolifeKit
import XCTest

final class VersionReceiverTests: XCTestCase {
  private func version(_ code: String) -> [UInt8] {
    let body = Array("000000\(code)00".utf8)
    return [6] + body + Array(String(format: "%02X", body.reduce(UInt8(0), &+)).utf8)
  }

  func testCapabilityRequiresCompleteVersion() throws {
    XCTAssertEqual(VersionReceiver.request, [4, 0x12, 0x16, 0x18, 0x3e])
    for code in ["41", "42", "43", "44", "40", "45", "33", "XX"] {
      var receiver = VersionReceiver()
      let bytes = version(code)
      for byte in bytes.dropLast() {
        XCTAssertNil(try receiver.append(report: [1, byte]))
      }
      XCTAssertFalse(receiver.supportsClockWrite)
      let expected: RhythmCapability = ["41", "42", "43", "44"].contains(code) ? .afib : .unknown
      XCTAssertEqual(try receiver.append(report: [1, try XCTUnwrap(bytes.last)]), expected)
      XCTAssertEqual(receiver.supportsClockWrite, code == "43")
    }
  }

  func testRejectsInvalidVersion() {
    let bytes = version("43")
    var corrupt = bytes
    corrupt[8] = 52
    for report in [[13] + corrupt, [13, 0] + bytes.dropFirst(), [14] + bytes + [0], [12] + bytes] {
      var receiver = VersionReceiver()
      XCTAssertThrowsError(try receiver.append(report: report))
    }
  }
}
