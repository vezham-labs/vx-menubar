import AppKit
import Darwin

struct PulseProcessControl: Sendable, Equatable {
  enum Action: String, Sendable {
    case quit = "Quit"
    case stop = "Stop"
    case force = "Force Quit"
  }

  struct Request: Sendable {
    let target: PulseProcessControl
    let action: Action

    var message: String {
      let description = "\(target.name) (PID \(target.identity.pid))"
      switch action {
      case .quit: return "Panel will ask \(description) to quit. Save your work first."
      case .stop:
        return "Stopping \(description) may interrupt a background task and lose unsaved work."
      case .force: return "Force Quit ends \(description) immediately. Unsaved work will be lost."
      }
    }
  }

  let identity: PulseProcess.Identity
  let name: String
  let executable: String
  let bundle: String?
  let parent: String?
  let regular: Bool

  var primaryAction: Action { regular ? .quit : .stop }

  // vx-bot/NOTE: An arbitrary PID may identify a different process by the time
  // the user confirms. Check the executable, owner and start time again on submit.
  static func inspect(_ process: PulseProcess) -> Self? {
    let pid = process.id
    guard !process.isExecutableGroup, pid > 1, pid != getpid(), process.start > 0,
      process.category != .system, let info = PulseProcesses.info(pid),
      getuid() != 0, info.pbi_uid == getuid(), info.pbi_ruid == getuid(),
      info.pbi_svuid == getuid(),
      info.pbi_flags & UInt32(PROC_FLAG_SYSTEM | PROC_FLAG_INEXIT) == 0,
      let executable = path(pid)
    else { return nil }
    let app = NSRunningApplication(processIdentifier: pid)
    let regular = app?.activationPolicy == .regular
    if regular && !process.allowsQuit(ownPID: getpid(), regular: true) { return nil }
    if process.category == .app {
      guard let app, !app.isTerminated, app.bundleIdentifier == process.bundleID,
        process.bundleID != nil
      else { return nil }
    }
    guard
      permitted(
        executable, regular: regular, bundle: app?.bundleIdentifier, home: URL.homeDirectory.path
      ), PulseProcesses.usage(pid)?.ri_proc_start_abstime == process.start
    else { return nil }
    return Self(
      identity: process.identity, name: process.name, executable: executable,
      bundle: app?.bundleIdentifier, parent: parentName(info.pbi_ppid), regular: regular)
  }

  static func permitted(_ path: String, regular: Bool, bundle: String?, home: String) -> Bool {
    guard !path.isEmpty, path.hasPrefix("/"), !path.contains("/../"),
      bundle != "app.vezham.panel",
      bundle != "com.apple.finder", !path.hasSuffix("/Panel.app/Contents/MacOS/Panel")
    else { return false }
    if regular { return bundle != nil }
    if let bundle, bundle.contains(".networkextension") || bundle.contains(".endpointsecurity") {
      return false
    }
    guard bundle?.hasPrefix("com.apple.") != true,
      !path.contains("/Library/SystemExtensions/"), !path.contains("/Contents/PlugIns/"),
      !path.contains("/Contents/XPCServices/"), !path.contains("/Contents/Library/"),
      !path.contains("/Library/LaunchAgents/")
    else { return false }
    // vx-bot/NOTE: Background controls are limited to a user's own tools and
    // third-party apps. Leave Apple services and privileged helpers alone.
    return ["/Applications/", "/usr/local/", "/opt/homebrew/", home + "/"].contains {
      path.hasPrefix($0)
    }
  }

  func matches(_ current: Self?) -> Bool {
    guard let current else { return false }
    return identity == current.identity && executable == current.executable
      && bundle == current.bundle && name == current.name && regular == current.regular
  }

  func execute(_ action: Action, process: PulseProcess) -> Bool {
    guard action == .force || action == primaryAction,
      identity == process.identity, matches(Self.inspect(process))
    else { return false }
    if regular {
      guard let app = NSRunningApplication(processIdentifier: identity.pid),
        process.matches(
          startTime: PulseProcesses.usage(identity.pid)?.ri_proc_start_abstime,
          identifier: app.bundleIdentifier), app.activationPolicy == .regular,
        !app.isTerminated
      else { return false }
      return action == .force ? app.forceTerminate() : app.terminate()
    }
    return Darwin.kill(identity.pid, action == .force ? SIGKILL : SIGTERM) == 0
  }

  static func path(_ pid: Int32) -> String? {
    var bytes = [UInt8](repeating: 0, count: Int(4 * MAXPATHLEN))
    return path(pid, buffer: &bytes)
  }

  static func path(_ pid: Int32, buffer bytes: inout [UInt8]) -> String? {
    let length = bytes.withUnsafeMutableBytes {
      proc_pidpath(pid, $0.baseAddress, UInt32($0.count))
    }
    guard length > 0, length < bytes.count else { return nil }
    let end = Int(length)
    return String(bytes: bytes.prefix(bytes[end - 1] == 0 ? end - 1 : end), encoding: .utf8)
  }

  private static func parentName(_ parent: UInt32) -> String? {
    guard parent > 0, parent <= Int32.max else { return nil }
    var bytes = [UInt8](repeating: 0, count: 256)
    let count = bytes.withUnsafeMutableBytes {
      proc_name(Int32(parent), $0.baseAddress, UInt32($0.count))
    }
    guard count > 0, count < bytes.count else { return nil }
    return String(bytes: bytes.prefix { $0 != 0 }, encoding: .utf8)
  }
}
