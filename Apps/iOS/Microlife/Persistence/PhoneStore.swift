import CryptoKit
import Foundation
import MicrolifeKit
import MicrolifeSync
import SwiftData

@Model
final class PhoneStoredReading {
  @Attribute(.unique) var id: UUID
  var profileID: UUID
  var monitorID: UUID?
  var timestamp: String
  var systolic: Int
  var diastolic: Int
  var pulse: Int
  var mode: String
  var afibStatus: String
  var isExcluded: Bool
  var isTrashed: Bool

  init(_ reading: ArchiveReading, profileID: UUID, monitorID: UUID? = nil) {
    id = reading.id
    self.profileID = profileID
    self.monitorID = monitorID
    timestamp = reading.timestamp
    systolic = reading.systolic
    diastolic = reading.diastolic
    pulse = reading.pulse
    mode = reading.mode.rawValue
    afibStatus = reading.afibStatus.rawValue
    isExcluded = reading.isExcluded
    isTrashed = reading.isTrashed
  }

  func update(from reading: ArchiveReading) {
    timestamp = reading.timestamp
    systolic = reading.systolic
    diastolic = reading.diastolic
    pulse = reading.pulse
    mode = reading.mode.rawValue
    afibStatus = reading.afibStatus.rawValue
    isExcluded = reading.isExcluded
    isTrashed = reading.isTrashed
  }

  func value() throws -> ArchiveReading {
    guard let mode = MeasurementMode(rawValue: mode),
      let status = AFIBStatus(rawValue: afibStatus)
    else { throw PhoneStoreError.invalidStoredReading }
    return try ArchiveReading(
      id: id, profileID: profileID, timestamp: timestamp, systolic: systolic,
      diastolic: diastolic, pulse: pulse, mode: mode, afibStatus: status,
      isExcluded: isExcluded, isTrashed: isTrashed)
  }
}

@Model
final class PhoneSyncCursor {
  @Attribute(.unique) var key: String
  var sourceID: UUID
  var profileID: UUID
  var revision: Int
  var digest: Data
  var peer: Data?
  var lastSync: Date?
  var healthJournal: Data?

  init(sourceID: UUID, profileID: UUID, revision: Int, digest: Data) {
    key = "primary"
    self.sourceID = sourceID
    self.profileID = profileID
    self.revision = revision
    self.digest = digest
  }
}

enum PhoneStoreError: LocalizedError, Equatable {
  case missingOrMixedProfile
  case differentProfile
  case conflictingReading
  case invalidStoredReading
  case syncBound
  case differentSource
  case invalidRevision
  case conflictingRetry
  case existingUnboundArchive
  case differentPeer
  case noSyncedCopy

  var errorDescription: String? {
    switch self {
    case .missingOrMixedProfile: return "The archive must belong to one profile."
    case .differentProfile: return "This archive belongs to a different profile."
    case .conflictingReading: return "The archive contains conflicting reading identifiers."
    case .invalidStoredReading: return "A stored reading could not be decoded."
    case .syncBound: return "Use a versioned transfer to update this archive."
    case .differentSource: return "This transfer belongs to a different source."
    case .invalidRevision: return "The transfer revision is out of sequence."
    case .conflictingRetry: return "The same revision contains different transfer data."
    case .existingUnboundArchive: return "An existing archive cannot be bound automatically."
    case .differentPeer:
      return "This archive belongs to another paired Mac. Keep the original pairing to sync."
    case .noSyncedCopy:
      return "There is no synced copy to remove."
    }
  }
}

@MainActor
final class PhoneStore {
  private let container: ModelContainer
  private let context: ModelContext

  init(inMemory: Bool = false, directory: URL? = nil) throws {
    let schema = Schema([PhoneStoredReading.self, PhoneSyncCursor.self])
    let configuration: ModelConfiguration
    if inMemory {
      configuration = ModelConfiguration(
        "Phone", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    } else {
      let folder: URL
      if let directory {
        folder = directory
      } else {
        let support = try FileManager.default.url(
          for: .applicationSupportDirectory, in: .userDomainMask,
          appropriateFor: nil, create: true)
        folder = support.appendingPathComponent("Microlife", isDirectory: true)
      }
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      var protectedFolder = folder
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try protectedFolder.setResourceValues(values)
      #if os(iOS)
        // SQLite and its sidecars inherit the directory's protection.
        try FileManager.default.setAttributes(
          [.protectionKey: FileProtectionType.complete], ofItemAtPath: folder.path)
      #endif
      configuration = ModelConfiguration(
        "Phone", schema: schema, url: folder.appendingPathComponent("Phone.store"),
        cloudKitDatabase: .none)
    }
    let container = try ModelContainer(for: schema, configurations: [configuration])
    self.container = container
    self.context = ModelContext(container)
    context.autosaveEnabled = false
  }

  func save(_ readings: [ArchiveReading]) throws {
    guard try cursor() == nil else { throw PhoneStoreError.syncBound }
    guard let first = readings.first else { return }
    guard let owner = first.profileID, readings.allSatisfy({ $0.profileID == owner }) else {
      throw PhoneStoreError.missingOrMixedProfile
    }
    var incoming: [UUID: ArchiveReading] = [:]
    for reading in readings {
      if let previous = incoming[reading.id], previous != reading {
        throw PhoneStoreError.conflictingReading
      }
      incoming[reading.id] = reading
    }
    let existing = try context.fetch(FetchDescriptor<PhoneStoredReading>())
    guard existing.allSatisfy({ $0.profileID == owner }) else {
      throw PhoneStoreError.differentProfile
    }
    let byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
    do {
      for reading in incoming.values {
        if let row = byID[reading.id] {
          row.update(from: reading)
        } else {
          context.insert(PhoneStoredReading(reading, profileID: owner))
        }
      }
      try context.save()
    } catch {
      context.rollback()
      throw error
    }
  }

  private func cursor() throws -> PhoneSyncCursor? {
    let cursors = try context.fetch(FetchDescriptor<PhoneSyncCursor>())
    guard cursors.count <= 1 else { throw PhoneStoreError.invalidRevision }
    return cursors.first
  }

  /// Apply a validated, ordered batch and its cursor in one SwiftData transaction.
  /// The caller supplies the identities authorized by pairing.
  @discardableResult
  func apply(_ data: Data, sourceID: UUID, profileID: UUID) throws -> Bool {
    try apply(data, sourceID: sourceID, profileID: profileID, peer: nil)
  }

  private func apply(_ data: Data, sourceID: UUID, profileID: UUID, peer: Data?) throws -> Bool {
    let batch = try TransferBatch.decode(data)
    guard batch.sourceID == sourceID else { throw PhoneStoreError.differentSource }
    guard batch.profileID == profileID else { throw PhoneStoreError.differentProfile }
    let digest = Data(SHA256.hash(data: data))
    let current = try cursor()
    let rows = try context.fetch(FetchDescriptor<PhoneStoredReading>())
    if let current {
      if let boundPeer = current.peer {
        guard peer == boundPeer else { throw PhoneStoreError.differentPeer }
      } else if peer != nil {
        throw PhoneStoreError.differentPeer
      }
      guard current.sourceID == sourceID else { throw PhoneStoreError.differentSource }
      guard current.profileID == profileID else { throw PhoneStoreError.differentProfile }
      if batch.revision == current.revision {
        guard digest == current.digest else { throw PhoneStoreError.conflictingRetry }
        return false
      }
      guard current.revision < Int.max, batch.revision == current.revision + 1 else {
        throw PhoneStoreError.invalidRevision
      }
    } else {
      guard batch.revision == 1 else { throw PhoneStoreError.invalidRevision }
      guard rows.isEmpty else { throw PhoneStoreError.existingUnboundArchive }
    }
    guard rows.allSatisfy({ $0.profileID == profileID }) else {
      throw PhoneStoreError.differentProfile
    }
    let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
    do {
      for id in batch.removals {
        if let row = byID[id] { context.delete(row) }
      }
      for record in batch.upserts {
        if let row = byID[record.reading.id] {
          row.update(from: record.reading)
          row.monitorID = record.monitorID
        } else {
          context.insert(
            PhoneStoredReading(record.reading, profileID: profileID, monitorID: record.monitorID))
        }
      }
      if let current {
        current.revision = batch.revision
        current.digest = digest
        if peer != nil { current.lastSync = Date() }
      } else {
        let newCursor = PhoneSyncCursor(
          sourceID: sourceID, profileID: profileID, revision: batch.revision, digest: digest)
        newCursor.peer = peer
        if peer != nil { newCursor.lastSync = Date() }
        context.insert(newCursor)
      }
      try context.save()
      return true
    } catch {
      context.rollback()
      throw error
    }
  }

  /// Return the durable receipt only to the Mac that owns this archive.
  func syncReceipt(peer: Data) throws -> SyncReceipt? {
    guard peer.count == 32 else { throw PhoneStoreError.differentPeer }
    guard let current = try cursor() else {
      guard try context.fetchCount(FetchDescriptor<PhoneStoredReading>()) == 0 else {
        throw PhoneStoreError.existingUnboundArchive
      }
      return nil
    }
    guard current.peer == peer else { throw PhoneStoreError.differentPeer }
    return SyncReceipt(
      sourceID: current.sourceID, profileID: current.profileID,
      revision: current.revision, digest: current.digest)
  }

  /// A transfer and its receipt are saved together before the network acknowledgment.
  func acceptDelivery(_ data: Data, peer: Data) throws -> SyncReceipt {
    guard peer.count == 32 else { throw PhoneStoreError.differentPeer }
    let batch = try TransferBatch.decode(data)
    _ = try apply(data, sourceID: batch.sourceID, profileID: batch.profileID, peer: peer)
    guard let receipt = try syncReceipt(peer: peer) else { throw PhoneStoreError.invalidRevision }
    return receipt
  }

  func healthState() throws -> HealthJournal {
    guard let current = try cursor(), current.peer?.count == 32 else {
      throw PhoneStoreError.noSyncedCopy
    }
    if let data = current.healthJournal {
      let journal = try JSONDecoder().decode(HealthJournal.self, from: data)
      guard journal.profile == current.profileID else { throw PhoneStoreError.differentProfile }
      return journal
    }
    return HealthJournal(profile: current.profileID)
  }

  func saveHealth(_ journal: HealthJournal) throws {
    guard let current = try cursor(), current.peer?.count == 32,
      current.profileID == journal.profile
    else {
      throw PhoneStoreError.differentProfile
    }
    current.healthJournal = try JSONEncoder().encode(journal)
    do { try context.save() } catch {
      context.rollback()
      throw error
    }
  }

  func hasSyncedCopy() throws -> Bool { try cursor()?.peer?.count == 32 }

  /// Remove only a bound local copy. Unbound archives are never deleted by this action.
  func resetSyncedCopy() throws {
    guard let current = try cursor(), current.peer?.count == 32 else {
      throw PhoneStoreError.noSyncedCopy
    }
    let rows = try context.fetch(FetchDescriptor<PhoneStoredReading>())
    guard rows.allSatisfy({ $0.profileID == current.profileID }) else {
      throw PhoneStoreError.differentProfile
    }
    do {
      for row in rows { context.delete(row) }
      context.delete(current)
      try context.save()
    } catch {
      context.rollback()
      throw error
    }
  }

  func lastSync() throws -> Date? { try cursor()?.lastSync }

  func load() throws -> [ArchiveReading] {
    let rows = try context.fetch(FetchDescriptor<PhoneStoredReading>())
    if let first = rows.first, rows.contains(where: { $0.profileID != first.profileID }) {
      throw PhoneStoreError.missingOrMixedProfile
    }
    return try rows.filter { !$0.isTrashed }.map { try $0.value() }.sorted {
      if $0.timestamp != $1.timestamp { return $0.timestamp > $1.timestamp }
      return $0.id.uuidString < $1.id.uuidString
    }
  }
}

enum HealthRole: String, Codable { case pressure, pulse }

struct HealthJournal: Codable, Equatable {
  let profile: UUID
  var automaticSince: Date?
  // Existing rows never become automatic just because a clock or zone changes.
  var existingAtActivation = Set<UUID>()
  var zone = TimeZone.current.identifier
  var pulse = false
  var saved: [String: String] = [:]
  var skipped = Set<String>()
  var lastWrite: Date?

  func recorded(_ row: ArchiveReading, _ role: HealthRole) -> Bool {
    let key = Self.key(row, role)
    return saved[key] != nil || skipped.contains(key)
  }

  func occupiesMinute(_ row: ArchiveReading, _ role: HealthRole) -> Bool {
    saved.contains { key, value in
      key.hasSuffix("." + role.rawValue) && value.hasPrefix(row.timestamp + "-")
    }
  }

  static func key(_ row: ArchiveReading, _ role: HealthRole) -> String {
    row.id.uuidString + "." + role.rawValue
  }

  static func signature(_ row: ArchiveReading, _ role: HealthRole) -> String {
    row.timestamp + "-"
      + (role == .pressure ? "\(row.systolic)/\(row.diastolic)" : String(row.pulse))
  }

  func changedCount(_ rows: [ArchiveReading]) -> Int {
    var remaining = saved
    for row in rows where row.includedInStatistics {
      for role in [HealthRole.pressure, .pulse] {
        let key = Self.key(row, role)
        if remaining[key] == Self.signature(row, role) { remaining.removeValue(forKey: key) }
      }
    }
    return remaining.count
  }
}
