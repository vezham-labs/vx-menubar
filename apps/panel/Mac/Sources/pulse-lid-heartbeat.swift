import Darwin
import Foundation

// The unprivileged gate must expire even when the entire app is suspended.
// Its PID is the lease checked by the sleep helper. No user input is evaluated.
enum PulseLidHeartbeat {
  static func configure(_ gate: Process, writer: FileHandle) throws {
    let fd = writer.fileDescriptor
    // The gate can exit between a health check and its write. A late heartbeat
    // must fail without signalling Panel or blocking the main actor.
    guard fcntl(fd, F_SETNOSIGPIPE, 1) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0
    else { throw POSIXError(.EIO) }
    gate.executableURL = URL(fileURLWithPath: "/bin/sh")
    gate.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin"]
    gate.arguments = [
      "-c",
      """
      SECONDS=0
      while true; do
        remaining=$((900 - SECONDS))
        [ "$remaining" -gt 0 ] || break
        [ "$remaining" -le 10 ] || remaining=10
        IFS= read -r -t "$remaining" beat && [ "$beat" = ok ] || break
      done
      """,
    ]
  }

  static func send(_ writer: FileHandle) -> Bool {
    do {
      try writer.write(contentsOf: Data("ok\n".utf8))
      return true
    } catch {
      return false
    }
  }
}
