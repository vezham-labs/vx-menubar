import AppKit
import DiskArbitration
import IOKit

struct PulseVolume: Identifiable, Equatable, Sendable {
  let url: URL
  let device: String
  let mediaID: UInt64
  let uuid: String?
  let image: Bool

  var id: URL { url }
  var name: String { url.lastPathComponent }
  var exclusion: String { uuid.map { "uuid." + $0 } ?? "name." + name }

  static func diskImage(_ properties: [String: Any]) -> Bool {
    let model = properties[kDADiskDescriptionDeviceModelKey as String] as? String
    let transport = properties[kDADiskDescriptionDeviceProtocolKey as String] as? String
    return model == "Disk Image" && transport == "Virtual Interface"
  }

  static func mounted() -> [Self] {
    let keys: Set<URLResourceKey> = [
      .volumeIsLocalKey, .volumeIsEjectableKey, .volumeIsInternalKey, .volumeUUIDStringKey,
    ]
    guard let session = DASessionCreate(kCFAllocatorDefault),
      let volumes = FileManager.default.mountedVolumeURLs(
        includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes)
    else { return [] }
    return volumes.compactMap { url in
      guard url.deletingLastPathComponent().path == "/Volumes",
        let info = try? url.resourceValues(forKeys: keys),
        info.volumeIsLocal == true,
        let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
        let whole = DADiskCopyWholeDisk(disk), let bsd = DADiskGetBSDName(whole),
        let properties = DADiskCopyDescription(whole) as? [String: Any]
      else { return nil }
      let image =
        diskImage(properties) || diskImage(DADiskCopyDescription(disk) as? [String: Any] ?? [:])
      guard
        image
          || (info.volumeIsEjectable == true && info.volumeIsInternal == false
            && properties[kDADiskDescriptionDeviceInternalKey as String] as? Bool != true)
      else { return nil }
      let media = DADiskCopyIOMedia(disk)
      guard media != IO_OBJECT_NULL else { return nil }
      defer { IOObjectRelease(media) }
      var identity: UInt64 = 0
      guard IORegistryEntryGetRegistryEntryID(media, &identity) == KERN_SUCCESS else { return nil }
      let device = properties[kDADiskDescriptionDevicePathKey as String] as? String ?? ""
      return Self(
        url: url, device: device.isEmpty ? String(cString: bsd) : device,
        mediaID: identity, uuid: info.volumeUUIDString, image: image)
    }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  // vx-bot/NOTE: A failed eject can leave open files on any sibling volume.
  // Ask for owning processes only, without scanning directories or collecting filenames.
  func busyApps() -> [String] {
    let flags = UInt32(PROC_LISTPIDSPATH_PATH_IS_VOLUME | PROC_LISTPIDSPATH_EXCLUDE_EVTONLY)
    let bytes = proc_listpidspath(UInt32(PROC_ALL_PIDS), 0, url.path, flags, nil, 0)
    guard bytes > 0 else { return [] }
    var pids = [Int32](repeating: 0, count: Int(bytes) / MemoryLayout<Int32>.stride + 16)
    let result = pids.withUnsafeMutableBytes { buffer in
      proc_listpidspath(
        UInt32(PROC_ALL_PIDS), 0, url.path, flags, buffer.baseAddress, Int32(buffer.count))
    }
    guard result > 0 else { return [] }
    return pids.prefix(Int(result) / MemoryLayout<Int32>.stride).compactMap { pid in
      guard pid > 1, pid != getpid() else { return nil }
      if let name = NSRunningApplication(processIdentifier: pid)?.localizedName { return name }
      var buffer = [UInt8](repeating: 0, count: 128)
      let size = buffer.withUnsafeMutableBytes { proc_name(pid, $0.baseAddress, UInt32($0.count)) }
      return size > 0 ? String(decoding: buffer.prefix(Int(size)), as: UTF8.self) : nil
    }
  }
}

struct PulseDrive: Identifiable, Equatable, Sendable {
  let id: String
  let volumes: [PulseVolume]
  var name: String { volumes.map(\.name).joined(separator: ", ") }
  var image: Bool { volumes.allSatisfy(\.image) }

  // vx-bot/NOTE: Eject acts on the whole device. Ignore every sibling if one
  // volume was excluded, and recheck the exact mounts before each operation.
  static func available(
    _ volumes: [PulseVolume], ignoring ignored: Set<String>, imagesOnly: Bool = false
  ) -> [Self] {
    Dictionary(grouping: volumes, by: \.device).compactMap { device, group in
      guard group.allSatisfy({ !ignored.contains($0.exclusion) }) else { return nil }
      let drive = Self(id: device, volumes: group)
      return imagesOnly && !drive.image ? nil : drive
    }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  func eject(
    mounted: () -> [PulseVolume] = PulseVolume.mounted,
    unmount: (URL) throws -> Void = { try NSWorkspace.shared.unmountAndEjectDevice(at: $0) },
    owners: (PulseVolume) -> [String] = { $0.busyApps() }
  ) -> String? {
    guard let volume = volumes.first,
      mounted().filter({ $0.device == id }) == volumes
    else { return name + " changed. Check the connected disks and try again." }
    do {
      try unmount(volume.url)
      return nil
    } catch {
      let current = mounted()
      let apps = Set(volumes.filter { current.contains($0) }.flatMap(owners)).sorted()
      guard !apps.isEmpty else { return name + " · " + error.localizedDescription }
      return name + " is in use by " + apps.formatted() + "."
    }
  }
}
