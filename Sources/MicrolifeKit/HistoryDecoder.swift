/// One stored observation, in the monitor's original order. Equal records may be distinct observations.
public struct Measurement: Equatable, Sendable {
  /// Device wall time as YYMMDDhhmm, without a time zone.
  public let timestamp: String
  /// Systolic pressure in mmHg.
  public let systolic: Int
  /// Diastolic pressure in mmHg.
  public let diastolic: Int
  /// Pulse in beats per minute.
  public let pulse: Int
  /// Standard, MAM or an unrecognized procedure.
  public let mode: MeasurementMode
  /// Rhythm indicator interpreted with the device capability.
  public let afibStatus: AFIBStatus
  /// All 32 original bytes, including unverified flags. Treat as private health data.
  public let rawRecord: [UInt8]
}

/// A structural failure. Errors never include the frame or measurement values.
public enum HistoryError: Error, Equatable, CustomStringConvertible {
  case invalidReport, invalidAcknowledgment, invalidCount, invalidLength, invalidChecksum
  case invalidTimestamp(record: Int)
  case invalidValues(record: Int)

  public var description: String {
    switch self {
    case .invalidReport: return "Invalid HID report length or ID."
    case .invalidAcknowledgment: return "Missing device acknowledgment."
    case .invalidCount: return "Invalid history count (expected 0–200)."
    case .invalidLength: return "Unexpected response length."
    case .invalidChecksum: return "Response checksum failed."
    case .invalidTimestamp(let index): return "Invalid timestamp in record \(index)."
    case .invalidValues(let index): return "Invalid packed values in record \(index)."
    }
  }
}

/// Decodes a complete A200 AFIB history response with HID report IDs removed.
public enum HistoryDecoder {
  /// Maximum frame size in bytes for this 200-entry model.
  public static let maximumFrameSize = 35 + 32 * 200

  private static func hex(_ bytes: ArraySlice<UInt8>) -> UInt32? {
    guard
      bytes.allSatisfy({
        (48...57).contains($0) || (65...70).contains($0)
          || (97...102).contains($0)
      })
    else { return nil }
    return UInt32(String(decoding: bytes, as: UTF8.self), radix: 16)
  }

  static func expectedLength(_ frame: [UInt8]) throws -> Int? {
    if let first = frame.first, first != 6 { throw HistoryError.invalidAcknowledgment }
    guard frame.count >= 5 else { return nil }
    guard let count = hex(frame[1...4]), count <= 200 else { throw HistoryError.invalidCount }
    return 35 + Int(count) * 32
  }

  static func validateChecksum(_ frame: [UInt8]) throws {
    let sum = frame.dropFirst().dropLast(2).reduce(UInt8(0), &+)
    guard hex(frame.suffix(2)) == UInt32(sum) else { throw HistoryError.invalidChecksum }
  }

  /// Supply the capability from the same monitor. Without it, AFIB status stays unknown.
  /// Validates the entire frame before returning observations. Record numbers in errors start at one.
  public static func decode(_ frame: [UInt8], capability: RhythmCapability = .unknown) throws
    -> [Measurement]
  {
    guard try expectedLength(frame) == frame.count else { throw HistoryError.invalidLength }
    try validateChecksum(frame)

    return try stride(from: 33, to: frame.count - 2, by: 32).enumerated().map { index, start in
      let record = Array(frame[start..<(start + 32)])
      let stamp = record.prefix(10)
      guard validTimestamp(stamp) else { throw HistoryError.invalidTimestamp(record: index + 1) }
      guard let word = hex(record[16..<24]) else {
        throw HistoryError.invalidValues(record: index + 1)
      }
      let (mode, status) = Measurement.screening(marker: record[10], capability: capability)
      return Measurement(
        timestamp: String(decoding: stamp, as: UTF8.self),
        systolic: Int(word & 1023), diastolic: Int((word >> 10) & 1023),
        pulse: Int((word >> 20) & 1023), mode: mode, afibStatus: status, rawRecord: record
      )
    }
  }

  // Validate device-local calendar fields without applying the host's time zone or DST.
  static func validTimestamp(_ bytes: ArraySlice<UInt8>) -> Bool {
    guard bytes.count == 10, bytes.allSatisfy({ (48...57).contains($0) }) else { return false }
    func pair(_ i: Int) -> Int { Int(bytes[i] - 48) * 10 + Int(bytes[i + 1] - 48) }
    let month = pair(2)
    let days = [31, pair(0) % 4 == 0 ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    return (1...12).contains(month) && (1...days[month - 1]).contains(pair(4))
      && pair(6) < 24 && pair(8) < 60
  }
}
