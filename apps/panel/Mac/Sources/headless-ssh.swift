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
  static func arguments(host: String, user: String, unlock: Bool, route: SharingRoute? = nil) throws
    -> [String]
  {
    guard HeadlessMac.valid(host: host, user: user) else { throw HeadlessError.address }
    guard !unlock || route == nil else { throw HeadlessError.address }
    var args = [
      "-F", "/dev/null", "-v", "-T", "-N", "-o", "ConnectTimeout=5",
      "-o", "StrictHostKeyChecking=yes", "-o", "UpdateHostKeys=no",
      "-o", "HostKeyAlgorithms=ssh-ed25519", "-o", "ControlPath=none",
      "-o", "NumberOfPasswordPrompts=1", "-o", "PubkeyAuthentication=no",
      "-o", unlock ? "KbdInteractiveAuthentication=yes" : "KbdInteractiveAuthentication=no", "-o",
      "ClearAllForwardings=yes",
      "-o", unlock ? "BatchMode=no" : "BatchMode=yes",
      "-o",
      unlock
        ? "PreferredAuthentications=keyboard-interactive,password"
        : "PreferredAuthentications=none",
      "-l", user,
    ]
    if let route {
      // vx-bot/NOTE: Check the RFB endpoint against the saved hostname's known_hosts entry.
      args += ["-o", "HostKeyAlias=\(host)", route.address]
    } else {
      args.append(host)
    }
    return args
  }

  static func check(_ mac: HeadlessMac, route: SharingRoute? = nil)
    async throws -> LoginProbe
  {
    let connection = try Connection(mac: mac, interactive: false, route: route)
    return try await connection.probe(pin: mac.fingerprint, interactive: false)
  }

  struct Login: Sendable {
    let probe: LoginProbe
    private let challenge: Connection?
    private let expires: ContinuousClock.Instant
    var remaining: Duration { ContinuousClock.now.duration(to: expires) }

    init(_ mac: HeadlessMac) async throws {
      // End local approval before the remote SSH authentication window closes.
      expires = ContinuousClock.now.advanced(by: .seconds(90))
      let connection = try Connection(mac: mac, interactive: true)
      probe = try await connection.probe(pin: mac.fingerprint, interactive: true)
      challenge = probe.locked ? connection : nil
    }

    func respond(_ password: Data) async throws {
      guard let challenge, remaining > .zero else { throw HeadlessError.prompt }
      try await challenge.respond(password)
    }
  }

  // A manual retry is a separate, user-entered login. No Keychain access or
  // replay of a saved password when SSH omits its FileVault banner.
  static func signInOnce(_ mac: HeadlessMac, password: Data) async throws -> LoginProbe {
    try LoginVault.validate(password)
    let connection = try Connection(mac: mac, interactive: true)
    let probe = try await connection.probe(pin: mac.fingerprint, interactive: true, manual: true)
    try await connection.respond(password)
    return probe
  }

  // vx-bot/NOTE: The SSH connection that showed the FileVault banner must still be
  // waiting for its first password. A later connection can reach a different boot phase.
  static func verifiedPrompt(_ log: String, pin: String, manual: Bool = false) throws -> LoginProbe
  {
    let probe = try LoginProbe.read(log, pinned: pin)
    if probe.locked || manual {
      guard log.contains("\nPANEL-ASKPASS-READY\n"),
        !log.contains("Permission denied")
      else { throw HeadlessError.prompt }
    }
    return probe
  }

  private final class Connection: Sendable {
    private let knownHost: HeadlessKnownHost?
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()

    init(mac: HeadlessMac, interactive: Bool, route: SharingRoute? = nil) throws {
      knownHost = try mac.checkedIdentity().map(HeadlessKnownHost.init)
      process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
      var args = try arguments(host: mac.host, user: mac.user, unlock: interactive, route: route)
      if let knownHost {
        let path = knownHost.file.path
        guard !path.contains(where: { $0.isWhitespace || "\"%\\".contains($0) }) else {
          throw HeadlessError.storage
        }
        args.insert(contentsOf: ["-o", "UserKnownHostsFile=\(path)"], at: 0)
      }
      process.arguments = args
      var environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin"]
      if interactive {
        guard let helper = Bundle.main.path(forResource: "link-askpass", ofType: "sh")
        else { throw HeadlessError.storage }
        environment["SSH_ASKPASS_REQUIRE"] = "force"
        environment["SSH_ASKPASS"] = helper
      }
      process.environment = environment
      process.standardInput = input
      process.standardError = output
      process.standardOutput = FileHandle.nullDevice
      _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
      try Task.checkCancellation()
      try process.run()
    }

    deinit { stop() }

    private func stop() {
      if process.isRunning { process.terminate() }
      try? input.fileHandleForWriting.close()
    }

    func probe(pin: String?, interactive: Bool, manual: Bool = false) async throws -> LoginProbe {
      let log = try await read(untilPrompt: interactive)
      if interactive {
        guard let pin else { throw HeadlessError.identity }
        let probe = try verifiedPrompt(log, pin: pin, manual: manual)
        if !manual && !probe.locked { stop() }
        return probe
      }
      return try LoginProbe.read(log, pinned: pin)
    }

    func respond(_ password: Data) async throws {
      try Task.checkCancellation()
      try LoginVault.validate(password)
      guard process.isRunning else { throw HeadlessError.prompt }
      do {
        let writer = input.fileHandleForWriting
        try writer.write(contentsOf: password)
        try writer.write(contentsOf: Data([10]))
        try writer.close()
      } catch { throw HeadlessError.prompt }
      let reply = try await read(untilPrompt: false, sent: true)
      guard reply.contains("\nPANEL-ASKPASS-SENT\n") else { throw HeadlessError.prompt }
      if reply.contains("Permission denied") || reply.contains("PANEL-ASKPASS-READY") {
        throw HeadlessError.password
      }
    }

    private func read(untilPrompt: Bool, sent: Bool = false) async throws -> String {
      let timeout = Task {
        try await Task.sleep(for: .seconds(14))
        stop()
      }
      defer { timeout.cancel() }
      return try await withTaskCancellationHandler {
        let log = try await Task.detached(priority: .userInitiated) { [output] in
          var trace = Data()
          while true {
            let bytes = output.fileHandleForReading.availableData
            if bytes.isEmpty { break }
            trace.append(bytes)
            guard trace.count < 65536 else { throw HeadlessError.unavailable }
            if untilPrompt && trace.range(of: Data("\nPANEL-ASKPASS-READY\n".utf8)) != nil { break }
            if sent, trace.range(of: Data("\nPANEL-ASKPASS-SENT\n".utf8)) != nil,
              String(decoding: trace, as: UTF8.self).contains("Authenticated to ")
            {
              break
            }
          }
          return String(decoding: trace, as: UTF8.self)
        }.value
        try Task.checkCancellation()
        return log
      } onCancel: {
        self.stop()
      }
    }
  }
}
