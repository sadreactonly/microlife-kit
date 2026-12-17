#if os(macOS)
  import Foundation
  import IOKit.hid
  import MicrolifeKit

  /// Errors encountered while accessing the supported USB HID interface.
  public enum MonitorError: Error, CustomStringConvertible {
    case noDevice
    case multipleDevices
    case openFailed(Int32)
    case requestFailed(Int32)
    case inputFailed(Int32)
    case timeout

    public var description: String {
      switch self {
      case .noDevice: return "No supported Microlife USB interface found."
      case .multipleDevices: return "Multiple matching USB interfaces found. Connect one monitor."
      case .openFailed(let code): return "Unable to open USB HID interface (\(code))."
      case .requestFailed(let code): return "Monitor request failed (\(code))."
      case .inputFailed(let code): return "USB input failed (\(code))."
      case .timeout: return "Timed out waiting for a complete monitor response."
      }
    }
  }

  /// Reads history from a connected BP A200 AFIB with the verified Prolific bridge.
  /// Call on a background thread. This method blocks until completion or timeout.
  public enum MonitorReader {
    public static func readHistory() throws -> [MicrolifeKit.Measurement] {
      try withMonitor { session, capability, _ in
        var receiver = HistoryReceiver(capability: capability)
        return try session.exchange(HistoryReceiver.request) { try receiver.append(report: $0) }
      }
    }

    /// Read the monitor's local Gregorian clock without setting it or downloading history.
    public static func readClock() throws -> DateComponents {
      try withMonitor { session, _, _ in try session.clock() }
    }

    /// Explicitly set local Mac time and verify it on the same open device.
    /// Confirm physical identity first. Never retry an uncertain write automatically.
    /// A measured post-write lead may be compensated on a separate confirmed attempt.
    public static func syncClock(compensatingLead seconds: Int = 0) throws -> DateComponents {
      guard (0...15).contains(seconds) else { throw MonitorClockError.invalidWallTime }
      return try withMonitor { session, _, supported in
        guard supported else { throw MonitorClockError.unsupportedVersion }
        _ = try session.clock()
        let zone = TimeZone.current
        try Task.checkCancellation()
        do {
          let ack: [UInt8] = try session.exchange(ClockSync.request) { $0 }
          Thread.sleep(forTimeInterval: 0.15)
          let instant = Date().addingTimeInterval(-Double(seconds))
          let reports = try ClockSync.reports(after: ack, at: instant, in: zone)
          // Finish the entire data phase once started, even if the caller cancels.
          for report in reports.dropLast() { try session.send(report) }
          // This unit sends a second response after the data phase. Consume it
          // separately so it cannot be mistaken for the clock query's ACK.
          guard let last = reports.last else { throw MonitorClockError.invalidWallTime }
          let reply: [UInt8] = try session.exchange(last, cancellable: false) { $0 }
          guard reply == [1, 6] else {
            throw HistoryError.invalidAcknowledgment
          }
          Thread.sleep(forTimeInterval: 0.25)
          let result = try session.clock()
          try ClockSync.verify(result, at: Date(), in: zone)
          return result
        } catch MonitorClockError.ahead(let lead) where seconds == 0 {
          throw MonitorClockError.ahead(seconds: lead)
        } catch {
          throw MonitorClockError.unverifiedWrite
        }
      }
    }

    private static let lock = NSLock()
    private static func withMonitor<Value>(
      _ body: (InputState, RhythmCapability, Bool) throws -> Value
    ) throws -> Value {
      lock.lock()
      defer { lock.unlock() }
      try Task.checkCancellation()
      let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
      IOHIDManagerSetDeviceMatching(manager, MonitorHID.matching)
      guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>,
        !devices.isEmpty
      else { throw MonitorError.noDevice }
      guard devices.count == 1, let device = devices.first else {
        throw MonitorError.multipleDevices
      }
      let status = IOHIDDeviceOpen(device, 0)
      guard status == 0 else { throw MonitorError.openFailed(status) }
      defer { IOHIDDeviceClose(device, 0) }

      let state = InputState(device: device)
      let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
      defer { buffer.deallocate() }
      let context = Unmanaged.passUnretained(state).toOpaque()
      IOHIDDeviceRegisterInputReportCallback(
        device, buffer, 64,
        { context, result, _, _, _, bytes, length in
          guard let context = context else { return }
          let state = Unmanaged<InputState>.fromOpaque(context).takeUnretainedValue()
          guard !state.complete, state.error == nil else { return }
          guard result == 0 else {
            state.error = MonitorError.inputFailed(result)
            return
          }
          guard length > 0, length <= 64 else {
            state.error = MonitorError.inputFailed(-1)
            return
          }
          do {
            try state.accept(Array(UnsafeBufferPointer(start: bytes, count: length)))
          } catch {
            state.error = error
          }
        }, context)
      guard let loop = CFRunLoopGetCurrent() else { throw MonitorError.inputFailed(-1) }
      IOHIDDeviceScheduleWithRunLoop(device, loop, CFRunLoopMode.defaultMode.rawValue)
      defer {
        IOHIDDeviceUnscheduleFromRunLoop(device, loop, CFRunLoopMode.defaultMode.rawValue)
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 64, nil, nil)
        withExtendedLifetime(state) {}
      }
      var version = VersionReceiver()
      let capability = try state.exchange(VersionReceiver.request) {
        try version.append(report: $0)
      }
      return try body(state, capability, version.supportsClockWrite)
    }
  }

  private final class InputState {
    let device: IOHIDDevice
    var complete = true
    var error: Error?
    private var receive: (([UInt8]) throws -> Bool)?
    init(device: IOHIDDevice) { self.device = device }

    func accept(_ report: [UInt8]) throws {
      if let receive { complete = try receive(report) }
    }

    func clock() throws -> DateComponents {
      var receiver = ClockReceiver()
      return try exchange(ClockReceiver.request) { try receiver.append(report: $0) }
    }

    func send(_ request: [UInt8]) throws {
      let sent = IOHIDDeviceSetReport(
        device, kIOHIDReportTypeOutput, CFIndex(request[0]), request, request.count)
      guard sent == 0 else { throw MonitorError.requestFailed(sent) }
    }

    func exchange<Value>(
      _ request: [UInt8], cancellable: Bool = true, decode: @escaping ([UInt8]) throws -> Value?
    ) throws
      -> Value
    {
      if cancellable { try Task.checkCancellation() }
      var result: Value?
      receive = { report in
        result = try decode(report)
        return result != nil
      }
      defer { receive = nil }
      complete = false
      try send(request)
      let deadline = ProcessInfo.processInfo.systemUptime + 20
      while !complete && error == nil {
        if cancellable { try Task.checkCancellation() }
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else { throw MonitorError.timeout }
        CFRunLoopRunInMode(.defaultMode, min(remaining, 0.25), true)
      }
      if let error { throw error }
      guard let result else { throw MonitorError.timeout }
      return result
    }

  }
#endif
