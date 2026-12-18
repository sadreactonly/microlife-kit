import Foundation
import MicrolifeKit
import MicrolifeSync
import SwiftData

/// A locally named monitor. USB bridge identifiers alone cannot identify a physical unit.
@Model
final class SavedMonitor {
  @Attribute(.unique) private(set) var id: UUID
  private(set) var name: String
  var defaultProfileID: UUID?

  init(name: String) {
    id = UUID()
    self.name = name
    defaultProfileID = nil
  }
}

/// Local identity belongs to the occurrence, independently of its current owner.
@Model
final class StoredReading {
  @Attribute(.unique) private(set) var id: UUID
  private(set) var deviceID: UUID
  var profileID: UUID?
  var trashedAt: Date?
  var isExcluded: Bool = false

  var includedInStatistics: Bool { trashedAt == nil && !isExcluded }
  private(set) var sessionID: UUID
  private(set) var position: Int
  private(set) var timestamp: String
  private(set) var systolic: Int
  private(set) var diastolic: Int
  private(set) var pulse: Int
  private(set) var mode: String
  private(set) var afibStatus: String
  private(set) var rawRecord: Data

  /// Project a saved occurrence without exposing the raw USB record.
  func archiveReading() throws -> ArchiveReading {
    try ArchiveReading(
      id: id, profileID: profileID, timestamp: timestamp,
      systolic: systolic, diastolic: diastolic, pulse: pulse,
      mode: MeasurementMode(rawValue: mode) ?? .unknown,
      afibStatus: AFIBStatus(rawValue: afibStatus) ?? .unknown,
      isExcluded: isExcluded, isTrashed: trashedAt != nil)
  }

  init(_ reading: MicrolifeKit.Measurement, session: ImportSession, position: Int, profileID: UUID?)
  {
    id = UUID()
    deviceID = session.deviceID
    self.profileID = profileID
    sessionID = session.id
    self.position = position
    timestamp = reading.timestamp
    systolic = reading.systolic
    diastolic = reading.diastolic
    pulse = reading.pulse
    mode = reading.mode.rawValue
    afibStatus = reading.afibStatus.rawValue
    rawRecord = Data(reading.rawRecord)
  }
}

/// Snapshot order is explicit. Wall clocks and SwiftData fetch order are unreliable.
@Model
final class ImportSession {
  @Attribute(.unique) private(set) var id: UUID
  private(set) var deviceID: UUID
  private(set) var sequence: Int
  private(set) var importedAt: Date
  private(set) var importedCount: Int
  private(set) var reviewed: Bool
  fileprivate(set) var snapshotIDs: [UUID]

  fileprivate init(preview: ImportPreview, sequence: Int, retained: [UUID]) {
    id = UUID()
    deviceID = preview.deviceID
    self.sequence = sequence
    importedAt = Date()
    importedCount = preview.readings.count - retained.count
    if case .review = preview.plan { reviewed = true } else { reviewed = false }
    snapshotIDs = retained
  }
}

struct ImportPreview {
  let deviceID: UUID
  let readings: [MicrolifeKit.Measurement]
  let plan: ImportPlan
  fileprivate let previousSessionID: UUID?
}

enum ImportError: LocalizedError {
  case stalePreview, reviewRequired, invalidOverlap, incompleteSnapshot, profileInUse
  case invalidAssignment, invalidMonitorName, duplicateMonitor, missingMonitor

  var errorDescription: String? {
    switch self {
    case .stalePreview: return "History changed. Review the latest import before saving."
    case .reviewRequired: return "Review the monitor history before importing."
    case .invalidOverlap: return "The selected overlap does not match the saved readings."
    case .incompleteSnapshot: return "The previous import is incomplete. No readings were added."
    case .profileInUse: return "This profile still owns readings and cannot be deleted."
    case .invalidAssignment: return "Only new readings can be assigned during import."
    case .invalidMonitorName: return "Enter a monitor name of up to 40 characters."
    case .duplicateMonitor: return "A monitor with this name already exists."
    case .missingMonitor: return "This monitor is no longer available."
    }
  }
}

extension ProfileStore {
  func addMonitor(name: String) throws -> SavedMonitor {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= 40 else { throw ImportError.invalidMonitorName }
    guard
      !monitors.contains(where: {
        $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
      })
    else { throw ImportError.duplicateMonitor }
    let monitor = SavedMonitor(name: trimmed)
    context.insert(monitor)
    try save()
    return monitor
  }

  func setDefault(_ profileID: UUID?, for monitor: SavedMonitor) throws {
    guard let existing = monitors.first(where: { $0.id == monitor.id }) else {
      throw ImportError.missingMonitor
    }
    if let profileID, !profiles.contains(where: { $0.id == profileID }) {
      throw ProfileStoreError.missingProfile
    }
    existing.defaultProfileID = profileID
    try save()
  }

  func validOverlaps(for preview: ImportPreview) throws -> [Int] {
    let last = try latest(deviceID: preview.deviceID)
    guard last?.id == preview.previousSessionID else { throw ImportError.stalePreview }
    let previous = try records(for: last)
    let incoming = preview.readings.map(\.rawRecord)
    return try (0...min(previous.count, incoming.count)).filter {
      try HistoryReconciler.matches(previous: previous, incoming: incoming, overlap: $0)
    }
  }

  func existingOwners(for preview: ImportPreview, overlap: Int) throws -> [UUID?] {
    try existingReadings(for: preview, overlap: overlap).map(\.profileID)
  }

  func existingReadings(for preview: ImportPreview, overlap: Int) throws -> [StoredReading] {
    let last = try latest(deviceID: preview.deviceID)
    guard last?.id == preview.previousSessionID else { throw ImportError.stalePreview }
    let previous = try records(for: last)
    guard
      try HistoryReconciler.matches(
        previous: previous, incoming: preview.readings.map(\.rawRecord), overlap: overlap
      )
    else { throw ImportError.invalidOverlap }
    let ids = Array((last?.snapshotIDs ?? []).suffix(overlap))
    guard !ids.isEmpty else { return [] }
    let deviceID = preview.deviceID
    let rows = try context.fetch(
      FetchDescriptor<StoredReading>(
        predicate: #Predicate { $0.deviceID == deviceID && ids.contains($0.id) }))
    let owners = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
    return try ids.map {
      guard let row = owners[$0] else { throw ImportError.incompleteSnapshot }
      return row
    }
  }

  func readings(deviceID: UUID) throws -> [StoredReading] {
    try context.fetch(
      FetchDescriptor<StoredReading>(predicate: #Predicate { $0.deviceID == deviceID }))
  }

  func sessions(deviceID: UUID) throws -> [ImportSession] {
    try context.fetch(
      FetchDescriptor<ImportSession>(
        predicate: #Predicate { $0.deviceID == deviceID }, sortBy: [SortDescriptor(\.sequence)]))
  }

  private func latest(deviceID: UUID) throws -> ImportSession? {
    var query = FetchDescriptor<ImportSession>(
      predicate: #Predicate { $0.deviceID == deviceID },
      sortBy: [SortDescriptor(\.sequence, order: .reverse)])
    query.fetchLimit = 1
    return try context.fetch(query).first
  }

  private func records(for session: ImportSession?) throws -> [[UInt8]] {
    guard let session, !session.snapshotIDs.isEmpty else { return [] }
    let ids = session.snapshotIDs
    let deviceID = session.deviceID
    let rows = try context.fetch(
      FetchDescriptor<StoredReading>(
        predicate: #Predicate { $0.deviceID == deviceID && ids.contains($0.id) }))
    guard rows.count == ids.count else { throw ImportError.incompleteSnapshot }
    let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.rawRecord) })
    return try ids.map { id in
      guard let data = byID[id] else { throw ImportError.incompleteSnapshot }
      return Array(data)
    }
  }

  /// The caller must reuse a local UUID for the same physical monitor across profiles.
  func preview(_ readings: [MicrolifeKit.Measurement], deviceID: UUID) throws -> ImportPreview {
    let last = try latest(deviceID: deviceID)
    let plan = try HistoryReconciler.plan(
      previous: records(for: last), incoming: readings.map(\.rawRecord))
    return ImportPreview(
      deviceID: deviceID, readings: readings, plan: plan, previousSessionID: last?.id)
  }

  /// Assign only newly imported occurrences. A nil profile leaves them unassigned.
  /// A reviewed overlap is an explicit decision, never an automatic fallback.
  func commit(
    _ preview: ImportPreview, profileID: UUID?, reviewedOverlap: Int? = nil,
    assignments: [Int: UUID?] = [:]
  ) throws
    -> ImportSession
  {
    let last = try latest(deviceID: preview.deviceID)
    guard last?.id == preview.previousSessionID else { throw ImportError.stalePreview }
    if let profileID, !profiles.contains(where: { $0.id == profileID }) {
      throw ProfileStoreError.missingProfile
    }
    let overlap: Int
    switch preview.plan {
    case .merge(let count):
      guard reviewedOverlap == nil else { throw ImportError.invalidOverlap }
      overlap = count
    case .review:
      guard let count = reviewedOverlap else { throw ImportError.reviewRequired }
      guard
        try HistoryReconciler.matches(
          previous: records(for: last), incoming: preview.readings.map(\.rawRecord), overlap: count
        )
      else { throw ImportError.invalidOverlap }
      overlap = count
    }

    for (index, owner) in assignments {
      guard preview.readings.indices.contains(index), index >= overlap else {
        throw ImportError.invalidAssignment
      }
      if let owner, !profiles.contains(where: { $0.id == owner }) {
        throw ProfileStoreError.missingProfile
      }
    }
    let retained = Array((last?.snapshotIDs ?? []).suffix(overlap))
    let session = ImportSession(
      preview: preview, sequence: (last?.sequence ?? 0) + 1, retained: retained)
    var ids = retained
    for index in preview.readings.indices.dropFirst(overlap) {
      let row = StoredReading(
        preview.readings[index], session: session, position: index,
        profileID: assignments[index] ?? profileID)
      context.insert(row)
      ids.append(row.id)
    }
    session.snapshotIDs = ids
    context.insert(session)
    do {
      // Cancelling a staged import must discard both its rows and its new baseline.
      try Task.checkCancellation()
      try context.save()
      return session
    } catch {
      context.rollback()
      throw error
    }
  }
}

extension ProfileStore {
  /// Fetch the complete profile, including Trash. UI filters must never imply deletion.
  func transferSnapshot(sourceID: UUID, profileID: UUID) throws -> TransferSnapshot {
    guard profiles.contains(where: { $0.id == profileID }) else { throw TransferError.invalidOwner }
    let rows = try context.fetch(
      FetchDescriptor<StoredReading>(
        predicate: #Predicate { $0.profileID == profileID }))
    return try TransferSnapshot(
      sourceID: sourceID, profileID: profileID,
      records: rows.map {
        TransferRecord(monitorID: $0.deviceID, reading: try $0.archiveReading())
      })
  }
}
