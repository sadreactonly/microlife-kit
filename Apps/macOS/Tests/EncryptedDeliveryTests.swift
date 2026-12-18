import Foundation
import MicrolifeKit
import MicrolifeSync
import XCTest

@testable import MicrolifePairing

/// Use the full TLS state machine on loopback. Never write measurements to test logs.
@MainActor
final class EncryptedDelivery {
  private let mac = PairingController(label: "test." + UUID().uuidString, loopback: true)
  private let phone = PairingController(label: "test." + UUID().uuidString, loopback: true)
  private let receiver: PhoneStore
  private let store: ProfileStore
  private let owner: UUID
  private var requested = false
  private var confirmed = false

  init(store: ProfileStore, owner: UUID) throws {
    self.store = store
    self.owner = owner
    self.receiver = try PhoneStore(inMemory: true)
  }

  func close() {
    mac.forget()
    phone.forget()
  }

  private func wait(_ condition: () -> Bool) async throws {
    for _ in 0..<200 {
      if condition() { return }
      try await Task.sleep(for: .milliseconds(50))
    }
    XCTFail("Sync timed out. Mac \(mac.status) / phone \(phone.status)")
    throw TransferError.invalidFormat
  }

  func pair() async throws {
    mac.host()
    try await wait { mac.qr != nil }
    phone.connect(code: try XCTUnwrap(mac.qr), port: try XCTUnwrap(mac.port))
    try await wait { mac.pending }
    guard let fingerprint = phone.fingerprint, fingerprint == mac.fingerprint else {
      throw TransferError.invalidOwner
    }
    mac.approve()
    try await wait { !mac.busy && !phone.busy }
    XCTAssertTrue(mac.paired && phone.paired)
    let peer = try mac.peerID()
    try store.setSharing(true, peer: peer, profileID: owner)
    mac.serve(peer: peer) { [weak self, store] cursor in
      self?.requested = true
      guard let profile = try store.sharedProfile(peer: peer) else {
        throw PairingController.SyncUnavailable.profileRequired
      }
      let preview = try store.deliveryPreview(peer: peer, profileID: profile)
      return try store.prepareDelivery(preview, peer: peer, cursor: cursor)
    } acknowledge: { [weak self, store] receipt in
      try store.acknowledgeDelivery(peer: peer, receipt: receipt)
      self?.confirmed = true
    }
    try await wait { mac.serving }
  }

  enum Interruption { case none, beforeSave, afterSave, recover }
  func sync(expected: [StoredReading], changes: Bool, interrupt: Interruption = .none) async throws
  {
    var applied = false
    requested = false
    confirmed = false
    phone.syncPhone(
      port: try XCTUnwrap(mac.port),
      cursor: { [receiver] in
        try receiver.syncReceipt(peer: $0)
      },
      apply: { [receiver] bytes, id in
        if interrupt == .beforeSave { throw TransferError.invalidFormat }
        let result = try receiver.acceptDelivery(bytes, peer: id)
        applied = true
        if interrupt == .afterSave { throw TransferError.invalidFormat }
        return result
      })
    try await wait { !phone.busy }
    XCTAssertTrue(mac.serving)
    XCTAssertTrue(requested)
    XCTAssertEqual(confirmed, changes && interrupt == .none)
    XCTAssertEqual(applied, changes && (interrupt == .none || interrupt == .afterSave))
    if interrupt == .none {
      let status = changes ? "Sync complete." : "Already up to date."
      XCTAssertEqual(mac.status, status)
      XCTAssertEqual(phone.status, status)
    }
    let saved = try receiver.load().sorted { $0.id.uuidString < $1.id.uuidString }
    let original = try expected.map { try $0.archiveReading() }.sorted {
      $0.id.uuidString < $1.id.uuidString
    }
    XCTAssertEqual(saved.count, original.count)
    XCTAssertTrue(saved == original)
  }
}
