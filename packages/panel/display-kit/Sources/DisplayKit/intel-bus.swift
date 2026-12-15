#if arch(x86_64)
  import Foundation
  import IOKit.graphics
  import IOKit.i2c

  // vx-bot/REF: MonitorControl IntelDDC.swift (MIT), IOI2CInterface.h.
  final class IntelBus: DDCTransport {
    private let interfaces: [Interface]
    private var active: Interface?

    private init(interfaces: [Interface]) { self.interfaces = interfaces }

    static func discover() -> [ScreenIdentity: IntelBus] {
      var iterator: io_iterator_t = 0
      guard
        IOServiceGetMatchingServices(
          kIOMainPortDefault, IOServiceMatching("IOFramebuffer"), &iterator) == KERN_SUCCESS
      else { return [:] }
      defer { IOObjectRelease(iterator) }

      var buses: [ScreenIdentity: IntelBus] = [:]
      while case let framebuffer = IOIteratorNext(iterator), framebuffer != 0 {
        defer { IOObjectRelease(framebuffer) }
        var count: IOItemCount = 0
        guard IOFBGetI2CInterfaceCount(framebuffer, &count) == KERN_SUCCESS, count > 0,
          let props = IODisplayCreateInfoDictionary(
            framebuffer, IOOptionBits(kIODisplayOnlyPreferredName))?.takeRetainedValue()
            as? [String: Any]
        else { continue }
        var identity = ScreenIdentity(
          id: framebuffer, name: ApplePanel.localizedName(props) ?? "",
          serial: (props["DisplaySerialNumber"] as? NSNumber)?.uint32Value ?? 0,
          location: props["IODisplayLocation"] as? String)
        identity.fingerprint = DisplayFingerprint(properties: props)
        let interfaces = (0..<count).compactMap { Interface(framebuffer: framebuffer, index: $0) }
        if !interfaces.isEmpty { buses[identity] = IntelBus(interfaces: interfaces) }
      }
      return buses
    }

    func read(code: UInt8, delayMilliseconds: Int) -> [UInt8]? {
      let packet = DDC.packet(code: code, value: nil, includeHost: true)
      for interface in interfaces {
        guard let reply = interface.send(packet, delayMilliseconds: delayMilliseconds),
          reply.count == 11, reply[0] == 0x6E, reply[2] == 2, reply[4] == code,
          reply.reduce(0x50, ^) == 0
        else { continue }
        active = interface
        return reply
      }
      return nil
    }

    func write(code: UInt8, value: UInt16) -> Bool {
      // vx-bot/NOTE: A write-only configuration cannot disambiguate several interfaces.
      guard let interface = active ?? (interfaces.count == 1 ? interfaces.first : nil) else {
        return false
      }
      return interface.send(
        DDC.packet(code: code, value: value, includeHost: true), delayMilliseconds: nil) != nil
    }

    private final class Interface {
      let port: io_service_t
      let replyType: IOOptionBits

      init?(framebuffer: io_service_t, index: IOOptionBits) {
        var interface: io_service_t = 0
        guard IOFBCopyI2CInterfaceForBus(framebuffer, index, &interface) == KERN_SUCCESS else {
          return nil
        }
        port = interface
        let flags =
          IORegistryEntryCreateCFProperty(interface, kIOI2CTransactionTypesKey as CFString, nil, 0)?
          .takeRetainedValue() as? NSNumber
        let ddcReply = IOOptionBits(kIOI2CDDCciReplyTransactionType)
        let simple = IOOptionBits(kIOI2CSimpleTransactionType)
        replyType = ((flags?.uint32Value ?? 0) & (1 << ddcReply)) != 0 ? ddcReply : simple
      }

      deinit { IOObjectRelease(port) }

      func send(_ bytes: [UInt8], delayMilliseconds: Int?) -> [UInt8]? {
        var connection: IOI2CConnectRef?
        guard IOI2CInterfaceOpen(port, 0, &connection) == KERN_SUCCESS, let connection else {
          return nil
        }
        defer { IOI2CInterfaceClose(connection, 0) }
        var reply = [UInt8](repeating: 0, count: 11)
        var request = IOI2CRequest()
        request.sendAddress = 0x6E
        request.sendTransactionType = IOOptionBits(kIOI2CSimpleTransactionType)
        request.sendBytes = UInt32(bytes.count)
        if let delayMilliseconds {
          request.minReplyDelay = UInt64(delayMilliseconds) * 1_000_000
          request.replyAddress = 0x6F
          request.replySubAddress = 0x51
          request.replyTransactionType = replyType
          request.replyBytes = UInt32(reply.count)
        }
        let result = bytes.withUnsafeBytes { outbound in
          reply.withUnsafeMutableBytes { inbound in
            request.sendBuffer = vm_address_t(bitPattern: outbound.baseAddress)
            if delayMilliseconds != nil {
              request.replyBuffer = vm_address_t(bitPattern: inbound.baseAddress)
            }
            return IOI2CSendRequest(connection, 0, &request)
          }
        }
        guard result == KERN_SUCCESS, request.result == KERN_SUCCESS else { return nil }
        return Array(reply.prefix(Int(request.replyBytes)))
      }
    }
  }
#endif
