import Foundation
import MicrolifeKit

#if os(macOS)
  import MicrolifeUSB
#endif

let usage = """
  Usage: microlife read
         microlife decode FILE.bpframe

  read    Read version and history from one BP A200 AFIB via USB (macOS only).
  decode  Inspect a binary history frame offline, without HID report IDs.
          AFIB stays unknown without the separate device version.

  Output contains private measurements in device order. No files are written.
  """

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data(("microlife: " + message + "\n").utf8))
  exit(1)
}

func display(_ readings: [MicrolifeKit.Measurement]) {
  let unit = readings.count == 1 ? "reading" : "readings"
  print("\(readings.count) \(unit) | checksum verified | monitor clock")
  print("  #  Date        Time   SYS   DIA  Pulse  Mode      AFIB")
  print("                        mmHg  mmHg bpm")
  for (index, reading) in readings.enumerated() {
    let stamp = reading.timestamp
    let pairs = stride(from: 0, to: 10, by: 2).map { String(stamp.dropFirst($0).prefix(2)) }
    let date = "20" + pairs.prefix(3).joined(separator: "-")
    let time = pairs.suffix(2).joined(separator: ":")
    let prefix = String(format: "%3d", index + 1)
    let values = String(format: "%4d  %4d  %4d", reading.systolic, reading.diastolic, reading.pulse)
    let mode: String
    switch reading.mode {
    case .standard: mode = "Standard"
    case .mam: mode = "MAM"
    case .unknown: mode = "Unknown"
    }
    let status: String
    switch reading.afibStatus {
    case .notScreened: status = "Not screened"
    case .noAlert: status = "No alert"
    case .detected: status = "Device alert"
    case .unknown: status = "Unknown"
    }
    let column = mode.padding(toLength: 8, withPad: " ", startingAt: 0)
    print("\(prefix)  \(date)  \(time)  \(values)  \(column)  \(status)")
  }
}

let args = Array(CommandLine.arguments.dropFirst())
do {
  if args.isEmpty || args == ["--help"] || args == ["-h"] {
    print(usage)
  } else if args == ["read"] {
    #if os(macOS)
      display(try MonitorReader.readHistory())
    #else
      fail("Live USB access currently requires macOS. Use decode for offline frames.")
    #endif
  } else if args.count == 2 && args[0] == "decode" {
    let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: args[1]))
    defer { try? file.close() }
    let data = try file.read(upToCount: HistoryDecoder.maximumFrameSize + 1) ?? Data()
    display(try HistoryDecoder.decode(Array(data)))
  } else {
    fail(usage)
  }
} catch {
  fail(String(describing: error))
}
