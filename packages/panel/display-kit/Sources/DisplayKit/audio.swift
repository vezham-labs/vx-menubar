import CoreAudio
import Foundation

public struct OutputAudio: Equatable, Sendable {
  public let id: AudioDeviceID
  public let name: String
  public var volume: Double?
  public var muted: Bool?
  private var channels: [UInt32] = []
  private let volumeKey = kAudioDevicePropertyVolumeScalar
  private let muteKey = kAudioDevicePropertyMute

  public init() {
    var property = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var identifier: UInt32 = 0
    var length = UInt32(MemoryLayout<UInt32>.size)
    _ = AudioObjectGetPropertyData(
      AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &length, &identifier)
    id = identifier
    property.mSelector = kAudioObjectPropertyName
    var label: Unmanaged<CFString>?
    length = UInt32(MemoryLayout<CFString>.size)
    if identifier != 0
      && AudioObjectGetPropertyData(identifier, &property, 0, nil, &length, &label) == 0,
      let label
    {
      name = label.takeRetainedValue() as String
    } else {
      name = "Default output"
    }
    guard id != 0 else { return }
    channels = writable(volumeKey, 0) ? [0] : [1, 2].filter { writable(volumeKey, $0) }
    let values = channels.compactMap { read(volumeKey, $0).map { Double(Float(bitPattern: $0)) } }
    if !values.isEmpty { volume = values.reduce(0, +) / Double(values.count) }
    if writable(muteKey, 0) { muted = read(muteKey, 0).map { $0 != 0 } }
  }

  private func property(_ key: UInt32, _ channel: UInt32) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
      mSelector: key, mScope: kAudioDevicePropertyScopeOutput, mElement: channel)
  }

  private func writable(_ key: UInt32, _ channel: UInt32) -> Bool {
    var address = property(key, channel)
    var flag: DarwinBoolean = false
    return AudioObjectHasProperty(id, &address)
      && AudioObjectIsPropertySettable(id, &address, &flag) == 0 && flag.boolValue
  }

  private func read(_ key: UInt32, _ channel: UInt32) -> UInt32? {
    var address = property(key, channel)
    var bytes: UInt32 = 4
    var value: UInt32 = 0
    return AudioObjectGetPropertyData(id, &address, 0, nil, &bytes, &value) == 0 ? value : nil
  }

  private func write(_ key: UInt32, _ channel: UInt32, _ value: UInt32) -> Bool {
    var address = property(key, channel)
    var bits = value
    return AudioObjectSetPropertyData(id, &address, 0, nil, 4, &bits) == 0
  }

  public func setVolume(_ value: Double) -> Bool {
    let amount = Float(max(0, min(1, value)))
    return !channels.isEmpty && channels.allSatisfy { write(volumeKey, $0, amount.bitPattern) }
  }

  public func setMute(_ muted: Bool) -> Bool { write(muteKey, 0, muted ? 1 : 0) }
}
