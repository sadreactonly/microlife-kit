import Foundation

/// One saved occurrence. Its UUID comes from the archive, never from its values.
/// This value omits device bytes and carries no inferred time zone or transfer credentials.
public struct ArchiveReading: Identifiable, Equatable, Sendable {
  public enum ValidationError: Error, Equatable {
    case invalidTimestamp, invalidValue
  }

  public let id: UUID
  public let profileID: UUID?
  /// Original YYMMDDhhmm monitor wall time, with years in 2000...2099.
  public let timestamp: String
  public let systolic: Int
  public let diastolic: Int
  public let pulse: Int
  public let mode: MeasurementMode
  public let afibStatus: AFIBStatus
  public let isExcluded: Bool
  public let isTrashed: Bool

  public var includedInStatistics: Bool { !isExcluded && !isTrashed }

  /// Validate the device's ten-bit fields without interpreting clinical values.
  public init(
    id: UUID, profileID: UUID?, timestamp: String, systolic: Int, diastolic: Int,
    pulse: Int, mode: MeasurementMode, afibStatus: AFIBStatus, isExcluded: Bool, isTrashed: Bool
  ) throws {
    guard HistoryDecoder.validTimestamp(Array(timestamp.utf8)[...]) else {
      throw ValidationError.invalidTimestamp
    }
    guard [systolic, diastolic, pulse].allSatisfy({ (0...1023).contains($0) }) else {
      throw ValidationError.invalidValue
    }
    self.id = id
    self.profileID = profileID
    self.timestamp = timestamp
    self.systolic = systolic
    self.diastolic = diastolic
    self.pulse = pulse
    self.mode = mode
    self.afibStatus = afibStatus
    self.isExcluded = isExcluded
    self.isTrashed = isTrashed
  }

  /// A display string, never an absolute date for HealthKit.
  public static func monitorTime(_ stamp: String) -> String {
    let parts = stride(from: 0, to: 10, by: 2).map { String(stamp.dropFirst($0).prefix(2)) }
    return "20" + parts.prefix(3).joined(separator: "-") + "  "
      + parts.suffix(2).joined(separator: ":")
  }
}
