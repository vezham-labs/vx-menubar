import Darwin
import Foundation

struct MoleProcess: Sendable {
  enum Operation: Sendable, Equatable {
    case preview, clean, status, history

    fileprivate var arguments: [String] {
      switch self {
      case .preview: ["clean", "--dry-run"]
      case .clean: ["clean"]
      case .history: ["history", "--json", "--limit", "20"]
      case .status: ["status", "--watch", "--interval", "2s", "--proc-cpu-alerts=false"]
      }
    }
  }

  @concurrent static func run(
    executable: URL, operation: Operation, output: @escaping @Sendable (String) -> Void
  ) async throws -> Int32 {
    try Task.checkCancellation()
    guard executable.isFileURL else { throw POSIXError(.EINVAL) }
    let pipe = Pipe()
    let reader = pipe.fileHandleForReading
    defer { try? reader.close() }
    let fd = reader.fileDescriptor
    guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw systemError(errno) }
    let child = try launch(
      executable.path, operation: operation, to: pipe.fileHandleForWriting.fileDescriptor)
    try? pipe.fileHandleForWriting.close()

    var bytes = [UInt8](repeating: 0, count: 8192)
    var line = [UInt8]()
    var skippingSnapshot = false
    func emit() {
      if line.last == 13 { line.removeLast() }
      guard !line.isEmpty else { return }
      output(String(decoding: line, as: UTF8.self))
      line.removeAll(keepingCapacity: true)
    }

    do {
      while true {
        try Task.checkCancellation()
        let count = read(fd, &bytes, bytes.count)
        if count > 0 {
          for byte in bytes.prefix(count) {
            if byte == 10 || (byte == 13 && operation != .status) {
              emit()
              skippingSnapshot = false
              continue
            }
            if operation == .status {
              guard !skippingSnapshot else { continue }
              // vx-bot/NOTE: Never offer a partial oversized JSON record to Pulse.
              let limit = 1 << 20
              guard line.count < limit || (line.count == limit && byte == 13) else {
                line.removeAll(keepingCapacity: true)
                skippingSnapshot = true
                continue
              }
            } else if line.count >= 65536 && (byte & 0xC0 != 0x80 || line.count >= 65539) {
              // vx-bot/NOTE: Split long Clean reports only between UTF-8 scalars.
              emit()
            }
            line.append(byte)
          }
          continue
        }
        if count == 0 {
          emit()
          var info = siginfo_t()
          if waitid(P_PID, id_t(child), &info, WEXITED | WNOHANG) == 0 {
            if info.si_pid == child {
              return info.si_code == CLD_EXITED ? info.si_status : 128 + info.si_status
            }
          } else if errno != EINTR {
            throw systemError(errno)
          }
        } else if errno != EAGAIN && errno != EINTR {
          throw systemError(errno)
        }
        let waitingForSnapshot = operation == .status && line.isEmpty && !skippingSnapshot
        try await Task.sleep(for: .milliseconds(waitingForSnapshot ? 250 : 40))
      }
    } catch {
      if (error as? POSIXError)?.code != .ECHILD { await stop(child) }
      throw error
    }
  }

  private static func launch(_ path: String, operation: Operation, to fd: Int32) throws -> pid_t {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let user = NSUserName()
    var args = ([path] + operation.arguments).map {
      $0.withCString { strdup($0) }
    }
    var environment = [
      "PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
      "HOME=\(home)", "USER=\(user)", "LOGNAME=\(user)", "TMPDIR=\(NSTemporaryDirectory())",
      "LANG=en_US.UTF-8", "NO_COLOR=1", "TERM=dumb",
    ]
    // vx-bot/NOTE: Skip Mole's Finder automation query for disk space.
    // This flag changes cleanup safeguards, so it belongs only to Status.
    if operation == .status { environment.append("MOLE_TEST_NO_AUTH=1") }
    var env = environment.map { $0.withCString { strdup($0) } }
    defer {
      for entry in args + env { free(entry) }
    }
    guard !args.contains(nil), !env.contains(nil) else { throw POSIXError(.ENOMEM) }
    args.append(nil)
    env.append(nil)

    var actions: posix_spawn_file_actions_t?
    try check(posix_spawn_file_actions_init(&actions))
    defer { posix_spawn_file_actions_destroy(&actions) }
    try check(posix_spawn_file_actions_addchdir(&actions, home))
    try check(posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0))
    try check(posix_spawn_file_actions_adddup2(&actions, fd, STDOUT_FILENO))
    if operation == .status || operation == .history {
      try check(posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0))
    } else {
      try check(posix_spawn_file_actions_adddup2(&actions, fd, STDERR_FILENO))
    }
    if fd > STDERR_FILENO { try check(posix_spawn_file_actions_addclose(&actions, fd)) }

    // vx-bot/NOTE: A new session isolates Mole and its helpers from Panel's
    // process group and from any controlling terminal.
    var attributes: posix_spawnattr_t?
    try check(posix_spawnattr_init(&attributes))
    defer { posix_spawnattr_destroy(&attributes) }
    var mask = sigset_t()
    try check(posix_spawnattr_setsigmask(&attributes, &mask))
    let flags = POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK
    try check(posix_spawnattr_setflags(&attributes, Int16(flags)))
    var pid: pid_t = 0
    try Task.checkCancellation()
    try check(posix_spawn(&pid, path, &actions, &attributes, &args, &env))
    return pid
  }

  private static func stop(_ child: pid_t) async {
    guard child > 1, child != getpgrp() else { return }
    killpg(child, SIGTERM)
    // vx-bot/NOTE: Keep the session leader unreaped until the last group
    // signal so the kernel cannot reuse its identifier for another process.
    await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(400)) {
        killpg(child, SIGKILL)
        while waitpid(child, nil, 0) == -1 && errno == EINTR {}
        continuation.resume()
      }
    }
  }

  private static func systemError(_ code: Int32) -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
  }

  private static func check(_ code: Int32) throws {
    if code != 0 { throw systemError(code) }
  }
}
