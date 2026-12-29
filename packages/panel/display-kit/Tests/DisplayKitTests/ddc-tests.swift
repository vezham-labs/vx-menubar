import Foundation
import Testing

@testable import DisplayKit

private final class MonitorStub: DDCTransport {
  var replies: [[UInt8]] = []
  var reads: [UInt8] = []
  var delays: [Int] = []
  var writes: [UInt8] = []
  var acceptsWrites = true

  func read(code: UInt8, delayMilliseconds: Int) -> [UInt8]? {
    reads.append(code)
    delays.append(delayMilliseconds)
    return replies.isEmpty ? nil : replies.removeFirst()
  }

  func write(code: UInt8, value: UInt16) -> Bool {
    writes.append(code)
    return acceptsWrites
  }
}

private func response(_ code: UInt8, current: UInt8, maximum: UInt8 = 100) -> [UInt8] {
  let message: [UInt8] = [0x6E, 0x88, 2, 0, code, 0, 0, maximum, 0, current]
  return message + [message.reduce(0x50, ^)]
}

private func singleControl(_ control: Control) -> DDCSettings {
  var settings = DDCSettings()
  for other in Control.allCases where other != control { settings[other].enabled = false }
  return settings
}

#if arch(arm64)
  @Test func eachAppleSiliconPortUsesItsOwnBridgeAddress() {
    let providers: [String?] = [
      nil, "AppleDCPMCDP29XX", "AppleDCPDPDevice", "AppleDCPMCDP29XX-Other", "HDMI",
    ]
    let addresses = providers.map { AppleSiliconDDCAddress(providerClass: $0).rawValue }
    #expect(addresses == [0x37, 0xB7, 0x37, 0x37, 0x37])
  }
#endif

@Test func hdmiBridgeRequiresAValidMonitorReply() throws {
  // vx-bot/NOTE: The bridge itself can acknowledge a request without returning the Dell's level.
  let bridge: [UInt8] = [110, 133, 194, 0, 0, 3, 0, 113, 110, 0, 0]
  let monitor: [UInt8] = [110, 136, 2, 0, 16, 0, 0, 100, 0, 30, 222]
  let bus = MonitorStub()
  let session = DDCConnection(transport: bus, settings: singleControl(.brightness))
  bus.replies = [bridge, bridge]
  session.probe()
  #expect(!session.write(.brightness, value: 29))
  #expect(bus.writes.isEmpty)
  bus.replies = [monitor]
  session.probe()
  let level = try #require(session.levels[.brightness])
  #expect(!level.isAssumed && level.current == 30 && level.maximum == 100)
  #expect(session.write(.brightness, value: 29))
  #expect(session.levels[.brightness]?.current == 29)
}

@Test func intelPacketsIncludeHostBeforeChecksumming() {
  let get = DDC.packet(code: 0x10, value: nil, includeHost: true)
  let set = DDC.packet(code: 0x10, value: 50, includeHost: true)
  #expect(get == [0x51, 0x82, 1, 0x10, 0xAC])
  #expect(set == [0x51, 0x84, 3, 0x10, 0, 50, 0x9A])
}

@Test func edidDisambiguatesSameModelWithoutGuessing() {
  var source = ScreenIdentity(id: 1, name: "Office", serial: 0)
  source.fingerprint = DisplayFingerprint(properties: [
    "DisplayVendorID": 4268, "DisplayProductID": 53744,
    "DisplayYearManufacture": 2026, "DisplayWeekManufacture": 38,
    "DisplayHorizontalImageSize": 600, "DisplayVerticalImageSize": 340,
  ])
  var port = ScreenIdentity(id: 2, name: "DELL SE2726D", serial: 0)
  port.fingerprint = DisplayFingerprint(edid: "10ACF0D1-0000-0000-2624-0103803C2278")
  #expect(port.fingerprint == source.fingerprint)
  var other = ScreenIdentity(id: 3, name: port.name, serial: 0)
  other.fingerprint = DisplayFingerprint(edid: "10ACF0D1-0000-0000-2623-0103803C2278")
  #expect(source.match(in: [other, port]) == port)
  other.fingerprint = port.fingerprint
  #expect(source.match(in: [port, other]) == nil)
  other.fingerprint.model += 1
  #expect(source.match(in: [other]) == nil)
  let virtual = ScreenIdentity(id: 4, name: port.name, serial: 0, isVirtual: true)
  #expect(virtual.match(in: [port]) == nil)
  #expect(port.match(in: [virtual]) == nil)
  #expect(DisplayFingerprint(edid: "bad") == DisplayFingerprint())
}

@Test func customControlsValidateBeforeAnyTraffic() {
  for badCodes: [UInt8] in [
    [0x04], [0x60], [0xD6], [0x10, 0x10], [0x12], [0x10, 0x13, 0x6B, 0x6D, 0x6F],
  ] {
    var settings = DDCSettings()
    settings[.brightness].codes = badCodes
    #expect(settings.validationError(for: .brightness) != nil)
  }
  var settings = singleControl(.brightness)
  settings[.brightness].codes = [0x04]
  let bus = MonitorStub()
  let session = DDCConnection(transport: bus, settings: settings)
  session.probe()
  #expect(session.levels.isEmpty)
  #expect(!session.write(.brightness, value: 1))
  #expect(bus.reads.isEmpty && bus.writes.isEmpty)
  settings[.brightness].codes = []
  settings.attempts = -1
  #expect(settings.validationError(for: .brightness) != nil)
  settings.attempts = 2
  settings.delayMilliseconds = Int.max
  #expect(settings.validationError(for: .brightness) != nil)
  settings.delayMilliseconds = 50
  settings[.brightness].curve = .nan
  #expect(settings.validationError(for: .brightness) != nil)
  settings[.brightness].curve = 1
  settings[.brightness].minimum = -1
  #expect(settings.validationError(for: .brightness) != nil)
  settings[.brightness].minimum = 80
  settings[.brightness].maximum = 30
  #expect(settings.validationError(for: .brightness) != nil)
}

@Test func customCommandsRetryAndRetainCalibratedState() throws {
  var settings = singleControl(.brightness)
  settings.attempts = 3
  settings.delayMilliseconds = 75
  settings[.brightness].codes = [0x13, 0x6B]
  settings[.brightness].minimum = 10
  settings[.brightness].maximum = 90
  settings[.brightness].curve = 2
  settings[.brightness].inverted = true
  let data = try JSONEncoder().encode(settings)
  #expect(try JSONDecoder().decode(DDCSettings.self, from: data) == settings)
  let bus = MonitorStub()
  bus.replies = [[0], response(0x10, current: 5), response(0x13, current: 30)]
  let session = DDCConnection(transport: bus, settings: settings)
  session.probe()
  #expect(bus.reads == [0x13, 0x13, 0x13])
  #expect(bus.delays == [75, 75, 75])
  #expect(bus.writes.isEmpty)
  let level = try #require(session.levels[.brightness])
  #expect(level.deviceMaximum == 100 && level.minimum == 10 && level.maximum == 90)
  #expect(level.fraction == 0.5 && level.scaled(0.5) == 30)
  #expect(level.scaled(1) == 10 && level.scaled(0) == 90)
  #expect(level.replacing(current: 100).fraction == 0)
  #expect(level.replacing(current: 0).fraction == 1)
  #expect(!session.write(.brightness, value: 91))
  #expect(!session.write(.volume, value: 40))
  #expect(session.write(.brightness, value: 55))
  #expect(session.levels[.brightness] == level.replacing(current: 55))
  #expect(bus.writes == [0x13, 0x13, 0x6B, 0x6B])
}

@Test(arguments: [Control.contrast, .volume])
func linearControlCommandsMatchMonitorControlAtHalfSteps(_ control: Control) throws {
  // vx-bot/REF: MonitorControl 7cfe645 OtherDisplay.convValueToDDC with a linear curve.
  var profile = DDCControlSettings()
  let standard = try #require(
    Level(current: 50, reportedMaximum: 100, control: control, profile: profile))
  #expect(standard.scaled(0.145) == 15)
  #expect(standard.scaled(0.265) == 26)
  #expect(standard.scaled(0.285) == 29)

  profile.inverted = true
  profile.minimum = 10
  profile.maximum = 90
  let calibrated = try #require(
    Level(current: 50, reportedMaximum: 100, control: control, profile: profile))
  #expect(calibrated.scaled(0.64375) == 39)
  #expect(calibrated.scaled(0.75625) == 29)
  #expect(calibrated.scaled(-1) == 90)
  #expect(calibrated.scaled(2) == 10)
}

@Test(arguments: [Control.brightness, .contrast, .volume])
func calibratedCommandsRoundTripRawSteps(_ control: Control) throws {
  var profile = DDCControlSettings()
  profile.minimum = 100
  profile.maximum = 900
  for inverted in [false, true] {
    for curve in [0.25, 0.9, 1, 2.1, 4] {
      profile.inverted = inverted
      profile.curve = curve
      let level = try #require(
        Level(current: 300, reportedMaximum: 1024, control: control, profile: profile))
      #expect(level.scaled(.nan) == level.current)
      for value in stride(from: UInt16(100), through: 900, by: 25) {
        let point = level.replacing(current: value)
        #expect(point.scaled(point.fraction) == value)
      }
    }
  }
}

@Test func writeOnlyRequiresOptInAndKeepsLastSuccessfulValue() throws {
  var settings = singleControl(.contrast)
  let bus = MonitorStub()
  let unreadable = DDCConnection(transport: bus, settings: settings)
  unreadable.probe()
  #expect(!unreadable.write(.contrast, value: 30))
  #expect(bus.reads.count == 2 && bus.writes.isEmpty)
  settings[.contrast].writeOnly = true
  #expect(settings.validationError(for: .contrast) != nil)
  settings[.contrast].maximum = 100
  settings[.contrast].initialValue = 120
  #expect(settings.validationError(for: .contrast) != nil)
  settings[.contrast].initialValue = 40
  let session = DDCConnection(transport: bus, settings: settings)
  session.probe()
  let level = try #require(session.levels[.contrast])
  #expect(level.isAssumed && level.current == 40)
  #expect(bus.reads.count == 2 && bus.writes.isEmpty)
  #expect(session.write(.contrast, value: 20))
  bus.acceptsWrites = false
  #expect(!session.write(.contrast, value: 30))
  let next = DDCConnection(transport: bus, settings: settings)
  next.probe(previous: session)
  #expect(next.levels[.contrast]?.current == 20)
}

@Test(arguments: [Control.volume, .mute])
func readableAudioRequiresConfirmedChanges(_ control: Control) throws {
  let bus = MonitorStub()
  let settings = singleControl(control)
  let code = control.rawValue
  let original: UInt8 = control == .volume ? 100 : 1
  let target: UInt8 = control == .volume ? 99 : 2
  let maximum: UInt8 = control == .volume ? 100 : 2
  let stale = response(code, current: original, maximum: maximum)
  let accepted = response(code, current: target, maximum: maximum)
  let session = DDCConnection(transport: bus, settings: settings)
  bus.replies = [stale, stale, stale]
  session.probe()
  let previous = try #require(session.levels[control])

  #expect(!session.write(control, value: UInt16(target)))
  #expect(session.levels[control] == previous)
  #expect(bus.reads == [code, code, code])
  #expect(bus.writes == [code, code])

  var corrupt = accepted
  corrupt[10] ^= 1
  bus.replies = [corrupt]
  #expect(!session.write(control, value: UInt16(target)))
  #expect(session.levels[control] == previous)

  bus.replies = [stale, accepted]
  #expect(session.write(control, value: UInt16(target)))
  #expect(session.levels[control]?.current == UInt16(target))
  #expect(bus.replies.isEmpty)
}

@Test func volumeReadbackUsesConfiguredCommandAndDelay() {
  var settings = singleControl(.volume)
  settings[.volume].codes = [0x6B]
  settings.delayMilliseconds = 35
  settings.attempts = 1
  let bus = MonitorStub()
  let session = DDCConnection(transport: bus, settings: settings)
  bus.replies = [
    response(0x6B, current: 50), response(0x62, current: 40), response(0x6B, current: 40),
  ]
  session.probe()
  #expect(!session.write(.volume, value: 40))
  #expect(session.write(.volume, value: 40))
  bus.acceptsWrites = false
  #expect(!session.write(.volume, value: 30))
  #expect(bus.reads == [0x6B, 0x6B, 0x6B])
  #expect(bus.delays == [35, 35, 35])
  #expect(session.levels[.volume]?.current == 40)
}

@Test func writeOnlyVolumeStaysExplicitlyAssumed() {
  var settings = singleControl(.volume)
  settings[.volume].writeOnly = true
  settings[.volume].maximum = 100
  settings[.volume].initialValue = 20
  let bus = MonitorStub()
  let session = DDCConnection(transport: bus, settings: settings)
  session.probe()
  #expect(session.write(.volume, value: 25))
  #expect(session.levels[.volume]?.current == 25)
  #expect(session.levels[.volume]?.isAssumed == true)
  #expect(bus.reads.isEmpty)
}

@Test func explicitMuteStateAndRange() {
  var settings = singleControl(.mute)
  settings[.mute].writeOnly = true
  #expect(settings.validationError(for: .mute) != nil)
  settings[.mute].initialValue = 2
  let session = DDCConnection(transport: MonitorStub(), settings: settings)
  session.probe()
  #expect(session.levels[.mute]?.current == 2)
  #expect(!session.write(.mute, value: 0))
  #expect(session.write(.mute, value: 1))
}
