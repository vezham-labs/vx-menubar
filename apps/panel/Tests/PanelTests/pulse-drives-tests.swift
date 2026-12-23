import DiskArbitration
import Foundation
import Testing

@testable import Panel

struct PulseDriveTests {
  @Test func diskImageRequiresVirtualTransportAndImageModel() {
    let model = kDADiskDescriptionDeviceModelKey as String
    let transport = kDADiskDescriptionDeviceProtocolKey as String
    #expect(PulseVolume.diskImage([model: "Disk Image", transport: "Virtual Interface"]))
    #expect(!PulseVolume.diskImage([model: "External SSD", transport: "Virtual Interface"]))
    #expect(!PulseVolume.diskImage([model: "Disk Image", transport: "USB"]))
    #expect(!PulseVolume.diskImage([:]))
  }

  private func volume(
    _ name: String, device: String = "disk1", mediaID: UInt64 = 12,
    image: Bool = false
  ) -> PulseVolume {
    PulseVolume(
      url: URL(fileURLWithPath: "/Volumes/" + name), device: device, mediaID: mediaID,
      uuid: name + "-ID", image: image)
  }

  @Test func ejectionGroupsSiblingsAndHonorsExclusionsAcrossModes() throws {
    let one = volume("One")
    let two = volume("Two", mediaID: 13)
    let image = volume("Installer", device: "disk2", mediaID: 14, image: true)
    let mounted = [one, two, image]
    let all = PulseDrive.available(mounted, ignoring: [])
    #expect(all.count == 2)
    #expect(all.filter(\.image).map(\.name) == ["Installer"])
    let drive = try #require(all.first(where: { $0.id == "disk1" }))
    var paths = [URL]()
    let failure = drive.eject(mounted: { mounted }, unmount: { paths.append($0) })
    #expect(paths == [one.url] && failure == nil)
    #expect(PulseDrive.available(mounted, ignoring: [two.exclusion]) == all.filter(\.image))
    #expect(PulseDrive.available(mounted, ignoring: [image.exclusion]).filter(\.image).isEmpty)
  }

  @Test func hotSwapsAndNewSiblingVolumesCancelEjection() throws {
    let original = volume("Work")
    let drive = try #require(PulseDrive.available([original], ignoring: []).first)
    for mounted in [[], [volume("Work", mediaID: 20)], [original, volume("Second", mediaID: 14)]] {
      let error = drive.eject(
        mounted: { mounted }, unmount: { _ in Issue.record("Changed device was ejected") })
      #expect(error?.contains("changed") == true)
    }
  }

  @Test func busyAppsAreReportedWithoutForcingEjection() throws {
    let mounted = [volume("Photos"), volume("Work", mediaID: 14)]
    let drive = try #require(PulseDrive.available(mounted, ignoring: []).first)
    let failure = drive.eject(
      mounted: { mounted }, unmount: { _ in throw CocoaError(.fileWriteUnknown) },
      owners: { $0.name == "Work" ? ["Preview", "TextEdit"] : ["Preview"] })
    #expect(failure?.contains("Preview") == true)
    #expect(failure?.contains("TextEdit") == true)
    #expect(failure?.components(separatedBy: "Preview").count == 2)
  }
}
