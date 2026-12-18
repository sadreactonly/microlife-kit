import Foundation
import XCTest

@testable import MicrolifePairing

final class PairingTests: XCTestCase {
  func testExpiryProofBindingAndMalformedCodes() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let mac = Data(repeating: 3, count: 32)
    let phone = Data(repeating: 7, count: 32)
    let invite = try Invitation(mac: mac, now: now)
    let scanned = try Invitation.scan(invite.code(), now: now)
    let proof = scanned.proof(phone: phone)
    XCTAssertTrue(invite.accepts(proof, phone: phone, now: now.addingTimeInterval(119)))
    XCTAssertFalse(invite.accepts(proof, phone: phone, now: now.addingTimeInterval(120)))
    XCTAssertFalse(invite.accepts(proof, phone: mac, now: now))
    XCTAssertFalse(invite.accepts(Data(), phone: phone, now: now))
    XCTAssertFalse(try Invitation(mac: mac, now: now).accepts(proof, phone: phone, now: now))
    XCTAssertThrowsError(try Invitation.scan(invite.code(), now: now.addingTimeInterval(120)))
    XCTAssertThrowsError(try Invitation.scan("https://example.org"))
    XCTAssertThrowsError(try Invitation.scan(String(repeating: " ", count: 513)))
  }

  @MainActor
  private func waitFor(
    _ mac: PairingController, _ phone: PairingController,
    until condition: () -> Bool
  ) async throws {
    for _ in 0..<160 {
      if condition() { return }
      try await Task.sleep(for: .milliseconds(50))
    }
    XCTFail("Timed out. Listener \(mac.status) / client \(phone.status)")
    throw PairFailure.invalid
  }

  @MainActor
  func testMutualTLSApprovalReplayReconnectAndRevocation() async throws {
    let a = "test." + UUID().uuidString
    let b = "test." + UUID().uuidString
    let mac = PairingController(label: a, loopback: true)
    let phone = PairingController(label: b, loopback: true)
    defer {
      mac.forget()
      phone.forget()
    }
    mac.host()
    try await waitFor(mac, phone) { mac.qr != nil }
    let qr = try XCTUnwrap(mac.qr)
    phone.connect(code: qr, port: try XCTUnwrap(mac.port))
    try await waitFor(mac, phone) { mac.pending }
    XCTAssertNil(mac.qr)
    XCTAssertFalse(phone.paired)
    XCTAssertFalse(mac.paired)
    XCTAssertTrue(mac.fingerprint != nil && mac.fingerprint == phone.fingerprint)
    mac.approve()
    try await waitFor(mac, phone) { !mac.busy && !phone.busy }
    XCTAssertTrue(mac.paired && phone.paired)
    let reopened = PairingController(label: b, loopback: true)
    defer { reopened.stop() }
    reopened.refresh()
    XCTAssertTrue(reopened.paired)
    reopened.join(qr)
    XCTAssertFalse(reopened.busy)
    mac.host()
    try await waitFor(mac, reopened) { mac.port != nil }
    reopened.connect(code: nil, port: mac.port)
    try await waitFor(mac, reopened) { !mac.busy && !reopened.busy }
    XCTAssertEqual(reopened.status, "Secure connection verified.")
    // A second phone holding a copy of the original QR cannot replace a trusted client.
    let stranger = PairingController(label: "test." + UUID().uuidString, loopback: true)
    defer { stranger.forget() }
    mac.host()
    try await waitFor(mac, stranger) { mac.port != nil }
    stranger.connect(code: qr, port: mac.port)
    try await waitFor(mac, stranger) { !mac.busy }
    XCTAssertFalse(mac.pending || stranger.paired)
    XCTAssertNotEqual(mac.status, "Secure connection verified.")
    stranger.stop()
    mac.forget()
    XCTAssertFalse(mac.paired)
    mac.host()
    try await waitFor(mac, reopened) { mac.qr != nil }
    reopened.connect(code: nil, port: mac.port)
    try await waitFor(mac, reopened) { !reopened.busy }
    XCTAssertNotEqual(reopened.status, "Secure connection verified.")
    XCTAssertFalse(mac.pending || mac.paired)
  }

  @MainActor
  func testCancelledApprovalCannotBeReplayed() async throws {
    let mac = PairingController(label: "test." + UUID().uuidString, loopback: true)
    let phone = PairingController(label: "test." + UUID().uuidString, loopback: true)
    defer {
      mac.forget()
      phone.forget()
    }
    mac.host()
    try await waitFor(mac, phone) { mac.qr != nil }
    let old = try XCTUnwrap(mac.qr)
    phone.connect(code: old, port: mac.port)
    try await waitFor(mac, phone) { mac.pending }
    mac.stop()
    try await waitFor(mac, phone) { !phone.busy }
    XCTAssertFalse(mac.paired || phone.paired)
    mac.host()
    try await waitFor(mac, phone) { mac.qr != nil }
    for _ in 0..<3 {
      phone.connect(code: old, port: try XCTUnwrap(mac.port))
      try await waitFor(mac, phone) { !phone.busy }
      XCTAssertFalse(mac.pending || mac.paired || phone.paired)
    }
    XCTAssertFalse(mac.busy)
  }

  @MainActor
  func testLocalBonjourSync() async throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["MICROLIFE_BONJOUR"] == "1",
      "Opt in to a temporary local service advertisement")
    let mac = PairingController(label: "test." + UUID().uuidString, loopback: false)
    let phone = PairingController(label: "test." + UUID().uuidString, loopback: false)
    defer {
      mac.forget()
      phone.forget()
    }
    mac.host()
    try await waitFor(mac, phone) { mac.qr != nil }
    phone.join(try XCTUnwrap(mac.qr))
    try await waitFor(mac, phone) { mac.pending }
    guard let fingerprint = phone.fingerprint, fingerprint == mac.fingerprint else {
      return XCTFail("Unexpected client")
    }
    mac.approve()
    try await waitFor(mac, phone) { !mac.busy && !phone.busy }
    XCTAssertTrue(mac.paired && phone.paired)
    let peer = try mac.peerID()
    var requested = false
    mac.hostSync(
      peer: peer,
      prepare: { cursor in
        XCTAssertNil(cursor)
        requested = true
        return nil
      }, acknowledge: { _ in XCTFail("Unexpected receipt") })
    try await waitFor(mac, phone) { mac.port != nil }
    phone.syncPhone(
      cursor: { _ in nil },
      apply: { _, _ in
        XCTFail("Unexpected data")
        throw PairFailure.invalid
      })
    try await waitFor(mac, phone) { !mac.busy && !phone.busy }
    XCTAssertTrue(requested)
    XCTAssertEqual(phone.status, "Already up to date.")
  }

  @MainActor
  func testAppLifetimeServiceSurvivesTestsMissingConsentAndRepeatSync() async throws {
    let mac = PairingController(label: "test." + UUID().uuidString, loopback: true)
    let phone = PairingController(label: "test." + UUID().uuidString, loopback: true)
    defer {
      mac.forget()
      phone.forget()
    }
    mac.host()
    try await waitFor(mac, phone) { mac.qr != nil }
    phone.connect(code: try XCTUnwrap(mac.qr), port: mac.port)
    try await waitFor(mac, phone) { mac.pending }
    guard mac.fingerprint != nil, mac.fingerprint == phone.fingerprint else {
      throw PairFailure.invalid
    }
    mac.approve()
    try await waitFor(mac, phone) { !mac.busy && !phone.busy }
    var allowed = false
    var requests = 0
    mac.serve(peer: try mac.peerID()) { _ in
      requests += 1
      guard allowed else { throw PairingController.SyncUnavailable.profileRequired }
      return nil
    } acknowledge: { _ in
      XCTFail("Unexpected save")
    }
    try await waitFor(mac, phone) { mac.serving }
    let port = try XCTUnwrap(mac.port)
    phone.connect(code: nil, port: port)
    try await waitFor(mac, phone) { !phone.busy }
    XCTAssertEqual(phone.status, "Secure connection verified.")
    XCTAssertEqual(requests, 0)
    for enabled in [false, true, true, false] {
      allowed = enabled
      phone.syncPhone(
        port: port, cursor: { _ in nil },
        apply: { _, _ in
          XCTFail("Unexpected data")
          throw PairFailure.invalid
        })
      try await waitFor(mac, phone) { !phone.busy }
      XCTAssertEqual(phone.needsProfile, !enabled)
      if enabled { XCTAssertEqual(phone.status, "Already up to date.") }
      XCTAssertTrue(mac.serving)
      XCTAssertEqual(mac.port, port)
    }
    XCTAssertEqual(requests, 4)
    XCTAssertNotNil(mac.lastCheck)
    mac.forget()
    XCTAssertFalse(mac.serving)
    XCTAssertNil(mac.port)
  }
}
