import AVFoundation
import CoreAudio

struct PulseActivity: Sendable {
  let camera: Bool?
  let microphone: Bool?

  static func cameraDiscovery() -> AVCaptureDevice.DiscoverySession {
    AVCaptureDevice.DiscoverySession(
      deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera],
      mediaType: .video, position: .unspecified
    )
  }

  static func read(cameras: AVCaptureDevice.DiscoverySession) -> PulseActivity {
    // vx-bot/NOTE: A duplex audio device can be running solely for playback.
    let processes = (try? AudioHardwareSystem.shared.processes) ?? []
    return PulseActivity(
      camera: anyInUse(cameras.devices) { $0.isConnected ? $0.isInUseByAnotherApplication : nil },
      microphone: anyInUse(processes) { try? $0.isRunningInput }
    )
  }

  static func anyInUse<Source>(_ sources: [Source], read: (Source) -> Bool?) -> Bool? {
    guard !sources.isEmpty else { return nil }
    var complete = true
    for source in sources {
      guard let active = read(source) else {
        complete = false
        continue
      }
      if active { return true }
    }
    return complete ? false : nil
  }
}
