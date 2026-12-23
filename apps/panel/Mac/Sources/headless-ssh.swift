import Foundation

struct LoginProbe: Equatable, Sendable {
  let fingerprint: String
  let locked: Bool

  static func read(_ output: String, pinned: String? = nil) throws -> Self {
    let key = "debug1: Server host key: ssh-ed25519 "
    let lines = output.split(whereSeparator: \.isNewline)
    guard let line = lines.first(where: { $0.hasPrefix(key) }) else {
      if output.contains("HOST IDENTIFICATION HAS CHANGED") { throw HeadlessError.identity }
      throw HeadlessError.unavailable
    }
    let fingerprint = String(line.dropFirst(key.count))
    guard fingerprint.wholeMatch(of: /SHA256:[A-Za-z0-9+\/]{43}/) != nil,
      pinned == nil || pinned == fingerprint,
      output.contains("is known and matches the ED25519 host key."),
      !output.contains("Host key verification failed")
    else { throw HeadlessError.identity }
    let locked = output.contains("This system is locked. To unlock it, use a local")
    guard locked || output.contains("Authentications that can continue:") else {
      throw HeadlessError.unavailable
    }
    return Self(fingerprint: fingerprint, locked: locked)
  }
}

enum LoginSSH {
  static func arguments(host: String, user: String, unlock: Bool) throws -> [String] {
    guard HeadlessMac.valid(host: host, user: user) else { throw HeadlessError.address }
    return [
      "-F", "/dev/null", "-v", "-T", "-N", "-o", "ConnectTimeout=5",
      "-o", "StrictHostKeyChecking=yes", "-o", "UpdateHostKeys=no",
      "-o", "HostKeyAlgorithms=ssh-ed25519", "-o", "ControlPath=none",
      "-o", "NumberOfPasswordPrompts=1", "-o", "PubkeyAuthentication=no",
      "-o", "KbdInteractiveAuthentication=no", "-o", "ClearAllForwardings=yes",
      "-o", unlock ? "BatchMode=no" : "BatchMode=yes",
      "-o", unlock ? "PreferredAuthentications=password" : "PreferredAuthentications=none",
      "-l", user, host,
    ]
  }

  static func check(host: String, user: String, pin: String? = nil, password: Data? = nil)
    async throws -> LoginProbe
  {
    let process = Process()
    let input = Pipe()
    let output = Pipe()
    let supplied = password != nil
    process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
    process.arguments = try arguments(host: host, user: user, unlock: supplied)
    var environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin"]
    if supplied {
      guard pin != nil, let helper = Bundle.main.path(forResource: "link-askpass", ofType: "sh")
      else { throw HeadlessError.storage }
      environment["SSH_ASKPASS_REQUIRE"] = "force"
      environment["SSH_ASKPASS"] = helper
    }
    process.environment = environment
    process.standardInput = input
    process.standardError = output
    process.standardOutput = FileHandle.nullDevice
    let writer = input.fileHandleForWriting
    _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
    try Task.checkCancellation()
    try process.run()
    let timeout = Task {
      try await Task.sleep(for: .seconds(14))
      if process.isRunning { process.terminate() }
      try? writer.close()
    }
    defer {
      timeout.cancel()
      try? writer.close()
      if process.isRunning { process.terminate() }
    }
    return try await withTaskCancellationHandler {
      let result = try await Task.detached(priority: .userInitiated) {
        var trace = Data()
        var sent = false
        while true {
          let bytes = output.fileHandleForReading.availableData
          if bytes.isEmpty { break }
          trace.append(bytes)
          guard trace.count < 65536 else { throw HeadlessError.unavailable }
          if let password, !sent {
            let log = String(decoding: trace, as: UTF8.self)
            // vx-bot/NOTE: Verify the host and FileVault banner again on this exact
            // connection. No password goes into arguments, the environment or a shell session.
            if let state = try? LoginProbe.read(log, pinned: pin) {
              guard state.locked else { return state }
              try writer.write(contentsOf: password)
              try writer.write(contentsOf: Data([10]))
              try writer.close()
              sent = true
            }
          }
        }
        let log = String(decoding: trace, as: UTF8.self)
        let response = try LoginProbe.read(log, pinned: pin)
        if supplied && (!sent || log.contains("Permission denied")) {
          throw HeadlessError.password
        }
        return response
      }.value
      try Task.checkCancellation()
      return result
    } onCancel: {
      if process.isRunning { process.terminate() }
      try? writer.close()
    }
  }
}
