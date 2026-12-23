import Foundation
import IOKit.pwr_mgt

enum PulseProcessOrigin: Equatable, Sendable {
  case shell(String)
  case ssh
  case launchd
  case application(String)
  case unknown

  init(parents: [PulseProcessInspection.Relative]) {
    let ssh = ["/usr/sbin/sshd", "/usr/libexec/sshd-session", "/usr/libexec/sshd-auth"]
    let shells = ["/bin/zsh", "/bin/bash", "/bin/sh", "/bin/ksh", "/bin/csh", "/bin/tcsh"]
    if parents.contains(where: { ssh.contains($0.executable ?? "") }) {
      self = .ssh
    } else if parents.first?.id == 1 {
      self = .launchd
    } else if let path = parents.compactMap(\.executable).first(where: { shells.contains($0) }) {
      self = .shell(URL(fileURLWithPath: path).lastPathComponent)
    } else if let app = parents.first(where: {
      $0.executable?.contains(".app/Contents/MacOS/") == true
    }) {
      self = .application(app.name)
    } else {
      self = .unknown
    }
  }

  var explanation: String {
    switch self {
    case .shell(let name): "Running under the \(name) shell."
    case .ssh: "An SSH server is in the parent chain."
    case .launchd: "launchd is the current parent. The original launch trigger may differ."
    case .application(let name): "Running under \(name)."
    case .unknown: "The visible parent chain doesn’t identify a launch source."
    }
  }
}

struct PulseSleepAssertions: OptionSet, Sendable {
  let rawValue: Int
  static let system = Self(rawValue: 1)
  static let display = Self(rawValue: 2)

  var description: String {
    switch self {
    case [.system, .display]: "Mac and display"
    case .system: "Mac"
    case .display: "display"
    default: "none"
    }
  }

  static func read(_ pid: Int32) -> Self? {
    var result: Unmanaged<CFDictionary>?
    guard IOPMCopyAssertionsByProcess(&result) == kIOReturnSuccess,
      let assertions = result?.takeRetainedValue() as NSDictionary?
    else { return nil }
    let entries = assertions[NSNumber(value: pid)] as? [NSDictionary] ?? []
    return active(entries)
  }

  static func active(_ entries: [NSDictionary]) -> Self {
    var result: Self = []
    for entry in entries {
      guard let level = entry[kIOPMAssertionLevelKey] as? NSNumber, level.uint32Value > 0,
        let type = entry[kIOPMAssertionTypeKey] as? String
      else { continue }
      switch type {
      case kIOPMAssertPreventUserIdleSystemSleep, kIOPMAssertionTypePreventSystemSleep:
        result.insert(.system)
      case kIOPMAssertPreventUserIdleDisplaySleep:
        result.insert(.display)
      default: continue
      }
    }
    return result
  }
}

struct PulseLaunchAgent: Decodable, Sendable {
  let label: String
  let program: String?
  let bundleProgram: String?
  let runAtLoad: Bool?
  let keepAlive: Bool?

  private enum CodingKeys: String, CodingKey {
    case label = "Label"
    case program = "Program"
    case bundleProgram = "BundleProgram"
    case runAtLoad = "RunAtLoad"
    case keepAlive = "KeepAlive"
  }

  init(from decoder: Decoder) throws {
    let definition = try decoder.container(keyedBy: CodingKeys.self)
    label = try definition.decode(String.self, forKey: .label)
    program = try definition.decodeIfPresent(String.self, forKey: .program)
    bundleProgram = try definition.decodeIfPresent(String.self, forKey: .bundleProgram)
    runAtLoad = try definition.decodeIfPresent(Bool.self, forKey: .runAtLoad)
    keepAlive = try? definition.decode(Bool.self, forKey: .keepAlive)
  }

  var description: String {
    [label, runAtLoad == true ? "run at load" : nil, keepAlive == true ? "keep alive" : nil]
      .compactMap { $0 }.joined(separator: " · ")
  }

  static func matching(_ path: String, bundleID: String?) -> Self? {
    let directory = "Library/LaunchAgents"
    var locations = [
      URL.homeDirectory.appending(path: directory),
      URL(fileURLWithPath: "/Library/LaunchAgents"),
      URL(fileURLWithPath: "/System/Library/LaunchAgents"),
    ]
    var package: URL?
    if let range = path.range(of: ".app/Contents/") {
      let root = URL(fileURLWithPath: String(path[..<range.lowerBound]) + ".app")
      package = root
      locations.append(root.appending(path: "Contents/Library/LaunchAgents"))
    }
    let name = URL(fileURLWithPath: path).lastPathComponent
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
    var candidates: [(Self, URL?)] = []
    for directory in locations {
      let embedded =
        directory.path == package?.appending(path: "Contents/Library/LaunchAgents").path
      guard
        let files = try? FileManager.default.contentsOfDirectory(
          at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
      else { continue }
      for file in files where file.pathExtension == "plist" {
        let stem = file.deletingPathExtension().lastPathComponent
        guard embedded || stem == bundleID || stem == name || stem.hasSuffix("." + name),
          let info = try? file.resourceValues(forKeys: keys), info.isRegularFile == true,
          info.isSymbolicLink == false, let size = info.fileSize, size <= 262_144,
          let data = try? Data(contentsOf: file),
          let definition = try? PropertyListDecoder().decode(Self.self, from: data)
        else { continue }
        candidates.append((definition, embedded ? package : nil))
      }
    }
    return match(path, candidates: candidates)
  }

  // vx-bot/NOTE: An executable can be registered under several labels. Only
  // report a unique matching definition, never infer that the job is loaded.
  static func match(_ path: String, candidates: [(Self, URL?)]) -> Self? {
    let matches = candidates.compactMap { definition, package -> Self? in
      guard !definition.label.isEmpty else { return nil }
      if let program = definition.program { return program == path ? definition : nil }
      guard let relative = definition.bundleProgram, let package, !relative.hasPrefix("/"),
        !relative.split(separator: "/").contains(".."),
        package.appending(path: relative).path == path
      else { return nil }
      return definition
    }
    return matches.count == 1 ? matches.first : nil
  }
}
