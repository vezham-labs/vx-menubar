import Darwin
import Foundation

// vx-bot/NOTE: Both helpers check the gate's PID. Count approval time even
// when Panel stalls before it can check the deadline or close the pipe.
enum PulseAdminHeartbeat {
  static func limit(restoreOnly: Bool) -> Int { restoreOnly ? 90 : 900 }

  static func configure(_ gate: Process, writer: FileHandle, restoreOnly: Bool) throws {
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
        remaining=$((\(limit(restoreOnly: restoreOnly)) - SECONDS))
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
