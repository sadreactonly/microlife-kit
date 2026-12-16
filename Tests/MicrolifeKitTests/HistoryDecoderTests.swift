import MicrolifeKit
import XCTest

final class HistoryDecoderTests: XCTestCase {
  private func record(
    timestamp: String = "2612160930",
    systolic: UInt32 = 120,
    diastolic: UInt32 = 80,
    pulse: UInt32 = 72,
    flags: UInt32 = 0
  ) -> [UInt8] {
    let word = systolic | (diastolic << 10) | (pulse << 20) | (flags << 30)
    let text = timestamp + "000000" + String(format: "%08X", word) + "00000000"
    return Array(text.utf8)
  }

  private func frame(_ records: [[UInt8]], count: Int? = nil) -> [UInt8] {
    let header = String(format: "%04X", count ?? records.count) + String(repeating: "0", count: 28)
    let body = Array(header.utf8) + records.flatMap { $0 }
    let checksum = body.reduce(UInt8(0), &+)
    return [6] + body + Array(String(format: "%02X", checksum).utf8)
  }

  func testDecodesFieldsAndPreservesRawRecord() throws {
    let raw = record(systolic: 138, diastolic: 87, pulse: 63, flags: 3)
    let readings = try HistoryDecoder.decode(frame([raw]))
    XCTAssertEqual(readings.count, 1)
    let reading = try XCTUnwrap(readings.first)
    XCTAssertEqual(reading.timestamp, "2612160930")
    XCTAssertEqual(reading.systolic, 138)
    XCTAssertEqual(reading.diastolic, 87)
    XCTAssertEqual(reading.pulse, 63)
    XCTAssertEqual(reading.rawRecord, raw)
  }

  func testIdenticalReadingsArePreservedInOrder() throws {
    let first = record()
    let last = record(timestamp: "2612160931")
    let readings = try HistoryDecoder.decode(frame([first, first, last]))
    XCTAssertEqual(readings.map(\.rawRecord), [first, first, last])
  }

  func testEmptyAndMaximumHistory() throws {
    XCTAssertTrue(try HistoryDecoder.decode(frame([])).isEmpty)
    XCTAssertEqual(
      try HistoryDecoder.decode(frame(Array(repeating: record(), count: 200))).count, 200)
    XCTAssertThrowsError(try HistoryDecoder.decode(frame(Array(repeating: record(), count: 201))))
  }

  func testRejectsInvalidEnvelope() {
    let good = frame([record()])
    XCTAssertThrowsError(try HistoryDecoder.decode([]))
    XCTAssertThrowsError(try HistoryDecoder.decode(Array(good.dropLast())))
    XCTAssertThrowsError(try HistoryDecoder.decode(good + [0]))
    XCTAssertThrowsError(try HistoryDecoder.decode(frame([record()], count: 2)))
    var badAck = good
    badAck[0] = 0
    XCTAssertThrowsError(try HistoryDecoder.decode(badAck))
    var badChecksum = good
    badChecksum[badChecksum.count - 1] = 88
    XCTAssertThrowsError(try HistoryDecoder.decode(badChecksum))
    var mismatchedChecksum = good
    mismatchedChecksum[mismatchedChecksum.count - 1] = good.last == 48 ? 49 : 48
    XCTAssertThrowsError(try HistoryDecoder.decode(mismatchedChecksum))
  }

  func testRejectsMalformedFieldsWithValidChecksum() {
    var badHex = record()
    badHex[16] = 71
    XCTAssertThrowsError(try HistoryDecoder.decode(frame([badHex])))
    XCTAssertThrowsError(try HistoryDecoder.decode(frame([record(timestamp: "2613322500")])))
    XCTAssertThrowsError(try HistoryDecoder.decode(frame([record(timestamp: "2602291200")])))
    XCTAssertThrowsError(try HistoryDecoder.decode(frame([record(timestamp: "2612160960")])))
    var badCount = frame([record()])
    badCount[1] = 71
    let checksum = badCount[1..<(badCount.count - 2)].reduce(UInt8(0), &+)
    badCount.replaceSubrange(
      (badCount.count - 2)..<badCount.count, with: String(format: "%02X", checksum).utf8)
    XCTAssertThrowsError(try HistoryDecoder.decode(badCount))
  }

  func testFragmentedHistory() throws {
    let bytes = frame([record(timestamp: "2402292359"), record()])
    let expected = try HistoryDecoder.decode(bytes)
    for size in [1, 2, 7, 32, 63] {
      var receiver = HistoryReceiver()
      for offset in stride(from: 0, to: bytes.count, by: size) {
        let chunk = bytes[offset...].prefix(size)
        let result = try receiver.append(report: [UInt8(chunk.count)] + chunk)
        XCTAssertEqual(result, offset + chunk.count == bytes.count ? expected : nil)
      }
    }
  }

  func testReportValidation() throws {
    XCTAssertEqual(HistoryReceiver.request, [4, 0x12, 0x16, 0x18, 0x22])
    let extra = frame([]) + [0]
    let invalid: [[UInt8]] = [
      [], [0], [2, 6], [1, 6, 0], [1, 5], [64] + Array(repeating: 0, count: 64),
      [UInt8(extra.count)] + extra, [5, 6] + Array("00C9".utf8),
    ]
    for report in invalid {
      var receiver = HistoryReceiver()
      XCTAssertThrowsError(try receiver.append(report: report))
    }
  }

  func testEmptyHistoryCompletes() throws {
    var receiver = HistoryReceiver()
    XCTAssertEqual(try receiver.append(report: [35] + frame([])), [])
  }

  func testAFIBCapableMarkers() throws {
    let markers: [UInt8] = [0x30, 0x31, 0x32, 0x01, 0x02, 0x00, 0x7f]
    let records = markers.map { marker -> [UInt8] in
      var raw = record()
      raw[10] = marker
      return raw
    }
    let readings = try HistoryDecoder.decode(frame(records), capability: .afib)
    XCTAssertEqual(readings.map(\.mode), [.standard, .mam, .mam, .mam, .mam, .standard, .unknown])
    XCTAssertEqual(
      readings.map(\.afibStatus),
      [.notScreened, .noAlert, .noAlert, .detected, .detected, .unknown, .unknown])
    XCTAssertEqual(readings.map(\.rawRecord), records)
  }

  func testUnknownCapabilityDoesNotClaimAFIBStatus() throws {
    let markers: [UInt8] = [0x30, 0x31, 0x32, 0x01, 0x02, 0x00]
    let records = markers.map { marker -> [UInt8] in
      var raw = record()
      raw[10] = marker
      return raw
    }
    let readings = try HistoryDecoder.decode(frame(records))
    XCTAssertTrue(readings.allSatisfy { $0.afibStatus == .unknown })
  }

  func testReceiverPreservesCapability() throws {
    var raw = record()
    raw[10] = 0x32
    let bytes = frame([raw])
    var receiver = HistoryReceiver(capability: .afib)
    var result: [MicrolifeKit.Measurement]?
    for byte in bytes {
      result = try receiver.append(report: [1, byte])
    }
    let reading = try XCTUnwrap(result?.first)
    XCTAssertEqual(reading.mode, .mam)
    XCTAssertEqual(reading.afibStatus, .noAlert)
  }
}
