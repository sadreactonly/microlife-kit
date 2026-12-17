/// Rhythm capability identified from a verified 3G device version response.
public enum RhythmCapability: Sendable, Equatable {
  case unknown, afib
}

/// Measurement procedure reported by the monitor.
public enum MeasurementMode: String, Sendable, Equatable {
  case standard, mam, unknown
}

/// Device indicator only. An alert is not a diagnosis.
public enum AFIBStatus: String, Sendable, Equatable {
  /// Standard measurement on this model.
  case notScreened
  /// MAM measurement without an alert marker.
  case noAlert
  /// The device recorded an AFIB indicator in MAM mode.
  case detected
  /// Missing capability, unsupported marker or inconsistent result.
  case unknown
}

extension Measurement {
  /// Byte 10 must be interpreted before ASCII conversion. Binary and printable digits differ.
  static func screening(marker: UInt8, capability: RhythmCapability) -> (
    MeasurementMode, AFIBStatus
  ) {
    let mode: MeasurementMode
    let status: AFIBStatus
    switch marker {
    case 0x30: (mode, status) = (.standard, .notScreened)
    case 0x31, 0x32: (mode, status) = (.mam, .noAlert)
    case 0x01, 0x02: (mode, status) = (.mam, .detected)
    // BPA+ marks this as an alert, but this model screens only during MAM.
    case 0x00: (mode, status) = (.standard, .unknown)
    default: (mode, status) = (.unknown, .unknown)
    }
    return (mode, capability == .afib ? status : .unknown)
  }
}

/// Collects a 13-byte Prolific 3G version response. Use once per device connection.
public struct VersionReceiver {
  /// Read-only version request including report ID.
  public static let request: [UInt8] = [4, 0x12, 0x16, 0x18, 0x3e]
  private var frame: [UInt8] = []

  /// True only after a complete checksummed response with the tested revision code.
  public private(set) var supportsClockWrite = false

  public init() {}

  /// Returns nil while incomplete. Unrecognized version codes yield unknown capability.
  public mutating func append(report: [UInt8]) throws -> RhythmCapability? {
    try appendPayload(report, to: &frame, limit: 13)
    guard frame.first == 6 else { throw HistoryError.invalidAcknowledgment }
    guard frame.count == 13 else { return nil }
    try HistoryDecoder.validateChecksum(frame)
    supportsClockWrite = frame[7...8].elementsEqual("43".utf8)
    return frame[7] == 0x34 && (0x31...0x34).contains(frame[8]) ? .afib : .unknown
  }
}
