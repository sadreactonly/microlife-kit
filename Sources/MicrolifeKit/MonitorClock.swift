import Foundation

/// Collects the observed 87-byte A200 AFIB Prolific clock response. Use once per request.
public struct ClockReceiver {
  public static let request: [UInt8] = [4, 0x12, 0x16, 0x18, 0x26]
  private var frame: [UInt8] = []

  public init() {}

  /// Returns Gregorian wall time with no inferred time zone, or nil while incomplete.
  public mutating func append(report: [UInt8]) throws -> DateComponents? {
    try appendPayload(report, to: &frame, limit: 87)
    guard frame.first == 6 else { throw HistoryError.invalidAcknowledgment }
    guard frame.count == 87 else { return nil }
    try HistoryDecoder.validateChecksum(frame)
    return try ClockCodec.decode(Array(frame[1...14]))
  }
}

public enum MonitorClockError: Error, Equatable {
  case invalidWallTime, unsupportedVersion, unverifiedWrite
  /// A valid readback leads the reference by 4–15 seconds.
  case ahead(seconds: Int)
}

enum ClockCodec {
  static func decode(_ bytes: [UInt8]) throws -> DateComponents {
    guard bytes.count == 14, bytes.allSatisfy({ (48...57).contains($0) }),
      bytes[6...7].elementsEqual("20".utf8)
    else { throw MonitorClockError.invalidWallTime }
    func pair(_ index: Int) -> Int {
      Int(bytes[index] - 48) * 10 + Int(bytes[index + 1] - 48)
    }
    let time = DateComponents(
      year: 2000 + pair(4), month: pair(0), day: pair(2),
      hour: pair(8), minute: pair(10), second: pair(12))
    // Validate calendar fields independently of the host's daylight-saving transitions.
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    guard time.isValidDate(in: calendar) else { throw MonitorClockError.invalidWallTime }
    return time
  }

  /// Construct the three BPA3G data fragments after the initial ACK.
  static func payloads(for date: Date, in zone: TimeZone) throws -> [[UInt8]] {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let fields = [Calendar.Component.month, .day, .year, .hour, .minute, .second].map {
      calendar.component($0, from: date)
    }
    guard (2000...2099).contains(fields[2]) else { throw MonitorClockError.invalidWallTime }
    var digits: [UInt8] = []
    for (index, value) in fields.enumerated() {
      digits += [UInt8(value / 10 % 10) + 48, UInt8(value % 10) + 48]
      if index == 2 { digits += "20".utf8 }
    }
    // BPA+ sums 66 additional fixed bytes, even though only the final three are sent.
    let sum = digits.reduce(3360) { $0 + Int($1) }
    return [
      Array(digits.prefix(7)), Array(digits.suffix(7)),
      [48, 48, 48, UInt8(sum % 256 / 10) + 48, UInt8(sum % 10) + 48],
    ]
  }
}

/// BPA3G clock protocol for the tested A200 AFIB. Reports include their length ID.
public enum ClockSync {
  public static let request: [UInt8] = [4, 0x12, 0x16, 0x18, 0x27]

  /// Only a single ACK authorizes the data phase. Sample local time after the 150 ms delay.
  public static func reports(after acknowledgment: [UInt8], at date: Date, in zone: TimeZone) throws
    -> [[UInt8]]
  {
    guard acknowledgment == [1, 6] else { throw HistoryError.invalidAcknowledgment }
    return try ClockCodec.payloads(for: date, in: zone).map { [UInt8($0.count)] + $0 }
  }

  /// Compare wall-clock fields against nearby instants, including midnight and DST changes.
  public static func verify(_ clock: DateComponents, at date: Date, in zone: TimeZone) throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    for offset in -3...15 {
      let local = calendar.dateComponents(
        [.year, .month, .day, .hour, .minute, .second],
        from: date.addingTimeInterval(Double(offset)))
      if local == clock {
        if offset > 3 { throw MonitorClockError.ahead(seconds: offset) }
        return
      }
    }
    throw MonitorClockError.unverifiedWrite
  }
}
