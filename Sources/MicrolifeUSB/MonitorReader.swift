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
      case .requestFailed(let code): return "History request failed (\(code))."
      case .inputFailed(let code): return "USB input failed (\(code))."
      case .timeout: return "Timed out waiting for a complete monitor response."
      }
    }
  }

  /// Reads history from a connected BP A200 AFIB with the verified Prolific bridge.
  /// Call on a background thread. This method blocks until completion or timeout.
  public enum MonitorReader {
    public static func readHistory() throws -> [MicrolifeKit.Measurement] {
      let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
      IOHIDManagerSetDeviceMatching(
        manager,
        [
          "VendorID": 0x067b,
          "ProductID": 0x2330,
          "PrimaryUsagePage": 0xff00,
          "PrimaryUsage": 1,
        ] as CFDictionary)
      guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>,
        !devices.isEmpty
      else { throw MonitorError.noDevice }
      guard devices.count == 1, let device = devices.first else {
        throw MonitorError.multipleDevices
      }
      let status = IOHIDDeviceOpen(device, 0)
      guard status == 0 else { throw MonitorError.openFailed(status) }
      defer { IOHIDDeviceClose(device, 0) }

      let state = InputState()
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
      func requestAndWait(_ request: [UInt8]) throws {
        let sent = IOHIDDeviceSetReport(
          device, kIOHIDReportTypeOutput, CFIndex(request[0]), request, request.count)
        guard sent == 0 else { throw MonitorError.requestFailed(sent) }
        let deadline = ProcessInfo.processInfo.systemUptime + 20
        while !state.complete && state.error == nil {
          let remaining = deadline - ProcessInfo.processInfo.systemUptime
          guard remaining > 0 else { throw MonitorError.timeout }
          CFRunLoopRunInMode(.defaultMode, min(remaining, 0.25), true)
        }
        if let error = state.error { throw error }
      }
      try requestAndWait(VersionReceiver.request)
      state.complete = false
      try requestAndWait(HistoryReceiver.request)
      guard let result = state.result else { throw MonitorError.timeout }
      return result
    }
  }

  private final class InputState {
    var version = VersionReceiver()
    var history: HistoryReceiver?
    var complete = false

    func accept(_ report: [UInt8]) throws {
      if history != nil {
        result = try history?.append(report: report)
        complete = result != nil
      } else if let capability = try version.append(report: report) {
        history = HistoryReceiver(capability: capability)
        complete = true
      }
    }
    var result: [MicrolifeKit.Measurement]?
    var error: Error?
  }
#endif
