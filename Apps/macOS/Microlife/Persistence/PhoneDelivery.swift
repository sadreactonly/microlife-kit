import CryptoKit
import Foundation
import MicrolifeKit
import MicrolifeSync
import SwiftData

@Model
final class PhoneDeliveryJournal {
  @Attribute(.unique) var peer: String
  var sourceID: UUID
  var profileID: UUID
  var revision: Int
  var digest: Data?
  var confirmed: Data?
  var sharingEnabled: Bool?
  var lastSync: Date?
  var pending: Data?
  var pendingSnapshot: Data?
  var pendingDigest: Data?

  init(peer: String, profileID: UUID) {
    self.peer = peer
    self.sourceID = UUID()
    self.profileID = profileID
    self.revision = 0
  }
}

enum PhoneDeliveryError: LocalizedError {
  case invalidPeer, differentProfile, invalidCursor, changed, exhausted

  var errorDescription: String? {
    switch self {
    case .invalidPeer: return "Pair an iPhone before synchronizing."
    case .differentProfile:
      return "This iPhone is already bound to a different profile. Forget the pairing to change it."
    case .invalidCursor:
      return "The iPhone and Mac have different sync histories. Review the pairing before retrying."
    case .changed: return "The archive changed. Review the updated counts and try again."
    case .exhausted: return "The sync revision limit was reached."
    }
  }
}

struct DeliveryPreview {
  let profileID: UUID
  let inserts: Int
  let updates: Int
  let removals: Int
  let lastSync: Date?
  let retry: Bool
  fileprivate let fingerprint: Data
}

@MainActor
extension ProfileStore {
  private func deliveryJournal(peer: Data) throws -> PhoneDeliveryJournal? {
    guard peer.count == 32 else { throw PhoneDeliveryError.invalidPeer }
    let key = peer.base64EncodedString()
    return try context.fetch(
      FetchDescriptor<PhoneDeliveryJournal>(
        predicate: #Predicate { $0.peer == key })
    ).first
  }

  func deliveryProfile(peer: Data) throws -> UUID? {
    try deliveryJournal(peer: peer)?.profileID
  }

  func sharedProfile(peer: Data) throws -> UUID? {
    guard let journal = try deliveryJournal(peer: peer), journal.sharingEnabled == true,
      profiles.contains(where: { $0.id == journal.profileID })
    else { return nil }
    return journal.profileID
  }

  func setSharing(_ enabled: Bool, peer: Data, profileID: UUID) throws {
    let existing = try deliveryJournal(peer: peer)
    if let existing, existing.profileID != profileID { throw PhoneDeliveryError.differentProfile }
    guard profiles.contains(where: { $0.id == profileID }) else {
      throw ProfileStoreError.missingProfile
    }
    let journal =
      existing ?? PhoneDeliveryJournal(peer: peer.base64EncodedString(), profileID: profileID)
    journal.sharingEnabled = enabled
    if existing == nil { context.insert(journal) }
    try saveDelivery()
  }

  // Store complete snapshots using the same validated wire representation as the receiver.
  private func deliverySnapshot(profileID: UUID, sourceID: UUID) throws -> Data {
    let snapshot = try transferSnapshot(sourceID: sourceID, profileID: profileID)
    guard let batch = try snapshot.changes(since: nil, revision: 1) else {
      throw PhoneDeliveryError.invalidCursor
    }
    return try batch.encoded()
  }

  private func deliveryHash(_ bytes: Data) -> Data { Data(SHA256.hash(data: bytes)) }

  private func deliveryFingerprint(profileID: UUID) throws -> Data {
    // Fixed source identifier makes the fingerprint stable before a journal is created.
    let zero = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
    return try deliveryHash(deliverySnapshot(profileID: profileID, sourceID: zero))
  }

  func deliveryPreview(peer: Data, profileID: UUID) throws -> DeliveryPreview {
    let journal = try deliveryJournal(peer: peer)
    if let journal, journal.profileID != profileID { throw PhoneDeliveryError.differentProfile }
    let source = journal?.sourceID ?? UUID()
    let snapshot = try deliverySnapshot(profileID: profileID, sourceID: source)
    let current = try TransferBatch.decode(snapshot)
    let previous = try journal?.confirmed.map { try TransferBatch.decode($0) }
    let old = Dictionary(
      uniqueKeysWithValues: (previous?.upserts ?? []).map { ($0.reading.id, $0) })
    let new = Dictionary(uniqueKeysWithValues: current.upserts.map { ($0.reading.id, $0) })
    let inserts = new.keys.filter { old[$0] == nil }.count
    let updates = new.keys.filter { old[$0] != nil && old[$0] != new[$0] }.count
    let removals = old.keys.filter { new[$0] == nil }.count
    return try DeliveryPreview(
      profileID: profileID, inserts: inserts, updates: updates,
      removals: removals, lastSync: journal?.lastSync, retry: journal?.pending != nil,
      fingerprint: deliveryFingerprint(profileID: profileID))
  }

  private func saveDelivery() throws {
    do { try context.save() } catch {
      context.rollback()
      throw error
    }
  }

  private func confirmDelivery(_ journal: PhoneDeliveryJournal, receipt: SyncReceipt) throws {
    guard receipt.sourceID == journal.sourceID, receipt.profileID == journal.profileID,
      journal.revision < Int.max, receipt.revision == journal.revision + 1,
      receipt.digest == journal.pendingDigest, let snapshot = journal.pendingSnapshot,
      journal.pending != nil
    else { throw PhoneDeliveryError.invalidCursor }
    journal.confirmed = snapshot
    journal.revision = receipt.revision
    journal.digest = receipt.digest
    journal.lastSync = Date()
    journal.pending = nil
    journal.pendingSnapshot = nil
    journal.pendingDigest = nil
  }

  func prepareDelivery(_ preview: DeliveryPreview, peer: Data, cursor: SyncReceipt?) throws -> Data?
  {
    guard try deliveryFingerprint(profileID: preview.profileID) == preview.fingerprint else {
      throw PhoneDeliveryError.changed
    }
    if let cursor, let journal = try deliveryJournal(peer: peer),
      journal.revision < Int.max, cursor.sourceID == journal.sourceID,
      cursor.profileID == journal.profileID, cursor.revision == journal.revision + 1,
      cursor.digest == journal.pendingDigest, journal.pending != nil
    {
      try confirmDelivery(journal, receipt: cursor)
      try saveDelivery()
      throw PhoneDeliveryError.changed
    }
    do {
      return try prepareReviewedDelivery(preview, peer: peer, cursor: cursor)
    } catch {
      context.rollback()
      throw error
    }
  }

  private func prepareReviewedDelivery(_ preview: DeliveryPreview, peer: Data, cursor: SyncReceipt?)
    throws -> Data?
  {
    let existing = try deliveryJournal(peer: peer)
    if let existing, existing.profileID != preview.profileID {
      throw PhoneDeliveryError.differentProfile
    }
    if existing == nil, cursor != nil { throw PhoneDeliveryError.invalidCursor }
    let journal =
      existing
      ?? PhoneDeliveryJournal(peer: peer.base64EncodedString(), profileID: preview.profileID)
    if let cursor {
      guard cursor.sourceID == journal.sourceID, cursor.profileID == journal.profileID,
        cursor.revision == journal.revision, cursor.digest == journal.digest
      else { throw PhoneDeliveryError.invalidCursor }
    } else if journal.revision != 0 {
      throw PhoneDeliveryError.invalidCursor
    }
    guard journal.revision < Int.max else { throw PhoneDeliveryError.exhausted }
    let full = try deliverySnapshot(profileID: preview.profileID, sourceID: journal.sourceID)
    let current = try TransferBatch.decode(full)
    let previous = try journal.confirmed.map { bytes in
      let batch = try TransferBatch.decode(bytes)
      return try TransferSnapshot(
        sourceID: journal.sourceID, profileID: journal.profileID, records: batch.upserts)
    }
    let snapshot = try TransferSnapshot(
      sourceID: journal.sourceID, profileID: journal.profileID, records: current.upserts)
    let batch = try snapshot.changes(since: previous, revision: journal.revision + 1)
    if let batch {
      let payload = try batch.encoded()
      journal.pending = payload
      journal.pendingSnapshot = full
      journal.pendingDigest = deliveryHash(payload)
      if existing == nil { context.insert(journal) }
      try saveDelivery()
      return payload
    }
    journal.pending = nil
    journal.pendingSnapshot = nil
    journal.pendingDigest = nil
    if existing != nil { try saveDelivery() }
    return nil
  }

  func acknowledgeDelivery(peer: Data, receipt: SyncReceipt) throws {
    guard let journal = try deliveryJournal(peer: peer) else {
      throw PhoneDeliveryError.invalidCursor
    }
    if receipt.sourceID == journal.sourceID, receipt.profileID == journal.profileID,
      receipt.revision == journal.revision, receipt.digest == journal.digest
    {
      return
    }
    try confirmDelivery(journal, receipt: receipt)
    try saveDelivery()
  }
}
