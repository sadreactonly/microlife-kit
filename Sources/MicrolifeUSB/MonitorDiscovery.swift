#if os(macOS)
  import Foundation
  import IOKit.hid

  /// The number of matching HID interfaces currently attached.
  public enum MonitorConnection: Equatable, Sendable {
    case disconnected
    case connected
    case multiple
  }

  enum MonitorHID {
    // This bridge ID is shared by other products. A match indicates a candidate interface.
    static var matching: CFDictionary {
      [
        "VendorID": 0x067b,
        "ProductID": 0x2330,
        "PrimaryUsagePage": 0xff00,
        "PrimaryUsage": 1,
      ] as CFDictionary
    }
  }

  /// Observes candidate interfaces on the main run loop without opening them or sending reports.
  @MainActor
  public final class MonitorDiscovery {
    private var manager: IOHIDManager?
    private var onChange: ((MonitorConnection) -> Void)?
    private var last: MonitorConnection?
    private var devices: Set<IOHIDDevice> = []

    public init() {}

    /// Start observing, reporting the initial state synchronously. Retain this observer while active.
    public func start(_ onChange: @escaping @MainActor (MonitorConnection) -> Void) {
      stop()
      self.onChange = onChange
      let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
      self.manager = manager
      IOHIDManagerSetDeviceMatching(manager, MonitorHID.matching)
      let context = Unmanaged.passUnretained(self).toOpaque()
      IOHIDManagerRegisterDeviceMatchingCallback(
        manager,
        { context, _, _, device in
          guard let context else { return }
          let observer = Unmanaged<MonitorDiscovery>.fromOpaque(context).takeUnretainedValue()
          MainActor.assumeIsolated {
            observer.devices.insert(device)
            observer.publish()
          }
        }, context)
      IOHIDManagerRegisterDeviceRemovalCallback(
        manager,
        { context, _, _, device in
          guard let context else { return }
          let observer = Unmanaged<MonitorDiscovery>.fromOpaque(context).takeUnretainedValue()
          MainActor.assumeIsolated {
            observer.devices.remove(device)
            observer.publish()
          }
        }, context)
      IOHIDManagerScheduleWithRunLoop(
        manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
      devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
      publish()
    }

    /// Stop callbacks and release the manager. Safe to call repeatedly.
    public func stop() {
      if let manager {
        IOHIDManagerUnscheduleFromRunLoop(
          manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
      }
      manager = nil
      onChange = nil
      last = nil
      devices.removeAll()
    }

    private func publish() {
      let state: MonitorConnection =
        devices.isEmpty ? .disconnected : devices.count == 1 ? .connected : .multiple
      guard state != last else { return }
      last = state
      onChange?(state)
    }

    deinit {
      if let manager {
        IOHIDManagerUnscheduleFromRunLoop(
          manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
      }
    }
  }
#endif
