import CryptoKit
import Foundation
import MicrolifePairing
import Security
import XCTest

final class IdentityTests: XCTestCase {
  func testIdentityPersistsAndRemovalRotatesPin() throws {
    let label = "test." + UUID().uuidString
    defer { try? PairIdentity.remove(label: label) }
    let first = try PairIdentity.load(label: label)
    let second = try PairIdentity.load(label: label)
    XCTAssertEqual(first.pin, second.pin)
    XCTAssertEqual(first.pin.count, 32)
    var cert: SecCertificate?
    XCTAssertEqual(SecIdentityCopyCertificate(first.identity, &cert), errSecSuccess)
    let certificate = try XCTUnwrap(cert)
    XCTAssertTrue(PairIdentity.isCurrent(certificate))
    XCTAssertEqual(first.pin, Data(SHA256.hash(data: SecCertificateCopyData(certificate) as Data)))
    var privateKey: SecKey?
    XCTAssertEqual(SecIdentityCopyPrivateKey(first.identity, &privateKey), errSecSuccess)
    XCTAssertNotNil(privateKey)
    let other = "test." + UUID().uuidString
    defer { try? PairIdentity.remove(label: other) }
    let untouched = try PairIdentity.load(label: other)
    try PairIdentity.remove(label: label)
    XCTAssertTrue(try PairIdentity.load(label: other).pin == untouched.pin)
    let third = try PairIdentity.load(label: label)
    XCTAssertNotEqual(first.pin, third.pin)
  }
}
