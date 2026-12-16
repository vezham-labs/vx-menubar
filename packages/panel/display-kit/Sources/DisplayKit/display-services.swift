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

  private static func properties(_ id: UInt32) -> [String: Any] {
    info?(id)?.takeRetainedValue() as? [String: Any] ?? [:]
  }

  public static func productName(_ id: CGDirectDisplayID) -> String? {
    localizedName(properties(id))
  }

  static func localizedName(_ properties: [String: Any]) -> String? {
    if let name = properties["DisplayProductName"] as? String { return name }
    guard let names = properties["DisplayProductName"] as? [String: String] else { return nil }
    let preferred = Bundle.preferredLocalizations(from: Array(names.keys))
    return preferred.compactMap { names[$0] }.first ?? names["en_US"] ?? names.values.first
  }

  public static func identity(_ id: UInt32, name: String) -> ScreenIdentity {
    let props = properties(id)
    var identity = ScreenIdentity(
      id: id, name: name, serial: CGDisplaySerialNumber(id),
      location: props["IODisplayLocation"] as? String,
      isVirtual: props["kCGDisplayIsVirtualDevice"] as? Bool == true
        || props["kCGDisplayIsAirPlay"] as? Bool == true)
    identity.fingerprint = DisplayFingerprint(properties: props)
    identity.fingerprint.vendor = Int(CGDisplayVendorNumber(id))
    identity.fingerprint.model = Int(CGDisplayModelNumber(id))
    return identity
  }
}

#if arch(arm64)
  enum AppleSiliconDDCAddress: UInt32 {
    case standard = 0x37
    case mcdp29xx = 0xB7

    init(providerClass: String?) {
      // vx-bot/REF: waydabber/m1ddc#60. Only this bridge routes DDC through 0xB7.
      self = providerClass == "AppleDCPMCDP29XX" ? .mcdp29xx : .standard
    }
  }

  private final class AppleSiliconBus: DDCTransport {
    typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    typealias Transfer =
      @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> Int32
    static let create = symbol(
      UnsafeMutableRawPointer(bitPattern: -2), "IOAVServiceCreateWithService", as: Create.self)
    static let send = symbol(
      UnsafeMutableRawPointer(bitPattern: -2), "IOAVServiceWriteI2C", as: Transfer.self)
    static let receive = symbol(
      UnsafeMutableRawPointer(bitPattern: -2), "IOAVServiceReadI2C", as: Transfer.self)

    private let handle: CFTypeRef
    private let chipAddress: UInt32

    private init(_ handle: CFTypeRef, proxy: io_registry_entry_t) {
      self.handle = handle
      chipAddress = AppleSiliconDDCAddress(providerClass: Self.providerClass(of: proxy)).rawValue
    }

    private static func providerClass(of proxy: io_registry_entry_t) -> String? {
      var parent: io_registry_entry_t = 0
      guard IORegistryEntryGetParentEntry(proxy, kIOServicePlane, &parent) == KERN_SUCCESS else {
        return nil
      }
      defer { IOObjectRelease(parent) }
      return property(parent, "EPICProviderClass") as? String
    }

    private func send(code: UInt8, value: UInt16?) -> Bool {
      var packet = DDC.packet(code: code, value: value)
      return packet.withUnsafeMutableBytes { bytes in
        guard let base = bytes.baseAddress else { return false }
        return Self.send?(handle, chipAddress, 0x51, base, UInt32(bytes.count)) == 0
      }
    }

    func write(code: UInt8, value: UInt16) -> Bool {
      send(code: code, value: value)
    }

    func read(code: UInt8, delayMilliseconds: Int) -> [UInt8]? {
      guard send(code: code, value: nil) else { return nil }
      usleep(useconds_t(delayMilliseconds * 1000))
      var reply = [UInt8](repeating: 0, count: 11)
      guard Self.receive?(handle, chipAddress, 0, &reply, 11) == 0 else { return nil }
      return reply
    }

    static func property(_ entry: io_object_t, _ key: String) -> Any? {
      IORegistryEntryCreateCFProperty(entry, key as CFString, nil, 0)?.takeRetainedValue()
    }

    static func discover() -> [ScreenIdentity: AppleSiliconBus] {
      var ports: [ScreenIdentity: AppleSiliconBus] = [:]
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
          var identity = ScreenIdentity(
            id: index, name: product?["ProductName"] as? String ?? "",
            serial: product?["SerialNumber"] as? UInt32 ?? 0,
            location: found
              ? path.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } : nil)
          if let edid = property(entry, "EDID UUID") as? String {
            identity.fingerprint = DisplayFingerprint(edid: edid)
          }
          framebuffer = identity
        case "DCPAVServiceProxy":
          guard let framebuffer, property(entry, "Location") as? String == "External",
            let service = create?(nil, entry)?.takeRetainedValue()
          else { continue }
          ports[framebuffer] = AppleSiliconBus(service, proxy: entry)
        default: continue
        }
      }
      return ports
    }
  }
#endif

public actor ExternalDisplays {
  private var connections: [UInt32: DDCConnection] = [:]
  private var identities: [UInt32: ScreenIdentity] = [:]
  public init() {}

  public func probe(_ displays: [ScreenIdentity], settings: [UInt32: DDCSettings] = [:]) -> [UInt32:
    [Control: Level]]
  {
    let physical = displays.filter {
      !$0.isVirtual && CGDisplayIsBuiltin($0.id) == 0 && CGDisplayIsOnline($0.id) != 0
    }
    guard !physical.isEmpty else {
      connections.removeAll()
      identities.removeAll()
      return [:]
    }
    #if arch(arm64)
      let ports = AppleSiliconBus.discover()
    #elseif arch(x86_64)
      let ports = IntelBus.discover()
    #endif
    var next: [UInt32: DDCConnection] = [:]
    var matched: [UInt32: ScreenIdentity] = [:]
    for display in physical {
      guard let port = display.match(in: Array(ports.keys)),
        port.match(in: physical) == display, let bus = ports[port]
      else { continue }
      let connection = DDCConnection(
        transport: bus, settings: settings[display.id] ?? DDCSettings())
      connection.probe(previous: identities[display.id] == display ? connections[display.id] : nil)
      guard !Task.isCancelled else { return [:] }
      if !connection.levels.isEmpty {
        next[display.id] = connection
        matched[display.id] = display
      }
    }
    connections = next
    identities = matched
    return next.mapValues(\.levels)
  }

  public func set(_ id: UInt32, control: Control, value: UInt16) -> Bool {
    guard !Task.isCancelled, CGDisplayIsOnline(id) != 0, let connection = connections[id] else {
      return false
    }
    return connection.write(control, value: value)
  }
}
