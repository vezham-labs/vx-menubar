import CoreGraphics
import Foundation
import IOKit

// vx-bot/NOTE: Resolve optional macOS SPI at runtime so an OS change can fall back to software dimming.
private func symbol<T>(_ handle: UnsafeMutableRawPointer?, _ name: String, as type: T.Type) -> T? {
  guard let handle, let ptr = dlsym(handle, name) else { return nil }
  return unsafeBitCast(ptr, to: type)
}

public enum ApplePanel {
  private typealias Read = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
  private typealias Write = @convention(c) (UInt32, Float) -> Int32
  private typealias Info = @convention(c) (UInt32) -> Unmanaged<CFDictionary>?
  private static let read = symbol(
    dlopen(
      "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
    "DisplayServicesGetBrightness", as: Read.self)
  private static let write = symbol(
    dlopen(
      "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
    "DisplayServicesSetBrightness", as: Write.self)
  private static let info = symbol(
    dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY),
    "CoreDisplay_DisplayCreateInfoDictionary", as: Info.self)

  public static func brightness(_ id: UInt32) -> Double? {
    var value: Float = 0
    guard write != nil, read?(id, &value) == 0, (0...1).contains(value) else { return nil }
    return Double(value)
  }

  public static func set(_ id: UInt32, to value: Double) -> Bool {
    write?(id, Float(max(0, min(value, 1)))) == 0
  }

  public static func identity(_ id: UInt32, name: String) -> ScreenIdentity {
    let props = info?(id)?.takeRetainedValue() as? [String: Any]
    return ScreenIdentity(
      id: id, name: name, serial: CGDisplaySerialNumber(id),
      location: props?["IODisplayLocation"] as? String,
      isVirtual: props?["kCGDisplayIsVirtualDevice"] as? Bool == true
        || props?["kCGDisplayIsAirPlay"] as? Bool == true)
  }
}

private final class Bus {
  typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
  typealias Transfer =
    @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> Int32
  static let create = symbol(
    UnsafeMutableRawPointer(bitPattern: -2), "IOAVServiceCreateWithService", as: Create.self)
  static let send = symbol(
    UnsafeMutableRawPointer(bitPattern: -2), "IOAVServiceWriteI2C", as: Transfer.self)
  static let receive = symbol(
    UnsafeMutableRawPointer(bitPattern: -2), "IOAVServiceReadI2C", as: Transfer.self)

  let handle: CFTypeRef
  init(_ handle: CFTypeRef) { self.handle = handle }

  func write(_ control: Control, _ value: UInt16?) -> Bool {
    var packet = DDC.packet(control, value: value)
    return packet.withUnsafeMutableBytes { bytes in
      guard let base = bytes.baseAddress else { return false }
      return Self.send?(handle, 0x37, 0x51, base, UInt32(bytes.count)) == 0
    }
  }

  func read(_ control: Control) -> Level? {
    for _ in 0..<2 {
      guard write(control, nil) else { continue }
      usleep(50000)
      var reply = [UInt8](repeating: 0, count: 11)
      if Self.receive?(handle, 0x37, 0, &reply, 11) == 0,
        let level = DDC.parse(reply, for: control)
      {
        return level
      }
    }
    return nil
  }

  static func property(_ entry: io_object_t, _ key: String) -> Any? {
    IORegistryEntryCreateCFProperty(entry, key as CFString, nil, 0)?.takeRetainedValue()
  }

  static func discover() -> [ScreenIdentity: Bus] {
    #if arch(arm64)
      var ports: [ScreenIdentity: Bus] = [:]
      var iterator: io_iterator_t = 0
      let root = IORegistryGetRootEntry(kIOMainPortDefault)
      defer { IOObjectRelease(root) }
      guard
        IORegistryEntryCreateIterator(
          root, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator)
          == KERN_SUCCESS
      else { return [:] }
      defer { IOObjectRelease(iterator) }
      var framebuffer: ScreenIdentity?
      var index: UInt32 = 0
      while true {
        let entry = IOIteratorNext(iterator)
        guard entry != 0 else { break }
        defer { IOObjectRelease(entry) }
        var name = [CChar](repeating: 0, count: 128)
        guard IORegistryEntryGetName(entry, &name) == KERN_SUCCESS else { continue }
        switch name.withUnsafeBufferPointer({ String(cString: $0.baseAddress!) }) {
        case "AppleCLCD2", "IOMobileFramebufferShim":
          index += 1
          var path = [CChar](repeating: 0, count: 4096)
          let found = IORegistryEntryGetPath(entry, kIOServicePlane, &path) == KERN_SUCCESS
          let attributes = property(entry, "DisplayAttributes") as? [String: Any]
          let product = attributes?["ProductAttributes"] as? [String: Any]
          framebuffer = ScreenIdentity(
            id: index, name: product?["ProductName"] as? String ?? "",
            serial: product?["SerialNumber"] as? UInt32 ?? 0,
            location: found
              ? path.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } : nil)
        case "DCPAVServiceProxy":
          guard let framebuffer, property(entry, "Location") as? String == "External",
            let service = create?(nil, entry)?.takeRetainedValue()
          else { continue }
          ports[framebuffer] = Bus(service)
        default: continue
        }
      }
      return ports
    #else
      return [:]
    #endif
  }
}

public actor ExternalDisplays {
  private var connections: [UInt32: Bus] = [:]
  public init() {}

  public func probe(_ displays: [ScreenIdentity]) -> [UInt32: [Control: Level]] {
    connections.removeAll()
    guard !displays.isEmpty else { return [:] }
    let ports = Bus.discover()
    var result: [UInt32: [Control: Level]] = [:]
    for display in displays {
      guard let port = display.match(in: Array(ports.keys)),
        port.match(in: displays) == display, let bus = ports[port]
      else { continue }
      connections[display.id] = bus
      for control in Control.allCases {
        if let level = bus.read(control) { result[display.id, default: [:]][control] = level }
      }
    }
    return result
  }

  public func set(_ id: UInt32, control: Control, value: UInt16) -> Bool {
    guard CGDisplayIsOnline(id) != 0, let bus = connections[id] else { return false }
    let first = bus.write(control, value)
    usleep(10000)
    return bus.write(control, value) || first
  }
}
