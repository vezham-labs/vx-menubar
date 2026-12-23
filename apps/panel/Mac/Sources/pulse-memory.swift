import Darwin

struct PulseMemoryUsage: Sendable {
  let app: UInt64
  let wired: UInt64
  let compressed: UInt64

  init(pages: vm_statistics64, pageSize: UInt64) {
    // vx-bot/NOTE: Exclude reclaimable pages from app memory. Use the physical
    // size of the compressor, not the expanded size of the pages it contains.
    app =
      UInt64(pages.internal_page_count - min(pages.internal_page_count, pages.purgeable_count))
      * pageSize
    wired = UInt64(pages.wire_count) * pageSize
    compressed = UInt64(pages.compressor_page_count) * pageSize
  }

  static func sample() -> Self? {
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    var pages = vm_statistics64()
    var length = mach_msg_type_number_t(
      MemoryLayout.size(ofValue: pages) / MemoryLayout<integer_t>.size)
    let count = Int(length)
    let result = withUnsafeMutablePointer(to: &pages) {
      $0.withMemoryRebound(to: integer_t.self, capacity: count) {
        host_statistics64(host, HOST_VM_INFO64, $0, &length)
      }
    }
    guard result == KERN_SUCCESS, Int(length) == count else { return nil }
    return Self(pages: pages, pageSize: UInt64(getpagesize()))
  }
}
