import Foundation
import IOKit

// vx-bot/NOTE: AppleSMC has no public sensor API. Keep the optional interface
// restricted to reading the actual tachometers and whole-system power.
enum PulseSMC {
  static func fastestFan() -> Int? {
    withController { connection in
      guard let count = read("FNum", from: connection), (1...10).contains(count) else {
        return nil
      }
      return (0..<Int(count)).compactMap { index -> Int? in
        guard let speed = read("F\(index)Ac", from: connection), (0...30_000).contains(speed)
        else { return nil }
        return Int(speed.rounded())
      }.max()
    }
  }

  static func systemPower() -> Double? {
    withController { connection in
      guard let watts = read("PSTR", from: connection), (0...1000).contains(watts) else {
        return nil
      }
      return watts
    }
  }

  private static func withController<T>(_ body: (io_connect_t) -> T?) -> T? {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
    guard service != IO_OBJECT_NULL else { return nil }
    defer { IOObjectRelease(service) }
    var connection: io_connect_t = 0
    guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else {
      return nil
    }
    defer { IOServiceClose(connection) }
    return body(connection)
  }

  // vx-bot/NOTE: The 80-byte SMC key message stores the key and type as
  // native-endian FourCCs. The encoding of each value is specified by its key.
  private static func read(_ key: String, from connection: io_connect_t) -> Double? {
    var request = [UInt8](repeating: 0, count: 80)
    request.replaceSubrange(0..<4, with: key.utf8.reversed())
    var response = [UInt8](repeating: 0, count: 80)
    func receive() -> Bool {
      var size = response.count
      let status = IOConnectCallStructMethod(
        connection, 2, &request, request.count, &response, &size)
      return status == KERN_SUCCESS && size == response.count && response[40] == 0
    }
    request[42] = 9  // Read key metadata.
    guard receive() else { return nil }
    let length = response.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 28, as: UInt32.self) }
    guard (1...4).contains(length) else { return nil }
    let type = String(decoding: response[32..<36].reversed(), as: UTF8.self)
    request[28] = UInt8(length)
    request[42] = 5  // Read key bytes.
    guard receive() else { return nil }
    return decode(type, bytes: Array(response[48..<(48 + Int(length))]))
  }

  static func decode(_ type: String, bytes: [UInt8]) -> Double? {
    switch (type, bytes.count) {
    case ("ui8 ", 1): return Double(bytes[0])
    case ("fpe2", 2): return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4
    case ("flt ", 4):
      let value = bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) }
      return value.isFinite ? Double(value) : nil
    default: return nil
    }
  }
}
