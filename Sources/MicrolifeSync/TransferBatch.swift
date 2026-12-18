import Foundation
import MicrolifeKit

public enum TransferError: Error, Equatable {
  case invalidFormat, unsupportedVersion, invalidRevision, invalidOwner, duplicateID, tooLarge
}

/// Monitor identity is the Mac archive's local UUID, never a USB serial number.
public struct TransferRecord: Equatable, Sendable {
  public let monitorID: UUID
  public let reading: ArchiveReading

  public init(monitorID: UUID, reading: ArchiveReading) {
    self.monitorID = monitorID
    self.reading = reading
  }
}

/// One atomic change set for a single source and profile. Transport must authenticate both.
public struct TransferBatch: Equatable, Sendable {
  public let sourceID: UUID
  public let profileID: UUID
  public let revision: Int
  public let upserts: [TransferRecord]
  public let removals: [UUID]
  private static let byteLimit = 4 * 1024 * 1024

  public init(
    sourceID: UUID, profileID: UUID, revision: Int,
    upserts: [TransferRecord], removals: [UUID]
  ) throws {
    guard revision > 0 else { throw TransferError.invalidRevision }
    guard upserts.count + removals.count <= 10_000 else { throw TransferError.tooLarge }
    guard upserts.allSatisfy({ $0.reading.profileID == profileID }) else {
      throw TransferError.invalidOwner
    }
    let ids = upserts.map { $0.reading.id } + removals
    guard Set(ids).count == ids.count else { throw TransferError.duplicateID }
    self.sourceID = sourceID
    self.profileID = profileID
    self.revision = revision
    self.upserts = upserts.sorted { $0.reading.id.uuidString < $1.reading.id.uuidString }
    self.removals = removals.sorted { $0.uuidString < $1.uuidString }
  }

  /// Encode once and retain these exact bytes until acknowledged.
  public func encoded() throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = try encoder.encode(
      Wire(
        version: 1, sourceID: sourceID, profileID: profileID,
        revision: revision, upserts: upserts.map(Row.init), removals: removals))
    guard data.count <= Self.byteLimit else { throw TransferError.tooLarge }
    return data
  }

  /// Never surface decoding diagnostics containing private input.
  public static func decode(_ data: Data) throws -> Self {
    guard data.count <= byteLimit else { throw TransferError.tooLarge }
    do {
      let wire = try JSONDecoder().decode(Wire.self, from: data)
      guard wire.version == 1 else { throw TransferError.unsupportedVersion }
      return try Self(
        sourceID: wire.sourceID, profileID: wire.profileID, revision: wire.revision,
        upserts: wire.upserts.map { try $0.record(owner: wire.profileID) }, removals: wire.removals)
    } catch let error as TransferError { throw error } catch { throw TransferError.invalidFormat }
  }

  private struct Wire: Codable {
    let version: Int
    let sourceID, profileID: UUID
    let revision: Int
    let upserts: [Row]
    let removals: [UUID]
  }

  private struct Row: Codable {
    let id, monitorID: UUID
    let timestamp, timeZone, mode, afibStatus: String
    let systolic, diastolic, pulse: Int
    let isExcluded, isTrashed: Bool

    init(_ record: TransferRecord) {
      let row = record.reading
      id = row.id
      monitorID = record.monitorID
      timestamp = row.timestamp
      timeZone = "unknown"
      mode = row.mode.rawValue
      afibStatus = row.afibStatus.rawValue
      systolic = row.systolic
      diastolic = row.diastolic
      pulse = row.pulse
      isExcluded = row.isExcluded
      isTrashed = row.isTrashed
    }

    func record(owner: UUID) throws -> TransferRecord {
      guard timeZone == "unknown", let mode = MeasurementMode(rawValue: mode),
        let status = AFIBStatus(rawValue: afibStatus)
      else { throw TransferError.invalidFormat }
      let reading = try ArchiveReading(
        id: id, profileID: owner, timestamp: timestamp,
        systolic: systolic, diastolic: diastolic, pulse: pulse, mode: mode,
        afibStatus: status, isExcluded: isExcluded, isTrashed: isTrashed)
      return TransferRecord(monitorID: monitorID, reading: reading)
    }
  }
}

/// Complete profile view. Compare only with the last acknowledged view of the same stream.
public struct TransferSnapshot: Sendable {
  private let sourceID, profileID: UUID
  private let records: [UUID: TransferRecord]

  public init(sourceID: UUID, profileID: UUID, records: [TransferRecord]) throws {
    var index: [UUID: TransferRecord] = [:]
    for record in records {
      guard record.reading.profileID == profileID else { throw TransferError.invalidOwner }
      guard index.updateValue(record, forKey: record.reading.id) == nil else {
        throw TransferError.duplicateID
      }
    }
    self.sourceID = sourceID
    self.profileID = profileID
    self.records = index
  }

  /// Revision 1 establishes a binding even for an empty profile. Unchanged views do not advance it.
  public func changes(since previous: TransferSnapshot?, revision: Int) throws -> TransferBatch? {
    guard (previous == nil && revision == 1) || (previous != nil && revision > 1) else {
      throw TransferError.invalidRevision
    }
    if let previous {
      guard previous.sourceID == sourceID, previous.profileID == profileID else {
        throw TransferError.invalidOwner
      }
    }
    let old = previous?.records ?? [:]
    let changed = records.values.filter { old[$0.reading.id] != $0 }
    let removed = old.keys.filter { records[$0] == nil }
    if previous != nil && changed.isEmpty && removed.isEmpty { return nil }
    return try TransferBatch(
      sourceID: sourceID, profileID: profileID, revision: revision,
      upserts: changed, removals: removed)
  }
}
