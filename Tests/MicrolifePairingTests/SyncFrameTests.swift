import Foundation
import MicrolifeSync
import XCTest

@testable import MicrolifePairing

final class SyncFrameTests: XCTestCase {
  func testBoundedBigEndianFrames() throws {
    let bytes = SyncFrame.encode(Data(repeating: 17, count: 257))
    XCTAssertEqual(Array(bytes.prefix(4)), [0, 0, 1, 1])
    XCTAssertEqual(try SyncFrame.length(bytes.prefix(4), limit: 512), 257)
    XCTAssertEqual(try SyncFrame.length(SyncFrame.encode(Data()), limit: 512), 0)
    XCTAssertThrowsError(try SyncFrame.length(bytes.prefix(3), limit: 512))
    XCTAssertThrowsError(try SyncFrame.length(Data([0, 0, 2, 1]), limit: 512))
    XCTAssertThrowsError(
      try SyncFrame.length(Data([255, 255, 255, 255]), limit: SyncFrame.maximum))
  }

  func testInvalidReceipts() throws {
    for (revision, count) in [(0, 32), (-1, 32), (1, 31), (1, 33)] {
      let receipt = SyncReceipt(
        sourceID: UUID(), profileID: UUID(), revision: revision, digest: Data(count: count))
      XCTAssertThrowsError(try SyncFrame.receipt(JSONEncoder().encode(receipt)))
    }
    XCTAssertThrowsError(try SyncFrame.receipt(Data()))
  }
}
