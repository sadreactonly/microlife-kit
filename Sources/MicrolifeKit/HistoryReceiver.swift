/// Collects numbered Prolific HID input reports for a single history request.
/// Create a fresh receiver for each request and discard it after completion or failure.
public struct HistoryReceiver {
  /// Report ID 4 followed by the four-byte history request. Includes the report ID.
  public static let request: [UInt8] = [4, 0x12, 0x16, 0x18, 0x22]
  private var frame: [UInt8] = []

  private let capability: RhythmCapability

  /// Use the version result from this connection, if available.
  public init(capability: RhythmCapability = .unknown) { self.capability = capability }

  /// Supply the report ID and exactly that many payload bytes. Returns nil until complete.
  /// Adapters for padded APIs must strip transport padding before calling this method.
  public mutating func append(report: [UInt8]) throws -> [Measurement]? {
    try appendPayload(report, to: &frame, limit: HistoryDecoder.maximumFrameSize)
    guard let length = try HistoryDecoder.expectedLength(frame), frame.count >= length else {
      return nil
    }
    return try HistoryDecoder.decode(frame, capability: capability)
  }
}

func appendPayload(_ report: [UInt8], to frame: inout [UInt8], limit: Int) throws {
  guard let id = report.first, (1...63).contains(id), report.count == Int(id) + 1 else {
    throw HistoryError.invalidReport
  }
  guard frame.count + Int(id) <= limit else {
    throw HistoryError.invalidLength
  }
  frame.append(contentsOf: report.dropFirst())
}
