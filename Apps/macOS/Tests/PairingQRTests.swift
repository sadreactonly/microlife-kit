import AppKit
import CoreImage
import XCTest

final class PairingQRTests: XCTestCase {
  func testMachineReadableQRCode() throws {
    let text = String(repeating: "Synthetic invitation 1234/+=", count: 9)
    let image = try XCTUnwrap(PairingQR.image(for: text))
    let bitmap = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil))
    let codes = detector.features(in: CIImage(cgImage: bitmap)).compactMap {
      $0 as? CIQRCodeFeature
    }
    XCTAssertEqual(codes.count, 1)
    XCTAssertEqual(codes.first?.messageString, text)
  }
}
