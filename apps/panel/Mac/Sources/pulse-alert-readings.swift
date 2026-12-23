import AVFoundation
import AppKit
import CoreAudio
import CoreMediaIO
import IOKit.hid

actor PulseAlertReader {
  private lazy var cameras = PulseActivity.cameraDiscovery()

  private var lastCPU: PulseNativeCounters?

  func read(_ kind: PulseAlert) async -> PulseReading? {
    switch kind {
    case .awake: return nil
    case .cpu:
      // vx-bot/NOTE: Check Now also needs a real interval. Read only Mach
      // CPU ticks here, independently of the dashboard and process reader.
      if lastCPU == nil {
        lastCPU = .sample(includeDrives: false)
        do { try await Task.sleep(for: .milliseconds(300)) } catch { return nil }
      }
      let current = PulseNativeCounters.sample(includeDrives: false)
      defer { lastCPU = current }
      guard let usage = current.cpuUsage(since: lastCPU)?.usage else { return nil }
      return .cpu(usage, at: current.time)
    case .camera:
      let devices = cameras.devices.filter(\.isConnected)
      guard !devices.isEmpty else { return nil }
      return .recording(
        Set(
          devices.filter(\.isInUseByAnotherApplication).map {
            Self.cameraOwner($0.uniqueID)
          }))
    case .microphone:
      guard let processes = try? AudioHardwareSystem.shared.processes, !processes.isEmpty else {
        return nil
      }
      var apps = Set<String?>()
      var complete = true
      for process in processes {
        guard let running = try? process.isRunningInput else {
          complete = false
          continue
        }
        guard running else { continue }
        let bundleID = try? process.bundleID
        apps.insert(bundleID?.isEmpty == false ? bundleID : Self.owner(try? process.pid))
      }
      return complete || !apps.isEmpty ? .recording(apps) : nil
    case .battery:
      return Self.batteryLevels().map(PulseReading.batteries)
    case .disk:
      let home = URL(fileURLWithPath: "/")
      let values = try? home.resourceValues(forKeys: [
        .volumeAvailableCapacityKey, .volumeTotalCapacityKey,
      ])
      guard let free = values?.volumeAvailableCapacity, let total = values?.volumeTotalCapacity
      else { return nil }
      return .disk(free: Int64(free), total: Int64(total))
    }
  }

  private static func owner(_ pid: pid_t?) -> String? {
    guard let pid, pid > 0 else { return nil }
    return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
  }

  // vx-bot/NOTE: Only a camera's exclusive owner is attributable. Its configuration
  // controller or the frontmost app may have nothing to do with the recording.
  private static func cameraOwner(_ id: String) -> String? {
    var uid = id as CFString
    var device = CMIODeviceID(kCMIODeviceUnknown)
    let translated = withUnsafeMutablePointer(to: &uid) { input in
      withUnsafeMutablePointer(to: &device) { output in
        var value = AudioValueTranslation(
          mInputData: input, mInputDataSize: UInt32(MemoryLayout<CFString>.size),
          mOutputData: output, mOutputDataSize: UInt32(MemoryLayout<CMIODeviceID>.size))
        return readProperty(
          CMIOObjectID(kCMIOObjectSystemObject), kCMIOHardwarePropertyDeviceForUID, into: &value)
      }
    }
    var pid: pid_t = -1
    guard translated, device != kCMIODeviceUnknown,
      readProperty(device, kCMIODevicePropertyHogMode, into: &pid)
    else { return nil }
    return owner(pid)
  }

  private static func readProperty<Value: BitwiseCopyable>(
    _ device: CMIOObjectID, _ selector: Int, into value: inout Value
  ) -> Bool {
    var address = CMIOObjectPropertyAddress(
      mSelector: UInt32(selector), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
      mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    let size = UInt32(MemoryLayout<Value>.size)
    var used: UInt32 = 0
    return CMIOObjectGetPropertyData(device, &address, 0, nil, size, &used, &value) == noErr
      && used == size
  }

  // vx-bot/NOTE: Only read metadata already published by connected HID services.
  // Do not initiate a Bluetooth scan or open a device.
  static func batteryLevels() -> [String: Int]? {
    var levels: [String: Int] = [:]
    for service in [kIOHIDDeviceKey, "IOHIDEventService"] {
      var iterator: io_iterator_t = 0
      guard
        IOServiceGetMatchingServices(
          kIOMainPortDefault, IOServiceMatching(service), &iterator
        ) == KERN_SUCCESS
      else { return nil }
      defer { IOObjectRelease(iterator) }
      while case let entry = IOIteratorNext(iterator), entry != 0 {
        defer { IOObjectRelease(entry) }
        func property(_ key: String) -> Any? {
          IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
        }
        guard let level = property("BatteryPercent") as? NSNumber,
          (0...100).contains(level.intValue),
          let transport = property(kIOHIDTransportKey) as? String,
          transport.hasPrefix("Bluetooth")
        else { continue }
        let name = property(kIOHIDProductKey) as? String ?? "Bluetooth accessory"
        levels[name] = min(levels[name] ?? 100, level.intValue)
      }
    }
    return levels
  }
}
